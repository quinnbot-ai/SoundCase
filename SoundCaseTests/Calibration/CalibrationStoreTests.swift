import Testing
import Foundation
@testable import SoundCase

@Suite("CalibrationStore")
struct CalibrationStoreTests {
    private func fresh() -> (CalibrationStore, UserDefaults, String) {
        let suite = "cal-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        return (CalibrationStore(defaults: d), d, suite)
    }

    @Test("Default state is uncalibrated")
    func defaultStateIsUncalibrated() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(store.current().status == .uncalibrated)
        #expect(store.current().offsetDb == nil)
    }

    @Test("Setting offset transitions to calibrated")
    func settingOffsetTransitionsToCalibrated() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.setOffset(2.5, method: .manual)
        let state = store.current()
        #expect(state.status == .calibrated)
        #expect(state.offsetDb == 2.5)
        #expect(state.method == .manual)
    }

    @Test("Clear returns to uncalibrated")
    func clearReturnsToUncalibrated() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.setOffset(1.0, method: .guided)
        store.clear()
        #expect(store.current().status == .uncalibrated)
        #expect(store.current().offsetDb == nil)
    }

    @Test("Apply adjusts raw reading")
    func applyAdjustsRawReading() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.setOffset(2.0, method: .manual)
        #expect(store.apply(raw: 60.0) == 62.0)
    }

    @Test("Apply when uncalibrated returns raw")
    func applyWhenUncalibratedReturnsRaw() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(store.apply(raw: 60.0) == 60.0)
    }
}
