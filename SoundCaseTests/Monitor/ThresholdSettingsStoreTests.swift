import Testing
import Foundation
@testable import SoundCase

@Suite("ThresholdSettingsStore")
struct ThresholdSettingsStoreTests {
    private func fresh() -> (ThresholdSettingsStore, UserDefaults, String) {
        let suite = "thr-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        return (ThresholdSettingsStore(defaults: d), d, suite)
    }

    @Test("Default config is day=70, night=55, quiet 22:00-07:00")
    func defaults() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        let c = store.current()
        #expect(c.daytimeDb == 70)
        #expect(c.quietHoursDb == 55)
        #expect(c.quietHours.startMinutesFromMidnight == 22 * 60)
        #expect(c.quietHours.endMinutesFromMidnight == 7 * 60)
    }

    @Test("Saving and reloading round-trips")
    func roundTrip() {
        let (store, defaults, suite) = fresh()
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = ThresholdConfig(
            daytimeDb: 65, quietHoursDb: 50,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: 21 * 60 + 30,
                endMinutesFromMidnight: 6 * 60 + 30
            )
        )
        store.save(config)
        let loaded = store.current()
        #expect(loaded == config)
    }
}
