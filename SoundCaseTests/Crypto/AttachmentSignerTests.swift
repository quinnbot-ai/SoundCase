import Testing
import Foundation
@testable import SoundCase

@Suite("AttachmentSigner")
struct AttachmentSignerTests {
    @Test("Sign and verify round-trip")
    func signAndVerifyRoundTrip() throws {
        let label = "att-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let attachment = EventAttachment(
            parentEventId: UUID(),
            imageFileRelPath: "img.jpg",
            sha256: Data(repeating: 0xBB, count: 32),
            exifCapturedAt: nil
        )
        try AttachmentSigner.sign(attachment: attachment, signingKey: key)
        #expect(!attachment.signatureDer.isEmpty)
        #expect(try AttachmentSigner.verify(attachment: attachment, signingKey: key))
    }

    @Test("Tampered hash fails verification")
    func tamperedHashFailsVerification() throws {
        let label = "att-tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let a = EventAttachment(
            parentEventId: UUID(),
            imageFileRelPath: "x.jpg",
            sha256: Data(repeating: 0x01, count: 32),
            exifCapturedAt: nil
        )
        try AttachmentSigner.sign(attachment: a, signingKey: key)
        a.sha256 = Data(repeating: 0x02, count: 32)
        #expect(try AttachmentSigner.verify(attachment: a, signingKey: key) == false)
    }
}
