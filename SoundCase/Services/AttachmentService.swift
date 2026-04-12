import Foundation
import SwiftData

@MainActor
final class AttachmentService {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let auditLog: AuditLogService

    init(context: ModelContext, signingKey: SigningKey, auditLog: AuditLogService) {
        self.context = context
        self.signingKey = signingKey
        self.auditLog = auditLog
    }

    func addPhoto(imageURL: URL, to event: NoiseEvent) throws -> EventAttachment {
        let hash = try Hasher.sha256OfFile(at: imageURL)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let attachmentsDir = docs.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        let dst = attachmentsDir.appendingPathComponent("\(UUID().uuidString).jpg")
        try FileManager.default.copyItem(at: imageURL, to: dst)

        let attachment = EventAttachment(
            parentEventId: event.id,
            imageFileRelPath: "attachments/\(dst.lastPathComponent)",
            sha256: hash,
            exifCapturedAt: nil
        )
        try AttachmentSigner.sign(attachment: attachment, signingKey: signingKey)
        context.insert(attachment)
        try context.save()
        try auditLog.record(eventId: event.id, action: .photoAdded, details: dst.lastPathComponent)
        return attachment
    }
}
