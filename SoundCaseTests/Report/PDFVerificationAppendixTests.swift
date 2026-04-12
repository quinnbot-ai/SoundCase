import Testing
@testable import SoundCase

@Suite("PDFVerificationAppendix")
struct PDFVerificationAppendixTests {
    @Test("Appendix contains PEM and OpenSSL command")
    func appendixContainsPEMAndOpenSSLCommand() {
        let pem = "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----\n"
        let text = PDFVerificationAppendix.text(publicKeyPEM: pem, displayName: "Nick")
        #expect(text.contains("-----BEGIN PUBLIC KEY-----"))
        #expect(text.contains("openssl dgst -sha256 -verify"))
        #expect(text.contains("Nick"))
    }
}
