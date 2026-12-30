import Foundation

public struct B2Credentials: Codable, Equatable, Sendable {
    public var keyID: String
    public var applicationKey: String

    public init(keyID: String, applicationKey: String) {
        self.keyID = keyID
        self.applicationKey = applicationKey
    }
}

/// Downloads from the one bucket its key is restricted to, which is how it
/// knows the bucket's name without being told.
public actor B2Client: SourceClient {
    public static let api = URL(string: "https://api.backblazeb2.com")!

    private struct Authorization: Decodable {
        struct Info: Decodable { let storageApi: Storage }
        struct Storage: Decodable {
            let downloadUrl: String
            let bucketName: String?
        }
        let authorizationToken: String
        let apiInfo: Info

        var bucketAddress: String {
            "\(apiInfo.storageApi.downloadUrl)/file/\(Source.escape(apiInfo.storageApi.bucketName ?? ""))"
        }
    }

    private struct Problem: Decodable { let code: String?; let message: String? }

    private let api: URL
    private let session: URLSession
    private let credentials: B2Credentials
    private var authorization: Authorization?

    public init(credentials: B2Credentials, api: URL = B2Client.api, session: URLSession = .shared) {
        self.credentials = credentials
        self.api = api
        self.session = session
    }

    /// Signs in, which finds out which bucket the key is for.
    public func connect() async throws {
        authorization = nil
        _ = try await authorize()
    }

    /// Downloads to a temporary file that is the caller's to move or delete.
    public func download(_ key: String) async throws -> URL {
        do {
            return try await fetch(key, with: authorize())
        } catch SourceError.status(401) {
            // Tokens last a day.
            authorization = nil
            return try await fetch(key, with: authorize())
        }
    }

    /// Where the bucket is, which is all that anyone needs if it's a public one.
    func bucketAddress() async throws -> String {
        try await authorize().bucketAddress
    }

    private func fetch(_ key: String, with authorization: Authorization) async throws -> URL {
        guard let url = URL(string: "\(authorization.bucketAddress)/\(Source.escape(key))") else { throw SourceError.notFound(key) }
        var request = URLRequest(url: url)
        request.setValue(authorization.authorizationToken, forHTTPHeaderField: "Authorization")
        switch try await session.answer(to: request) {
        case .file(let file): return file
        case .problem(404, _): throw SourceError.notFound(key)
        case .problem(403, let body):
            let problem = try? JSONDecoder().decode(Problem.self, from: body)
            throw SourceError.refused(problem?.message ?? problem?.code ?? "forbidden")
        case .problem(let status, _): throw SourceError.status(status)
        }
    }

    private func authorize() async throws -> Authorization {
        if let authorization { return authorization }
        var request = URLRequest(url: api.appending(path: "b2api/v3/b2_authorize_account"))
        request.setValue(Source.basic(credentials.keyID, credentials.applicationKey), forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401: throw SourceError.badCredentials
        case let status: throw SourceError.status(status)
        }
        let found = try JSONDecoder().decode(Authorization.self, from: data)
        guard found.apiInfo.storageApi.bucketName?.isEmpty == false else { throw SourceError.notRestricted }
        authorization = found
        return found
    }
}
