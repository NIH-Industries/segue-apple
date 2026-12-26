import CryptoKit
import Foundation
import Testing
@testable import SegueKit

@Suite struct ScrobbleTests {
    /// Stands in for Last.fm, answering each request in turn and keeping what it was sent.
    actor Server {
        var answers: [String]
        var received: [[String: String]] = []

        init(_ answers: [String]) { self.answers = answers }

        func answer(_ request: URLRequest) throws -> Data {
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            received.append(Dictionary(uniqueKeysWithValues: body.split(separator: "&").map { pair in
                let parts = pair.split(separator: "=", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding! }
                return (parts[0], parts[1])
            }))
            let answer = answers.isEmpty ? "{}" : answers.removeFirst()
            if answer == "offline" { throw URLError(.notConnectedToInternet) }
            return Data(answer.utf8)
        }
    }

    let session = LastFM.Session(name: "someone", key: "sk")

    func lastFM(_ server: Server) -> LastFM {
        LastFM(keys: LastFM.Keys(apiKey: "key", secret: "shh")) { try await server.answer($0) }
    }

    func scrobble(_ title: String) -> Scrobble {
        Scrobble(Track(id: 1, key: "a/1.mp3", title: title, artist: "Björk & co", album: "x", length: 200),
                 started: Date(timeIntervalSince1970: 1000))!
    }

    func queue() throws -> (ScrobbleQueue, URL) {
        let file = try temporaryDirectory().appending(path: "scrobbles.json")
        return (ScrobbleQueue(file: file), file)
    }

    @Test func signsParametersInTheOrderOfTheirBytes() {
        let signed = lastFM(Server([])).signed(["track[1]": "b", "track[10]": "c", "sk": "s"])
        let expected = Insecure.MD5.hash(data: Data("api_keykeyskstrack[10]ctrack[1]bshh".utf8))
        #expect(signed["api_sig"] == expected.map { String(format: "%02x", $0) }.joined())
        #expect(signed["format"] == "json")
    }

    @Test func signsIn() async throws {
        let server = Server([#"{"token":"tok"}"#, #"{"session":{"name":"someone","key":"sk","subscriber":0}}"#,
                             #"{"error":14,"message":"This token has not been authorized"}"#])
        let lastFM = lastFM(server)
        let token = try await lastFM.token()
        #expect(lastFM.approval(of: token).absoluteString == "https://www.last.fm/api/auth/?api_key=key&token=tok")
        #expect(try await lastFM.session(for: token) == session)
        await #expect(throws: LastFM.Failure.self) { try await lastFM.session(for: token) }
    }

    @Test func tellsAWrongSecretFromAWrongKey() async throws {
        let server = Server([#"{"error":4,"message":"Unauthorized Token - This token has not been issued"}"#,
                             #"{"error":13,"message":"Invalid method signature supplied"}"#,
                             #"{"error":10,"message":"Invalid API key"}"#, #"{"error":11,"message":"Service offline"}"#])
        let lastFM = lastFM(server)
        try await lastFM.check()
        for said in ["shared secret", "API key isn't", "Service offline"] {
            let failure = await #expect(throws: LastFM.Failure.self) { try await lastFM.check() }
            #expect(failure?.message.contains(said) == true)
        }
    }

    @Test func sendsWhatIsWaitingInBatches() async throws {
        let server = Server([])
        let (queue, _) = try queue()
        for number in 1...51 { await queue.add(scrobble("song \(number)")) }
        #expect(await queue.send(with: lastFM(server), session: session) == .sent)
        let received = await server.received
        #expect(received.count == 2)
        #expect(received[0]["method"] == "track.scrobble")
        #expect(received[0]["artist[0]"] == "Björk & co")
        #expect(received[0]["track[49]"] == "song 50")
        #expect(received[0]["timestamp[0]"] == "1000")
        #expect(received[1]["track[0]"] == "song 51")
        #expect(await queue.count == 0)
    }

    @Test func keepsThemThroughNoSignalAndARestart() async throws {
        let (queue, file) = try queue()
        await queue.add(scrobble("one"))
        #expect(await queue.send(with: lastFM(Server(["offline"])), session: session) == .waiting)
        #expect(await queue.send(with: lastFM(Server([#"{"error":9,"message":"Invalid session key"}"#])), session: session) == .needsSignIn)
        let again = ScrobbleQueue(file: file)
        #expect(await again.count == 1)
        #expect(await again.send(with: lastFM(Server([])), session: session) == .sent)
        #expect(await ScrobbleQueue(file: file).count == 0)
    }

    @Test func isntHeldUpByOneThatWillNeverBeTaken() async throws {
        let (queue, _) = try queue()
        await queue.add(scrobble("one"))
        #expect(await queue.send(with: lastFM(Server([#"{"error":6,"message":"Invalid parameters"}"#])), session: session) == .sent)
        #expect(await queue.count == 0)
    }

    @Test func countsHalfATrackOrFourMinutes() {
        #expect([20, 30, 31, 200, 1000].map { Scrobble.needed(of: $0) } == [nil, nil, 15.5, 100, 240])
    }

    @Test func leavesOutTracksWithoutTheTagsToSayWhatTheyAre() {
        #expect(Scrobble(Track(id: 1, key: "a/01 x.mp3", title: "01 x.mp3", artist: "a"), started: Date()) == nil)
        #expect(Scrobble(Track(id: 1, key: "a/01 x.mp3", title: "x"), started: Date()) == nil)
    }
}
