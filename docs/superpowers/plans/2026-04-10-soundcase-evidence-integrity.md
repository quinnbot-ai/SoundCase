# SoundCase Evidence Integrity Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every SoundCase event cryptographically signed by a Secure Enclave P-256 key bound to a user-claimed identity, with hash-chained audit log, calibration-aware dB readings, and PDF reports verifiable offline via OpenSSL.

**Architecture:** New `Crypto/`, `Calibration/`, `Identity/` modules; extended `NoiseEvent` model; new `EventAttachment` and `AuditLogEntry` models; extended `PDFReportGenerator`; first-launch identity flow; SwiftData migration of existing events to `importedUnsigned` state. See `docs/superpowers/specs/2026-04-10-soundcase-evidence-integrity-design.md` for full design.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, CryptoKit (SHA-256, ECDSA P-256 via Secure Enclave), AVFoundation (existing), Security framework (Keychain), Swift Testing framework (existing test suite).

**Test philosophy:** TDD strictly. Write failing test, run it, implement minimum to pass, run it, commit. No bundled "add tests" steps.

---

## Phase 0 — Project Setup

### Task 0: Create feature branch and verify baseline

**Files:** None (git only)

- [ ] **Step 1: Create branch from main**

```bash
cd /Users/nick/SoundCase
git checkout main
git pull
git checkout -b feat/evidence-integrity
```

- [ ] **Step 2: Verify baseline build and tests pass**

Run:
```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```
Expected: build succeeds, all 8 existing tests pass.

- [ ] **Step 3: Commit baseline snapshot tag**

```bash
git tag pre-evidence-integrity
```

---

## Phase 1 — Crypto Primitives

### Task 1: SHA-256 streaming hasher

**Files:**
- Create: `SoundCase/Crypto/Hasher.swift`
- Create: `SoundCaseTests/Crypto/HasherTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/HasherTests.swift
import Testing
import Foundation
@testable import SoundCase

struct HasherTests {
    @Test func sha256OfEmptyDataIsKnownValue() {
        let hash = Hasher.sha256(Data())
        #expect(hash.hexString == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test func sha256OfFileMatchesInMemory() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hashertest-\(UUID()).bin")
        let payload = Data(repeating: 0xAB, count: 128 * 1024)
        try payload.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        #expect(try Hasher.sha256OfFile(at: tmp) == Hasher.sha256(payload))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' test -only-testing:SoundCaseTests/HasherTests 2>&1 | tail -20`
Expected: FAIL — `Hasher` type not found.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Crypto/Hasher.swift
import CryptoKit
import Foundation

