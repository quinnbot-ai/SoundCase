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

    func entries(forEventId eventId: UUID) throws -> [AuditLogEntry] {
        try context.fetch(
            FetchDescriptor<AuditLogEntry>(
                predicate: #Predicate { $0.eventId == eventId },
                sortBy: [SortDescriptor(\.sequence)]
            )
        )
    }
}
