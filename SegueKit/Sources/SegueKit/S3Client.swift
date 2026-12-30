import CryptoKit
import Foundation

/// A bucket on Amazon S3, or on anything else that speaks it.
public struct S3Bucket: Codable, Equatable, Sendable {
    public let server: URL
    public let region: String
    public let name: String
    public let keyID: String
    public let secret: String

    /// Nil if the server isn't an address. Most that aren't Amazon don't mind what the region is.
    public init?(server: String, region: String = "", name: String, keyID: String, secret: String) {
        guard var parts = Source.address(server) else { return nil }
        (parts.user, parts.password) = (nil, nil)
        guard let url = parts.url else { return nil }
        self.server = url
        self.region = region.isEmpty ? "us-east-1" : region
        self.name = name
        self.keyID = keyID
        self.secret = secret
    }
}

public struct S3Client: SourceClient {
    private let bucket: S3Bucket
    private let session: URLSession

    public init(bucket: S3Bucket, session: URLSession = .shared) {
        self.bucket = bucket
        self.session = session
    }

    public func connect() async throws { try await LibraryStore.check(self) }

    public func download(_ key: String) async throws -> URL {
        // The bucket goes in the path rather than the host, which works everywhere.
        let address = "\(bucket.server.absoluteString)/\(Source.escape(bucket.name))/\(Source.escape(key))"
        guard let url = URL(string: address) else { throw SourceError.notFound(key) }
        switch try await session.answer(to: signed(url, at: Date())) {
        case .file(let file): return file
        case .problem(let status, let body):
            let text = String(decoding: body, as: UTF8.self)
            let code = S3Client.element("Code", in: text)
            let message = S3Client.element("Message", in: text) ?? code
            switch (status, code) {
            case (_, "InvalidAccessKeyId"), (_, "SignatureDoesNotMatch"), (401, _): throw SourceError.badCredentials
            case (404, "NoSuchBucket"): throw SourceError.refused(message ?? "there's no such bucket")
            case (404, _): throw SourceError.notFound(key)
            case (403, _): throw SourceError.refused(message ?? "forbidden")
            // The wrong region or server, which the message says more about.
            case (300..<500, _?) where status != 408 && status != 429: throw SourceError.refused(message ?? "\(status)")
            default: throw SourceError.status(status)
            }
        }
    }

    /// Just enough of xml to say what went wrong.
    private static func element(_ name: String, in text: String) -> String? {
        guard let start = text.range(of: "<\(name)>"),
              let end = text.range(of: "</\(name)>", range: start.upperBound..<text.endIndex) else { return nil }
        return String(text[start.upperBound..<end.lowerBound])
    }

    // MARK: Signing, which is version 4 of Amazon's

    private static let nothing = SHA256.hash(data: Data()).hex

    /// Any other headers given are signed too.
    func signed(_ url: URL, at date: Date, headers: [String: String] = [:]) -> URLRequest {
        let time = S3Client.stamp(date)
        let day = String(time.prefix(8))
        let usual = url.port == nil || url.port == (url.scheme == "https" ? 443 : 80)
        var headers = headers
        headers["host"] = (url.host() ?? "") + (usual ? "" : ":\(url.port!)")
        headers["x-amz-content-sha256"] = S3Client.nothing
        headers["x-amz-date"] = time

        let names = headers.keys.sorted()
        let list = names.joined(separator: ";")
        let canonical = (["GET", url.path(percentEncoded: true), ""] + names.map { "\($0):\(headers[$0]!)" }
            + ["", list, S3Client.nothing]).joined(separator: "\n")
        let scope = "\(day)/\(bucket.region)/s3/aws4_request"
        let toSign = ["AWS4-HMAC-SHA256", time, scope, SHA256.hash(data: Data(canonical.utf8)).hex].joined(separator: "\n")

        var key = Data("AWS4\(bucket.secret)".utf8)
        for part in [day, bucket.region, "s3", "aws4_request", toSign] {
            key = Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: SymmetricKey(data: key)))
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        for name in names where name != "host" { request.setValue(headers[name], forHTTPHeaderField: name) }
        request.setValue("AWS4-HMAC-SHA256 Credential=\(bucket.keyID)/\(scope),SignedHeaders=\(list),Signature=\(key.hex)",
                         forHTTPHeaderField: "Authorization")
        return request
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }
}

private extension Sequence where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
