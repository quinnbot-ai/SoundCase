import Foundation

struct QuietHoursWindow: Equatable {
    let startMinutesFromMidnight: Int
    let endMinutesFromMidnight: Int

    func contains(minutesFromMidnight m: Int) -> Bool {
        if startMinutesFromMidnight <= endMinutesFromMidnight {
            return m >= startMinutesFromMidnight && m < endMinutesFromMidnight
        }
        return m >= startMinutesFromMidnight || m < endMinutesFromMidnight
    }
}

struct ThresholdConfig: Equatable {
    let daytimeDb: Double
    let quietHoursDb: Double
    let quietHours: QuietHoursWindow
}

enum ThresholdRegime: String, Equatable {
    case daytime
    case quietHours
}

enum ThresholdEvaluator {
    static func active(
        at date: Date,
        config: ThresholdConfig,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> (db: Double, regime: ThresholdRegime) {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if config.quietHours.contains(minutesFromMidnight: minutes) {
            return (config.quietHoursDb, .quietHours)
        }
        return (config.daytimeDb, .daytime)
    }
}
