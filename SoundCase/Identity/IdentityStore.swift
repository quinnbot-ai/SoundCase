import Foundation

struct Identity: Equatable {
    let displayName: String
    let publicKeyPEM: String
    let publicKeyFingerprintHex: String
    let createdAt: Date
}

final class IdentityStore {
    private let defaults: UserDefaults
    private enum Keys {
        static let name = "identity.displayName"
        static let pem = "identity.publicKeyPEM"
        static let fingerprint = "identity.fingerprintHex"
        static let created = "identity.createdAt"
    }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func current() -> Identity? {
        guard let name = defaults.string(forKey: Keys.name),
              let pem = defaults.string(forKey: Keys.pem),
              let fp = defaults.string(forKey: Keys.fingerprint) else { return nil }
        let created = defaults.object(forKey: Keys.created) as? Date ?? Date()
        return Identity(displayName: name, publicKeyPEM: pem, publicKeyFingerprintHex: fp, createdAt: created)
    }

    func save(displayName: String, publicKeyPEM: String, publicKeyFingerprintHex: String) {
        defaults.set(displayName, forKey: Keys.name)
        defaults.set(publicKeyPEM, forKey: Keys.pem)
        defaults.set(publicKeyFingerprintHex, forKey: Keys.fingerprint)
        if defaults.object(forKey: Keys.created) == nil {
            defaults.set(Date(), forKey: Keys.created)
        }
    }

    func updateDisplayName(_ name: String) {
        defaults.set(name, forKey: Keys.name)
    }
}
