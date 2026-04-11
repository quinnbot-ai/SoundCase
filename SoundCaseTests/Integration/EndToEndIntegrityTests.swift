import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("End-to-end integrity")
struct EndToEndIntegrityTests {
    @Test("Capture -> sign -> audit -> verify -> tamper detection")
    func captureThenVerifySignedEvent() throws {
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

        let capture = EventCaptureService(
            context: ctx, signingKey: key, identityStore: identity, appVersion: "1.1.0"
        )
        let input = EventCaptureService.CaptureInput(
            audioURL: audio,
            startTime: Date().addingTimeInterval(-10), endTime: Date(),
            peakDB: 72, averageDB: 60, rawPeakDB: 70, rawAverageDB: 58,
            dbSamples: [60, 65, 70], tag: "dog", notes: "test",
            calibrationOffsetAtCapture: 2.0, calibrationStatusAtCapture: "calibrated",
            latitude: nil, longitude: nil, address: nil
        )
        let event = try capture.finalize(input)
        let eventId = event.id

        #expect(try EventSigner.verify(
            event: event, audioURL: audio, signingKey: key,
            displayName: "Nick", appVersion: "1.1.0"
        ))

        let audit = AuditLogService(context: ctx, signingKey: key, actorName: "Nick", actorDevice: "iPhone")
        try audit.record(eventId: eventId, action: .viewed, details: nil)
        try audit.record(eventId: eventId, action: .exportedPdf, details: nil)

        let logs = try audit.entries(forEventId: eventId)
        #expect(logs.count == 3)
        #expect(try AuditChain.verify(entries: logs, signingKey: key))

        // Tamper detection: modify audio file bytes, verify fails
        try Data(repeating: 0xFF, count: 4096).write(to: audio)
        #expect(try EventSigner.verify(
            event: event, audioURL: audio, signingKey: key,
            displayName: "Nick", appVersion: "1.1.0"
        ) == false)

        // Deletion leaves audit trail
        let deletion = EventDeletionService(context: ctx, auditLog: audit)
        try deletion.softDelete(event: event)
        let records = try ctx.fetch(FetchDescriptor<DeletedEventRecord>(predicate: #Predicate { $0.eventId == eventId }))
        #expect(records.count == 1)
    }

    @Test("Legacy event migration marks importedUnsigned and creates audit entry")
    func legacyMigrationFlow() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self,
            configurations: cfg
        )
        let ctx = container.mainContext

        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID()).m4a")
        try Data(repeating: 0x33, count: 512).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }

        let legacy = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 65, averageDB: 55,
            dbSamples: [], tag: "", notes: "",
            audioFilename: audio.lastPathComponent
        )
        ctx.insert(legacy)
        try ctx.save()
        let eventId = legacy.id

        let keyLabel = "mig-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let migrator = LegacyEventMigrator(
            context: ctx, signingKey: key, actorName: "Nick", actorDevice: "iPhone",
            documentsURL: FileManager.default.temporaryDirectory
        )
        try migrator.run()

        let fetched = try ctx.fetch(FetchDescriptor<NoiseEvent>(predicate: #Predicate { $0.id == eventId })).first!
        #expect(fetched.importedUnsigned == true)
        #expect(fetched.rawPeakDB == 65)
        #expect(!fetched.audioSha256.isEmpty)
        let logs = try ctx.fetch(FetchDescriptor<AuditLogEntry>(predicate: #Predicate { $0.eventId == eventId }))
        #expect(logs.contains { $0.action == .importedUnsigned })
    }
}
