import Foundation
import Testing
@testable import SegueKit

@MainActor
@Suite struct DownloadsTests {
    final class Source: @unchecked Sendable {
        var fetched: [String] = []
        var problem: Error?
        var delay = 0.0
    }

    let source = Source()
    let directory: URL
    let a = Track(id: 1, key: "x/a.mp3", title: "a", size: 1, mtime: 1)
    let b = Track(id: 2, key: "x/b.mp3", title: "b", size: 1, mtime: 1)

    init() throws { directory = try temporaryDirectory() }

    func open() throws -> Downloads {
        try Downloads(directory: directory) { [source] track in
            if source.delay > 0 { try await Task.sleep(for: .seconds(source.delay)) }
            if let problem = source.problem { throw problem }
            source.fetched.append(track.key)
            let file = try temporaryDirectory().appending(path: "it")
            try Data("\(track.key) \(track.mtime)".utf8).write(to: file)
            return file
        }
    }

    func until(_ done: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !done(), ContinuousClock.now - start < .seconds(5) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    @Test func keepsWhatIsAskedForUntilItIsRemoved() async throws {
        let downloads = try open()
        downloads.add([a, b, a.with(key: "x/c.wma")])
        #expect(downloads.state(of: a) == .waiting)
        try await until { downloads.waiting.isEmpty }
        downloads.add([a])
        #expect(source.fetched == ["x/a.mp3", "x/b.mp3"])

        let again = try open()
        #expect(again.keys == ["x/a.mp3", "x/b.mp3"])
        let file = try #require(again.file(for: a))
        again.remove([a])
        #expect(again.file(for: a) == nil && again.state(of: a) == .none)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try open().keys == ["x/b.mp3"])
    }

    @Test func saysHowMuchRoomIsTakenWithoutBeingOpen() async throws {
        let downloads = try open()
        downloads.add([a, b])
        try await until { downloads.waiting.isEmpty }
        #expect(Downloads.bytes(in: directory) == Int64("x/a.mp3 1x/b.mp3 1".utf8.count))
        #expect(Downloads.bytes(in: directory.appending(path: "nowhere")) == 0)
    }

    @Test func waitsForASignalEvenIfTheAppIsClosedMeanwhile() async throws {
        let first = try open()
        first.isOffline = true
        first.add([a])
        try await Task.sleep(for: .milliseconds(50))
        #expect(source.fetched.isEmpty)

        let second = try open()
        #expect(second.state(of: a) == .waiting)
        second.resume()
        try await until { second.state(of: a) == .saved }
    }

    @Test func forgetsWhatIsRemovedOnItsWay() async throws {
        source.delay = 0.1
        let downloads = try open()
        downloads.add([a, b])
        try await Task.sleep(for: .milliseconds(20))
        downloads.remove([a])
        try await until { downloads.waiting.isEmpty }
        #expect(downloads.keys == ["x/b.mp3"])
    }

    @Test func replacesWhatHasChangedButPlaysTheOldOneUntilThen() async throws {
        let downloads = try open()
        downloads.add([a, b])
        try await until { downloads.count == 2 }
        downloads.isOffline = true
        var newer = a
        newer.mtime = 2
        downloads.refresh(from: [newer, b])
        #expect(downloads.waiting == [newer])
        #expect(try String(contentsOf: #require(downloads.file(for: newer)), encoding: .utf8) == "x/a.mp3 1")
        downloads.isOffline = false
        try await until { downloads.waiting.isEmpty }
        #expect(try String(contentsOf: #require(downloads.file(for: newer)), encoding: .utf8) == "x/a.mp3 2")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 3)
    }

    @Test func stopsWhenRefusedAndStepsOverWhatIsGone() async throws {
        source.problem = SourceError.badCredentials
        let downloads = try open()
        downloads.add([a])
        try await until { downloads.problem != nil }
        #expect(downloads.waiting == [a])
        source.problem = SourceError.notFound(a.key)
        downloads.resume()
        try await until { downloads.waiting.isEmpty }
        #expect(downloads.count == 0 && downloads.problem?.contains("isn't in the collection") == true)
    }
}

extension Track {
    func with(key: String) -> Track {
        var track = self
        track.key = key
        return track
    }
}

@MainActor
@Suite struct ReachabilityTests {
    final class Answer: @unchecked Sendable { var value = true }

    @Test func goesByWhetherAnythingAnswersAndNotOnlyTheNetwork() async throws {
        let answer = Answer()
        let reachability = Reachability(every: .milliseconds(10)) { answer.value }
        var changes: [Bool] = []
        reachability.onChange = { changes.append($0) }
        func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

        reachability.check()
        try await settle()
        #expect(changes.isEmpty)
        // On a network that leads nowhere, until it does.
        answer.value = false
        reachability.check()
        try await settle()
        #expect(changes == [true])
        answer.value = true
        try await settle()
        #expect(changes == [true, false])

        reachability.networkChanged(false)
        #expect(reachability.isOffline)
        reachability.check()
        try await settle()
        #expect(reachability.isOffline)
        reachability.networkChanged(true)
        try await settle()
        #expect(!reachability.isOffline)
    }
}
