import Testing
import Foundation
import CryptoKit
@testable import SoundCase

@Suite("SigningKey")
struct SigningKeyTests {
    @Test("Generates or loads a persistent key by label")
    func generatesOrLoadsPersistentKey() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }

        let key1 = try SigningKey.loadOrCreate(label: label)
        let key2 = try SigningKey.loadOrCreate(label: label)
        #expect(key1.publicKeyPEM == key2.publicKeyPEM)
    }

    @Test("Sign and verify round-trip")
    func signAndVerifyRoundTrip() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)

        let payload = Data("hello evidence".utf8)
        let signature = try key.sign(payload)
        #expect(try key.verify(signature: signature, payload: payload))
    }

    @Test("Verify fails on tampered payload")
    func verifyFailsOnTamperedPayload() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)

        let signature = try key.sign(Data("original".utf8))
        #expect(try key.verify(signature: signature, payload: Data("tampered".utf8)) == false)
    }

    @Test("Fingerprint is stable and 32 bytes")
    func fingerprintIsStableForSameKey() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)
        let fp1 = key.publicKeyFingerprint
        let fp2 = key.publicKeyFingerprint
        #expect(fp1 == fp2)
        #expect(fp1.count == 32)
    }

    @Test("PEM starts with header")
    func pemHasCorrectHeader() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)
        #expect(key.publicKeyPEM.hasPrefix("-----BEGIN PUBLIC KEY-----\n"))
        #expect(key.publicKeyPEM.hasSuffix("-----END PUBLIC KEY-----\n"))
    }
}
