import Testing
import Foundation
@testable import SoundCase

@Suite("NoiseEvent Integrity")
struct NoiseEventIntegrityTests {
    @Test("Designated init populates raw + calibration fields")
    func designatedInitPopulatesFields() {
        let e = NoiseEvent(
            startTime: Date(),
            endTime: Date().addingTimeInterval(10),
            peakDB: 72,
            averageDB: 60,
            rawPeakDB: 70,
            rawAverageDB: 58,
            dbSamples: [60, 70],
            tag: "dog",
            notes: "",
            audioFilename: "a.m4a",
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated"
        )
        #expect(e.peakDB == 72)
        #expect(e.rawPeakDB == 70)
        #expect(e.calibrationStatusAtCapture == "calibrated")
        #expect(e.signatureDer.isEmpty)
        #expect(e.audioSha256.isEmpty)
        #expect(e.importedUnsigned == false)
    }

    @Test("Convenience init defaults to uncalibrated with raw == calibrated")
    func convenienceInitDefaultsUncalibrated() {
        let e = NoiseEvent(
            startTime: Date(),
            endTime: Date().addingTimeInterval(10),
            peakDB: 72,
            averageDB: 60,
            dbSamples: [],
            tag: "",
            notes: "",
            audioFilename: "a.m4a"
        )
        #expect(e.rawPeakDB == 72)
        #expect(e.rawAverageDB == 60)
        #expect(e.calibrationStatusAtCapture == "uncalibrated")
        #expect(e.calibrationOffsetAtCapture == nil)
    }
}
