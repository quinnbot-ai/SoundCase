import Foundation

enum CalibrationStatus: String { case calibrated, uncalibrated }
enum CalibrationMethod: String { case manual, guided, cleared }

struct CalibrationState: Equatable {
    let status: CalibrationStatus
    let offsetDb: Double?
    let method: CalibrationMethod
    let calibratedAt: Date?
}

final class CalibrationStore {
    private let defaults: UserDefaults
    private enum Keys {
        static let offset = "calibration.offsetDb"
        static let method = "calibration.method"
        static let date = "calibration.date"
    }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func current() -> CalibrationState {
        guard defaults.object(forKey: Keys.offset) != nil else {
            return CalibrationState(status: .uncalibrated, offsetDb: nil, method: .cleared, calibratedAt: nil)
        }
        let offset = defaults.double(forKey: Keys.offset)
        let method = CalibrationMethod(rawValue: defaults.string(forKey: Keys.method) ?? "manual") ?? .manual
        let date = defaults.object(forKey: Keys.date) as? Date
        return CalibrationState(status: .calibrated, offsetDb: offset, method: method, calibratedAt: date)
    }

    func setOffset(_ offset: Double, method: CalibrationMethod) {
        defaults.set(offset, forKey: Keys.offset)
        defaults.set(method.rawValue, forKey: Keys.method)
        defaults.set(Date(), forKey: Keys.date)
    }

    func clear() {
        defaults.removeObject(forKey: Keys.offset)
        defaults.set(CalibrationMethod.cleared.rawValue, forKey: Keys.method)
    }

    func apply(raw: Double) -> Double {
        guard let offset = current().offsetDb else { return raw }
        return raw + offset
    }
}