enum Hasher {
    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    static func sha256OfFile(at url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
```

- [ ] **Step 4: Regenerate project and run test**

```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' test -only-testing:SoundCaseTests/HasherTests 2>&1 | tail -20
```
Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Crypto/Hasher.swift SoundCaseTests/Crypto/HasherTests.swift
git commit -m "feat(crypto): SHA-256 streaming hasher for audio files"
```

---

### Task 2: Secure Enclave signing key wrapper

**Files:**
- Create: `SoundCase/Crypto/SigningKey.swift`
- Create: `SoundCaseTests/Crypto/SigningKeyTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/SigningKeyTests.swift
import Testing
import Foundation
import CryptoKit
@testable import SoundCase

struct SigningKeyTests {
    @Test func generatesOrLoadsPersistentKey() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }

        let key1 = try SigningKey.loadOrCreate(label: label)
        let key2 = try SigningKey.loadOrCreate(label: label)
        #expect(key1.publicKeyPEM == key2.publicKeyPEM)
    }

    @Test func signAndVerifyRoundTrip() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)

        let payload = Data("hello evidence".utf8)
        let signature = try key.sign(payload)
        #expect(try key.verify(signature: signature, payload: payload))
    }

    @Test func verifyFailsOnTamperedPayload() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)

        let signature = try key.sign(Data("original".utf8))
        #expect(try key.verify(signature: signature, payload: Data("tampered".utf8)) == false)
    }

    @Test func fingerprintIsStableForSameKey() throws {
        let label = "test-key-\(UUID().uuidString)"
        defer { SigningKey.delete(label: label) }
        let key = try SigningKey.loadOrCreate(label: label)
        let fp1 = key.publicKeyFingerprint
        let fp2 = key.publicKeyFingerprint
        #expect(fp1 == fp2)
        #expect(fp1.count == 32)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild ... test -only-testing:SoundCaseTests/SigningKeyTests 2>&1 | tail -20`
Expected: FAIL — `SigningKey` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Crypto/SigningKey.swift
import CryptoKit
import Foundation
import Security

enum SigningKeyError: Error {
    case keychainFailure(OSStatus)
    case secureEnclaveUnavailable
    case invalidSignature
}

struct SigningKey {
    let label: String
    private let privateKey: SecureEnclave.P256.Signing.PrivateKey

    static let defaultLabel = "com.soundcase.signing-key"

    static func loadOrCreate(label: String = defaultLabel) throws -> SigningKey {
        guard SecureEnclave.isAvailable else { throw SigningKeyError.secureEnclaveUnavailable }
        if let existing = try loadRepresentation(label: label) {
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: existing)
            return SigningKey(label: label, privateKey: key)
        }
        let key = try SecureEnclave.P256.Signing.PrivateKey()
        try store(representation: key.dataRepresentation, label: label)
        return SigningKey(label: label, privateKey: key)
    }

    static func delete(label: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.soundcase.signing",
            kSecAttrAccount as String: label
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func loadRepresentation(label: String) throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.soundcase.signing",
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

    private static func store(representation: Data, label: String) throws {
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.soundcase.signing",
            kSecAttrAccount as String: label,
            kSecValueData as String: representation,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(attrs as CFDictionary, nil)
        if status != errSecSuccess { throw SigningKeyError.keychainFailure(status) }
    }

    func sign(_ payload: Data) throws -> Data {
        let signature = try privateKey.signature(for: payload)
        return signature.derRepresentation
    }

    func verify(signature: Data, payload: Data) throws -> Bool {
        let sig = try P256.Signing.ECDSASignature(derRepresentation: signature)
        return privateKey.publicKey.isValidSignature(sig, for: payload)
    }

    var publicKeyX963: Data { privateKey.publicKey.x963Representation }

    var publicKeyPEM: String {
        let der = privateKey.publicKey.derRepresentation
        let b64 = der.base64EncodedString()
        let chunked = stride(from: 0, to: b64.count, by: 64).map {
            String(b64[b64.index(b64.startIndex, offsetBy: $0)..<b64.index(b64.startIndex, offsetBy: min($0 + 64, b64.count))])
        }.joined(separator: "\n")
        return "-----BEGIN PUBLIC KEY-----\n\(chunked)\n-----END PUBLIC KEY-----\n"
    }

    var publicKeyFingerprint: Data {
        Hasher.sha256(privateKey.publicKey.derRepresentation)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild ... test -only-testing:SoundCaseTests/SigningKeyTests 2>&1 | tail -20`
Expected: PASS (4/4). If Secure Enclave simulator limitation surfaces, fall back to `SecureEnclave.isAvailable` guard — tests that hit a sim without SE should be skipped with `try #require(SecureEnclave.isAvailable)`.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Crypto/SigningKey.swift SoundCaseTests/Crypto/SigningKeyTests.swift
git commit -m "feat(crypto): Secure Enclave P-256 signing key with Keychain persistence"
```

---

### Task 3: Canonical JSON encoder

**Files:**
- Create: `SoundCase/Crypto/CanonicalJSON.swift`
- Create: `SoundCaseTests/Crypto/CanonicalJSONTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/CanonicalJSONTests.swift
import Testing
import Foundation
@testable import SoundCase

struct CanonicalJSONTests {
    @Test func keysSortedAlphabetically() throws {
        let data = try CanonicalJSON.encode(["b": 1, "a": 2, "c": 3])
        #expect(String(data: data, encoding: .utf8) == "{\"a\":2,\"b\":1,\"c\":3}\n")
    }

    @Test func nestedObjectsSorted() throws {
        let data = try CanonicalJSON.encode([
            "outer": ["z": 1, "a": 2] as [String: Any]
        ])
        #expect(String(data: data, encoding: .utf8) == "{\"outer\":{\"a\":2,\"z\":1}}\n")
    }

    @Test func noWhitespaceOrEscapeDifferences() throws {
        let data = try CanonicalJSON.encode(["name": "Nick"])
        #expect(String(data: data, encoding: .utf8) == "{\"name\":\"Nick\"}\n")
    }

    @Test func identicalInputsProduceIdenticalOutput() throws {
        let a = try CanonicalJSON.encode(["x": 1.5, "y": "hi"])
        let b = try CanonicalJSON.encode(["y": "hi", "x": 1.5])
        #expect(a == b)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild ... test -only-testing:SoundCaseTests/CanonicalJSONTests 2>&1 | tail -20`
Expected: FAIL — `CanonicalJSON` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Crypto/CanonicalJSON.swift
import Foundation

enum CanonicalJSONError: Error { case unsupportedValue }

enum CanonicalJSON {
    static func encode(_ value: [String: Any]) throws -> Data {
        var bytes = try encodeAny(value)
        bytes.append(0x0A) // trailing newline
        return bytes
    }

    private static func encodeAny(_ value: Any) throws -> Data {
        if let dict = value as? [String: Any] {
            var parts: [Data] = []
            for key in dict.keys.sorted() {
                var part = Data()
                part.append(try encodeString(key))
                part.append(0x3A) // :
                part.append(try encodeAny(dict[key]!))
                parts.append(part)
            }
            var out = Data([0x7B]) // {
            out.append(parts.joinedBy(0x2C))
            out.append(0x7D) // }
            return out
        }
        if let arr = value as? [Any] {
            var parts: [Data] = []
            for el in arr { parts.append(try encodeAny(el)) }
            var out = Data([0x5B]) // [
            out.append(parts.joinedBy(0x2C))
            out.append(0x5D) // ]
            return out
        }
        if let s = value as? String { return try encodeString(s) }
        if let b = value as? Bool { return Data((b ? "true" : "false").utf8) }
        if value is NSNull { return Data("null".utf8) }
        if let i = value as? Int { return Data(String(i).utf8) }
        if let d = value as? Double {
            if d.rounded() == d && abs(d) < 1e15 { return Data(String(Int64(d)).utf8) }
            return Data(String(d).utf8)
        }
        throw CanonicalJSONError.unsupportedValue
    }

    private static func encodeString(_ s: String) throws -> Data {
        let obj = try JSONSerialization.data(withJSONObject: [s], options: [])
        let stripped = obj.dropFirst().dropLast()
        return Data(stripped)
    }
}

private extension Array where Element == Data {
    func joinedBy(_ byte: UInt8) -> Data {
        var out = Data()
        for (i, el) in enumerated() {
            if i > 0 { out.append(byte) }
            out.append(el)
        }
        return out
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (4/4).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Crypto/CanonicalJSON.swift SoundCaseTests/Crypto/CanonicalJSONTests.swift
git commit -m "feat(crypto): deterministic canonical JSON encoder for signed blobs"
```

---

## Phase 2 — Identity & Calibration Stores

### Task 4: IdentityStore (displayName + public key persistence)

**Files:**
- Create: `SoundCase/Identity/IdentityStore.swift`
- Create: `SoundCaseTests/Identity/IdentityStoreTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Identity/IdentityStoreTests.swift
import Testing
import Foundation
@testable import SoundCase

struct IdentityStoreTests {
    @Test func emptyStoreReturnsNil() {
        let store = IdentityStore(defaults: UserDefaults(suiteName: "test-\(UUID())")!)
        #expect(store.current() == nil)
    }

    @Test func savedIdentityRoundTrips() {
        let suite = "test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let store = IdentityStore(defaults: defaults)
        store.save(displayName: "Nick T", publicKeyPEM: "PEM", publicKeyFingerprintHex: "abcd")
        let loaded = store.current()
        #expect(loaded?.displayName == "Nick T")
        #expect(loaded?.publicKeyFingerprintHex == "abcd")
        defaults.removePersistentDomain(forName: suite)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `IdentityStore` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Identity/IdentityStore.swift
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
        static let fp = "identity.fingerprintHex"
        static let created = "identity.createdAt"
    }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func current() -> Identity? {
        guard let name = defaults.string(forKey: Keys.name),
              let pem = defaults.string(forKey: Keys.pem),
              let fp = defaults.string(forKey: Keys.fp) else { return nil }
        let created = defaults.object(forKey: Keys.created) as? Date ?? Date()
        return Identity(displayName: name, publicKeyPEM: pem, publicKeyFingerprintHex: fp, createdAt: created)
    }

    func save(displayName: String, publicKeyPEM: String, publicKeyFingerprintHex: String) {
        defaults.set(displayName, forKey: Keys.name)
        defaults.set(publicKeyPEM, forKey: Keys.pem)
        defaults.set(publicKeyFingerprintHex, forKey: Keys.fp)
        if defaults.object(forKey: Keys.created) == nil {
            defaults.set(Date(), forKey: Keys.created)
        }
    }

    func updateDisplayName(_ name: String) {
        defaults.set(name, forKey: Keys.name)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Identity/IdentityStore.swift SoundCaseTests/Identity/IdentityStoreTests.swift
git commit -m "feat(identity): UserDefaults-backed identity store"
```

---

### Task 5: CalibrationStore

**Files:**
- Create: `SoundCase/Calibration/CalibrationStore.swift`
- Create: `SoundCaseTests/Calibration/CalibrationStoreTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Calibration/CalibrationStoreTests.swift
import Testing
import Foundation
@testable import SoundCase

struct CalibrationStoreTests {
    private func freshStore() -> (CalibrationStore, UserDefaults, String) {
        let suite = "cal-\(UUID())"
        let d = UserDefaults(suiteName: suite)!
        return (CalibrationStore(defaults: d), d, suite)
    }

    @Test func defaultStateIsUncalibrated() {
        let (store, _, suite) = freshStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        #expect(store.current().status == .uncalibrated)
        #expect(store.current().offsetDb == nil)
    }

    @Test func settingOffsetTransitionsToCalibrated() {
        let (store, _, suite) = freshStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        store.setOffset(2.5, method: .manual)
        let state = store.current()
        #expect(state.status == .calibrated)
        #expect(state.offsetDb == 2.5)
        #expect(state.method == .manual)
    }

    @Test func clearReturnsToUncalibrated() {
        let (store, _, suite) = freshStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        store.setOffset(1.0, method: .guided)
        store.clear()
        #expect(store.current().status == .uncalibrated)
        #expect(store.current().offsetDb == nil)
    }

    @Test func applyAdjustsRawReading() {
        let (store, _, suite) = freshStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        store.setOffset(2.0, method: .manual)
        #expect(store.apply(raw: 60.0) == 62.0)
    }

    @Test func applyWhenUncalibratedReturnsRaw() {
        let (store, _, suite) = freshStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        #expect(store.apply(raw: 60.0) == 60.0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `CalibrationStore` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Calibration/CalibrationStore.swift
import Foundation

enum CalibrationStatus: String { case calibrated, uncalibrated }
enum CalibrationMethod: String { case manual, guided, cleared }

struct CalibrationState: Equatable {
    let status: CalibrationStatus
    let offsetDb: Double?
    let method: CalibrationMethod
    let calibratedAt: Date?
}

final class CalibrationStore {
    private let defaults: UserDefaults
    private enum Keys {
        static let offset = "calibration.offsetDb"
        static let method = "calibration.method"
        static let date = "calibration.date"
    }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func current() -> CalibrationState {
        guard defaults.object(forKey: Keys.offset) != nil else {
            return CalibrationState(status: .uncalibrated, offsetDb: nil, method: .cleared, calibratedAt: nil)
        }
        let offset = defaults.double(forKey: Keys.offset)
        let method = CalibrationMethod(rawValue: defaults.string(forKey: Keys.method) ?? "manual") ?? .manual
        let date = defaults.object(forKey: Keys.date) as? Date
        return CalibrationState(status: .calibrated, offsetDb: offset, method: method, calibratedAt: date)
    }

    func setOffset(_ offset: Double, method: CalibrationMethod) {
        defaults.set(offset, forKey: Keys.offset)
        defaults.set(method.rawValue, forKey: Keys.method)
        defaults.set(Date(), forKey: Keys.date)
    }

    func clear() {
        defaults.removeObject(forKey: Keys.offset)
        defaults.set(CalibrationMethod.cleared.rawValue, forKey: Keys.method)
    }

    func apply(raw: Double) -> Double {
        guard let offset = current().offsetDb else { return raw }
        return raw + offset
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (5/5).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Calibration/CalibrationStore.swift SoundCaseTests/Calibration/CalibrationStoreTests.swift
git commit -m "feat(calibration): persistent offset store with apply()"
```

---

## Phase 3 — Data Model Migration

### Task 6: Extend NoiseEvent with integrity fields

**Files:**
- Modify: `SoundCase/Models/NoiseEvent.swift`
- Create: `SoundCaseTests/Models/NoiseEventIntegrityTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Models/NoiseEventIntegrityTests.swift
import Testing
import Foundation
@testable import SoundCase

struct NoiseEventIntegrityTests {
    @Test func newEventHasRawAndCalibratedFields() {
        let e = NoiseEvent(
            startTime: Date(),
            endTime: Date().addingTimeInterval(10),
            peakDB: 72,
            averageDB: 60,
            rawPeakDB: 70,
            rawAverageDB: 58,
            dbSamples: [60, 70],
            tag: "dog",
            notes: "",
            audioFilename: "a.m4a",
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated"
        )
        #expect(e.peakDB == 72)
        #expect(e.rawPeakDB == 70)
        #expect(e.calibrationStatusAtCapture == "calibrated")
        #expect(e.signatureDer.isEmpty)
        #expect(e.audioSha256.isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — new `NoiseEvent` initializer arguments don't exist.

- [ ] **Step 3: Extend model**

Replace `SoundCase/Models/NoiseEvent.swift` with:

```swift
import Foundation
import SwiftData

@Model
final class NoiseEvent {
    var id: UUID
    var createdAt: Date
    var startTime: Date
    var endTime: Date
    var peakDB: Double        // calibrated
    var averageDB: Double     // calibrated
    var rawPeakDB: Double
    var rawAverageDB: Double
    var dbSamples: [Double]
    var tag: String
    var notes: String
    var latitude: Double?
    var longitude: Double?
    var address: String?
    var audioFilename: String
    var photoFilename: String?

    // Integrity
    var audioSha256: Data
    var canonicalBlobHash: Data
    var signatureDer: Data
    var publicKeyFingerprint: Data
    var signedAt: Date?
    var calibrationOffsetAtCapture: Double?
    var calibrationStatusAtCapture: String
    var importedUnsigned: Bool

    var duration: TimeInterval { endTime.timeIntervalSince(startTime) }

    init(
        startTime: Date,
        endTime: Date,
        peakDB: Double,
        averageDB: Double,
        rawPeakDB: Double,
        rawAverageDB: Double,
        dbSamples: [Double],
        tag: String,
        notes: String,
        audioFilename: String,
        calibrationOffsetAtCapture: Double?,
        calibrationStatusAtCapture: String
    ) {
        self.id = UUID()
        self.createdAt = Date()
        self.startTime = startTime
        self.endTime = endTime
        self.peakDB = peakDB
        self.averageDB = averageDB
        self.rawPeakDB = rawPeakDB
        self.rawAverageDB = rawAverageDB
        self.dbSamples = dbSamples
        self.tag = tag
        self.notes = notes
        self.audioFilename = audioFilename
        self.audioSha256 = Data()
        self.canonicalBlobHash = Data()
        self.signatureDer = Data()
        self.publicKeyFingerprint = Data()
        self.calibrationOffsetAtCapture = calibrationOffsetAtCapture
        self.calibrationStatusAtCapture = calibrationStatusAtCapture
        self.importedUnsigned = false
    }
}
```

- [ ] **Step 4: Fix callers that now fail to compile**

Search for `NoiseEvent(` call sites:

```bash
grep -rn "NoiseEvent(" SoundCase --include="*.swift" | grep -v "NoiseEvent.self" | grep -v "class NoiseEvent"
```

Update each call site to pass the new `rawPeakDB`, `rawAverageDB`, `calibrationOffsetAtCapture`, `calibrationStatusAtCapture` arguments. For RecordView or wherever events are created today, pass `rawPeakDB: recorder.peakDB, rawAverageDB: recorder.averageDB, calibrationOffsetAtCapture: nil, calibrationStatusAtCapture: "uncalibrated"` temporarily — Task 8 wires in real calibration.

- [ ] **Step 5: Run tests to verify new test passes and build compiles**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```
Expected: build succeeds, `NoiseEventIntegrityTests` passes, existing tests still pass (or have been updated to use new initializer).

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Models/NoiseEvent.swift SoundCase/Views SoundCaseTests
git commit -m "feat(model): extend NoiseEvent with integrity + calibration fields"
```

---

### Task 7: EventAttachment model

**Files:**
- Create: `SoundCase/Models/EventAttachment.swift`
- Create: `SoundCaseTests/Models/EventAttachmentTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Models/EventAttachmentTests.swift
import Testing
import Foundation
@testable import SoundCase

struct EventAttachmentTests {
    @Test func initializerPopulatesFields() {
        let parent = UUID()
        let a = EventAttachment(
            parentEventId: parent,
            imageFileRelPath: "img1.jpg",
            sha256: Data([0xAA]),
            exifCapturedAt: nil
        )
        #expect(a.parentEventId == parent)
        #expect(a.sha256 == Data([0xAA]))
        #expect(a.signatureDer.isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `EventAttachment` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Models/EventAttachment.swift
import Foundation
import SwiftData

@Model
final class EventAttachment {
    var id: UUID
    var parentEventId: UUID
    var addedAt: Date
    var exifCapturedAt: Date?
    var imageFileRelPath: String
    var sha256: Data
    var signatureDer: Data
    var publicKeyFingerprint: Data

    init(
        parentEventId: UUID,
        imageFileRelPath: String,
        sha256: Data,
        exifCapturedAt: Date?
    ) {
        self.id = UUID()
        self.parentEventId = parentEventId
        self.addedAt = Date()
        self.imageFileRelPath = imageFileRelPath
        self.sha256 = sha256
        self.exifCapturedAt = exifCapturedAt
        self.signatureDer = Data()
        self.publicKeyFingerprint = Data()
    }
}
```

- [ ] **Step 4: Update `SoundCaseApp.swift` modelContainer to include new types**

Replace:
```swift
.modelContainer(for: NoiseEvent.self)
```
with:
```swift
.modelContainer(for: [NoiseEvent.self, EventAttachment.self, AuditLogEntry.self])
```
(Note: `AuditLogEntry` is created in Task 11; if not yet present, use `[NoiseEvent.self, EventAttachment.self]` and revisit in Task 11.)

- [ ] **Step 5: Run test to verify it passes**

Expected: PASS. Build must still succeed.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Models/EventAttachment.swift SoundCase/SoundCaseApp.swift SoundCaseTests/Models/EventAttachmentTests.swift
git commit -m "feat(model): EventAttachment with own signature fields"
```

---

## Phase 4 — EventSigner

### Task 8: EventSigner canonical blob + signature

**Files:**
- Create: `SoundCase/Crypto/EventSigner.swift`
- Create: `SoundCaseTests/Crypto/EventSignerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/EventSignerTests.swift
import Testing
import Foundation
@testable import SoundCase

struct EventSignerTests {
    private func audioFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audio-\(UUID()).m4a")
        try Data(repeating: 0x55, count: 2048).write(to: url)
        return url
    }

    @Test func signProducesNonEmptyBlobHashAndSignature() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let key = try SigningKey.loadOrCreate(label: "signer-test-\(UUID())")
        defer { SigningKey.delete(label: key.label) }

        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 70, averageDB: 60, rawPeakDB: 70, rawAverageDB: 60,
            dbSamples: [60,70], tag: "", notes: "", audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: nil, calibrationStatusAtCapture: "uncalibrated"
        )
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "Nick", appVersion: "1.1.0")
        #expect(!event.canonicalBlobHash.isEmpty)
        #expect(!event.signatureDer.isEmpty)
        #expect(!event.audioSha256.isEmpty)
        #expect(event.signedAt != nil)
    }

    @Test func verifyAcceptsUntamperedEvent() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let key = try SigningKey.loadOrCreate(label: "verify-test-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 70, averageDB: 60, rawPeakDB: 70, rawAverageDB: 60,
            dbSamples: [], tag: "", notes: "", audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: nil, calibrationStatusAtCapture: "uncalibrated"
        )
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0")
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0"))
    }

    @Test func verifyRejectsTamperedRawPeak() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let key = try SigningKey.loadOrCreate(label: "tamper-test-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 70, averageDB: 60, rawPeakDB: 70, rawAverageDB: 60,
            dbSamples: [], tag: "", notes: "", audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: nil, calibrationStatusAtCapture: "uncalibrated"
        )
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0")
        event.rawPeakDB = 99
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0") == false)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `EventSigner` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Crypto/EventSigner.swift
import Foundation
import UIKit

enum EventSigner {
    static func sign(
        event: NoiseEvent,
        audioURL: URL,
        signingKey: SigningKey,
        displayName: String,
        appVersion: String,
        now: Date = Date()
    ) throws {
        let audioHash = try Hasher.sha256OfFile(at: audioURL)
        event.audioSha256 = audioHash
        event.publicKeyFingerprint = signingKey.publicKeyFingerprint

        let blob = try CanonicalJSON.encode(canonicalDict(
            event: event, audioHash: audioHash, displayName: displayName,
            appVersion: appVersion, fingerprint: signingKey.publicKeyFingerprint
        ))
        let blobHash = Hasher.sha256(blob)
        let signature = try signingKey.sign(blobHash)
        event.canonicalBlobHash = blobHash
        event.signatureDer = signature
        event.signedAt = now
    }

    static func verify(
        event: NoiseEvent,
        audioURL: URL,
        signingKey: SigningKey,
        displayName: String,
        appVersion: String
    ) throws -> Bool {
        let audioHash = try Hasher.sha256OfFile(at: audioURL)
        guard audioHash == event.audioSha256 else { return false }
        let blob = try CanonicalJSON.encode(canonicalDict(
            event: event, audioHash: audioHash, displayName: displayName,
            appVersion: appVersion, fingerprint: signingKey.publicKeyFingerprint
        ))
        let blobHash = Hasher.sha256(blob)
        guard blobHash == event.canonicalBlobHash else { return false }
        return try signingKey.verify(signature: event.signatureDer, payload: blobHash)
    }

    private static func canonicalDict(
        event: NoiseEvent,
        audioHash: Data,
        displayName: String,
        appVersion: String,
        fingerprint: Data
    ) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var location: Any = NSNull()
        if let lat = event.latitude, let lon = event.longitude {
            location = [
                "latitude": lat,
                "longitude": lon,
                "capturedAt": iso.string(from: event.startTime)
            ] as [String: Any]
        }
        return [
            "schemaVersion": 1,
            "eventId": event.id.uuidString,
            "capturedAt": iso.string(from: event.startTime),
            "audio": [
                "sha256": audioHash.hexString,
                "durationSeconds": event.duration,
                "sampleRate": 44100,
                "format": "m4a-aac"
            ] as [String: Any],
            "db": [
                "peak": event.peakDB,
                "average": event.averageDB,
                "rawPeak": event.rawPeakDB,
                "rawAverage": event.rawAverageDB,
                "weighting": "A",
                "calibrationOffsetDb": event.calibrationOffsetAtCapture as Any? ?? NSNull(),
                "calibrationStatus": event.calibrationStatusAtCapture
            ] as [String: Any],
            "location": location,
            "device": [
                "model": UIDevice.current.model,
                "osVersion": UIDevice.current.systemVersion,
                "appVersion": appVersion,
                "publicKeyFingerprintSha256": fingerprint.hexString
            ] as [String: Any],
            "identity": [
                "displayName": displayName
            ] as [String: Any]
        ]
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (3/3).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Crypto/EventSigner.swift SoundCaseTests/Crypto/EventSignerTests.swift
git commit -m "feat(crypto): EventSigner with canonical blob + sign/verify round-trip"
```

---

### Task 9: AttachmentSigner

**Files:**
- Create: `SoundCase/Crypto/AttachmentSigner.swift`
- Create: `SoundCaseTests/Crypto/AttachmentSignerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/AttachmentSignerTests.swift
import Testing
import Foundation
@testable import SoundCase

struct AttachmentSignerTests {
    @Test func signProducesSignatureAndVerifyRoundTrip() throws {
        let key = try SigningKey.loadOrCreate(label: "att-\(UUID())")
        defer { SigningKey.delete(label: key.label) }

        let attachment = EventAttachment(
            parentEventId: UUID(),
            imageFileRelPath: "img.jpg",
            sha256: Data(repeating: 0xBB, count: 32),
            exifCapturedAt: nil
        )
        try AttachmentSigner.sign(attachment: attachment, signingKey: key)
        #expect(!attachment.signatureDer.isEmpty)
        #expect(try AttachmentSigner.verify(attachment: attachment, signingKey: key))
    }

    @Test func tamperedHashFailsVerification() throws {
        let key = try SigningKey.loadOrCreate(label: "att-tamper-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let a = EventAttachment(parentEventId: UUID(), imageFileRelPath: "x.jpg", sha256: Data(repeating: 0x01, count: 32), exifCapturedAt: nil)
        try AttachmentSigner.sign(attachment: a, signingKey: key)
        a.sha256 = Data(repeating: 0x02, count: 32)
        #expect(try AttachmentSigner.verify(attachment: a, signingKey: key) == false)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `AttachmentSigner` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Crypto/AttachmentSigner.swift
import Foundation

enum AttachmentSigner {
    static func sign(attachment: EventAttachment, signingKey: SigningKey) throws {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dict: [String: Any] = [
            "attachmentId": attachment.id.uuidString,
            "eventId": attachment.parentEventId.uuidString,
            "addedAt": iso.string(from: attachment.addedAt),
            "sha256": attachment.sha256.hexString,
            "exifCapturedAt": attachment.exifCapturedAt.map { iso.string(from: $0) } as Any? ?? NSNull(),
            "publicKeyFingerprintSha256": signingKey.publicKeyFingerprint.hexString
        ]
        let blob = try CanonicalJSON.encode(dict)
        let hash = Hasher.sha256(blob)
        attachment.signatureDer = try signingKey.sign(hash)
        attachment.publicKeyFingerprint = signingKey.publicKeyFingerprint
    }

    static func verify(attachment: EventAttachment, signingKey: SigningKey) throws -> Bool {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dict: [String: Any] = [
            "attachmentId": attachment.id.uuidString,
            "eventId": attachment.parentEventId.uuidString,
            "addedAt": iso.string(from: attachment.addedAt),
            "sha256": attachment.sha256.hexString,
            "exifCapturedAt": attachment.exifCapturedAt.map { iso.string(from: $0) } as Any? ?? NSNull(),
            "publicKeyFingerprintSha256": signingKey.publicKeyFingerprint.hexString
        ]
        let blob = try CanonicalJSON.encode(dict)
        let hash = Hasher.sha256(blob)
        return try signingKey.verify(signature: attachment.signatureDer, payload: hash)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Crypto/AttachmentSigner.swift SoundCaseTests/Crypto/AttachmentSignerTests.swift
git commit -m "feat(crypto): AttachmentSigner for per-photo signatures"
```

---

## Phase 5 — Audit Log

### Task 10: AuditLogEntry model

**Files:**
- Create: `SoundCase/Models/AuditLogEntry.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Models/AuditLogEntryTests.swift
import Testing
import Foundation
@testable import SoundCase

struct AuditLogEntryTests {
    @Test func initializerDefaults() {
        let e = AuditLogEntry(
            eventId: UUID(),
            sequence: 0,
            action: .created,
            actorDeviceModel: "iPhone",
            actorDisplayName: "Nick",
            details: nil,
            previousHash: Data()
        )
        #expect(e.sequence == 0)
        #expect(e.action == .created)
        #expect(e.previousHash.isEmpty)
        #expect(e.entryHash.isEmpty)
        #expect(e.signature.isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `AuditLogEntry` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Models/AuditLogEntry.swift
import Foundation
import SwiftData

enum AuditAction: String, Codable {
    case created
    case importedUnsigned
    case viewed
    case notesEdited
    case titleEdited
    case photoAdded
    case photoRemoved
    case exportedPdf
    case exportedBundle
    case deleted
}

@Model
final class AuditLogEntry {
    var id: UUID
    var eventId: UUID
    var sequence: Int
    var timestamp: Date
    var actionRaw: String
    var actorDeviceModel: String
    var actorDisplayName: String
    var details: String?
    var previousHash: Data
    var entryHash: Data
    var signature: Data

    var action: AuditAction {
        get { AuditAction(rawValue: actionRaw) ?? .viewed }
        set { actionRaw = newValue.rawValue }
    }

    init(
        eventId: UUID,
        sequence: Int,
        action: AuditAction,
        actorDeviceModel: String,
        actorDisplayName: String,
        details: String?,
        previousHash: Data
    ) {
        self.id = UUID()
        self.eventId = eventId
        self.sequence = sequence
        self.timestamp = Date()
        self.actionRaw = action.rawValue
        self.actorDeviceModel = actorDeviceModel
        self.actorDisplayName = actorDisplayName
        self.details = details
        self.previousHash = previousHash
        self.entryHash = Data()
        self.signature = Data()
    }
}
```

- [ ] **Step 4: Update `SoundCaseApp.swift` model container**

```swift
.modelContainer(for: [NoiseEvent.self, EventAttachment.self, AuditLogEntry.self])
```

- [ ] **Step 5: Run test to verify it passes**

Expected: PASS (1/1). Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Models/AuditLogEntry.swift SoundCase/SoundCaseApp.swift SoundCaseTests/Models/AuditLogEntryTests.swift
git commit -m "feat(audit): AuditLogEntry SwiftData model with hash-chain fields"
```

---

### Task 11: AuditChain append + verify

**Files:**
- Create: `SoundCase/Crypto/AuditChain.swift`
- Create: `SoundCaseTests/Crypto/AuditChainTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/AuditChainTests.swift
import Testing
import Foundation
@testable import SoundCase

struct AuditChainTests {
    @Test func appendCreatesFirstEntryWithEmptyPrevious() throws {
        let key = try SigningKey.loadOrCreate(label: "chain-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let eventId = UUID()
        let entry = try AuditChain.append(
            eventId: eventId, action: .created, details: nil,
            previousEntries: [], actorName: "Nick", actorDevice: "iPhone",
            signingKey: key
        )
        #expect(entry.sequence == 0)
        #expect(entry.previousHash.isEmpty)
        #expect(!entry.entryHash.isEmpty)
        #expect(!entry.signature.isEmpty)
    }

    @Test func appendLinksToPreviousHash() throws {
        let key = try SigningKey.loadOrCreate(label: "chain-link-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let eventId = UUID()
        let first = try AuditChain.append(
            eventId: eventId, action: .created, details: nil,
            previousEntries: [], actorName: "N", actorDevice: "iPhone", signingKey: key
        )
        let second = try AuditChain.append(
            eventId: eventId, action: .viewed, details: nil,
            previousEntries: [first], actorName: "N", actorDevice: "iPhone", signingKey: key
        )
        #expect(second.sequence == 1)
        #expect(second.previousHash == first.entryHash)
    }

    @Test func verifyAcceptsIntactChain() throws {
        let key = try SigningKey.loadOrCreate(label: "chain-v-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let eventId = UUID()
        var entries: [AuditLogEntry] = []
        for action in [AuditAction.created, .viewed, .notesEdited] {
            entries.append(try AuditChain.append(
                eventId: eventId, action: action, details: nil,
                previousEntries: entries, actorName: "N", actorDevice: "iPhone", signingKey: key
            ))
        }
        #expect(try AuditChain.verify(entries: entries, signingKey: key))
    }

    @Test func verifyRejectsTamperedEntry() throws {
        let key = try SigningKey.loadOrCreate(label: "chain-t-\(UUID())")
        defer { SigningKey.delete(label: key.label) }
        let eventId = UUID()
        var entries: [AuditLogEntry] = []
        for action in [AuditAction.created, .viewed] {
            entries.append(try AuditChain.append(
                eventId: eventId, action: action, details: nil,
                previousEntries: entries, actorName: "N", actorDevice: "iPhone", signingKey: key
            ))
        }
        entries[1].details = "tampered after the fact"
        #expect(try AuditChain.verify(entries: entries, signingKey: key) == false)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `AuditChain` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Crypto/AuditChain.swift
import Foundation

enum AuditChain {
    static func append(
        eventId: UUID,
        action: AuditAction,
        details: String?,
        previousEntries: [AuditLogEntry],
        actorName: String,
        actorDevice: String,
        signingKey: SigningKey
    ) throws -> AuditLogEntry {
        let sorted = previousEntries.sorted { $0.sequence < $1.sequence }
        let sequence = (sorted.last?.sequence ?? -1) + 1
        let previousHash = sorted.last?.entryHash ?? Data()
        let entry = AuditLogEntry(
            eventId: eventId, sequence: sequence, action: action,
            actorDeviceModel: actorDevice, actorDisplayName: actorName,
            details: details, previousHash: previousHash
        )
        let blob = try canonicalBlob(entry: entry)
        let hash = Hasher.sha256(blob)
        entry.entryHash = hash
        entry.signature = try signingKey.sign(hash)
        return entry
    }

    static func verify(entries: [AuditLogEntry], signingKey: SigningKey) throws -> Bool {
        let sorted = entries.sorted { $0.sequence < $1.sequence }
        var expectedPrev = Data()
        for entry in sorted {
            if entry.previousHash != expectedPrev { return false }
            let blob = try canonicalBlob(entry: entry)
            let hash = Hasher.sha256(blob)
            if hash != entry.entryHash { return false }
            if try signingKey.verify(signature: entry.signature, payload: hash) == false { return false }
            expectedPrev = entry.entryHash
        }
        return true
    }

    private static func canonicalBlob(entry: AuditLogEntry) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dict: [String: Any] = [
            "eventId": entry.eventId.uuidString,
            "sequence": entry.sequence,
            "timestamp": iso.string(from: entry.timestamp),
            "action": entry.actionRaw,
            "actorDeviceModel": entry.actorDeviceModel,
            "actorDisplayName": entry.actorDisplayName,
            "details": entry.details as Any? ?? NSNull(),
            "previousHashHex": entry.previousHash.hexString
        ]
        return try CanonicalJSON.encode(dict)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (4/4).

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Crypto/AuditChain.swift SoundCaseTests/Crypto/AuditChainTests.swift
git commit -m "feat(audit): hash-chained append-only audit log with verify"
```

---

## Phase 6 — Capture Integration

### Task 12: Apply calibration in AudioRecorder

**Files:**
- Modify: `SoundCase/Audio/AudioRecorder.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Audio/AudioRecorderCalibrationTests.swift
import Testing
@testable import SoundCase

@MainActor
struct AudioRecorderCalibrationTests {
    @Test func calibratedReadingAppliesOffset() {
        let suite = "rec-cal-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cal = CalibrationStore(defaults: defaults)
        cal.setOffset(3.0, method: .manual)

        let recorder = AudioRecorder(calibration: cal)
        recorder.injectRaw(peakDb: 70, averageDb: 60)
        #expect(recorder.peakDB == 73)
        #expect(recorder.averageDB == 63)
        #expect(recorder.rawPeakDB == 70)
        #expect(recorder.rawAverageDB == 60)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `AudioRecorder(calibration:)` and `rawPeakDB`/`rawAverageDB`/`injectRaw` don't exist.

- [ ] **Step 3: Extend AudioRecorder**

Modify `SoundCase/Audio/AudioRecorder.swift`:

Add stored properties near top of class:
```swift
var rawPeakDB: Double = 0.0
var rawAverageDB: Double = 0.0
private let calibration: CalibrationStore

init(calibration: CalibrationStore = CalibrationStore()) {
    self.calibration = calibration
}
```

Change `processAudioBuffer`'s MainActor closure to compute raw + calibrated:
```swift
Task { @MainActor [weak self] in
    guard let self else { return }
    self.currentDB = self.calibration.apply(raw: clampedDB)
    if clampedDB > self.rawPeakDB {
        self.rawPeakDB = clampedDB
        self.peakDB = self.calibration.apply(raw: clampedDB)
    }
    self.runningTotal += clampedDB
    self.sampleCount += 1
    self.rawAverageDB = self.runningTotal / Double(self.sampleCount)
    self.averageDB = self.calibration.apply(raw: self.rawAverageDB)
}
```

Reset `rawPeakDB` and `rawAverageDB` to 0 in `startRecording()` alongside existing resets.

Expand `stopRecording()` return tuple to include raw values:
```swift
func stopRecording() -> (url: URL, peakDB: Double, averageDB: Double, rawPeakDB: Double, rawAverageDB: Double, dbSamples: [Double], duration: TimeInterval)? {
    // ...
    let result = (url: url, peakDB: peakDB, averageDB: averageDB, rawPeakDB: rawPeakDB, rawAverageDB: rawAverageDB, dbSamples: dbSamples, duration: duration)
    // reset raws too
}
```

Add a test-only injection helper:
```swift
#if DEBUG
func injectRaw(peakDb: Double, averageDb: Double) {
    rawPeakDB = peakDb
    rawAverageDB = averageDb
    peakDB = calibration.apply(raw: peakDb)
    averageDB = calibration.apply(raw: averageDb)
}
#endif
```

- [ ] **Step 4: Update call sites in RecordView and wherever `stopRecording()` is consumed**

Add the two new tuple fields to the destructuring / usage. If `NoiseEvent` is constructed here, pass `rawPeakDB`, `rawAverageDB`, and populate `calibrationOffsetAtCapture` + `calibrationStatusAtCapture` from `CalibrationStore().current()`.

```bash
grep -rn "stopRecording()" SoundCase --include="*.swift"
```

Update each usage.

- [ ] **Step 5: Run tests**

Expected: new test passes, all prior tests still pass, build succeeds.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Audio/AudioRecorder.swift SoundCase/Views SoundCaseTests
git commit -m "feat(audio): apply calibration offset, expose raw + calibrated readings"
```

---

### Task 13: Sign events on capture completion

**Files:**
- Create: `SoundCase/Services/EventCaptureService.swift`
- Create: `SoundCaseTests/Services/EventCaptureServiceTests.swift`
- Modify: `SoundCase/Views/RecordView.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/EventCaptureServiceTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
struct EventCaptureServiceTests {
    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            configurations: config
        )
    }

    @Test func finalizeCreatesSignedEventAndInitialAuditEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("a-\(UUID()).m4a")
        try Data(repeating: 0x11, count: 1024).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }

        let keyLabel = "capture-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let suite = "cap-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = IdentityStore(defaults: defaults)
        identity.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                      publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)

        let service = EventCaptureService(
            context: context, signingKey: key, identityStore: identity, appVersion: "1.1.0"
        )

        let event = try service.finalize(
            audioURL: audio, startTime: Date().addingTimeInterval(-5), endTime: Date(),
            peakDB: 72, averageDB: 60, rawPeakDB: 70, rawAverageDB: 58,
            dbSamples: [60,70], tag: "dog", notes: "",
            calibrationOffsetAtCapture: 2.0, calibrationStatusAtCapture: "calibrated"
        )

        #expect(!event.signatureDer.isEmpty)
        let logs = try context.fetch(FetchDescriptor<AuditLogEntry>(predicate: #Predicate { $0.eventId == event.id }))
        #expect(logs.count == 1)
        #expect(logs.first?.action == .created)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `EventCaptureService` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Services/EventCaptureService.swift
import Foundation
import SwiftData
import UIKit

@MainActor
final class EventCaptureService {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let identityStore: IdentityStore
    private let appVersion: String

    init(context: ModelContext, signingKey: SigningKey, identityStore: IdentityStore, appVersion: String) {
        self.context = context
        self.signingKey = signingKey
        self.identityStore = identityStore
        self.appVersion = appVersion
    }

    func finalize(
        audioURL: URL,
        startTime: Date,
        endTime: Date,
        peakDB: Double,
        averageDB: Double,
        rawPeakDB: Double,
        rawAverageDB: Double,
        dbSamples: [Double],
        tag: String,
        notes: String,
        calibrationOffsetAtCapture: Double?,
        calibrationStatusAtCapture: String,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) throws -> NoiseEvent {
        let event = NoiseEvent(
            startTime: startTime, endTime: endTime,
            peakDB: peakDB, averageDB: averageDB,
            rawPeakDB: rawPeakDB, rawAverageDB: rawAverageDB,
            dbSamples: dbSamples, tag: tag, notes: notes,
            audioFilename: audioURL.lastPathComponent,
            calibrationOffsetAtCapture: calibrationOffsetAtCapture,
            calibrationStatusAtCapture: calibrationStatusAtCapture
        )
        event.latitude = latitude
        event.longitude = longitude
        let displayName = identityStore.current()?.displayName ?? "Unknown"
        try EventSigner.sign(event: event, audioURL: audioURL, signingKey: signingKey, displayName: displayName, appVersion: appVersion)
        context.insert(event)

        let createdEntry = try AuditChain.append(
            eventId: event.id, action: .created, details: nil,
            previousEntries: [], actorName: displayName, actorDevice: UIDevice.current.model,
            signingKey: signingKey
        )
        context.insert(createdEntry)
        try context.save()
        return event
    }
}
```

- [ ] **Step 4: Wire into RecordView**

In `RecordView.swift`, replace whatever currently inserts `NoiseEvent` into the ModelContext with a call to `EventCaptureService.finalize(...)`. Pass the `CalibrationStore().current()` offset + status into the call. Get the shared `SigningKey.loadOrCreate()` + `IdentityStore()` once at view init.

- [ ] **Step 5: Run test**

Expected: PASS. Full test suite still passes. Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Services/EventCaptureService.swift SoundCase/Views/RecordView.swift SoundCaseTests
git commit -m "feat(capture): EventCaptureService signs events + writes first audit entry"
```

---

## Phase 7 — Identity & Calibration UI

### Task 14: First-launch identity sheet

**Files:**
- Create: `SoundCase/Views/Settings/FirstLaunchSheet.swift`
- Modify: `SoundCase/SoundCaseApp.swift`
- Modify: `SoundCase/Views/ContentView.swift`

- [ ] **Step 1: Write the implementation (UI, minimal logic — verify with manual run)**

```swift
// SoundCase/Views/Settings/FirstLaunchSheet.swift
import SwiftUI

struct FirstLaunchSheet: View {
    @Binding var isPresented: Bool
    @State private var name: String = ""
    let onSave: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Welcome to SoundCase")
                .font(.title2).bold()
            Text("Your evidence reports will be signed with this name. You can change it later, but older reports keep the name they were signed with.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("Your name", text: $name)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            Button("Continue") {
                onSave(name.trimmingCharacters(in: .whitespaces))
                isPresented = false
            }
            .buttonStyle(.borderedProminent)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding()
        .interactiveDismissDisabled(true)
    }
}
```

- [ ] **Step 2: Present from ContentView when identity is missing**

In `ContentView.swift` add:
```swift
@State private var showFirstLaunch = IdentityStore().current() == nil

// inside body:
.sheet(isPresented: $showFirstLaunch) {
    FirstLaunchSheet(isPresented: $showFirstLaunch) { name in
        let key = try! SigningKey.loadOrCreate()
        IdentityStore().save(
            displayName: name,
            publicKeyPEM: key.publicKeyPEM,
            publicKeyFingerprintHex: key.publicKeyFingerprint.hexString
        )
    }
}
```

- [ ] **Step 3: Build and run manually**

```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' build 2>&1 | tail -15
```

Expected: build succeeds. Manual test: launch the app in simulator with a fresh install; first-launch sheet appears; entering a name dismisses it; relaunch doesn't show it again.

- [ ] **Step 4: Commit**

```bash
git add SoundCase/Views/Settings/FirstLaunchSheet.swift SoundCase/SoundCaseApp.swift SoundCase/Views/ContentView.swift
git commit -m "feat(identity): first-launch sheet generates key + captures display name"
```

---

### Task 15: Settings > Identity view

**Files:**
- Create: `SoundCase/Views/Settings/IdentityView.swift`

- [ ] **Step 1: Implementation**

```swift
// SoundCase/Views/Settings/IdentityView.swift
import SwiftUI

struct IdentityView: View {
    @State private var identity = IdentityStore().current()
    @State private var editedName: String = ""

    var body: some View {
        Form {
            Section("Display name") {
                TextField("Name", text: $editedName)
                    .onAppear { editedName = identity?.displayName ?? "" }
                Button("Save") {
                    IdentityStore().updateDisplayName(editedName.trimmingCharacters(in: .whitespaces))
                    identity = IdentityStore().current()
                }
                .disabled(editedName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Section("Signing key") {
                LabeledContent("Fingerprint", value: identity?.publicKeyFingerprintHex.prefix(32).description ?? "—")
                    .font(.footnote.monospaced())
                ShareLink(
                    item: identity?.publicKeyPEM ?? "",
                    preview: SharePreview("SoundCase public key")
                ) { Text("Share public key (PEM)") }
            }
            Section {
                Text("Older reports keep the name and key they were signed with. Reinstalling the app generates a new key.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Identity")
    }
}
```

- [ ] **Step 2: Build**

Expected: compiles.

- [ ] **Step 3: Commit**

```bash
git add SoundCase/Views/Settings/IdentityView.swift
git commit -m "feat(identity): settings view with fingerprint + PEM share"
```

---

### Task 16: Settings > Calibration view + badge

**Files:**
- Create: `SoundCase/Views/Settings/CalibrationView.swift`
- Create: `SoundCase/Views/Components/CalibrationBadge.swift`

- [ ] **Step 1: Badge component**

```swift
// SoundCase/Views/Components/CalibrationBadge.swift
import SwiftUI

struct CalibrationBadge: View {
    let state: CalibrationState
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.status == .calibrated ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            Text(state.status == .calibrated
                 ? "CALIBRATED \(String(format: "%+.1f", state.offsetDb ?? 0)) dB"
                 : "UNCALIBRATED")
                .font(.caption2.bold())
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(state.status == .calibrated ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))
        .foregroundStyle(state.status == .calibrated ? Color.green : Color.orange)
        .clipShape(Capsule())
    }
}
```

- [ ] **Step 2: Calibration view**

```swift
// SoundCase/Views/Settings/CalibrationView.swift
import SwiftUI

struct CalibrationView: View {
    @State private var state: CalibrationState = CalibrationStore().current()
    @State private var offsetInput: String = ""

    var body: some View {
        Form {
            Section("Status") {
                CalibrationBadge(state: state)
                if let date = state.calibratedAt {
                    Text("Set on \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Manual offset") {
                TextField("Offset in dB (e.g. +2.0 or -1.5)", text: $offsetInput)
                    .keyboardType(.numbersAndPunctuation)
                Button("Apply") {
                    if let v = Double(offsetInput) {
                        CalibrationStore().setOffset(v, method: .manual)
                        state = CalibrationStore().current()
                        offsetInput = ""
                    }
                }
            }
            Section {
                Button("Clear calibration", role: .destructive) {
                    CalibrationStore().clear()
                    state = CalibrationStore().current()
                }
            }
            Section {
                Text("Calibration adjusts your phone's microphone reading to match a reference meter. Set this once with a reference device; all new recordings will use it. Existing recordings keep the calibration they were captured with.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Calibration")
    }
}
```

- [ ] **Step 3: Add both views to existing Settings navigation**

If Settings navigation doesn't exist yet, add a tab/nav entry from `ContentView` to a settings list containing `IdentityView` and `CalibrationView`. Follow the existing navigation pattern in `ContentView`.

- [ ] **Step 4: Build**

Expected: compiles, both views reachable.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Views/Settings/CalibrationView.swift SoundCase/Views/Components/CalibrationBadge.swift SoundCase/Views/ContentView.swift
git commit -m "feat(ui): calibration settings + status badge"
```

---

### Task 17: Show calibration badge in RecordView

**Files:**
- Modify: `SoundCase/Views/RecordView.swift`

- [ ] **Step 1: Add badge to RecordView**

At the top of the dB meter area in `RecordView`, add:
```swift
CalibrationBadge(state: CalibrationStore().current())
```

- [ ] **Step 2: Build and visually verify in simulator**

- [ ] **Step 3: Commit**

```bash
git add SoundCase/Views/RecordView.swift
git commit -m "feat(ui): show calibration badge on RecordView"
```

---

## Phase 8 — PDF Integrity

### Task 18: PDFIntegritySection — per-event signature block

**Files:**
- Create: `SoundCase/Report/PDFIntegritySection.swift`
- Create: `SoundCaseTests/Report/PDFIntegritySectionTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Report/PDFIntegritySectionTests.swift
import Testing
import Foundation
@testable import SoundCase

struct PDFIntegritySectionTests {
    @Test func rendersCalibrationAndSignatureLines() {
        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 72, averageDB: 60, rawPeakDB: 70, rawAverageDB: 58,
            dbSamples: [], tag: "dog", notes: "",
            audioFilename: "a.m4a",
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated"
        )
        event.audioSha256 = Data(repeating: 0xDE, count: 32)
        event.signatureDer = Data(repeating: 0xAD, count: 64)
        event.publicKeyFingerprint = Data(repeating: 0xBE, count: 32)

        let lines = PDFIntegritySection.textLines(for: event, auditEntryCount: 3)
        let joined = lines.joined(separator: "\n")
        #expect(joined.contains("Calibration: calibrated (+2.0 dB)"))
        #expect(joined.contains("Raw peak: 70.0 dB"))
        #expect(joined.contains("Calibrated peak: 72.0 dB"))
        #expect(joined.contains("Audit entries: 3"))
        #expect(joined.contains("Audio SHA-256: dede"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `PDFIntegritySection` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Report/PDFIntegritySection.swift
import Foundation

enum PDFIntegritySection {
    static func textLines(for event: NoiseEvent, auditEntryCount: Int) -> [String] {
        var lines: [String] = []
        let calStr: String
        if event.calibrationStatusAtCapture == "calibrated", let off = event.calibrationOffsetAtCapture {
            calStr = "Calibration: calibrated (\(String(format: "%+.1f", off)) dB)"
        } else {
            calStr = "Calibration: UNCALIBRATED"
        }
        lines.append(calStr)
        lines.append(String(format: "Raw peak: %.1f dB    Raw average: %.1f dB", event.rawPeakDB, event.rawAverageDB))
        lines.append(String(format: "Calibrated peak: %.1f dB    Calibrated average: %.1f dB", event.peakDB, event.averageDB))
        lines.append("Audio SHA-256: \(event.audioSha256.hexString)")
        lines.append("Signature (DER, base64): \(event.signatureDer.base64EncodedString())")
        lines.append("Public key fingerprint: \(event.publicKeyFingerprint.hexString)")
        lines.append("Audit entries: \(auditEntryCount)")
        if event.importedUnsigned {
            lines.append("NOTE: Imported from pre-signing version of SoundCase.")
        }
        return lines
    }
}
```

- [ ] **Step 4: Run test**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Report/PDFIntegritySection.swift SoundCaseTests/Report/PDFIntegritySectionTests.swift
git commit -m "feat(report): per-event integrity text block for PDF"
```

---

### Task 19: PDFVerificationAppendix — offline verification instructions

**Files:**
- Create: `SoundCase/Report/PDFVerificationAppendix.swift`
- Create: `SoundCaseTests/Report/PDFVerificationAppendixTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Report/PDFVerificationAppendixTests.swift
import Testing
@testable import SoundCase

struct PDFVerificationAppendixTests {
    @Test func appendixContainsPEMAndOpenSSLCommand() {
        let pem = "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----\n"
        let lines = PDFVerificationAppendix.text(publicKeyPEM: pem, displayName: "Nick")
        #expect(lines.contains("-----BEGIN PUBLIC KEY-----"))
        #expect(lines.contains("openssl dgst -sha256 -verify"))
        #expect(lines.contains("Nick"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `PDFVerificationAppendix` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Report/PDFVerificationAppendix.swift
import Foundation

enum PDFVerificationAppendix {
    static func text(publicKeyPEM: String, displayName: String) -> String {
        """
        APPENDIX A — OFFLINE VERIFICATION

        This report was signed by "\(displayName)" using an ECDSA P-256 key stored
        in the Secure Enclave of the recording device. Signatures cover the audio
        hash, timestamp, GPS coordinates (if captured), raw and calibrated dB
        readings, and the calibration offset in effect at capture time. They do
        NOT cover user-editable fields (title, notes, tags).

        To verify any event's signature offline with OpenSSL:

        1. Save the public key below as public_key.pem
        2. Save the canonical JSON blob (reconstructed from this report's per-event
           fields) as event.canonical.json — see the schema at the end of this
           appendix.
        3. Save the base64-decoded signature bytes as event.sig
        4. Run:

           openssl dgst -sha256 -verify public_key.pem \\
             -signature event.sig \\
             event.canonical.json

        A successful verification prints "Verified OK".

        PUBLIC KEY:

        \(publicKeyPEM)
        CANONICAL BLOB SCHEMA (v1):

        Keys are sorted alphabetically; no whitespace; UTF-8; LF terminator.
        Fields: audio{sha256,durationSeconds,sampleRate,format},
                capturedAt, db{peak,average,rawPeak,rawAverage,weighting,
                calibrationOffsetDb,calibrationStatus},
                device{model,osVersion,appVersion,publicKeyFingerprintSha256},
                eventId, identity{displayName}, location{latitude,longitude,
                capturedAt} (nullable), schemaVersion.

        AUDIT CHAIN

        Each event has a hash-chained audit log. Entries are signed individually
        and chained via previousHash. A broken chain indicates tampering.
        """
    }
}
```

- [ ] **Step 4: Run test**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Report/PDFVerificationAppendix.swift SoundCaseTests/Report/PDFVerificationAppendixTests.swift
git commit -m "feat(report): offline verification appendix text"
```

---

### Task 20: Integrate integrity sections into PDFReportGenerator

**Files:**
- Modify: `SoundCase/Report/PDFReportGenerator.swift`

- [ ] **Step 1: Read existing PDFReportGenerator to understand its structure**

```bash
wc -l SoundCase/Report/PDFReportGenerator.swift
```

Read it in full before modifying.

- [ ] **Step 2: Add integrity lines to each event page**

Locate the per-event rendering block in `PDFReportGenerator`. After the existing dB/notes/etc block, render each line from `PDFIntegritySection.textLines(for: event, auditEntryCount: auditCount)` in a monospaced 9pt font, wrapped to page width.

The `auditCount` is fetched via `ModelContext.fetchCount` or by reading `event.auditLog` if the relationship has been set up — otherwise pass `0` for now and revisit in Task 22.

- [ ] **Step 3: Add cover-page integrity summary**

At the end of the cover page rendering, add:
```
Signed by \(identity.displayName)
Device: \(UIDevice.current.model)
Public key fingerprint: \(identity.publicKeyFingerprintHex.prefix(16))...
Calibration: \(currentCalibrationLabel)
```

- [ ] **Step 4: Add verification appendix as final page(s)**

After rendering all events, start a new PDF page and render `PDFVerificationAppendix.text(publicKeyPEM:displayName:)` in monospaced 8pt.

- [ ] **Step 5: Build + existing PDF tests**

```bash
xcodebuild ... test 2>&1 | tail -20
```

Existing PDF tests may need fixture updates. Expected: all pass.

- [ ] **Step 6: Manual sanity run**

Build, generate a PDF in the simulator, open it, verify the integrity lines and appendix appear.

- [ ] **Step 7: Commit**

```bash
git add SoundCase/Report/PDFReportGenerator.swift
git commit -m "feat(report): embed per-event integrity lines + verification appendix in PDFs"
```

---

## Phase 9 — Audit Log Integration

### Task 21: Emit audit entries on view, edit, export

**Files:**
- Create: `SoundCase/Services/AuditLogService.swift`
- Create: `SoundCaseTests/Services/AuditLogServiceTests.swift`
- Modify: `SoundCase/Views/EventDetailView.swift`
- Modify: `SoundCase/Report/PDFReportGenerator.swift` (or wherever export happens)

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/AuditLogServiceTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
struct AuditLogServiceTests {
    private func container() throws -> ModelContainer {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, configurations: cfg)
    }

    @Test func recordAppendsChainedEntry() throws {
        let container = try container()
        let ctx = container.mainContext
        let keyLabel = "audit-svc-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let event = NoiseEvent(
            startTime: Date(), endTime: Date(), peakDB: 0, averageDB: 0,
            rawPeakDB: 0, rawAverageDB: 0, dbSamples: [], tag: "", notes: "",
            audioFilename: "x.m4a", calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        ctx.insert(event)
        try ctx.save()

        let svc = AuditLogService(context: ctx, signingKey: key, actorName: "Nick", actorDevice: "iPhone")
        try svc.record(eventId: event.id, action: .created, details: nil)
        try svc.record(eventId: event.id, action: .viewed, details: nil)
        try svc.record(eventId: event.id, action: .notesEdited, details: "was blank")

        let logs = try ctx.fetch(
            FetchDescriptor<AuditLogEntry>(
                predicate: #Predicate { $0.eventId == event.id },
                sortBy: [SortDescriptor(\.sequence)]
            )
        )
        #expect(logs.count == 3)
        #expect(logs[0].action == .created)
        #expect(logs[2].action == .notesEdited)
        #expect(try AuditChain.verify(entries: logs, signingKey: key))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `AuditLogService` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Services/AuditLogService.swift
import Foundation
import SwiftData

@MainActor
final class AuditLogService {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let actorName: String
    private let actorDevice: String

    init(context: ModelContext, signingKey: SigningKey, actorName: String, actorDevice: String) {
        self.context = context
        self.signingKey = signingKey
        self.actorName = actorName
        self.actorDevice = actorDevice
    }

    func record(eventId: UUID, action: AuditAction, details: String?) throws {
        let existing = try context.fetch(
            FetchDescriptor<AuditLogEntry>(
                predicate: #Predicate { $0.eventId == eventId },
                sortBy: [SortDescriptor(\.sequence)]
            )
        )
        let entry = try AuditChain.append(
            eventId: eventId, action: action, details: details,
            previousEntries: existing, actorName: actorName, actorDevice: actorDevice,
            signingKey: signingKey
        )
        context.insert(entry)
        try context.save()
    }
}
```

- [ ] **Step 4: Wire into views**

- `EventDetailView`: on `.onAppear` (debounced once per session per event via `@State private var loggedView = false`), call `auditLogService.record(eventId: event.id, action: .viewed, details: nil)`.
- When notes/title are saved, record `.notesEdited` / `.titleEdited` with old→new diff as details.
- Wherever `PDFReportGenerator` is triggered from the UI, call `.exportedPdf` after successful generation.

Use `@Environment(\.modelContext)` + a lazily-constructed `AuditLogService` using `SigningKey.loadOrCreate()` and `IdentityStore().current()?.displayName ?? "Unknown"`.

- [ ] **Step 5: Run test suite**

Expected: all pass. Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Services/AuditLogService.swift SoundCase/Views/EventDetailView.swift SoundCase/Report/PDFReportGenerator.swift SoundCaseTests
git commit -m "feat(audit): record view/edit/export actions in hash-chained log"
```

---

### Task 22: Show audit log in EventDetailView + PDF appendix

**Files:**
- Modify: `SoundCase/Views/EventDetailView.swift`
- Modify: `SoundCase/Report/PDFReportGenerator.swift`

- [ ] **Step 1: Add a collapsible "Audit log" section to EventDetailView**

Fetch entries for this event, sorted by sequence. Show each as: `#\(seq) · \(timestamp) · \(action) · \(details ?? "")` in monospaced font. Add a verification badge at the top:

```swift
let verified = (try? AuditChain.verify(entries: entries, signingKey: key)) ?? false
IntegrityBadge(verified: verified)
```

- [ ] **Step 2: Create `IntegrityBadge` component**

```swift
// SoundCase/Views/Components/IntegrityBadge.swift
import SwiftUI

struct IntegrityBadge: View {
    let verified: Bool
    var body: some View {
        Label(verified ? "Audit log verified" : "Audit log BROKEN",
              systemImage: verified ? "checkmark.shield.fill" : "xmark.shield.fill")
            .foregroundStyle(verified ? .green : .red)
            .font(.caption.bold())
    }
}
```

- [ ] **Step 3: Add audit log table to PDF per-event page**

In `PDFReportGenerator`, after the integrity section, render a small table of audit entries for this event: columns `#`, `time`, `action`, `details (truncated)`.

Update Task 20's `auditEntryCount` call site to use the real fetched count.

- [ ] **Step 4: Build and manual-verify**

Generate a PDF after a few view/edit actions and confirm the audit table appears.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Views/EventDetailView.swift SoundCase/Views/Components/IntegrityBadge.swift SoundCase/Report/PDFReportGenerator.swift
git commit -m "feat(ui): audit log panel in event detail + PDF audit table"
```

---

## Phase 10 — Photo Attachment Signing

### Task 23: Migrate inline photo bytes to EventAttachment

**Files:**
- Create: `SoundCase/Services/AttachmentService.swift`
- Modify: `SoundCase/Views/EventDetailView.swift` (or wherever photos are added)

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/AttachmentServiceTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
struct AttachmentServiceTests {
    @Test func addSignsAndPersistsAttachment() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, configurations: cfg)
        let ctx = container.mainContext

        let event = NoiseEvent(
            startTime: Date(), endTime: Date(), peakDB: 0, averageDB: 0,
            rawPeakDB: 0, rawAverageDB: 0, dbSamples: [], tag: "", notes: "",
            audioFilename: "a.m4a", calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        ctx.insert(event)

        let keyLabel = "att-svc-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }
        let audit = AuditLogService(context: ctx, signingKey: key, actorName: "N", actorDevice: "iPhone")
        let svc = AttachmentService(context: ctx, signingKey: key, auditLog: audit)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("img-\(UUID()).jpg")
        try Data(repeating: 0x77, count: 256).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let attachment = try svc.addPhoto(imageURL: tmp, to: event)
        #expect(!attachment.signatureDer.isEmpty)
        let logs = try ctx.fetch(FetchDescriptor<AuditLogEntry>(predicate: #Predicate { $0.eventId == event.id }))
        #expect(logs.contains { $0.action == .photoAdded })
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `AttachmentService` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Services/AttachmentService.swift
import Foundation
import SwiftData

@MainActor
final class AttachmentService {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let auditLog: AuditLogService

    init(context: ModelContext, signingKey: SigningKey, auditLog: AuditLogService) {
        self.context = context
        self.signingKey = signingKey
        self.auditLog = auditLog
    }

    func addPhoto(imageURL: URL, to event: NoiseEvent) throws -> EventAttachment {
        let hash = try Hasher.sha256OfFile(at: imageURL)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dst = docs.appendingPathComponent("attachments", isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).jpg")
        try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: imageURL, to: dst)

        let attachment = EventAttachment(
            parentEventId: event.id,
            imageFileRelPath: "attachments/\(dst.lastPathComponent)",
            sha256: hash,
            exifCapturedAt: nil
        )
        try AttachmentSigner.sign(attachment: attachment, signingKey: signingKey)
        context.insert(attachment)
        try context.save()
        try auditLog.record(eventId: event.id, action: .photoAdded, details: dst.lastPathComponent)
        return attachment
    }
}
```

- [ ] **Step 4: Wire into EventDetailView photo picker**

Wherever a photo is currently added (grep for `photoFilename` or `PhotosPicker`), replace the inline save with `attachmentService.addPhoto(imageURL:to:)`. Leave `NoiseEvent.photoFilename` as deprecated-but-present for migration (Task 24).

- [ ] **Step 5: Run test + build**

Expected: PASS. Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Services/AttachmentService.swift SoundCase/Views/EventDetailView.swift SoundCaseTests
git commit -m "feat(photos): sign attachments on add + write photoAdded audit entry"
```

---

## Phase 11 — Migration

### Task 24: One-time migration of pre-v1.1 events

**Files:**
- Create: `SoundCase/Services/LegacyEventMigrator.swift`
- Create: `SoundCaseTests/Services/LegacyEventMigratorTests.swift`
- Modify: `SoundCase/SoundCaseApp.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/LegacyEventMigratorTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
struct LegacyEventMigratorTests {
    @Test func migratesLegacyEventToImportedUnsigned() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, configurations: cfg)
        let ctx = container.mainContext

        // Simulate a legacy row (no signature, raw fields zero)
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID()).m4a")
        try Data(repeating: 0x33, count: 512).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }

        let legacy = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 65, averageDB: 55, rawPeakDB: 0, rawAverageDB: 0,
            dbSamples: [], tag: "", notes: "",
            audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        ctx.insert(legacy)
        try ctx.save()

        let keyLabel = "mig-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }
        let migrator = LegacyEventMigrator(
            context: ctx, signingKey: key, actorName: "Nick", actorDevice: "iPhone",
            documentsURL: FileManager.default.temporaryDirectory
        )
        try migrator.run()

        let fetched = try ctx.fetch(FetchDescriptor<NoiseEvent>())
        let migrated = fetched.first!
        #expect(migrated.importedUnsigned == true)
        #expect(migrated.rawPeakDB == 65)
        #expect(migrated.rawAverageDB == 55)
        #expect(!migrated.audioSha256.isEmpty)
        let logs = try ctx.fetch(FetchDescriptor<AuditLogEntry>(predicate: #Predicate { $0.eventId == migrated.id }))
        #expect(logs.contains { $0.action == .importedUnsigned })
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `LegacyEventMigrator` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Services/LegacyEventMigrator.swift
import Foundation
import SwiftData

@MainActor
final class LegacyEventMigrator {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let actorName: String
    private let actorDevice: String
    private let documentsURL: URL

    init(context: ModelContext, signingKey: SigningKey, actorName: String, actorDevice: String, documentsURL: URL) {
        self.context = context
        self.signingKey = signingKey
        self.actorName = actorName
        self.actorDevice = actorDevice
        self.documentsURL = documentsURL
    }

    func run() throws {
        let events = try context.fetch(FetchDescriptor<NoiseEvent>())
        for event in events where event.signatureDer.isEmpty {
            // Backfill raw fields if zero
            if event.rawPeakDB == 0 { event.rawPeakDB = event.peakDB }
            if event.rawAverageDB == 0 { event.rawAverageDB = event.averageDB }
            event.calibrationStatusAtCapture = "uncalibrated"
            event.calibrationOffsetAtCapture = nil
            event.importedUnsigned = true

            let audioURL = documentsURL.appendingPathComponent(event.audioFilename)
            if FileManager.default.fileExists(atPath: audioURL.path) {
                event.audioSha256 = (try? Hasher.sha256OfFile(at: audioURL)) ?? Data()
            }
            event.publicKeyFingerprint = signingKey.publicKeyFingerprint
            event.signedAt = Date()

            // Create initial audit entry marking import
            let entry = try AuditChain.append(
                eventId: event.id, action: .importedUnsigned,
                details: "Migrated from pre-v1.1 SoundCase",
                previousEntries: [], actorName: actorName, actorDevice: actorDevice,
                signingKey: signingKey
            )
            context.insert(entry)
        }
        try context.save()
    }
}
```

- [ ] **Step 4: Run migration once at app launch**

In `SoundCaseApp.swift`, after the identity sheet has been handled, run the migrator once. Use a `UserDefaults` flag `migration.v1_1.done` to avoid re-running.

```swift
// inside SoundCaseApp body or on ContentView .task
@State private var migrationDone = UserDefaults.standard.bool(forKey: "migration.v1_1.done")

.task {
    guard !migrationDone, IdentityStore().current() != nil else { return }
    do {
        let key = try SigningKey.loadOrCreate()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let mig = LegacyEventMigrator(
            context: modelContext, signingKey: key,
            actorName: IdentityStore().current()?.displayName ?? "Unknown",
            actorDevice: UIDevice.current.model, documentsURL: docs
        )
        try mig.run()
        UserDefaults.standard.set(true, forKey: "migration.v1_1.done")
        migrationDone = true
    } catch {
        print("Migration failed: \(error)")
    }
}
```

- [ ] **Step 5: Run test and build**

Expected: PASS. Build succeeds. Manual smoke: load the simulator with a pre-v1.1 build's data (copy the store file if needed), re-launch, confirm events are flagged `importedUnsigned` with an audit entry.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Services/LegacyEventMigrator.swift SoundCase/SoundCaseApp.swift SoundCaseTests
git commit -m "feat(migration): backfill raw fields + mark legacy events importedUnsigned"
```

---

## Phase 12 — Soft Delete + 90-Day Recovery

### Task 25: Soft-delete with recovery window

**Files:**
- Create: `SoundCase/Models/DeletedEventRecord.swift`
- Create: `SoundCase/Services/EventDeletionService.swift`
- Create: `SoundCaseTests/Services/EventDeletionServiceTests.swift`
- Modify: `SoundCase/SoundCaseApp.swift` model container
- Modify: `SoundCase/Views/EventDetailView.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/EventDeletionServiceTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
struct EventDeletionServiceTests {
    @Test func softDeleteRemovesEventAndKeepsRecord() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self, configurations: cfg)
        let ctx = container.mainContext

        let keyLabel = "del-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }
        let audit = AuditLogService(context: ctx, signingKey: key, actorName: "N", actorDevice: "iPhone")

        let event = NoiseEvent(
            startTime: Date(), endTime: Date(), peakDB: 0, averageDB: 0,
            rawPeakDB: 0, rawAverageDB: 0, dbSamples: [], tag: "", notes: "",
            audioFilename: "x.m4a", calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        ctx.insert(event)
        try ctx.save()
        let id = event.id

        let svc = EventDeletionService(context: ctx, auditLog: audit)
        try svc.softDelete(event: event)

        #expect(try ctx.fetch(FetchDescriptor<NoiseEvent>(predicate: #Predicate { $0.id == id })).isEmpty)
        let records = try ctx.fetch(FetchDescriptor<DeletedEventRecord>(predicate: #Predicate { $0.eventId == id }))
        #expect(records.count == 1)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `DeletedEventRecord` / `EventDeletionService` undefined.

- [ ] **Step 3: Implementation**

```swift
// SoundCase/Models/DeletedEventRecord.swift
import Foundation
import SwiftData

@Model
final class DeletedEventRecord {
    var id: UUID
    var eventId: UUID
    var deletedAt: Date
    var expiresAt: Date
    var snapshotJSON: String

    init(eventId: UUID, snapshotJSON: String) {
        self.id = UUID()
        self.eventId = eventId
        self.deletedAt = Date()
        self.expiresAt = Date().addingTimeInterval(90 * 24 * 3600)
        self.snapshotJSON = snapshotJSON
    }
}
```

```swift
// SoundCase/Services/EventDeletionService.swift
import Foundation
import SwiftData

@MainActor
final class EventDeletionService {
    private let context: ModelContext
    private let auditLog: AuditLogService

    init(context: ModelContext, auditLog: AuditLogService) {
        self.context = context
        self.auditLog = auditLog
    }

    func softDelete(event: NoiseEvent) throws {
        let snapshot = try JSONSerialization.data(withJSONObject: [
            "id": event.id.uuidString,
            "peakDB": event.peakDB,
            "averageDB": event.averageDB,
            "startTime": event.startTime.timeIntervalSince1970,
            "tag": event.tag,
            "notes": event.notes,
            "audioFilename": event.audioFilename
        ])
        let record = DeletedEventRecord(
            eventId: event.id,
            snapshotJSON: String(data: snapshot, encoding: .utf8) ?? "{}"
        )
        try auditLog.record(eventId: event.id, action: .deleted, details: "Soft-deleted, recoverable until \(record.expiresAt)")
        context.insert(record)
        context.delete(event)
        try context.save()
    }

    func purgeExpired() throws {
        let now = Date()
        let expired = try context.fetch(
            FetchDescriptor<DeletedEventRecord>(predicate: #Predicate { $0.expiresAt < now })
        )
        for r in expired { context.delete(r) }
        if !expired.isEmpty { try context.save() }
    }
}
```

- [ ] **Step 4: Add `DeletedEventRecord` to the model container in `SoundCaseApp.swift`**

```swift
.modelContainer(for: [NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self])
```

- [ ] **Step 5: Wire delete button in EventDetailView**

Replace the existing delete handler with a call to `EventDeletionService.softDelete(event:)`. Surface a confirmation dialog: "This event will be recoverable for 90 days, then permanently deleted."

- [ ] **Step 6: Call `purgeExpired()` at app launch**

Add alongside migration in `SoundCaseApp` `.task`.

- [ ] **Step 7: Run tests**

Expected: PASS. Build succeeds.

- [ ] **Step 8: Commit**

```bash
git add SoundCase/Models/DeletedEventRecord.swift SoundCase/Services/EventDeletionService.swift SoundCase/SoundCaseApp.swift SoundCase/Views/EventDetailView.swift SoundCaseTests
git commit -m "feat(deletion): soft-delete with 90-day recovery + audit trail"
```

---

## Phase 13 — Wrap-Up

### Task 26: End-to-end verification test

**Files:**
- Create: `SoundCaseTests/Integration/EndToEndIntegrityTests.swift`

- [ ] **Step 1: Write integration test**

```swift
// SoundCaseTests/Integration/EndToEndIntegrityTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
struct EndToEndIntegrityTests {
    @Test func captureThenVerifySignedEvent() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self,
            configurations: cfg
        )
        let ctx = container.mainContext
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-\(UUID()).m4a")
        try Data(repeating: 0x42, count: 4096).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }

        let keyLabel = "e2e-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let suite = "e2e-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = IdentityStore(defaults: defaults)
        identity.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                      publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)

        let capture = EventCaptureService(context: ctx, signingKey: key, identityStore: identity, appVersion: "1.1.0")
        let event = try capture.finalize(
            audioURL: audio, startTime: Date().addingTimeInterval(-10), endTime: Date(),
            peakDB: 72, averageDB: 60, rawPeakDB: 70, rawAverageDB: 58,
            dbSamples: [60,65,70], tag: "dog", notes: "test",
            calibrationOffsetAtCapture: 2.0, calibrationStatusAtCapture: "calibrated"
        )

        #expect(try EventSigner.verify(
            event: event, audioURL: audio, signingKey: key,
            displayName: "Nick", appVersion: "1.1.0"
        ))

        let audit = AuditLogService(context: ctx, signingKey: key, actorName: "Nick", actorDevice: "iPhone")
        try audit.record(eventId: event.id, action: .viewed, details: nil)
        try audit.record(eventId: event.id, action: .exportedPdf, details: nil)

        let logs = try ctx.fetch(
            FetchDescriptor<AuditLogEntry>(
                predicate: #Predicate { $0.eventId == event.id },
                sortBy: [SortDescriptor(\.sequence)]
            )
        )
        #expect(logs.count == 3)
        #expect(try AuditChain.verify(entries: logs, signingKey: key))
    }
}
```

- [ ] **Step 2: Run the full suite**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -40
```

Expected: all tests pass, including the new integration test.

- [ ] **Step 3: Commit**

```bash
git add SoundCaseTests/Integration/EndToEndIntegrityTests.swift
git commit -m "test(integrity): end-to-end capture → sign → audit → verify"
```

---

### Task 27: Update README + App Store copy

**Files:**
- Modify: `README.md`
- Modify: `AppStore/` metadata files

- [ ] **Step 1: Read current README + AppStore metadata**

```bash
ls AppStore/
cat README.md
```

- [ ] **Step 2: Add "Evidence integrity" section**

Describe signing, calibration, audit log, offline verification in README. Update App Store description to add bullets:
- "Every recording is cryptographically signed using your phone's Secure Enclave"
- "Reports can be verified offline by anyone — no account, no servers"
- "Calibrate once against a reference meter for defensible dB readings"
- "Tamper-evident audit log on every event"

- [ ] **Step 3: Commit**

```bash
git add README.md AppStore/
git commit -m "docs: describe evidence integrity features in README + App Store copy"
```

---

### Task 28: Merge checklist and open PR

- [ ] **Step 1: Run full test suite one more time**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Expected: ALL green.

- [ ] **Step 2: Manual smoke test in simulator**

Fresh install → first-launch sheet → enter name → record event → open detail → verify "Audit log verified" badge → export PDF → open PDF → confirm cover page integrity summary, per-event signature block, audit log table, verification appendix. Manually edit notes → confirm new `notesEdited` audit entry appears.

- [ ] **Step 3: Push branch + open PR**

```bash
git push -u origin feat/evidence-integrity
gh pr create --title "feat: evidence integrity (sub-project 1/6)" --body "$(cat <<'EOF'
## Summary
- Secure Enclave P-256 signing on every event + attachment
- Canonical JSON blob covers capture-time facts; not user-editable fields
- Calibration offset stored per-device; raw + calibrated dB both kept
- Hash-chained audit log with offline verification
- Legacy event migration marks pre-v1.1 events as importedUnsigned
- PDF includes per-event signature block and Appendix A (OpenSSL instructions)
- Soft-delete with 90-day recovery
- First-launch identity sheet + Settings > Identity / Calibration views

## Test plan
- [ ] All unit tests pass (28 new + 8 original)
- [ ] End-to-end integration test (capture → sign → audit → verify)
- [ ] Manual: fresh install, first-launch sheet, record, export, verify PDF
- [ ] Manual: tamper an audio file on disk, confirm verify fails
- [ ] Manual: legacy event import shows importedUnsigned label
EOF
)"
```

Do not auto-merge. Pause for Nick to review.

---

## Self-Review Checklist (Author)

**Spec coverage:**
- [x] D1 Secure Enclave key → Task 2
- [x] D2 Canonical blob at capture → Tasks 3, 8
- [x] D3 Photos signed on add → Tasks 9, 23
- [x] D4 Calibration → Tasks 5, 12, 16, 17
- [x] D5 Audit chain → Tasks 10, 11, 21, 22
- [x] D6 PDF verification appendix → Tasks 18, 19, 20, 22
- [x] Identity (display name + first-launch) → Tasks 4, 14, 15
- [x] Migration of legacy events → Task 24
- [x] Soft-delete recovery window → Task 25
- [x] End-to-end verification → Task 26
- [x] Documentation → Task 27

**Placeholder scan:** No TBDs, every code step has concrete code. "Similar to earlier task" avoided.

**Type consistency:**
- `NoiseEvent.peakDB` (uppercase DB) used throughout — matches existing code.
- `SigningKey` label pattern: same label string used for load/create/delete in tests.
- `AuditAction` enum values referenced identically across AuditChain, AuditLogService, and UI.
- `CalibrationStore.current()` returns `CalibrationState` consistently.

**Test coverage:** Each new type has a dedicated test file; one end-to-end integration test; migration test; tamper-detection tests for both event signer and audit chain.

---

## Execution Handoff

**Plan complete and saved to `docs/superpowers/plans/2026-04-10-soundcase-evidence-integrity.md`. Two execution options:**

**1. Subagent-Driven (recommended)** — I dispatch a fresh subagent per task, review between tasks, fast iteration.

**2. Inline Execution** — Execute tasks in this session using executing-plans, batch execution with checkpoints.

**Which approach?**
