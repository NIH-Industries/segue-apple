import CryptoKit
import Foundation

/// The few of Last.fm's calls that scrobbling takes, as segue's scrobbler.rb makes them.
public struct LastFM: Sendable {
    public struct Keys: Codable, Equatable, Sendable {
        public var apiKey: String
        public var secret: String

        public init(apiKey: String, secret: String) {
            self.apiKey = apiKey
            self.secret = secret
        }
    }

    public struct Session: Codable, Equatable, Sendable {
        public var name: String
        public var key: String
    }

    public struct Failure: Error, Equatable, LocalizedError {
        public var code: Int
        public var message: String
        public var errorDescription: String? { "Last.fm: \(message)" }

        /// The session has been revoked, or the keys are wrong or suspended.
        var needsSignIn: Bool { [4, 9, 10, 13, 26].contains(code) }
        /// There's something wrong with what was sent, which sending it again won't mend.
        var isHopeless: Bool { [6, 7].contains(code) }
    }

    /// Gives back the body whatever the status, since that's where the error is.
    public typealias Send = @Sendable (URLRequest) async throws -> Data

    static let api = URL(string: "https://ws.audioscrobbler.com/2.0/")!

    let keys: Keys
    let send: Send

    public init(keys: Keys, send: @escaping Send = { try await URLSession.shared.data(for: $0).0 }) {
        self.keys = keys
        self.send = send
    }

    /// Whether the keys are right, going by what is wrong with a token that was
    /// never given out: only if they are does Last.fm get as far as looking at
    /// it. Asking for a token would only show that the api key exists.
    public func check() async throws {
        do {
            _ = try await session(for: String(repeating: "x", count: 32))
        } catch let failure as Failure {
            switch failure.code {
            case 4, 14, 15: return
            case 10: throw Failure(code: 10, message: "that API key isn't one of theirs")
            case 13: throw Failure(code: 13, message: "the API key is right, but the shared secret isn't")
            default: throw failure
            }
        }
    }

    /// The first step of signing in: a token to be approved at `approval`.
    public func token() async throws -> String {
        struct Answer: Decodable { let token: String }
        return try await call("auth.getToken", as: Answer.self).token
    }

    public func approval(of token: String) -> URL {
        var components = URLComponents(string: "https://www.last.fm/api/auth/")!
        components.queryItems = [URLQueryItem(name: "api_key", value: keys.apiKey), URLQueryItem(name: "token", value: token)]
        return components.url!
    }

    /// The second, once it has been approved.
    public func session(for token: String) async throws -> Session {
        struct Answer: Decodable { let session: Session }
        return try await call("auth.getSession", ["token": token], as: Answer.self).session
    }

    public func nowPlaying(_ scrobble: Scrobble, session: Session) async throws {
        var parameters = ["artist": scrobble.artist, "track": scrobble.title, "sk": session.key,
                          "duration": String(Int(scrobble.length))]
        if !scrobble.album.isEmpty { parameters["album"] = scrobble.album }
        _ = try await call("track.updateNowPlaying", parameters, as: Ignored.self)
    }

    func scrobble(_ scrobbles: [Scrobble], session: Session) async throws {
        var parameters = ["sk": session.key]
        for (index, scrobble) in scrobbles.enumerated() {
            parameters["artist[\(index)]"] = scrobble.artist
            parameters["track[\(index)]"] = scrobble.title
            parameters["timestamp[\(index)]"] = String(Int(scrobble.started.timeIntervalSince1970))
            parameters["duration[\(index)]"] = String(Int(scrobble.length))
            if !scrobble.album.isEmpty { parameters["album[\(index)]"] = scrobble.album }
        }
        _ = try await call("track.scrobble", parameters, as: Ignored.self)
    }

    private struct Ignored: Decodable {}
    private struct Problem: Decodable { let error: Int; let message: String? }

    private func call<Answer: Decodable>(_ method: String, _ parameters: [String: String] = [:], as: Answer.Type) async throws -> Answer {
        var request = URLRequest(url: LastFM.api)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(LastFM.form(signed(parameters.merging(["method": method]) { $1 })).utf8)
        let data = try await send(request)
        if let problem = try? JSONDecoder().decode(Problem.self, from: data) {
            throw Failure(code: problem.error, message: problem.message ?? "error \(problem.error)")
        }
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    /// Every parameter but the format goes into the signature, in the order of
    /// the bytes of their names, which isn't the order swift puts strings in.
    func signed(_ parameters: [String: String]) -> [String: String] {
        var all = parameters
        all["api_key"] = keys.apiKey
        let sorted = all.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        let text = sorted.map { $0.key + $0.value }.joined() + keys.secret
        all["api_sig"] = Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        all["format"] = "json"
        return all
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func form(_ parameters: [String: String]) -> String {
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
        return parameters.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&")
    }
}

/// A track, and when it was played.
public struct Scrobble: Codable, Equatable, Sendable {
    public var artist: String
    public var title: String
    public var album: String
    public var length: Double
    public var started: Date

    /// Nothing for a track without the tags to say what it is. One with no
    /// title is shown by its file name, which nobody wants on their profile.
    public init?(_ track: Track, started: Date) {
        guard !track.artist.isEmpty, !track.title.isEmpty,
              track.title != (track.key as NSString).lastPathComponent else { return nil }
        artist = track.artist
        title = track.title
        album = track.album
        length = track.length
        self.started = started
    }

    /// How much of a track has to be heard for it to count: half, or four
    /// minutes of a long one. Those under half a minute never do.
    public static func needed(of length: Double) -> Double? {
        length > 30 ? min(length / 2, 240) : nil
    }
}
