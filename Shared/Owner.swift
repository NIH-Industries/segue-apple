import LocalAuthentication

/// Whoever's device this is, rather than someone who has picked it up unlocked.
enum Owner {
    /// By face, fingerprint or passcode. False if they think better of it, and
    /// true if there's no passcode, as then there's nothing to ask for.
    static func isHere(to reason: String) async throws -> Bool {
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError {
            switch error.code {
            case .passcodeNotSet: return true
            case .userCancel, .appCancel, .systemCancel: return false
            default: throw error
            }
        }
    }
}
