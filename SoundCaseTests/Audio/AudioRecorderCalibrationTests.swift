import Testing
import Foundation
@testable import SoundCase

@MainActor
@Suite("AudioRecorder calibration")
struct AudioRecorderCalibrationTests {
    @Test("Calibrated reading applies offset")
    func calibratedReadingAppliesOffset() {
        let suite = "rec-cal-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cal = CalibrationStore(defaults: defaults)
        cal.setOffset(3.0, method: .manual)

        let recorder = AudioRecorder(calibration: cal)
        recorder.injectRaw(peakDb: 70, averageDb: 60)
        #expect(recorder.peakDB == 73)
        #expect(recorder.averageDB == 63)
        #expect(recorder.rawPeakDB == 70)
        #expect(recorder.rawAverageDB == 60)
    }

    @Test("Uncalibrated reading is raw")
    func uncalibratedReadingIsRaw() {
        let suite = "rec-uncal-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cal = CalibrationStore(defaults: defaults)

        let recorder = AudioRecorder(calibration: cal)
        recorder.injectRaw(peakDb: 70, averageDb: 60)
        #expect(recorder.peakDB == 70)
        #expect(recorder.averageDB == 60)
    }
}
