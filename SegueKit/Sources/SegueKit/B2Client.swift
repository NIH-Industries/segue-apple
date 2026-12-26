import Foundation

public struct B2Credentials: Codable, Equatable, Sendable {
    public var keyID: String
    public var applicationKey: String

    public init(keyID: String, applicationKey: String) {
        self.keyID = keyID
        self.applicationKey = applicationKey
    }
}

public enum B2Error: Error, Equatable, LocalizedError {
    case noCredentials
    case badCredentials
    case notRestricted
    case refused(String)
    case notFound(String)
    case status(Int)

    public var errorDescription: String? {
        switch self {
        case .noCredentials: "Add a Backblaze key in settings to play anything"
        case .badCredentials: "Backblaze didn't accept that key"
        case .notRestricted: "That key can reach more than one bucket - make one restricted to the music bucket"
        case .refused(let why): "Backblaze refused: \(why)"
        case .notFound(let key): "Not in the bucket: \(key)"
        case .status(let code): "Backblaze answered \(code)"
        }
    }
}

/// Downloads from the one bucket its key is restricted to, which is how it
/// knows the bucket's name without being told.
public actor B2Client {
    public static let api = URL(string: "https://api.backblazeb2.com")!

    private struct Authorization: Decodable {
        struct Info: Decodable { let storageApi: Storage }
        struct Storage: Decodable {
            let downloadUrl: String
            let bucketName: String?
        }
        let authorizationToken: String
        let apiInfo: Info
    }

    private struct Problem: Decodable { let code: String?; let message: String? }

    private let api: URL
    private let session: URLSession
    private var credentials: B2Credentials?
    private var authorization: Authorization?

    public init(credentials: B2Credentials?, api: URL = B2Client.api, session: URLSession = .shared) {
        self.credentials = credentials
        self.api = api
        self.session = session
    }

    public func use(_ credentials: B2Credentials?) {
        self.credentials = credentials
        authorization = nil
    }

    /// Signs in, and says which bucket the key is for.
    @discardableResult
    public func connect() async throws -> String {
        authorization = nil
        return try await authorize().apiInfo.storageApi.bucketName ?? ""
    }

    /// Downloads to a temporary file that is the caller's to move or delete.
    public func download(_ key: String) async throws -> URL {
        do {
            return try await fetch(key, with: authorize())
        } catch B2Error.status(401) {
            // Tokens last a day.
            authorization = nil
            return try await fetch(key, with: authorize())
        }
    }

    private func fetch(_ key: String, with authorization: Authorization) async throws -> URL {
        let storage = authorization.apiInfo.storageApi
        let address = "\(storage.downloadUrl)/file/\(B2Client.escape(storage.bucketName ?? ""))/\(B2Client.escape(key))"
        guard let url = URL(string: address) else { throw B2Error.notFound(key) }
        var request = URLRequest(url: url)
        request.setValue(authorization.authorizationToken, forHTTPHeaderField: "Authorization")
        let (file, response) = try await session.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return file }

        let problem = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Problem.self, from: $0) }
        try? FileManager.default.removeItem(at: file)
        switch status {
        case 404: throw B2Error.notFound(key)
        case 403: throw B2Error.refused(problem?.message ?? problem?.code ?? "forbidden")
        default: throw B2Error.status(status)
        }
    }

    private func authorize() async throws -> Authorization {
        if let authorization { return authorization }
        guard let credentials else { throw B2Error.noCredentials }

        var request = URLRequest(url: api.appending(path: "b2api/v3/b2_authorize_account"))
        let basic = Data("\(credentials.keyID):\(credentials.applicationKey)".utf8).base64EncodedString()
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401: throw B2Error.badCredentials
        case let status: throw B2Error.status(status)
        }
        let found = try JSONDecoder().decode(Authorization.self, from: data)
        guard found.apiInfo.storageApi.bucketName?.isEmpty == false else { throw B2Error.notRestricted }
        // The key may have been changed while this was being answered.
        if self.credentials == credentials { authorization = found }
        return found
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Per segment, so the separators between them survive it.
    static func escape(_ key: String) -> String {
        key.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
            .joined(separator: "/")
    }
}
