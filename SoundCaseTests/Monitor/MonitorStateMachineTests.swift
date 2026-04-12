import Testing
import Foundation
@testable import SoundCase

@Suite("MonitorStateMachine")
struct MonitorStateMachineTests {
    private func base() -> Date { Date(timeIntervalSinceReferenceDate: 0) }
    private func t(_ ms: Int, from base: Date) -> Date { base.addingTimeInterval(Double(ms) / 1000.0) }

    @Test("Single spike does not trigger (fails 500ms sustained)")
    func singleSpike() {
        let sm = MonitorStateMachine()
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        let decision = sm.ingest(dB: 40, threshold: 55, now: t(100, from: b))
        #expect(sm.state == .idle)
        #expect(decision.kind == .armingCancelled)
    }

    @Test("Sustained 500ms above threshold fires startTrigger")
    func sustainedFires() {
        let sm = MonitorStateMachine()
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(300, from: b))
        let d = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        #expect(sm.state == .triggered)
        if case .startTrigger = d.kind {} else { Issue.record("expected startTrigger, got \(d.kind)") }
    }

    @Test("Tail extends while readings above threshold arrive within tail window")
    func tailExtends() {
        let sm = MonitorStateMachine()
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        let d = sm.ingest(dB: 80, threshold: 55, now: t(5000, from: b))
        #expect(sm.state == .triggered)
        #expect(d.kind == .tailExtended)
    }

    @Test("Event finishes when tail window elapses with no above-threshold readings")
    func tailElapses() {
        let sm = MonitorStateMachine(tailSeconds: 2.0)
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        _ = sm.ingest(dB: 40, threshold: 55, now: t(1000, from: b))
        let d = sm.ingest(dB: 40, threshold: 55, now: t(3000, from: b))
        #expect(d.kind == .finishEvent)
        #expect(sm.state == .cooldown)
    }

    @Test("Cooldown ignores new above-threshold readings for 3 seconds")
    func cooldownIgnores() {
        let sm = MonitorStateMachine(tailSeconds: 2.0, cooldownSeconds: 3.0)
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        _ = sm.ingest(dB: 40, threshold: 55, now: t(3000, from: b))
        let d = sm.ingest(dB: 80, threshold: 55, now: t(4000, from: b))
        #expect(d.kind == .none)
        #expect(sm.state == .cooldown)
    }

    @Test("After cooldown returns to idle and can re-arm")
    func cooldownExpires() {
        let sm = MonitorStateMachine(tailSeconds: 2.0, cooldownSeconds: 3.0)
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        _ = sm.ingest(dB: 40, threshold: 55, now: t(3000, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(7000, from: b))
        #expect(sm.state == .arming)
    }
}
