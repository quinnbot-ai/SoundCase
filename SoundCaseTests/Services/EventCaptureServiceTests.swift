import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("EventCaptureService")
struct EventCaptureServiceTests {
    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            configurations: config
        )
    }

    @Test("Finalize creates signed event and initial audit entry")
    func finalizeCreatesSignedEventAndInitialAuditEntry() throws {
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

        let input = EventCaptureService.CaptureInput(
            audioURL: audio, startTime: Date().addingTimeInterval(-5), endTime: Date(),
            peakDB: 72, averageDB: 60, rawPeakDB: 70, rawAverageDB: 58,
            dbSamples: [60, 70], tag: "dog", notes: "",
            calibrationOffsetAtCapture: 2.0, calibrationStatusAtCapture: "calibrated",
            latitude: nil, longitude: nil, address: nil
        )
        let event = try service.finalize(input)
        let eventId = event.id

        #expect(!event.signatureDer.isEmpty)
        let logs = try context.fetch(
            FetchDescriptor<AuditLogEntry>(predicate: #Predicate { $0.eventId == eventId })
        )
        #expect(logs.count == 1)
        #expect(logs.first?.action == .created)
    }
}
