import Testing
import Foundation
@testable import SoundCase

@Suite("EventSigner monitor trigger")
struct EventSignerTriggerTests {
    private func audioFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trigger-\(UUID()).m4a")
        try Data(repeating: 0x33, count: 1024).write(to: url)
        return url
    }

    @Test("monitorTriggerJSON is included in signed blob and verifies")
    func triggerIncluded() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "trig-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(25),
            peakDB: 78, averageDB: 65, rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [], tag: "monitor", notes: "",
            audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated"
        )
        event.monitorTriggerJSON = """
        {"activeThresholdDb":55,"peakDbAtTrigger":78,"preBufferSeconds":10,"regime":"quietHours","sessionId":"ABC","sustainedMs":500,"triggeredAt":"2026-04-11T03:47:12.445Z"}
        """

        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "Nick", appVersion: "1.2.0")
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "Nick", appVersion: "1.2.0"))
    }

    @Test("Tampering with monitorTriggerJSON after signing breaks verify")
    func tamperTriggerFails() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "trig-tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(25),
            peakDB: 78, averageDB: 65, rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [], tag: "monitor", notes: "",
            audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        event.monitorTriggerJSON = "{\"a\":1}"
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.2.0")
        event.monitorTriggerJSON = "{\"a\":2}"
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.2.0") == false)
    }
}
