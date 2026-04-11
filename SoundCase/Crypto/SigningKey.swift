import CryptoKit
import Foundation
import Security

enum SigningKeyError: Error {
    case keychainFailure(OSStatus)
    case invalidSignature
}

struct SigningKey {
    let label: String
    let isHardwareBacked: Bool
    private let backend: Backend

    private enum Backend {
        case secureEnclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(P256.Signing.PrivateKey)
    }

    static let defaultLabel = "com.soundcase.signing-key"
    private static let seService = "com.soundcase.signing.se"
    private static let swService = "com.soundcase.signing.sw"

    static func loadOrCreate(label: String = defaultLabel) throws -> SigningKey {
        if SecureEnclave.isAvailable {
            if let rep = try loadRepresentation(label: label, service: seService) {
                let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: rep)
                return SigningKey(label: label, isHardwareBacked: true, backend: .secureEnclave(key))
            }
            let key = try SecureEnclave.P256.Signing.PrivateKey()
            try storeRepresentation(key.dataRepresentation, label: label, service: seService)
            return SigningKey(label: label, isHardwareBacked: true, backend: .secureEnclave(key))
        }

        if let rep = try loadRepresentation(label: label, service: swService) {
            let key = try P256.Signing.PrivateKey(rawRepresentation: rep)
            return SigningKey(label: label, isHardwareBacked: false, backend: .software(key))
        }
        let key = P256.Signing.PrivateKey()
        try storeRepresentation(key.rawRepresentation, label: label, service: swService)
        return SigningKey(label: label, isHardwareBacked: false, backend: .software(key))
    }

    static func delete(label: String) {
        for service in [seService, swService] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: label
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    func sign(_ payload: Data) throws -> Data {
        switch backend {
        case .secureEnclave(let k): return try k.signature(for: payload).derRepresentation
        case .software(let k): return try k.signature(for: payload).derRepresentation
        }
    }

    func verify(signature: Data, payload: Data) throws -> Bool {
        let sig = try P256.Signing.ECDSASignature(derRepresentation: signature)
        switch backend {
        case .secureEnclave(let k): return k.publicKey.isValidSignature(sig, for: payload)
        case .software(let k): return k.publicKey.isValidSignature(sig, for: payload)
        }
    }

    var publicKeyDER: Data {
        switch backend {
        case .secureEnclave(let k): return k.publicKey.derRepresentation
        case .software(let k): return k.publicKey.derRepresentation
        }
    }

    var publicKeyPEM: String {
        let b64 = publicKeyDER.base64EncodedString()
        let chunked = stride(from: 0, to: b64.count, by: 64).map { i -> String in
            let start = b64.index(b64.startIndex, offsetBy: i)
            let end = b64.index(start, offsetBy: min(64, b64.count - i))
            return String(b64[start..<end])
        }.joined(separator: "\n")
        return "-----BEGIN PUBLIC KEY-----\n\(chunked)\n-----END PUBLIC KEY-----\n"
    }

    var publicKeyFingerprint: Data {
        Hasher.sha256(publicKeyDER)
    }

    private static func loadRepresentation(label: String, service: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: label,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        if status != errSecSuccess { throw SigningKeyError.keychainFailure(status) }
        return out as? Data
    }

    private static func storeRepresentation(_ representation: Data, label: String, service: String) throws {
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: label,
            kSecValueData as String: representation,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(attrs as CFDictionary, nil)
        if status != errSecSuccess { throw SigningKeyError.keychainFailure(status) }
    }
}
