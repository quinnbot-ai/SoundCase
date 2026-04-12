import Testing
import Foundation
@testable import SoundCase

@Suite("PDFIntegritySection")
struct PDFIntegritySectionTests {
    @Test("Renders calibration and signature lines")
    func rendersCalibrationAndSignatureLines() {
        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 72, averageDB: 60, rawPeakDB: 70, rawAverageDB: 58,
            dbSamples: [], tag: "dog", notes: "",
            audioFilename: "a.m4a",
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated"
        )
        event.audioSha256 = Data(repeating: 0xDE, count: 32)
        event.signatureDer = Data(repeating: 0xAD, count: 64)
        event.publicKeyFingerprint = Data(repeating: 0xBE, count: 32)

        let joined = PDFIntegritySection.textLines(for: event, auditEntryCount: 3).joined(separator: "\n")
        #expect(joined.contains("Calibration: calibrated (+2.0 dB)"))
        #expect(joined.contains("Raw peak: 70.0 dB"))
        #expect(joined.contains("Calibrated peak: 72.0 dB"))
        #expect(joined.contains("Audit entries: 3"))
        #expect(joined.contains("Audio SHA-256: dede"))
    }

    @Test("Uncalibrated label shown when status is uncalibrated")
    func uncalibratedLabelShown() {
        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(5),
            peakDB: 70, averageDB: 60,
            dbSamples: [], tag: "", notes: "",
            audioFilename: "a.m4a"
        )
        let joined = PDFIntegritySection.textLines(for: event, auditEntryCount: 0).joined(separator: "\n")
        #expect(joined.contains("Calibration: UNCALIBRATED"))
    }
}
