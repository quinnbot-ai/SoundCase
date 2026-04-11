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
