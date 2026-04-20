import Foundation
import SwiftData

@MainActor
final class MonitorSessionService {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let identityStore: IdentityStore
    private let appVersion: String

    struct StartConfig {
        let plannedEndAt: Date
        let thresholds: ThresholdConfig
        let preBufferSeconds: Double
        let tailBufferSeconds: Double
        let calibration: CalibrationState
    }

    init(context: ModelContext, signingKey: SigningKey, identityStore: IdentityStore, appVersion: String) {
        self.context = context
        self.signingKey = signingKey
        self.identityStore = identityStore
        self.appVersion = appVersion
    }

    func startSession(config: StartConfig) throws -> MonitorSession {
        let session = MonitorSession(
            startedAt: Date(),
            plannedEndAt: config.plannedEndAt,
            daytimeThresholdDb: config.thresholds.daytimeDb,
            quietHoursThresholdDb: config.thresholds.quietHoursDb,
            quietHoursStartMinutesFromMidnight: config.thresholds.quietHours.startMinutesFromMidnight,
            quietHoursEndMinutesFromMidnight: config.thresholds.quietHours.endMinutesFromMidnight,
            preBufferSeconds: config.preBufferSeconds,
            tailBufferSeconds: config.tailBufferSeconds,
            calibrationOffsetAtStart: config.calibration.offsetDb,
            calibrationStatusAtStart: config.calibration.status.rawValue
        )
        let name = identityStore.current()?.displayName ?? "Unknown"
        try MonitorSessionSigner.sign(
            session: session, signingKey: signingKey,
            displayName: name, appVersion: appVersion
        )
        context.insert(session)
        try context.save()
        return session
    }

    func finalizeSession(_ session: MonitorSession, endReason: MonitorSessionEndReason) throws {
        session.endedAt = Date()
        session.endReason = endReason
        try context.save()
    }

    func recoverCrashedSessions() throws -> [MonitorSession] {
        let all = try context.fetch(FetchDescriptor<MonitorSession>())
        let inProgress = all.filter { $0.endReason == .inProgress }
        for session in inProgress {
            session.endedAt = Date()
            session.endReason = .crashed
        }
        if !inProgress.isEmpty { try context.save() }
        return inProgress
    }
}
