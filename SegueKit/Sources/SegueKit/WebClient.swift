import Foundation

/// A folder on a web server, with a name and password if it wants them. WebDAV will do.
public struct WebAddress: Codable, Equatable, Sendable {
    public let url: URL
    public let user: String
    public let password: String

    init(url: URL, user: String = "", password: String = "") {
        self.url = url
        self.user = user
        self.password = password
    }

    /// Nil if it isn't an address. A name and password may be part of it.
    public init?(_ text: String, user: String = "", password: String = "") {
        guard var parts = Source.address(text) else { return nil }
        let found = (user: parts.user ?? "", password: parts.password ?? "")
        (parts.user, parts.password) = (nil, nil)
        guard let url = parts.url else { return nil }
        self.init(url: url, user: user.isEmpty ? found.user : user, password: password.isEmpty ? found.password : password)
    }
}

public struct WebClient: SourceClient {
    private let address: WebAddress
    private let session: URLSession

    public init(address: WebAddress, session: URLSession = .shared) {
        self.address = address
        self.session = session
    }

    public func connect() async throws { try await LibraryStore.check(self) }

    public func download(_ key: String) async throws -> URL {
        guard let url = URL(string: "\(address.url.absoluteString)/\(Source.escape(key))") else { throw SourceError.notFound(key) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if !address.user.isEmpty || !address.password.isEmpty {
            request.setValue(Source.basic(address.user, address.password), forHTTPHeaderField: "Authorization")
        }
        switch try await session.answer(to: request) {
        case .file(let file): return file
        case .problem(401, _): throw SourceError.badCredentials
        case .problem(403, _): throw SourceError.refused("forbidden")
        case .problem(404, _), .problem(410, _): throw SourceError.notFound(key)
        case .problem(let status, _): throw SourceError.status(status)
        }
    }
}
