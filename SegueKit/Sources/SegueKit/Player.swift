import AVFoundation
import Observation
import os

/// Plays the queue, crossfading or cutting from one track to the next as
/// their cues say.
@MainActor
@Observable
public final class Player {
    public struct Item: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let track: Track
        /// Picked by random play, so it gives way to anything asked for.
        var isRandom = false
    }

    public private(set) var current: Item?
    public private(set) var queue: [Item] = []
    public private(set) var position = 0.0
    public private(set) var duration = 0.0
    /// Where the current track starts and stops, and what it skips.
    public private(set) var cues = Cues(length: 0)
    /// The shape of the current track, if segue has listened to it.
    public private(set) var waveform: Waveform?
    /// Meant to be playing, though it may be waiting for a download.
    public private(set) var isPlaying = false
    public private(set) var problem: String?
    /// Keeps the queue topped up with tracks picked at random.
    public private(set) var isRandom = false

    /// With no signal, what isn't on disk is stepped over but stays queued for when there is.
    public var isOffline = false {
        didSet {
            guard isOffline != oldValue else { return }
            // Whatever it was waiting for has either failed or is now worth asking for.
            fetching?.cancel()
            fetching = nil
            retry()
        }
    }
    /// What was found not to be on disk while offline.
    @ObservationIgnored private var missing: Set<UUID> = []
    private var upNext: Item? { queue.first { !missing.contains($0.id) } ?? queue.first }

    /// What has been played, the latest last, which is whatever is playing now.
    private var played: [Item] = []

    /// Somewhere to go back to, if only the start of this track.
    public var canGoBack: Bool { current != nil || !played.isEmpty }
    public var isWaiting: Bool { isPlaying && current == nil && !queue.isEmpty }

    /// Picks this many tracks at random, none of them from the keys given.
    @ObservationIgnored public var pick: (Int, Set<String>) -> [Track] = { _, _ in [] }
    /// Told when what is playing, or whether it is, changes.
    @ObservationIgnored public var onChange: () -> Void = {}
    /// Told of each track as it starts, and again once enough of it has been heard to count.
    @ObservationIgnored public var onStart: (Track, Date) -> Void = { _, _ in }
    @ObservationIgnored public var onListened: (Track, Date) -> Void = { _, _ in }

    private struct Ramp {
        let deck: Deck
        let from: Float
        let to: Float
        let seconds: Double
        var elapsed = 0.0
    }

    /// How far ahead of the end a cut is lined up.
    private static let followAhead = 2.0
    private static let step = 0.02
    private static let prefetch = 3
    /// Further ahead when playing at random, which is for long drives through places with no signal.
    private static let randomAhead = 10
    /// How many tracks go by before random play may pick one again.
    private static let remembered = 500
    /// Going back any later than this starts the same track again.
    private static let restartAfter = 3.0

    private let log = Logger(subsystem: "name.ryall.segue", category: "player")
    private let library: Library
    private let fetch: @Sendable (Track) async throws -> URL
    private let engine = AVAudioEngine()
    /// Both decks meet here, ahead of the output's own volume.
    @ObservationIgnored let master = AVAudioMixerNode()
    @ObservationIgnored private var deck: Deck
    @ObservationIgnored private var other: Deck
    /// The next track, lined up on the other deck to start as this one stops.
    @ObservationIgnored private var following: (item: Item, cues: Cues)?
    @ObservationIgnored private var ramps: [Ramp] = []
    /// The current track is to be started from `position` once audio is flowing.
    @ObservationIgnored private var resuming = false
    /// How much of the current track is still to be heard for it to count.
    @ObservationIgnored private var unheard: Double?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored var needed: (Double) -> Double? = Scrobble.needed
    /// Why the last track to be dropped was, while that is still news.
    @ObservationIgnored private var dropped: String?
    @ObservationIgnored private var engineStarted: UInt64 = 0
    @ObservationIgnored private var recent: [String] = []
    @ObservationIgnored private var files: [UUID: URL] = [:]
    @ObservationIgnored private var fetching: Task<Void, Never>?
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    public init(library: Library, muted: Bool = false, fetch: @escaping @Sendable (Track) async throws -> URL) {
        self.library = library
        self.fetch = fetch
        engine.attach(master)
        deck = Deck(engine: engine, output: master)
        other = Deck(engine: engine, output: master)
        engine.connect(master, to: engine.mainMixerNode, format: nil)
        if muted { engine.mainMixerNode.outputVolume = 0 }
        observe()
    }

    // MARK: What can be asked of it

    public func add(_ tracks: [Track]) {
        let wasIdle = current == nil && queue.isEmpty
        let index = (queue.lastIndex { !$0.isRandom } ?? -1) + 1
        if following?.item.isRandom == true { cancelFollow() }
        queue.insert(contentsOf: tracks.filter(\.isPlayable).map { Item(track: $0) }, at: index)
        if wasIdle && !queue.isEmpty { play() } else { fill() }
    }

    public func playNext(_ track: Track) {
        guard track.isPlayable else { return }
        cancelFollow()
        queue.insert(Item(track: track), at: 0)
        if current == nil { play() } else { fill() }
    }

    /// Turning it off leaves what is playing, and whatever was asked for.
    public func playRandom(_ on: Bool) {
        guard on != isRandom else { return }
        isRandom = on
        if on {
            fill()
            if current == nil, queue.isEmpty {
                isRandom = false
                if isOffline { problem = "There's no internet, and nothing downloaded to play" }
            }
            play()
        } else {
            cancelFollow()
            for item in queue where item.isRandom { files[item.id] = nil }
            queue.removeAll(where: \.isRandom)
            if current == nil, queue.isEmpty { finishQueue() }
        }
    }

    public func remove(at offsets: IndexSet) {
        cancelFollow()
        for index in offsets.sorted(by: >) { files[queue.remove(at: index).id] = nil }
        fill()
    }

    public func move(from offsets: IndexSet, to destination: Int) {
        cancelFollow()
        let moving = offsets.map { queue[$0] }
        let target = destination - offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { queue.remove(at: index) }
        queue.insert(contentsOf: moving, at: target)
        fill()
    }

    public func play() {
        guard !isPlaying, current != nil || !queue.isEmpty else { return }
        guard startEngine() else { return }
        isPlaying = true
        resuming = current != nil
        startTicking()
        fill()
        onChange()
    }

    public func pause() {
        // Asked for while Siri has interrupted, it shouldn't resume afterwards.
        interrupted = false
        guard isPlaying else { return }
        cancelFollow()
        finishRamps()
        if current != nil, !resuming { position = max(deck.position, cues.start) }
        resuming = false
        isPlaying = false
        ticking?.cancel()
        deck.silence()
        engine.pause()
        onChange()
    }

    public func toggle() { isPlaying ? pause() : play() }

    public func seek(to seconds: Double) {
        guard current != nil else { return }
        cancelFollow()
        finishRamps()
        position = min(max(seconds, cues.start), cues.finish)
        if isPlaying {
            deck.silence()
            resuming = true
        }
        onChange()
    }

    public func skip() {
        cancelFollow()
        guard let next = upNext else { return finishQueue() }
        finishRamps()
        if isPlaying, isRendering, !resuming, current != nil, files[next.id] != nil {
            crossfade(to: next, Cues.Fades(fadeIn: Cues.crossfade, fadeOut: Cues.crossfade))
        } else {
            // Nothing to fade up yet, so it starts once it has been fetched.
            clearCurrent()
            if !isPlaying { play() }
        }
        onChange()
    }

    /// To the start of this track, or the one before when it has only just begun.
    /// This one is then next, so that skipping comes back to it.
    public func back() {
        if current != nil, position - cues.start > Player.restartAfter { return seek(to: cues.start) }
        guard let previous = played.last(where: { $0.id != current?.id }) else { return seek(to: cues.start) }
        cancelFollow()
        finishRamps()
        played.removeAll { $0.id == previous.id || $0.id == current?.id }
        queue.insert(contentsOf: [previous] + (current.map { [$0] } ?? []), at: 0)
        clearCurrent()
        // Most likely still on disk, so it needn't wait its turn behind a download.
        Task { [weak self, fetch] in
            guard let file = try? await fetch(previous.track), let self, self.queue.contains(previous) else { return }
            self.files[previous.id] = file
        }
        if isPlaying { fill() } else { play() }
        onChange()
    }

    /// For when newer ones have arrived.
    public func refreshWaveform() {
        waveform = current.flatMap { try? library.waveform(for: $0.track) }
    }

    private func clearCurrent() {
        deck.stop()
        resuming = false
        current = nil
        position = 0
        duration = 0
        waveform = nil
    }

    /// Forgets everything, as when the tracks are to come from somewhere else.
    public func clear() {
        fetching?.cancel()
        fetching = nil
        (queue, played, recent, files, missing) = ([], [], [], [:], [])
        (problem, dropped) = (nil, nil)
        finishQueue()
    }

    /// Has another go at whatever was refused, with a new key for instance.
    public func retry() {
        problem = nil
        dropped = nil
        missing = []
        fill()
    }

    // MARK: Getting from one track to the next

    private func startTicking() {
        ticking?.cancel()
        ticking = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Player.step))
                guard !Task.isCancelled, let self else { return }
                let now = ContinuousClock.now
                self.tick((now - last) / .seconds(1))
                last = now
            }
        }
    }

    private func tick(_ elapsed: Double) {
        guard isPlaying, isRendering else { return }
        moveRamps(elapsed)
        guard current != nil else { return advance() }
        if resuming {
            resuming = false
            deck.play(from: position, to: cues.finish)
            return
        }

        listen(elapsed)
        let now = deck.position
        // Only as often as anyone could read it, since the screen redraws for each.
        if abs(now - position) >= 0.25 { position = now }

        if let gap = cues.gap, gap.contains(now) {
            // Anything lined up was for when the silence would have been played.
            cancelFollow()
            deck.silence()
            position = gap.upperBound
            resuming = true
            return onChange()
        }

        if let following {
            if other.hasStarted || deck.finished { follow(following.item, following.cues) }
            return
        }
        if deck.finished { return advance() }
        guard ramps.isEmpty, let next = upNext, files[next.id] != nil else { return }

        if cues.isCut {
            if cues.finish - now <= Player.followAhead { lineUp(next) }
        } else if now >= cues.handover() {
            crossfade(to: next, cues.fades(at: now))
        }
    }

    /// Goes by time spent playing rather than position, so seeking doesn't count.
    private func listen(_ elapsed: Double) {
        guard let left = unheard, let track = current?.track else { return }
        unheard = left - min(elapsed, 1)
        if left - elapsed <= 0 {
            unheard = nil
            onListened(track, startedAt)
        }
    }

    /// Starts the next track from silence, if it's here yet.
    private func advance() {
        guard let next = upNext else { return finishQueue() }
        if current != nil {
            current = nil
            onChange()
        }
        guard let loaded = load(next, on: deck) else { return }
        finishRamps()
        deck.volume = 1
        deck.play(from: loaded.start, to: loaded.finish)
        started(next, loaded)
        log.notice("started \(next.track.key, privacy: .public)")
    }

    private func crossfade(to next: Item, _ fades: Cues.Fades) {
        guard let loaded = load(next, on: other) else { return }
        swap(&deck, &other)
        deck.volume = 0
        deck.play(from: loaded.start, to: loaded.finish)
        ramps = [Ramp(deck: other, from: other.volume, to: 0, seconds: fades.fadeOut),
                 Ramp(deck: deck, from: 0, to: 1, seconds: fades.fadeIn)]
        started(next, loaded)
        log.notice("crossfaded in \(fades.fadeIn)s, out \(fades.fadeOut)s to \(next.track.key, privacy: .public)")
    }

    private func lineUp(_ next: Item) {
        guard let when = deck.hostTime(of: cues.finish), let loaded = load(next, on: other) else { return }
        other.volume = 1
        other.play(from: loaded.start, to: loaded.finish, at: when)
        following = (next, loaded)
    }

    private func follow(_ next: Item, _ loaded: Cues) {
        following = nil
        swap(&deck, &other)
        // The old deck is left to play out its last few milliseconds, and is
        // stopped when it is next loaded.
        started(next, loaded)
        log.notice("cut to \(next.track.key, privacy: .public)")
    }

    private func cancelFollow() {
        guard following != nil else { return }
        following = nil
        other.stop()
    }

    private func started(_ item: Item, _ loaded: Cues) {
        queue.removeAll { $0.id == item.id }
        files[item.id] = nil
        current = item
        played = (played + [item]).suffix(Player.remembered)
        cues = loaded
        recent = (recent + [item.track.key]).suffix(Player.remembered)
        position = loaded.start
        duration = loaded.finish
        refreshWaveform()
        unheard = needed(loaded.length)
        startedAt = Date()
        fill()
        onChange()
        onStart(item.track, startedAt)
    }

    private func finishQueue() {
        cancelFollow()
        finishRamps()
        ticking?.cancel()
        resuming = false
        deck.stop()
        engine.stop()
        current = nil
        isPlaying = false
        isRandom = false
        position = 0
        duration = 0
        waveform = nil
        onChange()
    }

    /// The cues as the file itself bears them out, or nil when the track isn't
    /// here yet or won't open - in which case it's dropped.
    private func load(_ item: Item, on deck: Deck) -> Cues? {
        guard let file = files[item.id] else { return nil }
        // Removed since, either by hand or to make room.
        guard FileManager.default.fileExists(atPath: file.path) else {
            files[item.id] = nil
            fill()
            return nil
        }
        do {
            let gain = try library.loudness(for: item.track)?.gain() ?? 0
            var cues = try library.cues(for: item.track)
            cues.fileLength = try deck.load(file, gain: gain)
            return cues
        } catch {
            log.error("can't play \(item.track.key, privacy: .public): \(error)")
            drop(item, because: "Couldn't play \(item.track.title)")
            return nil
        }
    }

    private func drop(_ item: Item, because why: String) {
        queue.removeAll { $0.id == item.id }
        files[item.id] = nil
        problem = why
        dropped = why
        fill()
        // Long enough to be read, since nothing can be done about it.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.dropped == why else { return }
            if self.problem == why { self.problem = nil }
            self.dropped = nil
        }
    }

    // MARK: Fades

    private func moveRamps(_ elapsed: Double) {
        guard !ramps.isEmpty else { return }
        for index in ramps.indices {
            ramps[index].elapsed += elapsed
            let ramp = ramps[index]
            let progress = Float(min(ramp.elapsed / ramp.seconds, 1))
            ramp.deck.volume = ramp.from + (ramp.to - ramp.from) * progress
        }
        if ramps.allSatisfy({ $0.elapsed >= $0.seconds }) { finishRamps() }
    }

    private func finishRamps() {
        guard !ramps.isEmpty else { return }
        ramps = []
        other.stop()
        deck.volume = 1
    }

    // MARK: Fetching

    private func topUp() {
        let ready = queue.count { !missing.contains($0.id) }
        guard isRandom, ready < Player.randomAhead else { return }
        let queued = queue.map(\.track.key)
        var picked = pick(Player.randomAhead - ready, Set(recent + queued))
        // All of them have been played, as a few downloads soon are, so go round again.
        if picked.isEmpty { picked = pick(Player.randomAhead - ready, Set(queued + (current.map { [$0.track.key] } ?? []))) }
        queue += picked.filter(\.isPlayable).map { Item(track: $0, isRandom: true) }
    }

    /// Keeps the next few tracks on disk, one download at a time and in order.
    private func fill() {
        topUp()
        guard fetching == nil else { return }
        fetching = Task { [weak self] in
            var wait = 2.0
            while !Task.isCancelled, let self, let item = self.unfetched {
                do {
                    let file = try await self.fetch(item.track)
                    if self.queue.contains(item) { self.files[item.id] = file }
                    self.problem = self.dropped
                    wait = 2
                } catch _ where Task.isCancelled {
                    return
                } catch SourceError.notFound {
                    self.drop(item, because: "\(item.track.title) isn't in the collection")
                } catch let error as SourceError where error.needsAttention {
                    self.problem = error.localizedDescription
                    break
                } catch _ where self.isOffline {
                    self.missing.insert(item.id)
                    self.topUp()
                } catch {
                    // Out of signal, most likely - the queue is worth keeping for when it's back.
                    self.log.error("fetching \(item.track.key, privacy: .public): \(error)")
                    self.problem = "Can't reach the music - trying again"
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(wait * 2, 30)
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.fetching = nil
            self.sayWhatIsMissing()
        }
    }

    private var unfetched: Item? {
        queue.lazy.filter { !self.missing.contains($0.id) }.prefix(isRandom ? Player.randomAhead : Player.prefetch)
            .first { self.files[$0.id] == nil }
    }

    /// Nothing is said of random tracks that others have taken the place of.
    private func sayWhatIsMissing() {
        guard isOffline, dropped == nil else { return }
        let left = queue.filter { missing.contains($0.id) }
        if !left.isEmpty, left.count == queue.count {
            problem = "There's no internet - the queue will carry on once there is"
        } else if left.contains(where: { !$0.isRandom }) {
            problem = "There's no internet - playing only what's downloaded"
        }
    }

    // MARK: The engine

    private func startEngine() -> Bool {
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            #endif
            if !engine.isRunning {
                engineStarted = mach_absolute_time()
                try engine.start()
                #if os(macOS)
                output = OutputDevice.current
                #endif
            }
            return true
        } catch {
            log.error("starting audio: \(error)")
            problem = "Couldn't start audio: \(error.localizedDescription)"
            return false
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        // The output's format changed under the engine, which stops it: carry
        // on from the same place through whatever it is now.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                #if os(macOS)
                // Headphones pulled out: don't carry on through the speakers.
                if let output = self.output, !output.isConnected { return self.pause() }
                #endif
                guard !self.engine.isRunning else { return }
                self.pause()
                self.play()
            }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == .began {
                    let wasPlaying = self.isPlaying
                    self.pause()
                    self.interrupted = wasPlaying
                } else if type == .ended {
                    if self.interrupted, options?.contains(.shouldResume) == true { self.play() }
                    self.interrupted = false
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            // Headphones pulled out: don't carry on through the speaker.
            if reason == .oldDeviceUnavailable { MainActor.assumeIsolated { self?.pause() } }
        })
        #endif
    }

    @ObservationIgnored private var interrupted = false
    #if os(macOS)
    /// What it was playing through when it last started.
    @ObservationIgnored private var output: OutputDevice?
    #endif

    /// Whether audio is really being pulled through. An engine that has only
    /// just been started, or has stalled, raises an exception when a node is
    /// told to play - one that swift can't catch.
    private var isRendering: Bool {
        guard engine.isRunning, let time = engine.outputNode.lastRenderTime, time.isHostTimeValid,
              time.hostTime > engineStarted else { return false }
        let now = mach_absolute_time()
        return time.hostTime > now || AVAudioTime.seconds(forHostTime: now - time.hostTime) < 0.5
    }
}
