import Testing
import Foundation
@testable import SoundCase

@Suite("IdentityStore")
struct IdentityStoreTests {
    private func fresh() -> (IdentityStore, UserDefaults, String) {
        let suite = "id-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        return (IdentityStore(defaults: d), d, suite)
    }

    @Test("Empty store returns nil")
    func emptyStoreReturnsNil() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(store.current() == nil)
    }

    @Test("Saved identity round-trips")
    func savedIdentityRoundTrips() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.save(displayName: "Nick T", publicKeyPEM: "PEM", publicKeyFingerprintHex: "abcd")
        let loaded = store.current()
        #expect(loaded?.displayName == "Nick T")
        #expect(loaded?.publicKeyFingerprintHex == "abcd")
        #expect(loaded?.publicKeyPEM == "PEM")
    }

    @Test("Update display name preserves key")
    func updateDisplayNamePreservesKey() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.save(displayName: "Old", publicKeyPEM: "PEM", publicKeyFingerprintHex: "fp")
        store.updateDisplayName("New")
        #expect(store.current()?.displayName == "New")
        #expect(store.current()?.publicKeyPEM == "PEM")
    }
}
