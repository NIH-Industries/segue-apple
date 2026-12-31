import CryptoKit
import Foundation

/// Somewhere a collection is kept, and what it takes to get at it.
public enum Source: Equatable, Sendable {
    /// Those there are to choose from.
    public enum Kind: String, CaseIterable, Sendable {
        case demo, backblaze, s3, web
    }

    /// A few tracks that anyone may listen to, for those with none of their own.
    case demo
    case backblaze(B2Credentials)
    case s3(S3Bucket)
    case web(WebAddress)

    public static let demoAddress = URL(string: "https://nih-industries.github.io/segue-demo")!
    /// How to get a collection of your own to where the app can play it.
    public static let guideAddress = URL(string: "https://nih-industries.github.io/segue/")!
    public static let privacyAddress = URL(string: "https://nih-industries.github.io/segue/privacy.html")!

    public var kind: Kind {
        switch self {
        case .demo: .demo
        case .backblaze: .backblaze
        case .s3: .s3
        case .web: .web
        }
    }

    /// The same for as long as it's the same collection, whatever key opens it.
    /// Backblaze has only the one, as its bucket isn't known until the key has been used.
    public var id: String {
        switch self {
        case .demo, .backblaze: kind.rawValue
        case .s3(let bucket): "s3-" + Source.hash("\(bucket.server.absoluteString)|\(bucket.name)")
        case .web(let address): "web-" + Source.hash(address.url.absoluteString)
        }
    }

    /// What has to answer for there to be any point in asking it for music.
    public var server: URL {
        switch self {
        case .demo: Source.demoAddress
        case .backblaze: B2Client.api
        case .s3(let bucket): bucket.server
        case .web(let address): address.url
        }
    }

    /// From the link in the code that segue setup shows. Anything can open a link,
    /// so it's only ever an offer, for someone to agree to.
    ///
    ///     segue://source?kind=backblaze&id=<key ID>&key=<application key>
    public init?(link: URL) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "segue", parts.host == "source" else { return nil }
        let items = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard items["kind"] == Kind.backblaze.rawValue, let id = items["id"], let key = items["key"],
              !id.isEmpty, !key.isEmpty else { return nil }
        self = .backblaze(B2Credentials(keyID: id, applicationKey: key))
    }

    public func client(session: URLSession = .shared) -> any SourceClient {
        switch self {
        case .demo: WebClient(address: WebAddress(url: Source.demoAddress), session: session)
        case .backblaze(let credentials): B2Client(credentials: credentials, session: session)
        case .web(let address): WebClient(address: address, session: session)
        case .s3(let bucket): S3Client(bucket: bucket, session: session)
        }
    }

    /// Whether anyone at all could listen to it, having been asked for without
    /// a key or password, which it may never have wanted. Backblaze is signed in to
    /// first, but only to find the bucket. Not of a server at home.
    public func isOpenToAnyone(session: URLSession = .shared) async -> Bool {
        let address: String
        switch self {
        case .demo: return false
        case .backblaze(let credentials):
            guard let found = try? await B2Client(credentials: credentials, session: session).bucketAddress() else { return false }
            address = found
        case .s3(let bucket): address = "\(bucket.server.absoluteString)/\(Source.escape(bucket.name))"
        case .web(let web): address = web.url.absoluteString
        }
        guard let url = URL(string: "\(address)/\(LibraryStore.manifestKey)"), !Source.isAtHome(url.host() ?? "") else { return false }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        guard case .file(let file)? = try? await session.answer(to: request) else { return false }
        defer { try? FileManager.default.removeItem(at: file) }
        // Rather than a page asking for a password.
        return (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) != nil
    }

    /// Goes by the name or number alone: one for a network of its own, which the internet can't reach.
    static func isAtHome(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if host.contains(":") { return host == "::1" || ["fe80:", "fc", "fd"].contains { host.hasPrefix($0) } }
        if !host.contains(".") || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").map { Int($0) }
        guard parts.count == 4, let first = parts[0], let second = parts[1] else { return false }
        return switch (first, second) {
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31), (100, 64...127): true
        default: false
        }
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// An address as it was typed, which needn't say https and may end with a slash.
    static func address(_ text: String) -> URLComponents? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var parts = URLComponents(string: text.contains("://") ? text : "https://\(text)"),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        (parts.scheme, parts.host, parts.query, parts.fragment) = (scheme, host, nil, nil)
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        return parts
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Per segment, so the separators between them survive it.
    static func escape(_ key: String) -> String {
        key.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
            .joined(separator: "/")
    }

    static func basic(_ user: String, _ password: String) -> String {
        "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }
}

public protocol SourceClient: Sendable {
    /// Checks that it can be used, throwing if not.
    func connect() async throws
    /// Downloads to a temporary file that is the caller's to move or delete.
    func download(_ key: String) async throws -> URL
}

public enum SourceError: Error, Equatable, LocalizedError {
    case badCredentials
    case notRestricted
    case refused(String)
    case notFound(String)
    case status(Int)

    public var errorDescription: String? {
        switch self {
        case .badCredentials: "That key or password wasn't accepted"
        case .notRestricted: "That key can reach more than one bucket - make one restricted to the music bucket"
        case .refused(let why): "Refused: \(why)"
        case .notFound(let key): "Not in the collection: \(key)"
        case .status(let code): "The server answered \(code)"
        }
    }

    /// Nothing will change by asking again until someone does something.
    var needsAttention: Bool {
        switch self {
        case .badCredentials, .notRestricted, .refused: true
        case .notFound, .status: false
        }
    }
}

/// Whatever client is in use, so that a new key can take over from an old one
/// without disturbing those who download through it.
public actor Remote {
    private var client: any SourceClient

    public init(_ client: any SourceClient) { self.client = client }

    public func use(_ client: any SourceClient) { self.client = client }

    public func download(_ key: String) async throws -> URL {
        try await client.download(key)
    }
}

enum Answer {
    case file(URL)
    /// Anything but a 200, and what was said about it.
    case problem(Int, Data)
}

extension URLSession {
    func answer(to request: URLRequest) async throws -> Answer {
        let (file, response) = try await download(for: request, delegate: KeepsSecrets())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return .file(file) }
        defer { try? FileManager.default.removeItem(at: file) }
        return .problem(status, (try? Data(contentsOf: file)) ?? Data())
    }
}

/// Doesn't pass a key or password on to wherever a server redirects to.
private final class KeepsSecrets: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        let from = response.url
        if from?.host() == request.url?.host(), from?.scheme == request.url?.scheme, from?.port == request.url?.port { return request }
        var request = request
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        return request
    }
}
