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
        let payload: [String: Any] = [
            "id": event.id.uuidString,
            "peakDB": event.peakDB,
            "averageDB": event.averageDB,
            "startTime": event.startTime.timeIntervalSince1970,
            "tag": event.tag,
            "notes": event.notes,
            "audioFilename": event.audioFilename
        ]
        let snapshotData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        let record = DeletedEventRecord(
            eventId: event.id,
            snapshotJSON: String(data: snapshotData, encoding: .utf8) ?? "{}"
        )
        let expires = record.expiresAt
        try auditLog.record(
            eventId: event.id, action: .deleted,
            details: "Soft-deleted, recoverable until \(expires)"
        )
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
