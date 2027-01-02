import CoreGraphics
import CoreImage.CIFilterBuiltins
import Foundation

/// The link in the code that segue setup shows, or that another device does.
///
///     segue://source?kind=backblaze&id=<key ID>&key=<application key>
///     segue://source?kind=s3&server=<address>&region=<region>&bucket=<name>&id=<key ID>&key=<secret>
///     segue://source?kind=web&address=<address>&user=<name>&password=<password>
///
/// The region, name and password can be left out.
extension Source {
    /// Anything can open a link, so it's only ever an offer, for someone to agree to.
    public init?(link: URL) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "segue", parts.host == "source" else { return nil }
        let items = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        func needed(_ name: String) -> String? { items[name].flatMap { $0.isEmpty ? nil : $0 } }
        switch items["kind"].flatMap(Kind.init) {
        case .backblaze:
            guard let id = needed("id"), let key = needed("key") else { return nil }
            self = .backblaze(B2Credentials(keyID: id, applicationKey: key))
        case .s3:
            guard let server = needed("server"), let name = needed("bucket"), let id = needed("id"), let key = needed("key"),
                  let bucket = S3Bucket(server: server, region: items["region"] ?? "", name: name, keyID: id, secret: key) else { return nil }
            self = .s3(bucket)
        case .web:
            guard let text = needed("address"),
                  let address = WebAddress(text, user: items["user"] ?? "", password: items["password"] ?? "") else { return nil }
            self = .web(address)
        case .demo, nil: return nil
        }
    }

    /// Holds the key or password. Nil for the demo, which everyone has.
    public var link: URL? {
        let items: [(String, String)]
        switch self {
        case .demo: return nil
        case .backblaze(let credentials): items = [("id", credentials.keyID), ("key", credentials.applicationKey)]
        case .s3(let bucket):
            items = [("server", bucket.server.absoluteString), ("region", bucket.region), ("bucket", bucket.name),
                     ("id", bucket.keyID), ("key", bucket.secret)]
        case .web(let address):
            items = [("address", address.url.absoluteString), ("user", address.user), ("password", address.password)]
        }
        let query = items.filter { !$0.1.isEmpty }.map { name, value in
            "&\(name)=\(value.addingPercentEncoding(withAllowedCharacters: Source.unreserved) ?? "")"
        }
        return URL(string: "segue://source?kind=\(kind.rawValue)\(query.joined())")
    }

    /// The link for a camera to read, with a pixel for each square, and the margin it needs to tell where it stops.
    public var code: CGImage? {
        guard let link else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let squares = filter.outputImage else { return nil }
        let whole = squares.extent.insetBy(dx: -4, dy: -4)
        return CIContext().createCGImage(squares.composited(over: CIImage(color: .white).cropped(to: whole)), from: whole)
    }
}
