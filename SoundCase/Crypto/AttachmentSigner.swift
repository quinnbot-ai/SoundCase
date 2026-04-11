import Foundation

enum AttachmentSigner {
    static func sign(attachment: EventAttachment, signingKey: SigningKey) throws {
        let blob = try canonicalBlob(attachment: attachment, fingerprint: signingKey.publicKeyFingerprint)
        let hash = Hasher.sha256(blob)
        attachment.signatureDer = try signingKey.sign(hash)
        attachment.publicKeyFingerprint = signingKey.publicKeyFingerprint
    }

    static func verify(attachment: EventAttachment, signingKey: SigningKey) throws -> Bool {
        let blob = try canonicalBlob(attachment: attachment, fingerprint: signingKey.publicKeyFingerprint)
        let hash = Hasher.sha256(blob)
        return try signingKey.verify(signature: attachment.signatureDer, payload: hash)
    }

    private static func canonicalBlob(attachment: EventAttachment, fingerprint: Data) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dict: [String: Any] = [
            "attachmentId": attachment.id.uuidString,
            "eventId": attachment.parentEventId.uuidString,
            "addedAt": iso.string(from: attachment.addedAt),
            "sha256": attachment.sha256.hexString,
            "exifCapturedAt": attachment.exifCapturedAt.map { iso.string(from: $0) } as Any? ?? NSNull(),
            "publicKeyFingerprintSha256": fingerprint.hexString
        ]
        return try CanonicalJSON.encode(dict)
    }
}
