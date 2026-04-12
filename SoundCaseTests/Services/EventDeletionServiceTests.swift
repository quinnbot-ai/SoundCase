import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("EventDeletionService")
struct EventDeletionServiceTests {
    @Test("Soft delete removes event and creates deletion record + audit entry")
    func softDeleteRemovesEventAndKeepsRecord() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self,
            configurations: cfg
        )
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

        let remaining = try ctx.fetch(FetchDescriptor<NoiseEvent>(predicate: #Predicate { $0.id == id }))
        #expect(remaining.isEmpty)
        let records = try ctx.fetch(FetchDescriptor<DeletedEventRecord>(predicate: #Predicate { $0.eventId == id }))
        #expect(records.count == 1)
        let auditEntries = try audit.entries(forEventId: id)
        #expect(auditEntries.contains { $0.action == .deleted })
    }
}
