import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("AuditLogService")
struct AuditLogServiceTests {
    private func makeContainer() throws -> ModelContainer {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            configurations: cfg
        )
    }

    @Test("Record appends chained entry and verifies")
    func recordAppendsChainedEntry() throws {
        let container = try makeContainer()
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
        let eventId = event.id

        let svc = AuditLogService(context: ctx, signingKey: key, actorName: "Nick", actorDevice: "iPhone")
        try svc.record(eventId: eventId, action: .created, details: nil)
        try svc.record(eventId: eventId, action: .viewed, details: nil)
        try svc.record(eventId: eventId, action: .notesEdited, details: "was blank")

        let logs = try svc.entries(forEventId: eventId)
        #expect(logs.count == 3)
        #expect(logs[0].action == .created)
        #expect(logs[2].action == .notesEdited)
        #expect(try AuditChain.verify(entries: logs, signingKey: key))
    }
}
