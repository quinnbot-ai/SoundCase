import Foundation

final class ThresholdSettingsStore {
    private let defaults: UserDefaults
    private enum Keys {
        static let day = "monitor.threshold.day"
        static let night = "monitor.threshold.night"
        static let quietStart = "monitor.quiet.start"
        static let quietEnd = "monitor.quiet.end"
    }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func current() -> ThresholdConfig {
        let day = defaults.object(forKey: Keys.day) as? Double ?? 70
        let night = defaults.object(forKey: Keys.night) as? Double ?? 55
        let start = defaults.object(forKey: Keys.quietStart) as? Int ?? (22 * 60)
        let end = defaults.object(forKey: Keys.quietEnd) as? Int ?? (7 * 60)
        return ThresholdConfig(
            daytimeDb: day,
            quietHoursDb: night,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: start,
                endMinutesFromMidnight: end
            )
        )
    }

    func save(_ config: ThresholdConfig) {
        defaults.set(config.daytimeDb, forKey: Keys.day)
        defaults.set(config.quietHoursDb, forKey: Keys.night)
        defaults.set(config.quietHours.startMinutesFromMidnight, forKey: Keys.quietStart)
        defaults.set(config.quietHours.endMinutesFromMidnight, forKey: Keys.quietEnd)
    }
}
