import Testing
import Foundation
@testable import SoundCase

@Suite("ThresholdEvaluator")
struct ThresholdEvaluatorTests {
    private func date(_ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 4
        components.day = 11
        components.hour = hour
        components.minute = minute
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    private let config = ThresholdConfig(
        daytimeDb: 70,
        quietHoursDb: 55,
        quietHours: QuietHoursWindow(
            startMinutesFromMidnight: 22 * 60,
            endMinutesFromMidnight: 7 * 60
        )
    )

    @Test("Daytime hour returns daytime threshold")
    func daytimeHour() {
        let result = ThresholdEvaluator.active(at: date(14, 30), config: config)
        #expect(result.db == 70)
        #expect(result.regime == .daytime)
    }

    @Test("Quiet hours evening returns quiet hours threshold")
    func quietHoursEvening() {
        let result = ThresholdEvaluator.active(at: date(23, 15), config: config)
        #expect(result.db == 55)
        #expect(result.regime == .quietHours)
    }

    @Test("Quiet hours early morning returns quiet hours threshold")
    func quietHoursEarlyMorning() {
        let result = ThresholdEvaluator.active(at: date(3, 45), config: config)
        #expect(result.db == 55)
        #expect(result.regime == .quietHours)
    }

    @Test("Exact quiet hours start is quiet hours")
    func exactQuietStart() {
        let result = ThresholdEvaluator.active(at: date(22, 0), config: config)
        #expect(result.regime == .quietHours)
    }

    @Test("Exact quiet hours end is daytime")
    func exactQuietEnd() {
        let result = ThresholdEvaluator.active(at: date(7, 0), config: config)
        #expect(result.regime == .daytime)
    }

    @Test("Non-wrapping window (e.g. siesta 12-14) works")
    func nonWrappingWindow() {
        let siesta = ThresholdConfig(
            daytimeDb: 70, quietHoursDb: 55,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: 12 * 60,
                endMinutesFromMidnight: 14 * 60
            )
        )
        #expect(ThresholdEvaluator.active(at: date(13, 0), config: siesta).regime == .quietHours)
        #expect(ThresholdEvaluator.active(at: date(11, 59), config: siesta).regime == .daytime)
        #expect(ThresholdEvaluator.active(at: date(14, 1), config: siesta).regime == .daytime)
    }
}
