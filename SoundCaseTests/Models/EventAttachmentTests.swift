import Testing
import Foundation
@testable import SoundCase

@Suite("EventAttachment")
struct EventAttachmentTests {
    @Test("Initializer populates fields")
    func initializerPopulatesFields() {
        let parent = UUID()
        let a = EventAttachment(
            parentEventId: parent,
            imageFileRelPath: "img1.jpg",
            sha256: Data([0xAA]),
            exifCapturedAt: nil
        )
        #expect(a.parentEventId == parent)
        #expect(a.sha256 == Data([0xAA]))
        #expect(a.signatureDer.isEmpty)
        #expect(a.publicKeyFingerprint.isEmpty)
    }
}
