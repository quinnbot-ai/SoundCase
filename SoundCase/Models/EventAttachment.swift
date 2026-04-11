import Foundation
import SwiftData

@Model
final class EventAttachment {
    var id: UUID
    var parentEventId: UUID
    var addedAt: Date
    var exifCapturedAt: Date?
    var imageFileRelPath: String
    var sha256: Data
    var signatureDer: Data
    var publicKeyFingerprint: Data

    init(
        parentEventId: UUID,
        imageFileRelPath: String,
        sha256: Data,
        exifCapturedAt: Date?
    ) {
        self.id = UUID()
        self.parentEventId = parentEventId
        self.addedAt = Date()
        self.imageFileRelPath = imageFileRelPath
        self.sha256 = sha256
        self.exifCapturedAt = exifCapturedAt
        self.signatureDer = Data()
        self.publicKeyFingerprint = Data()
    }
}
