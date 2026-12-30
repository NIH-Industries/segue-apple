import Foundation
import Testing
@testable import SegueKit

final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var answer: (URLRequest) -> (Int, String) = { _ in (500, "") }
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests.append(request)
        let (status, body) = Self.answer(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Together, as they share the one stub and can't take turns with it otherwise.
@Suite(.serialized) struct SourceTests {}

extension SourceTests {
@Suite(.serialized) struct B2Tests {
    let client: B2Client
    let granted = """
        {"authorizationToken":"token","apiInfo":{"storageApi":{"downloadUrl":"https://f.example","bucketName":"music"}}}
        """

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        StubProtocol.requests = []
        client = B2Client(credentials: B2Credentials(keyID: "id", applicationKey: "secret"),
                          session: URLSession(configuration: configuration))
    }

    func answer(_ file: @escaping (Int) -> (Int, String)) {
        var downloads = 0
        StubProtocol.answer = { [granted] request in
            if request.url!.path.contains("authorize") { return (200, granted) }
            downloads += 1
            return file(downloads)
        }
    }

    @Test func signsInOnceAndDownloadsByEscapedName() async throws {
        answer { _ in (200, "music") }
        for _ in 1...2 {
            let file = try await client.download("A/AC⚡DC/1 what? #1 & 50% + ñ.mp3")
            #expect(try String(contentsOf: file, encoding: .utf8) == "music")
        }
        #expect(StubProtocol.requests.count == 3)
        #expect(StubProtocol.requests[0].value(forHTTPHeaderField: "Authorization") == "Basic aWQ6c2VjcmV0")
        #expect(StubProtocol.requests[1].value(forHTTPHeaderField: "Authorization") == "token")
        #expect(StubProtocol.requests[1].url?.absoluteString ==
            "https://f.example/file/music/A/AC%E2%9A%A1DC/1%20what%3F%20%231%20%26%2050%25%20%2B%20%C3%B1.mp3")
    }

    @Test func signsInAgainWhenTheTokenHasExpired() async throws {
        answer { $0 == 1 ? (401, "{}") : (200, "music") }
        _ = try await client.download("a.mp3")
        #expect(StubProtocol.requests.count == 4)
    }

    @Test func saysWhatWentWrong() async {
        answer { _ in (404, "{}") }
        await #expect(throws: SourceError.notFound("a.mp3")) { try await client.download("a.mp3") }
        answer { _ in (403, #"{"code":"download_cap_exceeded","message":"Cap exceeded"}"#) }
        await #expect(throws: SourceError.refused("Cap exceeded")) { try await client.download("a.mp3") }
        StubProtocol.answer = { _ in (401, "{}") }
        await #expect(throws: SourceError.badCredentials) { try await client.connect() }
        StubProtocol.answer = { _ in
            (200, #"{"authorizationToken":"t","apiInfo":{"storageApi":{"downloadUrl":"https://f","bucketName":null}}}"#)
        }
        await #expect(throws: SourceError.notRestricted) { try await client.connect() }
    }
}
}

@Suite struct TrackCacheTests {
    @Test func fetchesOnceAndDropsTheLeastRecentlyPlayed() async throws {
        let directory = try temporaryDirectory()
        let counter = Counter()
        let cache = try TrackCache(directory: directory, limit: 25) { key in
            await counter.add(key)
            let file = directory.deletingLastPathComponent().appending(path: UUID().uuidString)
            try Data(repeating: 1, count: 10).write(to: file)
            return file
        }
        func get(_ key: String) async throws {
            _ = try await cache.file(for: Track(id: 1, key: key))
            try await Task.sleep(for: .milliseconds(20))
        }
        try await get("a.mp3"); try await get("b.mp3"); try await get("a.mp3")
        #expect(await counter.keys == ["a.mp3", "b.mp3"])
        try await get("c.mp3") // over the limit, and b was played longest ago
        try await get("a.mp3")
        #expect(await counter.keys == ["a.mp3", "b.mp3", "c.mp3"])
        try await get("b.mp3")
        #expect(await counter.keys == ["a.mp3", "b.mp3", "c.mp3", "b.mp3"])
    }

    actor Counter {
        var keys: [String] = []
        func add(_ key: String) { keys.append(key) }
    }
}
