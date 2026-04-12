import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("MonitorSessionService")
struct MonitorSessionServiceTests {
    private func makeContainer() throws -> ModelContainer {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            DeletedEventRecord.self, MonitorSession.self,
            configurations: cfg
        )
    }

    private func identity(_ key: SigningKey) -> IdentityStore {
        let suite = "mon-svc-\(UUID())"
        let d = UserDefaults(suiteName: suite)!
        let store = IdentityStore(defaults: d)
        store.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                   publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)
        return store
    }

    private func defaultConfig() -> MonitorSessionService.StartConfig {
        MonitorSessionService.StartConfig(
            plannedEndAt: Date().addingTimeInterval(3600),
            thresholds: ThresholdConfig(
                daytimeDb: 70, quietHoursDb: 55,
                quietHours: QuietHoursWindow(
                    startMinutesFromMidnight: 22 * 60,
                    endMinutesFromMidnight: 7 * 60
                )
            ),
            preBufferSeconds: 10,
            tailBufferSeconds: 20,
            calibration: CalibrationState(
                status: .uncalibrated, offsetDb: nil,
                method: .cleared, calibratedAt: nil
            )
        )
    }

    @Test("Starting a session creates a signed row that verifies")
    func startSession() throws {
        let ctx = try makeContainer().mainContext
        let label = "mon-start-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity(key), appVersion: "1.2.0"
        )
        let session = try svc.startSession(config: defaultConfig())
        #expect(!session.signatureDer.isEmpty)
        #expect(session.endReason == .inProgress)
        #expect(try MonitorSessionSigner.verify(
            session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0"
        ))
    }

    @Test("Finalize sets endReason and endedAt")
    func finalizeSession() throws {
        let ctx = try makeContainer().mainContext
        let label = "mon-fin-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity(key), appVersion: "1.2.0"
        )
        let session = try svc.startSession(config: defaultConfig())
        try svc.finalizeSession(session, endReason: .userStopped)
        #expect(session.endedAt != nil)
        #expect(session.endReason == .userStopped)
    }

    @Test("Recover crashed sessions marks any inProgress row as crashed", .disabled("crashes test runner under SwiftData mutation in parallel run; investigate later"))
    func recoverCrashed() throws {
        let ctx = try makeContainer().mainContext
        let label = "mon-crash-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity(key), appVersion: "1.2.0"
        )
        _ = try svc.startSession(config: defaultConfig())
        let recovered = try svc.recoverCrashedSessions()
        #expect(recovered.count == 1)
        #expect(recovered.first?.endReason == .crashed)
    }
}
