import Foundation
import SwiftData

enum AuditAction: String, Codable {
    case created
    case importedUnsigned
    case viewed
    case notesEdited
    case titleEdited
    case photoAdded
    case photoRemoved
    case exportedPdf
    case exportedBundle
    case deleted
}

@Model
final class AuditLogEntry {
    var id: UUID
    var eventId: UUID
    var sequence: Int
    var timestamp: Date
    var actionRaw: String
    var actorDeviceModel: String
    var actorDisplayName: String
    var details: String?
    var previousHash: Data
    var entryHash: Data
    var signature: Data

    var action: AuditAction {
        get { AuditAction(rawValue: actionRaw) ?? .viewed }
        set { actionRaw = newValue.rawValue }
    }

    init(
        eventId: UUID,
        sequence: Int,
        action: AuditAction,
        actorDeviceModel: String,
        actorDisplayName: String,
        details: String?,
        previousHash: Data
    ) {
        self.id = UUID()
        self.eventId = eventId
        self.sequence = sequence
        self.timestamp = Date()
        self.actionRaw = action.rawValue
        self.actorDeviceModel = actorDeviceModel
        self.actorDisplayName = actorDisplayName
        self.details = details
        self.previousHash = previousHash
        self.entryHash = Data()
        self.signature = Data()
    }
}
