import Testing
import Foundation
@testable import SoundCase

@Suite("Hasher")
struct HasherTests {
    @Test("SHA-256 of empty data is known value")
    func sha256OfEmptyDataIsKnownValue() {
        let hash = Hasher.sha256(Data())
        #expect(hash.hexString == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test("SHA-256 of file matches in-memory")
    func sha256OfFileMatchesInMemory() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hashertest-\(UUID()).bin")
        let payload = Data(repeating: 0xAB, count: 128 * 1024)
        try payload.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        #expect(try Hasher.sha256OfFile(at: tmp) == Hasher.sha256(payload))
    }
}
