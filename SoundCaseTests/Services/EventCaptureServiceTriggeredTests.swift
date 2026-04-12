import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("EventCaptureService triggered path")
struct EventCaptureServiceTriggeredTests {
    @Test("finalizeTriggered stamps monitorTriggerJSON and signs")
    func finalizeTriggered() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            DeletedEventRecord.self, MonitorSession.self,
            configurations: cfg
        )
        let ctx = container.mainContext

        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("trig-\(UUID()).m4a")
        try Data(repeating: 0x77, count: 2048).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }

        let keyLabel = "cap-trig-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let suite = "cap-id-\(UUID())"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let identity = IdentityStore(defaults: d)
        identity.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                      publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)

        let svc = EventCaptureService(
            context: ctx, signingKey: key, identityStore: identity, appVersion: "1.2.0"
        )
        let triggerInput = EventCaptureService.TriggeredCaptureInput(
            audioURL: audio,
            startTime: Date().addingTimeInterval(-10),
            endTime: Date(),
            peakDB: 78, averageDB: 65,
            rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [60, 70, 78],
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated",
            sessionId: UUID(),
            activeThresholdDb: 55,
            regime: .quietHours,
            peakDbAtTrigger: 78,
            preBufferSeconds: 10,
            sustainedMs: 500,
            triggeredAt: Date()
        )
        let event = try svc.finalizeTriggered(triggerInput)
        #expect(!event.signatureDer.isEmpty)
        #expect(event.monitorTriggerJSON != nil)
        #expect(try EventSigner.verify(
            event: event, audioURL: audio, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        ))
    }
}
