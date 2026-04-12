import Testing
import Foundation
@testable import SoundCase

@Suite("EventSigner")
struct EventSignerTests {
    private func makeAudio() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audio-\(UUID()).m4a")
        try Data(repeating: 0x55, count: 2048).write(to: url)
        return url
    }

    private func freshEvent(audioName: String) -> NoiseEvent {
        NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 70, averageDB: 60, rawPeakDB: 70, rawAverageDB: 60,
            dbSamples: [60, 70], tag: "", notes: "",
            audioFilename: audioName,
            calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
    }

    @Test("Sign populates blob hash, signature, audio hash, signedAt")
    func signPopulatesFields() throws {
        let audio = try makeAudio()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "signer-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = freshEvent(audioName: audio.lastPathComponent)
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "Nick", appVersion: "1.1.0")
        #expect(!event.canonicalBlobHash.isEmpty)
        #expect(!event.signatureDer.isEmpty)
        #expect(!event.audioSha256.isEmpty)
        #expect(event.signedAt != nil)
    }

    @Test("Verify accepts untampered event")
    func verifyAcceptsUntamperedEvent() throws {
        let audio = try makeAudio()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "verify-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = freshEvent(audioName: audio.lastPathComponent)
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0")
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0"))
    }

    @Test("Verify rejects tampered raw peak")
    func verifyRejectsTamperedRawPeak() throws {
        let audio = try makeAudio()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = freshEvent(audioName: audio.lastPathComponent)
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0")
        event.rawPeakDB = 99
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0") == false)
    }

    @Test("Verify rejects tampered audio bytes")
    func verifyRejectsTamperedAudio() throws {
        let audio = try makeAudio()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "audio-tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = freshEvent(audioName: audio.lastPathComponent)
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0")
        try Data(repeating: 0xFF, count: 2048).write(to: audio)
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.1.0") == false)
    }
}
