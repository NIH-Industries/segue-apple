import Foundation
import SegueKit

/// Which source is in use, and what's needed to get back to the others.
enum SavedSources {
    private static let chosen = "source"

    /// The demo, for anyone who hasn't said otherwise.
    static var current: Source {
        // Backblaze was once all there was, so having a key for it is as good as choosing it.
        let kind = UserDefaults.standard.string(forKey: chosen).flatMap(Source.Kind.init) ?? .backblaze
        return load(kind) ?? .demo
    }

    static func choose(_ kind: Source.Kind) { UserDefaults.standard.set(kind.rawValue, forKey: chosen) }

    static func load(_ kind: Source.Kind) -> Source? {
        switch kind {
        case .demo: .demo
        case .backblaze: Keychain.load(.b2).map(Source.backblaze)
        case .s3: Keychain.load(.s3).map(Source.s3)
        case .web: Keychain.load(.web).map(Source.web)
        }
    }

    static func save(_ source: Source) throws {
        switch source {
        case .demo: break
        case .backblaze(let credentials): try Keychain.save(credentials, as: .b2)
        case .s3(let bucket): try Keychain.save(bucket, as: .s3)
        case .web(let address): try Keychain.save(address, as: .web)
        }
    }

    static func remove(_ kind: Source.Kind) {
        switch kind {
        case .demo: break
        case .backblaze: Keychain.remove(.b2)
        case .s3: Keychain.remove(.s3)
        case .web: Keychain.remove(.web)
        }
    }
}
