import Foundation

enum MonitorState: String, Equatable {
    case idle
    case arming
    case triggered
    case cooldown
}

struct MonitorDecision: Equatable {
    enum Kind: Equatable {
        case none
        case startTrigger(sustainedMs: Int)
        case tailExtended
        case finishEvent
        case armingCancelled
    }
    let kind: Kind
}

final class MonitorStateMachine {
    let armingMs: Int
    let tailSeconds: Double
    let cooldownSeconds: Double

    private(set) var state: MonitorState = .idle
    private var armingStartedAt: Date?
    private var lastAboveThresholdAt: Date?
    private var cooldownStartedAt: Date?

    init(armingMs: Int = 500, tailSeconds: Double = 20.0, cooldownSeconds: Double = 3.0) {
        self.armingMs = armingMs
        self.tailSeconds = tailSeconds
        self.cooldownSeconds = cooldownSeconds
    }

    func ingest(dB: Double, threshold: Double, now: Date) -> MonitorDecision {
        let above = dB >= threshold

        switch state {
        case .idle:
            if above {
                state = .arming
                armingStartedAt = now
            }
            return MonitorDecision(kind: .none)

        case .arming:
            if !above {
                state = .idle
                armingStartedAt = nil
                return MonitorDecision(kind: .armingCancelled)
            }
            let elapsedMs = Int((now.timeIntervalSince(armingStartedAt ?? now)) * 1000)
            if elapsedMs >= armingMs {
                state = .triggered
                lastAboveThresholdAt = now
                armingStartedAt = nil
                return MonitorDecision(kind: .startTrigger(sustainedMs: elapsedMs))
            }
            return MonitorDecision(kind: .none)

        case .triggered:
            if above {
                lastAboveThresholdAt = now
                return MonitorDecision(kind: .tailExtended)
            }
            let since = now.timeIntervalSince(lastAboveThresholdAt ?? now)
            if since >= tailSeconds {
                state = .cooldown
                cooldownStartedAt = now
                lastAboveThresholdAt = nil
                return MonitorDecision(kind: .finishEvent)
            }
            return MonitorDecision(kind: .none)

        case .cooldown:
            let since = now.timeIntervalSince(cooldownStartedAt ?? now)
            if since >= cooldownSeconds {
                state = .idle
                cooldownStartedAt = nil
                return ingest(dB: dB, threshold: threshold, now: now)
            }
            return MonitorDecision(kind: .none)
        }
    }

    func reset() {
        state = .idle
        armingStartedAt = nil
        lastAboveThresholdAt = nil
        cooldownStartedAt = nil
    }
}
