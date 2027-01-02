import AVFoundation
import Testing
@testable import SegueKit

/// These play for real, with the output muted, and look at what reached the mixer.
@MainActor
@Suite(.serialized) struct PlayerTests {
    nonisolated static let rate = 44100.0

    /// A steady tone, at a level that says which track is which.
    static func tone(_ level: Float, seconds: Double, rate: Double = rate, channels: AVAudioChannelCount = 2) throws -> URL {
        let url = try temporaryDirectory().appending(path: "tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(frames) {
                buffer.floatChannelData![channel][frame] = level * Float(sin(2 * .pi * 1000 * Double(frame) / rate))
            }
        }
        try file.write(from: buffer)
        return url
    }

    final class Recording: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        var rate = 44100.0

        func attach(to node: AVAudioNode) {
            rate = node.outputFormat(forBus: 0).sampleRate
            node.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
                let data = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
                self.lock.withLock { self.samples.append(contentsOf: data) }
            }
        }

        /// The peak in each millisecond - a whole cycle of the tone - from the first sound.
        var peaks: [Float] {
            let all = lock.withLock { samples }
            guard let first = all.firstIndex(where: { abs($0) > 0.01 }) else { return [] }
            let size = Int(rate / 1000)
            return stride(from: first, to: all.count - size, by: size).map { start in
                all[start..<(start + size)].reduce(0) { max($0, abs($1)) }
            }
        }
    }

    func track(_ key: String, _ length: Double) -> Track { Track(id: 1, key: key, title: key, length: length) }

    func until(_ seconds: Double = 12, _ done: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !done(), ContinuousClock.now - start < .seconds(seconds) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done())
    }

    @Test func cutsWithNoGapEvenBetweenSampleRates() async throws {
        let library = try makeLibrary("""
            INSERT INTO cues VALUES ('a.wav', 'segue', 'detected', 2.5), ('a.wav', 'cue_out', 'detected', 2.5),
              ('b.wav', 'cue_in', 'detected', 0.5);
            """)
        let files = ["a.wav": try Self.tone(0.8, seconds: 3), "b.wav": try Self.tone(0.3, seconds: 2, rate: 48000)]
        let player = Player(library: library, muted: true) { files[$0.key]! }
        let recording = Recording()
        recording.attach(to: player.master)
        player.add([track("a.wav", 3), track("b.wav", 2)])
        try await until { player.current?.track.key == "b.wav" }
        try await until { !player.isPlaying }

        let peaks = recording.peaks
        let change = try #require(peaks.firstIndex { $0 < 0.6 })
        #expect(abs(change - 2500) < 15)
        // Never silent across the join, and never both at once.
        #expect(peaks[(change - 50)..<(change + 50)].allSatisfy { $0 > 0.25 && $0 < 0.85 })
        let end = try #require(peaks.lastIndex { $0 > 0.1 })
        #expect(abs(end - 4000) < 30)
    }

    @Test func jumpsTheSilenceBeforeAHiddenTrackAndStillCutsOnTime() async throws {
        let library = try makeLibrary("""
            INSERT INTO cues VALUES ('a.wav', 'gap', 'detected', 2), ('a.wav', 'resume', 'detected', 8),
              ('a.wav', 'segue', 'detected', 9), ('a.wav', 'cue_out', 'detected', 9);
            """)
        let files = ["a.wav": try Self.tone(0.8, seconds: 9), "b.wav": try Self.tone(0.3, seconds: 1)]
        let player = Player(library: library, muted: true) { files[$0.key]! }
        let recording = Recording()
        recording.attach(to: player.master)
        player.add([track("a.wav", 9), track("b.wav", 1)])
        try await until { player.position >= 8 }
        #expect(player.current?.track.key == "a.wav")
        try await until { player.current?.track.key == "b.wav" }
        try await until { !player.isPlaying }
        // Two seconds, and then the one after the silence. Starting again takes a moment.
        let change = try #require(recording.peaks.lastIndex { $0 > 0.6 })
        #expect(abs(change - 3000) < 250)
    }

    @Test func crossfadesEvenlyWhenThereAreNoMarks() async throws {
        let files = ["a.wav": try Self.tone(0.5, seconds: 7), "b.wav": try Self.tone(0.5, seconds: 7)]
        let player = Player(library: try makeLibrary(), muted: true) { files[$0.key]! }
        let recording = Recording()
        recording.attach(to: player.master)
        player.add([track("a.wav", 7), track("b.wav", 7)])
        try await until { player.current?.track.key == "b.wav" }
        #expect(player.position < 0.5)
        try await until { player.position > 5.5 }
        player.pause()
        let peaks = recording.peaks
        try #require(peaks.count > 7000)
        #expect(peaks[1000] > 0.45)
        #expect(peaks.prefix(7000).allSatisfy { $0 < 1.0 })
    }

    @Test func evensOutLoudnessBothWays() async throws {
        let library = try makeLibrary("INSERT INTO loudness VALUES ('a.wav', -22, -20), ('b.wav', -10, -1);")
        for (key, level, expected) in [("a.wav", Float(0.1), Float(0.2)), ("b.wav", 0.8, 0.4)] {
            let file = try Self.tone(level, seconds: 1)
            let player = Player(library: library, muted: true) { _ in file }
            let recording = Recording()
            recording.attach(to: player.master)
            player.add([track(key, 1)])
            try await until { player.isPlaying && player.current != nil }
            try await until { !player.isPlaying }
            let heard = recording.peaks.dropFirst(300).prefix(400).max() ?? 0
            #expect(abs(heard - expected) < 0.02)
        }
    }

    @Test func pausesSeeksAndCarriesOnFromTheSamePlace() async throws {
        let file = try Self.tone(0.5, seconds: 10)
        let player = Player(library: try makeLibrary(), muted: true) { _ in file }
        player.add([track("a.wav", 10)])
        try await until { player.position > 0.5 }
        player.pause()
        let paused = player.position
        try await Task.sleep(for: .milliseconds(400))
        #expect(player.position == paused)
        player.play()
        try await until { player.position > paused + 0.2 }
        #expect(player.position < paused + 1)
        player.seek(to: 9.5)
        try await until { !player.isPlaying }
        #expect(player.current == nil)
    }

    @Test func skipsAndStepsOverWhatIsMissingButKeepsTheRest() async throws {
        let file = try Self.tone(0.5, seconds: 10)
        let player = Player(library: try makeLibrary(), muted: true) { track in
            if track.key == "gone.mp3" { throw SourceError.notFound(track.key) }
            return file
        }
        player.add([track("a.wav", 10), track("gone.mp3", 10), track("no.wma", 10), track("b.wav", 10)])
        try await until { player.current != nil && player.queue.count == 1 }
        #expect(player.problem?.contains("gone.mp3") == true)
        try await Task.sleep(for: .milliseconds(100))
        player.skip()
        try await until { player.current?.track.key == "b.wav" }
        player.skip()
        #expect(player.current == nil && !player.isPlaying)
    }

    @Test func goesBackToTheStartAndThenToTheTrackBefore() async throws {
        let file = try Self.tone(0.5, seconds: 20)
        let player = Player(library: try makeLibrary(), muted: true) { _ in file }
        #expect(!player.canGoBack)
        player.back()
        #expect(!player.isPlaying)

        player.add([track("a.wav", 20), track("b.wav", 20), track("c.wav", 20)])
        try await until { player.current?.track.key == "a.wav" && player.position > 0.2 }
        // Nothing before it, so there's only its own start.
        player.back()
        #expect(player.current?.track.key == "a.wav" && player.position == 0)

        player.skip()
        try await until { player.current?.track.key == "b.wav" }
        player.seek(to: 8)
        try await until { player.position > 8.2 }
        player.back()
        #expect(player.current?.track.key == "b.wav" && player.position == 0)
        player.back()
        try await until { player.current?.track.key == "a.wav" }
        #expect(player.queue.map(\.track.key) == ["b.wav", "c.wav"])

        // Forward again, and back from paused.
        player.skip()
        try await until { player.current?.track.key == "b.wav" }
        player.pause()
        player.back()
        try await until { player.current?.track.key == "a.wav" && player.isPlaying }

        // What has finished can still be gone back to.
        player.remove(at: [0, 1])
        player.skip()
        #expect(player.current == nil && !player.isPlaying && player.canGoBack)
        player.back()
        try await until { player.current?.track.key == "a.wav" }
        player.pause()
    }

    @Test func goingBackDoesntWaitForADownload() async throws {
        let file = try Self.tone(0.5, seconds: 20)
        let player = Player(library: try makeLibrary(), muted: true) { track in
            if track.key == "slow.wav" { try await Task.sleep(for: .seconds(30)) }
            return file
        }
        player.add([track("a.wav", 20), track("b.wav", 20), track("slow.wav", 20)])
        try await until { player.current?.track.key == "a.wav" && player.position > 0.2 }
        player.skip()
        try await until { player.current?.track.key == "b.wav" }
        player.back()
        try await until(3) { player.current?.track.key == "a.wav" }
        player.pause()
    }

    @Test func keepsTheQueueWhenTheKeyIsRefusedAndPlaysOnceItIsnt() async throws {
        let file = try Self.tone(0.5, seconds: 10)
        let allowed = Flag()
        let player = Player(library: try makeLibrary(), muted: true) { _ in
            guard allowed.value else { throw SourceError.badCredentials }
            return file
        }
        player.add([track("a.wav", 10)])
        try await until { player.problem != nil }
        #expect(player.isWaiting && player.queue.count == 1)
        allowed.value = true
        player.retry()
        try await until { player.current != nil }
        player.pause()
    }

    @Test func crossfadesBetweenFilesOfAnyFormat() async throws {
        let formats: [(Double, AVAudioChannelCount)] = [(44100, 2), (44100, 1), (48000, 2), (22050, 1), (44100, 2), (8000, 1), (96000, 2)]
        let files = try formats.map { try Self.tone(0.5, seconds: 10, rate: $0.0, channels: $0.1) }
        let player = Player(library: try makeLibrary(), muted: true) { files[Int($0.key.prefix(1))!] }
        player.add(files.indices.map { track("\($0).wav", 10) })
        for index in files.indices {
            try await until { player.current?.track.key == "\(index).wav" && player.position > 0.2 }
            try await Task.sleep(for: .milliseconds(300))
            if index < files.count - 1 { player.skip() }
        }
        #expect(player.problem == nil)
        player.pause()
    }

    @Test func playsAtRandomWithoutEndUntilItIsTurnedOff() async throws {
        let file = try Self.tone(0.5, seconds: 10)
        let player = Player(library: try makeLibrary(), muted: true) { _ in file }
        var picked = 0
        var known: Set<String> = []
        player.pick = { count, keys in
            known = keys
            return (0..<count).map { _ in picked += 1; return self.track("random\(picked).wav", 10) }
        }
        player.playRandom(true)
        #expect(player.isRandom && player.isPlaying)
        try await until { player.current?.track.key == "random1.wav" }
        #expect(player.queue.count == 10)
        #expect(known.contains("random1.wav") && known.contains("random2.wav"))

        // What is asked for goes ahead, in the order it was asked for.
        player.add([track("a.wav", 10)])
        player.add([track("b.wav", 10)])
        #expect(player.queue.prefix(3).map(\.track.key) == ["a.wav", "b.wav", "random2.wav"])
        try await Task.sleep(for: .milliseconds(200))
        player.skip()
        try await until { player.current?.track.key == "a.wav" }

        player.playRandom(false)
        #expect(player.queue.map(\.track.key) == ["b.wav"])
        #expect(player.current?.track.key == "a.wav" && player.isPlaying)
        player.pause()
    }

    @Test func stepsOverWhatIsntDownloadedWhileOffline() async throws {
        let file = try Self.tone(0.5, seconds: 20)
        let online = Flag()
        let player = Player(library: try makeLibrary(), muted: true) { track in
            guard online.value || track.key.hasPrefix("here") else { throw Reachability.Offline() }
            return file
        }
        player.isOffline = true
        player.add((1...4).map { track("away\($0).wav", 20) } + [track("here.wav", 20)])
        try await until { player.current?.track.key == "here.wav" }
        #expect(player.queue.count == 4 && player.problem != nil)
        player.skip()
        try await Task.sleep(for: .milliseconds(200))
        #expect(player.current == nil && player.isWaiting)

        online.value = true
        player.isOffline = false
        try await until { player.current?.track.key == "away1.wav" }
        #expect(player.problem == nil)
        player.pause()
    }

    @Test func playsDownloadsAtRandomOverAndOverWhileOffline() async throws {
        let file = try Self.tone(0.5, seconds: 20)
        let downloaded: Set = ["here1.wav", "here2.wav", "here3.wav"]
        let player = Player(library: try makeLibrary(), muted: true) { track in
            guard downloaded.contains(track.key) else { throw Reachability.Offline() }
            return file
        }
        // Picked before it was known that there's no signal.
        player.pick = { count, _ in (0..<count).map { self.track("away\($0).wav", 20) } }
        player.playRandom(true)
        player.pick = { count, known in downloaded.subtracting(known).prefix(count).map { self.track($0, 20) } }
        player.isOffline = true
        for _ in 0..<6 {
            try await until { player.current != nil && player.position > 0.1 }
            let last = player.current?.id
            player.skip()
            try await until { player.current != nil && player.current?.id != last }
        }
        #expect(player.isRandom && player.problem == nil)
        #expect(player.queue.count < 20)
        player.pause()
    }

    @Test func fetchesAgainWhatHasBeenRemovedFromDisk() async throws {
        let source = try Self.tone(0.5, seconds: 20)
        let copies = try temporaryDirectory()
        let player = Player(library: try makeLibrary(), muted: true) { track in
            let copy = copies.appending(path: track.key)
            if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: source, to: copy) }
            return copy
        }
        player.add([track("a.wav", 20), track("b.wav", 20)])
        try await until { player.position > 0.5 }
        try FileManager.default.removeItem(at: copies.appending(path: "b.wav"))
        player.seek(to: 14)
        try await until { player.current?.track.key == "b.wav" }
        #expect(player.problem == nil)
        player.pause()
    }

    @Test func forgetsEverythingWhenTheMusicIsToComeFromElsewhere() async throws {
        let file = try Self.tone(0.2, seconds: 5)
        let player = Player(library: Library(), muted: true) { _ in file }
        player.add([track("a.wav", 5), track("b.wav", 5)])
        try await until { player.current != nil }
        player.clear()
        #expect(player.current == nil && player.queue.isEmpty && !player.isPlaying && !player.canGoBack)
        player.add([track("c.wav", 5)])
        try await until { player.current?.track.key == "c.wav" }
        player.pause()
    }

    @Test func randomPlayStaysOffWithNothingToPick() async throws {
        let player = Player(library: Library(), muted: true) { _ in throw SourceError.notFound("") }
        player.playRandom(true)
        #expect(!player.isRandom && !player.isPlaying)
    }

    @Test func countsATrackOnceHalfOfItHasBeenHeard() async throws {
        let library = try makeLibrary("INSERT INTO cues VALUES ('a.wav', 'cue_in', 'detected', 29);")
        let file = try Self.tone(0.5, seconds: 60)
        let player = Player(library: library, muted: true) { _ in file }
        var started: [String] = [], listened: [String] = []
        player.onStart = { track, _ in started.append(track.key) }
        player.onListened = { track, _ in listened.append(track.key) }
        player.add([track("a.wav", 60)])
        try await until { player.position > 29.5 }
        #expect(started == ["a.wav"])
        // Skipping to near the end isn't listening to it.
        player.seek(to: 58)
        try await until { !player.isPlaying }
        #expect(listened.isEmpty)
        #expect(started.count == 1)

        player.needed = { _ in 1 }
        player.add([track("a.wav", 60)])
        try await until { !listened.isEmpty }
        #expect(player.position > 29.6 && player.position < 31)
        try await Task.sleep(for: .seconds(1.5))
        #expect(listened == ["a.wav"])
        player.pause()
    }

    final class Flag: @unchecked Sendable { var value = false }
}
