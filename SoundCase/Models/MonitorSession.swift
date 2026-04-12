import Foundation
import SwiftData

enum MonitorSessionEndReason: String, Codable {
    case inProgress
    case userStopped
    case timer
    case hitCap
    case crashed
    case interrupted
}

@Model
final class MonitorSession {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var plannedEndAt: Date
    var endReasonRaw: String
    var daytimeThresholdDb: Double
    var quietHoursThresholdDb: Double
    var quietHoursStartMinutesFromMidnight: Int
    var quietHoursEndMinutesFromMidnight: Int
    var preBufferSeconds: Double
    var tailBufferSeconds: Double
    var calibrationOffsetAtStart: Double?
    var calibrationStatusAtStart: String
    var publicKeyFingerprintAtStart: Data
    var signatureDer: Data
    var canonicalBlobHash: Data
    var interruptionCount: Int
    var totalInterruptionSeconds: Double

    var endReason: MonitorSessionEndReason {
        get { MonitorSessionEndReason(rawValue: endReasonRaw) ?? .inProgress }
        set { endReasonRaw = newValue.rawValue }
    }

    init(
        startedAt: Date,
        plannedEndAt: Date,
        daytimeThresholdDb: Double,
        quietHoursThresholdDb: Double,
        quietHoursStartMinutesFromMidnight: Int,
        quietHoursEndMinutesFromMidnight: Int,
        preBufferSeconds: Double,
        tailBufferSeconds: Double,
        calibrationOffsetAtStart: Double?,
        calibrationStatusAtStart: String
    ) {
        self.id = UUID()
        self.startedAt = startedAt
        self.endedAt = nil
        self.plannedEndAt = plannedEndAt
        self.endReasonRaw = MonitorSessionEndReason.inProgress.rawValue
        self.daytimeThresholdDb = daytimeThresholdDb
        self.quietHoursThresholdDb = quietHoursThresholdDb
        self.quietHoursStartMinutesFromMidnight = quietHoursStartMinutesFromMidnight
        self.quietHoursEndMinutesFromMidnight = quietHoursEndMinutesFromMidnight
        self.preBufferSeconds = preBufferSeconds
        self.tailBufferSeconds = tailBufferSeconds
        self.calibrationOffsetAtStart = calibrationOffsetAtStart
        self.calibrationStatusAtStart = calibrationStatusAtStart
        self.publicKeyFingerprintAtStart = Data()
        self.signatureDer = Data()
        self.canonicalBlobHash = Data()
        self.interruptionCount = 0
        self.totalInterruptionSeconds = 0
    }
}

extension MonitorSession: Identifiable {}
