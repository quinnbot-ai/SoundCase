import Testing
import Foundation
@testable import SoundCase

@Suite("MonitorSessionSigner")
struct MonitorSessionSignerTests {
    private func freshSession() -> MonitorSession {
        MonitorSession(
            startedAt: Date(),
            plannedEndAt: Date().addingTimeInterval(28_800),
            daytimeThresholdDb: 70,
            quietHoursThresholdDb: 55,
            quietHoursStartMinutesFromMidnight: 22 * 60,
            quietHoursEndMinutesFromMidnight: 7 * 60,
            preBufferSeconds: 10,
            tailBufferSeconds: 20,
            calibrationOffsetAtStart: 2.0,
            calibrationStatusAtStart: "calibrated"
        )
    }

    @Test("Sign populates signature, blob hash, fingerprint")
    func signPopulates() throws {
        let label = "mon-sign-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let session = freshSession()
        try MonitorSessionSigner.sign(session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0")
        #expect(!session.signatureDer.isEmpty)
        #expect(!session.canonicalBlobHash.isEmpty)
        #expect(!session.publicKeyFingerprintAtStart.isEmpty)
    }

    @Test("Verify accepts untampered session")
    func verifyUntampered() throws {
        let label = "mon-verify-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let session = freshSession()
        try MonitorSessionSigner.sign(session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0")
        #expect(try MonitorSessionSigner.verify(session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0"))
    }

    @Test("Verify rejects tampered daytime threshold")
    func verifyTampered() throws {
        let label = "mon-tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let session = freshSession()
        try MonitorSessionSigner.sign(session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0")
        session.daytimeThresholdDb = 40
        #expect(try MonitorSessionSigner.verify(session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0") == false)
    }
}
