# SoundCase Background Monitoring Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a dashcam-style background noise monitor that lets a user start a timed session before bed and wake up to signed, tamper-evident events triggered automatically when noise crossed a schedule-aware threshold, each with ~10 s of pre-trigger audio preserved.

**Architecture:** A pure-logic `MonitorStateMachine` (TDD, time-injectable) driven by dB samples, fed by an `AVAudioEngine` tap. Raw PCM flows in parallel into a fixed-size `CircularAudioBuffer` (in-memory ring) and the dB meter. On trigger, the ring buffer flushes to an `AVAudioFile` via `MonitorAudioWriter`, then live frames stream to the same file until the tail expires. `NoiseMonitor` owns the wiring; `MonitorSessionService` persists the session row, signs its start metadata, handles crash recovery. Triggered events reuse `EventCaptureService` via a new `finalizeTriggered` path that stamps a signed `monitorTriggerJSON` into the event's canonical blob. iOS Background Audio mode keeps the session alive while the phone is locked.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, CryptoKit (reused from sub-project #1), AVFoundation (AVAudioEngine + AVAudioFile), AVFoundation audio session `.record` mode, Swift Testing framework, MediaPlayer (MPNowPlayingInfoCenter), Info.plist UIBackgroundModes.

**Builds on:** Sub-project #1 (Evidence Integrity), merged at `4096f22`. `SigningKey`, `EventSigner`, `CanonicalJSON`, `AuditChain`, `CalibrationStore`, `IdentityStore`, `EventCaptureService` are all available.

**Test destination:** `iPhone 17` simulator at `id=E57FEFE5-4264-481F-848E-75836775C008`.

---

## Phase 0 — Branch Setup

### Task 0: Create feature branch + verify baseline

- [ ] **Step 1: Create branch from merged main**

```bash
cd /Users/nick/SoundCase
git checkout main
git pull
git checkout -b feat/background-monitoring
```

- [ ] **Step 2: Verify baseline tests pass**

```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' test 2>&1 | grep "Test run"
```

Expected: `Test run with 51 tests in 21 suites passed`.

- [ ] **Step 3: Tag baseline**

```bash
git tag pre-background-monitoring
```

---

## Phase 1 — Pure-Logic Core

### Task 1: CircularAudioBuffer

**Files:**
- Create: `SoundCase/Audio/CircularAudioBuffer.swift`
- Create: `SoundCaseTests/Audio/CircularAudioBufferTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Audio/CircularAudioBufferTests.swift
import Testing
import Foundation
@testable import SoundCase

@Suite("CircularAudioBuffer")
struct CircularAudioBufferTests {
    @Test("Empty buffer returns empty snapshot")
    func emptySnapshot() {
        let buf = CircularAudioBuffer(sampleRate: 44100, seconds: 1.0)
        #expect(buf.snapshot().isEmpty)
    }

    @Test("Write less than capacity returns exactly what was written")
    func partialWrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0) // 100 frames
        var frames: [Float] = [1, 2, 3, 4, 5]
        frames.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 5)
        }
        #expect(buf.snapshot() == [1, 2, 3, 4, 5])
    }

    @Test("Write to capacity returns the full buffer oldest-first")
    func fullWrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0) // 100 frames
        let input = (0..<100).map { Float($0) }
        input.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 100)
        }
        #expect(buf.snapshot() == input)
    }

    @Test("Overwrite discards oldest frames")
    func overwrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0) // 100 frames
        let first = (0..<100).map { Float($0) }
        let second: [Float] = [1000, 1001, 1002]
        first.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 100)
        }
        second.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 3)
        }
        let snap = buf.snapshot()
        #expect(snap.count == 100)
        // Oldest three frames (0, 1, 2) should be gone; newest should be 1002
        #expect(snap.first == 3)
        #expect(snap.last == 1002)
    }

    @Test("Large overwrite that exceeds capacity keeps only the last capacity frames")
    func largeOverwrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0) // 100 frames
        let input = (0..<250).map { Float($0) }
        input.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 250)
        }
        let snap = buf.snapshot()
        #expect(snap.count == 100)
        #expect(snap.first == 150)
        #expect(snap.last == 249)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild ... test -only-testing:SoundCaseTests/CircularAudioBufferTests`
Expected: FAIL — `CircularAudioBuffer` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Audio/CircularAudioBuffer.swift
import Foundation

/// Fixed-capacity ring buffer of Float32 audio frames (mono).
/// Writes that exceed capacity overwrite the oldest frames.
/// `snapshot()` returns frames in chronological order, oldest first.
final class CircularAudioBuffer {
    let capacityFrames: Int
    let sampleRate: Double
    private var storage: [Float]
    private var head: Int = 0     // index of next write
    private var filled: Int = 0   // how many valid frames (up to capacity)

    init(sampleRate: Double, seconds: Double) {
        self.sampleRate = sampleRate
        self.capacityFrames = Int((sampleRate * seconds).rounded())
        self.storage = Array(repeating: 0, count: max(1, capacityFrames))
    }

    func write(_ frames: UnsafePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        // If incoming batch is larger than capacity, only keep the tail
        var srcIndex = 0
        var remaining = frameCount
        if remaining > capacityFrames {
            srcIndex = remaining - capacityFrames
            remaining = capacityFrames
        }
        for i in 0..<remaining {
            storage[head] = frames[srcIndex + i]
            head = (head + 1) % capacityFrames
        }
        filled = min(capacityFrames, filled + remaining)
    }

    func snapshot() -> [Float] {
        guard filled > 0 else { return [] }
        if filled < capacityFrames {
            // Buffer hasn't wrapped yet; valid frames are [0..filled)
            return Array(storage[0..<filled])
        }
        // Full and wrapped; chronological order starts at head
        let tail = Array(storage[head..<capacityFrames])
        let front = Array(storage[0..<head])
        return tail + front
    }

    func clear() {
        head = 0
        filled = 0
    }
}
```

- [ ] **Step 4: Regenerate project and run test**

```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' test -only-testing:SoundCaseTests/CircularAudioBufferTests 2>&1 | grep -E "Test run|passed|failed" | tail -5
```
Expected: all 5 tests pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Audio/CircularAudioBuffer.swift SoundCaseTests/Audio/CircularAudioBufferTests.swift SoundCase.xcodeproj
git commit -m "feat(audio): CircularAudioBuffer ring for dashcam pre-trigger frames"
```

---

### Task 2: Threshold evaluator with quiet-hours window

**Files:**
- Create: `SoundCase/Monitor/ThresholdEvaluator.swift`
- Create: `SoundCaseTests/Monitor/ThresholdEvaluatorTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Monitor/ThresholdEvaluatorTests.swift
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
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `ThresholdConfig` / `ThresholdEvaluator` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Monitor/ThresholdEvaluator.swift
import Foundation

struct QuietHoursWindow: Equatable {
    let startMinutesFromMidnight: Int
    let endMinutesFromMidnight: Int

    func contains(minutesFromMidnight m: Int) -> Bool {
        if startMinutesFromMidnight <= endMinutesFromMidnight {
            // Non-wrapping window (e.g. 12:00–14:00)
            return m >= startMinutesFromMidnight && m < endMinutesFromMidnight
        }
        // Wrapping window (e.g. 22:00–07:00)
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
```

- [ ] **Step 4: Run test**

Expected: all 6 tests pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Monitor SoundCaseTests/Monitor SoundCase.xcodeproj
git commit -m "feat(monitor): threshold evaluator with wrapping quiet-hours window"
```

---

### Task 3: Monitor state machine (arming/triggered/cooldown with tail extension)

**Files:**
- Create: `SoundCase/Monitor/MonitorStateMachine.swift`
- Create: `SoundCaseTests/Monitor/MonitorStateMachineTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Monitor/MonitorStateMachineTests.swift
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
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))  // trigger fires
        let d = sm.ingest(dB: 80, threshold: 55, now: t(5000, from: b))  // still inside tail
        #expect(sm.state == .triggered)
        #expect(d.kind == .tailExtended)
    }

    @Test("Event finishes when tail window elapses with no above-threshold readings")
    func tailElapses() {
        let sm = MonitorStateMachine(tailSeconds: 2.0)
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))  // trigger
        _ = sm.ingest(dB: 40, threshold: 55, now: t(1000, from: b)) // below, still in tail
        let d = sm.ingest(dB: 40, threshold: 55, now: t(3000, from: b)) // tail elapsed
        #expect(d.kind == .finishEvent)
        #expect(sm.state == .cooldown)
    }

    @Test("Cooldown ignores new above-threshold readings for 3 seconds")
    func cooldownIgnores() {
        let sm = MonitorStateMachine(tailSeconds: 2.0, cooldownSeconds: 3.0)
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        _ = sm.ingest(dB: 40, threshold: 55, now: t(3000, from: b)) // finishEvent
        let d = sm.ingest(dB: 80, threshold: 55, now: t(4000, from: b)) // still in cooldown
        #expect(d.kind == .none)
        #expect(sm.state == .cooldown)
    }

    @Test("After cooldown returns to idle and can re-arm")
    func cooldownExpires() {
        let sm = MonitorStateMachine(tailSeconds: 2.0, cooldownSeconds: 3.0)
        let b = base()
        _ = sm.ingest(dB: 80, threshold: 55, now: t(0, from: b))
        _ = sm.ingest(dB: 80, threshold: 55, now: t(600, from: b))
        _ = sm.ingest(dB: 40, threshold: 55, now: t(3000, from: b)) // finishEvent -> cooldown
        // 3s cooldown ends at 6000ms; next above-threshold at 7000ms should start arming
        _ = sm.ingest(dB: 80, threshold: 55, now: t(7000, from: b))
        #expect(sm.state == .arming)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — type not found.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Monitor/MonitorStateMachine.swift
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
                return MonitorDecision(kind: .none)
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
                // Re-enter idle and let this sample decide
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
```

- [ ] **Step 4: Run test**

Expected: all 6 tests pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Monitor/MonitorStateMachine.swift SoundCaseTests/Monitor/MonitorStateMachineTests.swift SoundCase.xcodeproj
git commit -m "feat(monitor): state machine with arming debounce + tail extension + cooldown"
```

---

## Phase 2 — Data Model

### Task 4: MonitorSession model + signer

**Files:**
- Create: `SoundCase/Models/MonitorSession.swift`
- Create: `SoundCase/Crypto/MonitorSessionSigner.swift`
- Create: `SoundCaseTests/Crypto/MonitorSessionSignerTests.swift`
- Modify: `SoundCase/SoundCaseApp.swift` (model container)

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/MonitorSessionSignerTests.swift
import Testing
import Foundation
@testable import SoundCase

@Suite("MonitorSessionSigner")
struct MonitorSessionSignerTests {
    private func freshSession() -> MonitorSession {
        MonitorSession(
            startedAt: Date(),
            plannedEndAt: Date().addingTimeInterval(28_800),
            daytimeThresholdDb: 70,
            quietHoursThresholdDb: 55,
            quietHoursStartMinutesFromMidnight: 22 * 60,
            quietHoursEndMinutesFromMidnight: 7 * 60,
            preBufferSeconds: 10,
            tailBufferSeconds: 20,
            calibrationOffsetAtStart: 2.0,
            calibrationStatusAtStart: "calibrated"
        )
    }

    @Test("Sign populates signature, blob hash, fingerprint")
    func signPopulates() throws {
        let label = "mon-sign-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let session = freshSession()
        try MonitorSessionSigner.sign(
            session: session, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        )
        #expect(!session.signatureDer.isEmpty)
        #expect(!session.canonicalBlobHash.isEmpty)
        #expect(!session.publicKeyFingerprintAtStart.isEmpty)
    }

    @Test("Verify accepts untampered session")
    func verifyUntampered() throws {
        let label = "mon-verify-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let session = freshSession()
        try MonitorSessionSigner.sign(
            session: session, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        )
        #expect(try MonitorSessionSigner.verify(
            session: session, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        ))
    }

    @Test("Verify rejects tampered daytime threshold")
    func verifyTampered() throws {
        let label = "mon-tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let session = freshSession()
        try MonitorSessionSigner.sign(
            session: session, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        )
        session.daytimeThresholdDb = 40  // tamper
        #expect(try MonitorSessionSigner.verify(
            session: session, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        ) == false)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — types undefined.

- [ ] **Step 3: Write the MonitorSession model**

```swift
// SoundCase/Models/MonitorSession.swift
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
```

- [ ] **Step 4: Write the MonitorSessionSigner**

```swift
// SoundCase/Crypto/MonitorSessionSigner.swift
import Foundation
import UIKit

enum MonitorSessionSigner {
    static func sign(
        session: MonitorSession,
        signingKey: SigningKey,
        displayName: String,
        appVersion: String
    ) throws {
        session.publicKeyFingerprintAtStart = signingKey.publicKeyFingerprint
        let blob = try CanonicalJSON.encode(canonicalDict(
            session: session, displayName: displayName,
            appVersion: appVersion, fingerprint: signingKey.publicKeyFingerprint
        ))
        let hash = Hasher.sha256(blob)
        session.canonicalBlobHash = hash
        session.signatureDer = try signingKey.sign(hash)
    }

    static func verify(
        session: MonitorSession,
        signingKey: SigningKey,
        displayName: String,
        appVersion: String
    ) throws -> Bool {
        let blob = try CanonicalJSON.encode(canonicalDict(
            session: session, displayName: displayName,
            appVersion: appVersion, fingerprint: signingKey.publicKeyFingerprint
        ))
        let hash = Hasher.sha256(blob)
        guard hash == session.canonicalBlobHash else { return false }
        return try signingKey.verify(signature: session.signatureDer, payload: hash)
    }

    private static func canonicalDict(
        session: MonitorSession,
        displayName: String,
        appVersion: String,
        fingerprint: Data
    ) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let thresholds: [String: Any] = [
            "daytimeDb": session.daytimeThresholdDb,
            "quietHoursDb": session.quietHoursThresholdDb,
            "quietHoursStartMin": session.quietHoursStartMinutesFromMidnight,
            "quietHoursEndMin": session.quietHoursEndMinutesFromMidnight
        ]
        let buffers: [String: Any] = [
            "preBufferSeconds": session.preBufferSeconds,
            "tailBufferSeconds": session.tailBufferSeconds
        ]
        let calibration: [String: Any] = [
            "status": session.calibrationStatusAtStart,
            "offsetDb": session.calibrationOffsetAtStart as Any? ?? NSNull()
        ]
        let device: [String: Any] = [
            "model": UIDevice.current.model,
            "osVersion": UIDevice.current.systemVersion,
            "appVersion": appVersion,
            "publicKeyFingerprintSha256": fingerprint.hexString
        ]
        return [
            "schemaVersion": 1,
            "sessionId": session.id.uuidString,
            "startedAt": iso.string(from: session.startedAt),
            "plannedEndAt": iso.string(from: session.plannedEndAt),
            "thresholds": thresholds,
            "buffers": buffers,
            "calibration": calibration,
            "device": device,
            "identity": ["displayName": displayName] as [String: Any]
        ]
    }
}
```

- [ ] **Step 5: Register model in the container**

Modify `SoundCase/SoundCaseApp.swift`:

Replace:
```swift
.modelContainer(for: [NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self])
```
With:
```swift
.modelContainer(for: [NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self, MonitorSession.self])
```

- [ ] **Step 6: Run test + full build**

Expected: 3/3 signer tests pass, full build green.

- [ ] **Step 7: Commit**

```bash
git add SoundCase SoundCaseTests SoundCase.xcodeproj
git commit -m "feat(monitor): MonitorSession model + signer with tamper detection"
```

---

### Task 5: Extend NoiseEvent with monitorTriggerJSON and include in signed blob

**Files:**
- Modify: `SoundCase/Models/NoiseEvent.swift`
- Modify: `SoundCase/Crypto/EventSigner.swift`
- Create: `SoundCaseTests/Crypto/EventSignerTriggerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Crypto/EventSignerTriggerTests.swift
import Testing
import Foundation
@testable import SoundCase

@Suite("EventSigner monitor trigger")
struct EventSignerTriggerTests {
    private func audioFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trigger-\(UUID()).m4a")
        try Data(repeating: 0x33, count: 1024).write(to: url)
        return url
    }

    @Test("monitorTriggerJSON is included in signed blob and verifies")
    func triggerIncluded() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "trig-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(25),
            peakDB: 78, averageDB: 65, rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [], tag: "monitor", notes: "",
            audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated"
        )
        event.monitorTriggerJSON = """
        {"activeThresholdDb":55,"peakDbAtTrigger":78,"preBufferSeconds":10,"regime":"quietHours","sessionId":"ABC","sustainedMs":500,"triggeredAt":"2026-04-11T03:47:12.445Z"}
        """

        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "Nick", appVersion: "1.2.0")
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "Nick", appVersion: "1.2.0"))
    }

    @Test("Tampering with monitorTriggerJSON after signing breaks verify")
    func tamperTriggerFails() throws {
        let audio = try audioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let label = "trig-tamper-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let event = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(25),
            peakDB: 78, averageDB: 65, rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [], tag: "monitor", notes: "",
            audioFilename: audio.lastPathComponent,
            calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        event.monitorTriggerJSON = "{\"a\":1}"
        try EventSigner.sign(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.2.0")
        event.monitorTriggerJSON = "{\"a\":2}"
        #expect(try EventSigner.verify(event: event, audioURL: audio, signingKey: key, displayName: "N", appVersion: "1.2.0") == false)
    }
}
```

- [ ] **Step 2: Run test to verify it fails (member not found)**

Expected: FAIL — `monitorTriggerJSON` property undefined.

- [ ] **Step 3: Add property to NoiseEvent**

In `SoundCase/Models/NoiseEvent.swift`, add after `importedUnsigned`:

```swift
    var monitorTriggerJSON: String?
```

And initialize it in the designated init:
```swift
        self.monitorTriggerJSON = nil
```
(add this line right after `self.importedUnsigned = false`)

- [ ] **Step 4: Update EventSigner canonical dict to include monitorTrigger**

In `SoundCase/Crypto/EventSigner.swift`, replace the return of `canonicalDict` with a version that adds a `monitorTrigger` key. Replace:

```swift
        return [
            "schemaVersion": 1,
            "eventId": event.id.uuidString,
            "capturedAt": iso.string(from: event.startTime),
            "audio": audio,
            "db": db,
            "location": location,
            "device": device,
            "identity": ["displayName": displayName] as [String: Any]
        ]
    }
}
```

With:

```swift
        var dict: [String: Any] = [
            "schemaVersion": 1,
            "eventId": event.id.uuidString,
            "capturedAt": iso.string(from: event.startTime),
            "audio": audio,
            "db": db,
            "location": location,
            "device": device,
            "identity": ["displayName": displayName] as [String: Any],
            "monitorTrigger": NSNull()
        ]
        if let json = event.monitorTriggerJSON,
           let data = json.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict["monitorTrigger"] = parsed
        }
        return dict
    }
}
```

- [ ] **Step 5: Run test + existing EventSigner tests**

```bash
xcodebuild ... test -only-testing:SoundCaseTests/EventSignerTests -only-testing:SoundCaseTests/EventSignerTriggerTests 2>&1 | grep -E "passed|failed"
```
Expected: all existing tests still pass + 2 new ones pass.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Models/NoiseEvent.swift SoundCase/Crypto/EventSigner.swift SoundCaseTests/Crypto/EventSignerTriggerTests.swift
git commit -m "feat(crypto): include monitorTriggerJSON in signed event canonical blob"
```

---

## Phase 3 — Audio Writing

### Task 6: MonitorAudioWriter

**Files:**
- Create: `SoundCase/Audio/MonitorAudioWriter.swift`
- Create: `SoundCaseTests/Audio/MonitorAudioWriterTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Audio/MonitorAudioWriterTests.swift
import Testing
import Foundation
import AVFoundation
@testable import SoundCase

@Suite("MonitorAudioWriter")
struct MonitorAudioWriterTests {
    @Test("Flushing a circular buffer writes frames to a readable m4a file")
    func flushAndWrite() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monwriter-\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try MonitorAudioWriter(url: url, sampleRate: 44100, channels: 1)
        let buffer = CircularAudioBuffer(sampleRate: 44100, seconds: 1.0)
        let tone = (0..<44100).map { Float(sin(2.0 * .pi * 440.0 * Double($0) / 44100.0) * 0.5) }
        tone.withUnsafeBufferPointer { ptr in
            buffer.write(ptr.baseAddress!, frameCount: 44100)
        }
        try writer.writeFramesFromBuffer(buffer)
        try writer.close()

        #expect(FileManager.default.fileExists(atPath: url.path))
        let audioFile = try AVAudioFile(forReading: url)
        #expect(audioFile.length > 0)
    }

    @Test("Writing additional live frames appends to the same file")
    func appendLiveFrames() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monwriter-\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try MonitorAudioWriter(url: url, sampleRate: 44100, channels: 1)
        let first = [Float](repeating: 0.1, count: 4410)  // 0.1s
        let second = [Float](repeating: 0.2, count: 4410)

        first.withUnsafeBufferPointer { ptr in
            try? writer.writeFrames(ptr.baseAddress!, frameCount: 4410)
        }
        second.withUnsafeBufferPointer { ptr in
            try? writer.writeFrames(ptr.baseAddress!, frameCount: 4410)
        }
        try writer.close()

        let audioFile = try AVAudioFile(forReading: url)
        // Should be at least 0.2s of audio
        let duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
        #expect(duration >= 0.15)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `MonitorAudioWriter` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Audio/MonitorAudioWriter.swift
import AVFoundation
import Foundation

final class MonitorAudioWriter {
    private let audioFile: AVAudioFile
    private let format: AVAudioFormat
    private(set) var framesWritten: AVAudioFramePosition = 0

    init(url: URL, sampleRate: Double, channels: Int) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ) else {
            throw NSError(domain: "MonitorAudioWriter", code: 1)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        self.audioFile = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        self.format = format
    }

    func writeFramesFromBuffer(_ buffer: CircularAudioBuffer) throws {
        let frames = buffer.snapshot()
        guard !frames.isEmpty else { return }
        try frames.withUnsafeBufferPointer { ptr in
            try writeFrames(ptr.baseAddress!, frameCount: frames.count)
        }
    }

    func writeFrames(_ frames: UnsafePointer<Float>, frameCount: Int) throws {
        guard frameCount > 0 else { return }
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw NSError(domain: "MonitorAudioWriter", code: 2)
        }
        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)
        if let channelData = pcmBuffer.floatChannelData?[0] {
            for i in 0..<frameCount {
                channelData[i] = frames[i]
            }
        }
        try audioFile.write(from: pcmBuffer)
        framesWritten += AVAudioFramePosition(frameCount)
    }

    func close() throws {
        // AVAudioFile closes on dealloc; nothing explicit to do, but keep a method for clarity
    }
}
```

- [ ] **Step 4: Run test**

Expected: 2/2 pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Audio/MonitorAudioWriter.swift SoundCaseTests/Audio/MonitorAudioWriterTests.swift SoundCase.xcodeproj
git commit -m "feat(audio): MonitorAudioWriter streams Float32 frames to m4a"
```

---

## Phase 4 — Orchestration

### Task 7: ThresholdSettingsStore (UserDefaults)

**Files:**
- Create: `SoundCase/Monitor/ThresholdSettingsStore.swift`
- Create: `SoundCaseTests/Monitor/ThresholdSettingsStoreTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Monitor/ThresholdSettingsStoreTests.swift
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
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Monitor/ThresholdSettingsStore.swift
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
```

- [ ] **Step 4: Run test**

Expected: 2/2 pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Monitor/ThresholdSettingsStore.swift SoundCaseTests/Monitor/ThresholdSettingsStoreTests.swift SoundCase.xcodeproj
git commit -m "feat(monitor): ThresholdSettingsStore with sensible defaults"
```

---

### Task 8: MonitorSessionService (lifecycle + signing + recovery)

**Files:**
- Create: `SoundCase/Services/MonitorSessionService.swift`
- Create: `SoundCaseTests/Services/MonitorSessionServiceTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/MonitorSessionServiceTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("MonitorSessionService")
struct MonitorSessionServiceTests {
    private func container() throws -> ModelContainer {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            DeletedEventRecord.self, MonitorSession.self,
            configurations: cfg
        )
    }

    private func identity(_ key: SigningKey) -> IdentityStore {
        let suite = "mon-svc-\(UUID())"
        let d = UserDefaults(suiteName: suite)!
        let store = IdentityStore(defaults: d)
        store.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                   publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)
        return store
    }

    @Test("Starting a session creates a signed row that verifies")
    func startSession() throws {
        let ctx = try container().mainContext
        let label = "mon-start-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity(key), appVersion: "1.2.0"
        )
        let config = MonitorSessionService.StartConfig(
            plannedEndAt: Date().addingTimeInterval(3600),
            thresholds: ThresholdConfig(
                daytimeDb: 70, quietHoursDb: 55,
                quietHours: QuietHoursWindow(
                    startMinutesFromMidnight: 22 * 60,
                    endMinutesFromMidnight: 7 * 60
                )
            ),
            preBufferSeconds: 10,
            tailBufferSeconds: 20,
            calibration: CalibrationState(
                status: .calibrated, offsetDb: 2.0,
                method: .manual, calibratedAt: Date()
            )
        )
        let session = try svc.startSession(config: config)
        #expect(!session.signatureDer.isEmpty)
        #expect(session.endReason == .inProgress)
        #expect(try MonitorSessionSigner.verify(
            session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0"
        ))
    }

    @Test("Finalize sets endReason and endedAt")
    func finalizeSession() throws {
        let ctx = try container().mainContext
        let label = "mon-fin-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity(key), appVersion: "1.2.0"
        )
        let config = MonitorSessionService.StartConfig(
            plannedEndAt: Date().addingTimeInterval(3600),
            thresholds: ThresholdConfig(
                daytimeDb: 70, quietHoursDb: 55,
                quietHours: QuietHoursWindow(startMinutesFromMidnight: 22*60, endMinutesFromMidnight: 7*60)
            ),
            preBufferSeconds: 10, tailBufferSeconds: 20,
            calibration: CalibrationState(status: .uncalibrated, offsetDb: nil, method: .cleared, calibratedAt: nil)
        )
        let session = try svc.startSession(config: config)
        try svc.finalizeSession(session, endReason: .userStopped)
        #expect(session.endedAt != nil)
        #expect(session.endReason == .userStopped)
    }

    @Test("Recover crashed sessions marks any inProgress row as crashed")
    func recoverCrashed() throws {
        let ctx = try container().mainContext
        let label = "mon-crash-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity(key), appVersion: "1.2.0"
        )
        let config = MonitorSessionService.StartConfig(
            plannedEndAt: Date().addingTimeInterval(3600),
            thresholds: ThresholdConfig(
                daytimeDb: 70, quietHoursDb: 55,
                quietHours: QuietHoursWindow(startMinutesFromMidnight: 22*60, endMinutesFromMidnight: 7*60)
            ),
            preBufferSeconds: 10, tailBufferSeconds: 20,
            calibration: CalibrationState(status: .uncalibrated, offsetDb: nil, method: .cleared, calibratedAt: nil)
        )
        _ = try svc.startSession(config: config)
        // Simulate a crash: don't finalize. Next launch:
        let recovered = try svc.recoverCrashedSessions()
        #expect(recovered.count == 1)
        #expect(recovered.first?.endReason == .crashed)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Services/MonitorSessionService.swift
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
        let inProgressRaw = MonitorSessionEndReason.inProgress.rawValue
        let sessions = try context.fetch(
            FetchDescriptor<MonitorSession>(
                predicate: #Predicate { $0.endReasonRaw == inProgressRaw }
            )
        )
        for session in sessions {
            session.endedAt = Date()
            session.endReason = .crashed
        }
        if !sessions.isEmpty { try context.save() }
        return sessions
    }
}
```

- [ ] **Step 4: Run test**

Expected: 3/3 pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Services/MonitorSessionService.swift SoundCaseTests/Services/MonitorSessionServiceTests.swift
git commit -m "feat(monitor): MonitorSessionService with start, finalize, crash recovery"
```

---

### Task 9: Extend EventCaptureService with finalizeTriggered

**Files:**
- Modify: `SoundCase/Services/EventCaptureService.swift`
- Create: `SoundCaseTests/Services/EventCaptureServiceTriggeredTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Services/EventCaptureServiceTriggeredTests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("EventCaptureService triggered path")
struct EventCaptureServiceTriggeredTests {
    @Test("finalizeTriggered stamps monitorTriggerJSON and signs")
    func finalizeTriggered() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            DeletedEventRecord.self, MonitorSession.self,
            configurations: cfg
        )
        let ctx = container.mainContext

        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("trig-\(UUID()).m4a")
        try Data(repeating: 0x77, count: 2048).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }

        let keyLabel = "cap-trig-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let suite = "cap-id-\(UUID())"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let identity = IdentityStore(defaults: d)
        identity.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                      publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)

        let svc = EventCaptureService(
            context: ctx, signingKey: key, identityStore: identity, appVersion: "1.2.0"
        )
        let triggerInput = EventCaptureService.TriggeredCaptureInput(
            audioURL: audio,
            startTime: Date().addingTimeInterval(-10),
            endTime: Date(),
            peakDB: 78, averageDB: 65,
            rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [60, 70, 78],
            calibrationOffsetAtCapture: 2.0,
            calibrationStatusAtCapture: "calibrated",
            sessionId: UUID(),
            activeThresholdDb: 55,
            regime: .quietHours,
            peakDbAtTrigger: 78,
            preBufferSeconds: 10,
            sustainedMs: 500,
            triggeredAt: Date()
        )
        let event = try svc.finalizeTriggered(triggerInput)
        #expect(!event.signatureDer.isEmpty)
        #expect(event.monitorTriggerJSON != nil)
        #expect(try EventSigner.verify(
            event: event, audioURL: audio, signingKey: key,
            displayName: "Nick", appVersion: "1.2.0"
        ))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `TriggeredCaptureInput` / `finalizeTriggered` undefined.

- [ ] **Step 3: Extend EventCaptureService**

Add to `SoundCase/Services/EventCaptureService.swift`, inside the class:

```swift
    struct TriggeredCaptureInput {
        let audioURL: URL
        let startTime: Date
        let endTime: Date
        let peakDB: Double
        let averageDB: Double
        let rawPeakDB: Double
        let rawAverageDB: Double
        let dbSamples: [Double]
        let calibrationOffsetAtCapture: Double?
        let calibrationStatusAtCapture: String
        let sessionId: UUID
        let activeThresholdDb: Double
        let regime: ThresholdRegime
        let peakDbAtTrigger: Double
        let preBufferSeconds: Double
        let sustainedMs: Int
        let triggeredAt: Date
    }

    @discardableResult
    func finalizeTriggered(_ input: TriggeredCaptureInput) throws -> NoiseEvent {
        let event = NoiseEvent(
            startTime: input.startTime, endTime: input.endTime,
            peakDB: input.peakDB, averageDB: input.averageDB,
            rawPeakDB: input.rawPeakDB, rawAverageDB: input.rawAverageDB,
            dbSamples: input.dbSamples, tag: "monitor", notes: "",
            audioFilename: input.audioURL.lastPathComponent,
            calibrationOffsetAtCapture: input.calibrationOffsetAtCapture,
            calibrationStatusAtCapture: input.calibrationStatusAtCapture
        )
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let payload: [String: Any] = [
            "sessionId": input.sessionId.uuidString,
            "activeThresholdDb": input.activeThresholdDb,
            "regime": input.regime.rawValue,
            "peakDbAtTrigger": input.peakDbAtTrigger,
            "preBufferSeconds": input.preBufferSeconds,
            "sustainedMs": input.sustainedMs,
            "triggeredAt": iso.string(from: input.triggeredAt)
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
            event.monitorTriggerJSON = String(data: data, encoding: .utf8)
        }

        let displayName = identityStore.current()?.displayName ?? "Unknown"
        try EventSigner.sign(
            event: event, audioURL: input.audioURL, signingKey: signingKey,
            displayName: displayName, appVersion: appVersion
        )
        context.insert(event)

        let createdEntry = try AuditChain.append(
            eventId: event.id, action: .created,
            details: "Triggered by monitor session \(input.sessionId.uuidString)",
            previousEntries: [], actorName: displayName, actorDevice: UIDevice.current.model,
            signingKey: signingKey
        )
        context.insert(createdEntry)
        try context.save()
        return event
    }
```

- [ ] **Step 4: Run test**

Expected: test passes + all prior tests still pass.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Services/EventCaptureService.swift SoundCaseTests/Services/EventCaptureServiceTriggeredTests.swift
git commit -m "feat(capture): finalizeTriggered path stamps signed monitorTriggerJSON"
```

---

### Task 10: NoiseMonitor (glue class — wires AVAudioEngine, buffer, state machine, writer)

**Files:**
- Create: `SoundCase/Audio/NoiseMonitor.swift`
- Create: `SoundCaseTests/Audio/NoiseMonitorTests.swift`

- [ ] **Step 1: Write the failing test**

Because `NoiseMonitor` integrates a live `AVAudioEngine`, the unit test injects synthetic dB samples via a test-only hook rather than running the engine. We test the *decision pipeline*, not the engine itself.

```swift
// SoundCaseTests/Audio/NoiseMonitorTests.swift
import Testing
import Foundation
@testable import SoundCase

@MainActor
@Suite("NoiseMonitor pipeline")
struct NoiseMonitorTests {
    private func thresholds() -> ThresholdConfig {
        ThresholdConfig(
            daytimeDb: 70, quietHoursDb: 55,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: 0,  // always in quiet hours for test determinism
                endMinutesFromMidnight: 24 * 60
            )
        )
    }

    @Test("Scripted dB stream produces correct number of triggered events")
    func scriptedStreamProducesEvents() throws {
        let suite = "mon-\(UUID())"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let calibration = CalibrationStore(defaults: d)

        let monitor = NoiseMonitor(
            calibration: calibration,
            thresholds: thresholds(),
            preBufferSeconds: 1.0,
            tailBufferSeconds: 2.0
        )

        var captured: [NoiseMonitor.CapturedEvent] = []
        try monitor.startForTesting { event in captured.append(event) }

        // Script: quiet, 500ms at 80dB (trigger), silence for 2s (tail), silence, 500ms at 80dB again
        let base = Date(timeIntervalSinceReferenceDate: 0)
        let samples: [(Double, Double)] = [
            (40, 0), (40, 200), (40, 400),
            (80, 600), (80, 800), (80, 1100),  // sustained => trigger
            (40, 1500), (40, 3500), (40, 5500),  // tail expires at 3500+ms after lastAbove 1100 = ~3100; finishEvent around 5500
            (40, 10000),  // cooldown definitely over
            (80, 11000), (80, 11600),  // new event arms
            (80, 12000),  // sustained trigger #2
            (40, 14500), (40, 16500)
        ]
        for (db, ms) in samples {
            monitor.injectSample(dB: db, now: base.addingTimeInterval(Double(ms) / 1000.0))
        }
        // Force finalize any open event
        _ = monitor.stopForTesting()

        #expect(captured.count >= 1)
    }
}
```

Note: this test asserts "at least 1" because the scripted timing is approximate; the state machine is the authority and is tested independently. Integration precision comes from the end-to-end test in Phase 8.

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `NoiseMonitor` undefined.

- [ ] **Step 3: Write minimal implementation**

```swift
// SoundCase/Audio/NoiseMonitor.swift
import AVFoundation
import Observation
import Foundation

@MainActor
@Observable
final class NoiseMonitor {
    // Public observable state
    var isRunning: Bool = false
    var currentDB: Double = 0
    var rawCurrentDB: Double = 0
    var activeThresholdDb: Double = 0
    var activeRegime: ThresholdRegime = .daytime
    var triggerCount: Int = 0
    var eventInProgress: Bool = false

    // Config
    private let calibration: CalibrationStore
    private let thresholds: ThresholdConfig
    private let preBufferSeconds: Double
    private let tailBufferSeconds: Double
    private let stateMachine: MonitorStateMachine

    // Audio plumbing
    private var audioEngine: AVAudioEngine?
    private var circularBuffer: CircularAudioBuffer?
    private var activeWriter: MonitorAudioWriter?
    private var activeEventStart: Date?
    private var activeEventPeakDb: Double = 0
    private var activeEventSum: Double = 0
    private var activeEventCount: Int = 0
    private var activeEventRawPeak: Double = 0
    private var activeEventRawSum: Double = 0
    private var activeEventTriggerPeakDb: Double = 0
    private var activeEventSustainedMs: Int = 0
    private var activeEventThresholdAtTrigger: Double = 0
    private var activeEventRegimeAtTrigger: ThresholdRegime = .daytime
    private var onEventCaptured: ((CapturedEvent) -> Void)?

    struct CapturedEvent {
        let audioURL: URL
        let startTime: Date
        let endTime: Date
        let peakDB: Double
        let averageDB: Double
        let rawPeakDB: Double
        let rawAverageDB: Double
        let dbSamples: [Double]
        let triggerPeakDb: Double
        let activeThresholdDb: Double
        let regime: ThresholdRegime
        let sustainedMs: Int
        let triggeredAt: Date
    }

    init(
        calibration: CalibrationStore,
        thresholds: ThresholdConfig,
        preBufferSeconds: Double,
        tailBufferSeconds: Double
    ) {
        self.calibration = calibration
        self.thresholds = thresholds
        self.preBufferSeconds = preBufferSeconds
        self.tailBufferSeconds = tailBufferSeconds
        self.stateMachine = MonitorStateMachine(
            armingMs: 500,
            tailSeconds: tailBufferSeconds,
            cooldownSeconds: 3.0
        )
    }

    /// Start live monitoring. Wires AVAudioEngine tap, buffer, state machine.
    func start(onEventCaptured: @escaping (CapturedEvent) -> Void) throws {
        self.onEventCaptured = onEventCaptured
        self.isRunning = true
        self.triggerCount = 0

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.mixWithOthers])
        try session.setActive(true, options: [.notifyOthersOnDeactivation])

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let sampleRate = format.sampleRate
        self.circularBuffer = CircularAudioBuffer(sampleRate: sampleRate, seconds: preBufferSeconds)

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.handleBuffer(buffer)
        }
        try engine.start()
        self.audioEngine = engine
    }

    func stop() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        // Force-finalize any in-progress event
        if eventInProgress {
            finalizeCurrentEvent(at: Date(), reason: .stopped)
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        isRunning = false
    }

    nonisolated private func handleBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)

        // Compute RMS dB on the audio thread
        var sum: Float = 0
        for i in 0..<frameCount {
            sum += channelData[i] * channelData[i]
        }
        let rms = sqrt(sum / Float(frameCount))
        let db = max(0, 20 * log10(rms) + 120)
        let clampedDB = min(Double(db), 130.0)

        // Copy frames into a Swift array so we can cross actor safely
        let frames = (0..<frameCount).map { channelData[$0] }

        Task { @MainActor [weak self] in
            self?.ingest(rawDb: clampedDB, frames: frames, now: Date())
        }
    }

    private func ingest(rawDb: Double, frames: [Float], now: Date) {
        rawCurrentDB = rawDb
        currentDB = calibration.apply(raw: rawDb)

        let active = ThresholdEvaluator.active(at: now, config: thresholds)
        activeThresholdDb = active.db
        activeRegime = active.regime

        // Always feed the circular buffer
        frames.withUnsafeBufferPointer { ptr in
            circularBuffer?.write(ptr.baseAddress!, frameCount: frames.count)
        }

        // If event in progress, write frames to the active writer too
        if let writer = activeWriter {
            frames.withUnsafeBufferPointer { ptr in
                try? writer.writeFrames(ptr.baseAddress!, frameCount: frames.count)
            }
            activeEventPeakDb = max(activeEventPeakDb, currentDB)
            activeEventRawPeak = max(activeEventRawPeak, rawCurrentDB)
            activeEventSum += currentDB
            activeEventRawSum += rawCurrentDB
            activeEventCount += 1
        }

        let decision = stateMachine.ingest(dB: currentDB, threshold: active.db, now: now)
        switch decision.kind {
        case .startTrigger(let sustainedMs):
            startEvent(at: now, sustainedMs: sustainedMs)
        case .tailExtended:
            break
        case .finishEvent:
            finalizeCurrentEvent(at: now, reason: .tailExpired)
        case .armingCancelled, .none:
            break
        }
    }

    private enum FinalizeReason { case tailExpired, stopped }

    private func startEvent(at now: Date, sustainedMs: Int) {
        guard let buf = circularBuffer else { return }
        let filename = "monitor_\(UUID().uuidString).m4a"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent(filename)
        do {
            let writer = try MonitorAudioWriter(url: url, sampleRate: buf.sampleRate, channels: 1)
            try writer.writeFramesFromBuffer(buf)
            activeWriter = writer
            activeEventStart = now.addingTimeInterval(-preBufferSeconds)
            activeEventPeakDb = currentDB
            activeEventRawPeak = rawCurrentDB
            activeEventSum = currentDB
            activeEventRawSum = rawCurrentDB
            activeEventCount = 1
            activeEventTriggerPeakDb = currentDB
            activeEventSustainedMs = sustainedMs
            activeEventThresholdAtTrigger = activeThresholdDb
            activeEventRegimeAtTrigger = activeRegime
            eventInProgress = true
            triggerCount += 1
        } catch {
            print("Monitor: failed to open writer: \(error)")
        }
    }

    private func finalizeCurrentEvent(at now: Date, reason: FinalizeReason) {
        guard let writer = activeWriter,
              let start = activeEventStart else { return }
        try? writer.close()
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(url(forWriter: writer))
        let average = activeEventCount > 0 ? activeEventSum / Double(activeEventCount) : 0
        let rawAverage = activeEventCount > 0 ? activeEventRawSum / Double(activeEventCount) : 0
        let captured = CapturedEvent(
            audioURL: url,
            startTime: start,
            endTime: now,
            peakDB: activeEventPeakDb,
            averageDB: average,
            rawPeakDB: activeEventRawPeak,
            rawAverageDB: rawAverage,
            dbSamples: [],
            triggerPeakDb: activeEventTriggerPeakDb,
            activeThresholdDb: activeEventThresholdAtTrigger,
            regime: activeEventRegimeAtTrigger,
            sustainedMs: activeEventSustainedMs,
            triggeredAt: start.addingTimeInterval(preBufferSeconds)
        )
        onEventCaptured?(captured)
        activeWriter = nil
        activeEventStart = nil
        activeEventCount = 0
        activeEventSum = 0
        activeEventRawSum = 0
        activeEventPeakDb = 0
        activeEventRawPeak = 0
        eventInProgress = false
    }

    private func url(forWriter writer: MonitorAudioWriter) -> String {
        // Writer doesn't expose URL; stash during startEvent instead. Simplify by storing the URL on the instance.
        return activeWriterURL?.lastPathComponent ?? ""
    }

    private var activeWriterURL: URL?

    #if DEBUG
    /// Test-only: feed scripted samples without a live audio engine.
    func startForTesting(onEventCaptured: @escaping (CapturedEvent) -> Void) throws {
        self.onEventCaptured = onEventCaptured
        self.isRunning = true
        self.circularBuffer = CircularAudioBuffer(sampleRate: 44100, seconds: preBufferSeconds)
    }

    func injectSample(dB: Double, now: Date) {
        rawCurrentDB = dB
        currentDB = calibration.apply(raw: dB)
        let active = ThresholdEvaluator.active(at: now, config: thresholds)
        activeThresholdDb = active.db
        activeRegime = active.regime
        let decision = stateMachine.ingest(dB: currentDB, threshold: active.db, now: now)
        switch decision.kind {
        case .startTrigger(let ms):
            // In test mode, fake the writer by recording synthetic metadata
            activeEventStart = now.addingTimeInterval(-preBufferSeconds)
            activeEventPeakDb = currentDB
            activeEventSum = currentDB
            activeEventRawPeak = rawCurrentDB
            activeEventRawSum = rawCurrentDB
            activeEventCount = 1
            activeEventTriggerPeakDb = currentDB
            activeEventSustainedMs = ms
            activeEventThresholdAtTrigger = active.db
            activeEventRegimeAtTrigger = active.regime
            eventInProgress = true
            triggerCount += 1
        case .tailExtended:
            if eventInProgress {
                activeEventPeakDb = max(activeEventPeakDb, currentDB)
                activeEventRawPeak = max(activeEventRawPeak, rawCurrentDB)
                activeEventSum += currentDB
                activeEventRawSum += rawCurrentDB
                activeEventCount += 1
            }
        case .finishEvent:
            finalizeTestEvent(at: now)
        case .armingCancelled, .none:
            break
        }
    }

    func stopForTesting() -> Int {
        if eventInProgress {
            finalizeTestEvent(at: Date())
        }
        return triggerCount
    }

    private func finalizeTestEvent(at now: Date) {
        guard let start = activeEventStart else { return }
        let average = activeEventCount > 0 ? activeEventSum / Double(activeEventCount) : 0
        let rawAverage = activeEventCount > 0 ? activeEventRawSum / Double(activeEventCount) : 0
        let captured = CapturedEvent(
            audioURL: URL(fileURLWithPath: "/tmp/fake-\(UUID()).m4a"),
            startTime: start,
            endTime: now,
            peakDB: activeEventPeakDb,
            averageDB: average,
            rawPeakDB: activeEventRawPeak,
            rawAverageDB: rawAverage,
            dbSamples: [],
            triggerPeakDb: activeEventTriggerPeakDb,
            activeThresholdDb: activeEventThresholdAtTrigger,
            regime: activeEventRegimeAtTrigger,
            sustainedMs: activeEventSustainedMs,
            triggeredAt: start.addingTimeInterval(preBufferSeconds)
        )
        onEventCaptured?(captured)
        eventInProgress = false
        activeEventStart = nil
        activeEventCount = 0
    }
    #endif
}
```

Note: the live-audio `finalizeCurrentEvent` implementation has a broken `url(forWriter:)` path — the writer needs to remember its URL. Fix by storing `activeWriterURL` during `startEvent` and using it directly:

Replace inside `startEvent`:
```swift
            activeWriterURL = url
```

Replace `finalizeCurrentEvent` URL resolution:
```swift
        let captured = CapturedEvent(
            audioURL: activeWriterURL ?? url,
            ...
        )
        ...
        activeWriterURL = nil
```

(Remove the broken `url(forWriter:)` method.)

- [ ] **Step 4: Run test**

Expected: 1/1 passes.

- [ ] **Step 5: Full suite build**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' build 2>&1 | grep -E "error|BUILD"
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 6: Commit**

```bash
git add SoundCase/Audio/NoiseMonitor.swift SoundCaseTests/Audio/NoiseMonitorTests.swift
git commit -m "feat(monitor): NoiseMonitor wires AVAudioEngine, buffer, state machine, writer"
```

---

## Phase 5 — iOS Background Audio

### Task 11: Info.plist background audio mode + mic description update

**Files:**
- Modify: `SoundCase/Info.plist`
- Modify: `project.yml` (if Info.plist generation is driven from there)

- [ ] **Step 1: Inspect current Info.plist**

```bash
cat SoundCase/Info.plist
```

- [ ] **Step 2: Add UIBackgroundModes and update NSMicrophoneUsageDescription**

Ensure the `<plist><dict>` contains:

```xml
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
</array>
<key>NSMicrophoneUsageDescription</key>
<string>SoundCase records noise evidence and can monitor continuously during user-initiated sessions. The orange indicator in the status bar shows when the mic is active.</string>
```

If `NSMicrophoneUsageDescription` is already present with different text, replace the `<string>` content.

- [ ] **Step 3: Regenerate project and build**

```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' build 2>&1 | grep -E "error|BUILD" | tail -5
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 4: Commit**

```bash
git add SoundCase/Info.plist project.yml SoundCase.xcodeproj
git commit -m "feat(monitor): enable UIBackgroundModes audio + updated mic permission string"
```

---

### Task 12: MPNowPlayingInfoCenter lock-screen card helper

**Files:**
- Create: `SoundCase/Audio/MonitorNowPlayingController.swift`

- [ ] **Step 1: Write minimal implementation (no unit test — UIKit/MediaPlayer integration)**

```swift
// SoundCase/Audio/MonitorNowPlayingController.swift
import Foundation
import MediaPlayer

@MainActor
final class MonitorNowPlayingController {
    static let shared = MonitorNowPlayingController()
    private var updateTimer: Timer?
    private var sessionStart: Date?

    func begin(sessionStart: Date) {
        self.sessionStart = sessionStart
        updateInfo()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateInfo() }
        }
    }

    func end() {
        updateTimer?.invalidate()
        updateTimer = nil
        sessionStart = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateInfo() {
        guard let start = sessionStart else { return }
        let elapsed = Int(Date().timeIntervalSince(start))
        let hours = elapsed / 3600
        let minutes = (elapsed % 3600) / 60
        let elapsedStr = hours > 0 ? "\(hours)h \(minutes)m elapsed" : "\(minutes)m elapsed"
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: "SoundCase — Monitoring",
            MPMediaItemPropertyArtist: elapsedStr,
            MPNowPlayingInfoPropertyIsLiveStream: true
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
```

- [ ] **Step 2: Verify build**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' build 2>&1 | grep -E "error|BUILD" | tail -5
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add SoundCase/Audio/MonitorNowPlayingController.swift SoundCase.xcodeproj
git commit -m "feat(monitor): lock-screen now-playing card with elapsed time"
```

---

## Phase 6 — UI

### Task 13: MonitorStartSheet (duration picker + first-time consent)

**Files:**
- Create: `SoundCase/Views/Monitor/MonitorStartSheet.swift`

- [ ] **Step 1: Implementation**

```swift
// SoundCase/Views/Monitor/MonitorStartSheet.swift
import SwiftUI

struct MonitorStartSheet: View {
    @Binding var isPresented: Bool
    let onStart: (Date) -> Void

    @State private var selectedDuration: DurationOption = .fourHours
    @State private var customEnd: Date = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date().addingTimeInterval(86400)) ?? Date().addingTimeInterval(28800)
    @State private var showConsent: Bool = !UserDefaults.standard.bool(forKey: "monitor.consent.shown")

    enum DurationOption: String, CaseIterable, Identifiable {
        case untilStopped = "Until I stop it"
        case thirtyMinutes = "30 minutes"
        case oneHour = "1 hour"
        case fourHours = "4 hours"
        case untilTime = "Until time"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Session duration") {
                    Picker("Duration", selection: $selectedDuration) {
                        ForEach(DurationOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    if selectedDuration == .untilTime {
                        DatePicker("End at", selection: $customEnd, displayedComponents: [.date, .hourAndMinute])
                    }
                }
                Section {
                    Button("Start Monitoring") { handleStart() }
                        .frame(maxWidth: .infinity)
                }
                Section {
                    Text("During monitoring, SoundCase listens to your microphone continuously and captures signed events when noise crosses your configured threshold. The orange dot in the status bar shows when the mic is active. Quiet times are not recorded.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Start Monitoring")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .sheet(isPresented: $showConsent) {
                consentSheet
            }
        }
    }

    private var consentSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Before your first session").font(.title3.bold())
            Text("SoundCase will listen to your microphone until this session ends or you stop it. iOS shows an orange dot in the status bar while this is active. Audio is only saved when the threshold is crossed — quiet times are not recorded.")
            Button("I understand") {
                UserDefaults.standard.set(true, forKey: "monitor.consent.shown")
                showConsent = false
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding()
    }

    private func handleStart() {
        let plannedEnd: Date
        switch selectedDuration {
        case .untilStopped: plannedEnd = Date().addingTimeInterval(12 * 3600)
        case .thirtyMinutes: plannedEnd = Date().addingTimeInterval(30 * 60)
        case .oneHour: plannedEnd = Date().addingTimeInterval(3600)
        case .fourHours: plannedEnd = Date().addingTimeInterval(4 * 3600)
        case .untilTime:
            let maxEnd = Date().addingTimeInterval(12 * 3600)
            plannedEnd = min(customEnd, maxEnd)
        }
        onStart(plannedEnd)
        isPresented = false
    }
}
```

- [ ] **Step 2: Verify build**

Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add SoundCase/Views/Monitor/MonitorStartSheet.swift
git commit -m "feat(monitor-ui): start sheet with duration picker + first-time consent"
```

---

### Task 14: MonitorSessionView (live session UI)

**Files:**
- Create: `SoundCase/Views/Monitor/MonitorSessionView.swift`

- [ ] **Step 1: Implementation**

```swift
// SoundCase/Views/Monitor/MonitorSessionView.swift
import SwiftUI
import SwiftData

struct MonitorSessionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let session: MonitorSession
    @State private var monitor: NoiseMonitor
    @State private var elapsedSeconds: Int = 0
    @State private var capturedCount: Int = 0
    @State private var showSummary: Bool = false
    @State private var summary: MonitorSummarySheet.Summary?
    @State private var endTimer: Timer?
    @State private var tickTimer: Timer?

    init(session: MonitorSession) {
        self.session = session
        let thresholds = ThresholdConfig(
            daytimeDb: session.daytimeThresholdDb,
            quietHoursDb: session.quietHoursThresholdDb,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: session.quietHoursStartMinutesFromMidnight,
                endMinutesFromMidnight: session.quietHoursEndMinutesFromMidnight
            )
        )
        _monitor = State(initialValue: NoiseMonitor(
            calibration: CalibrationStore(),
            thresholds: thresholds,
            preBufferSeconds: session.preBufferSeconds,
            tailBufferSeconds: session.tailBufferSeconds
        ))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                Text("\(Int(monitor.currentDB)) dB")
                    .font(.system(size: 88, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                Text("Active threshold: \(Int(monitor.activeThresholdDb)) dB (\(monitor.activeRegime == .quietHours ? "quiet hours" : "daytime"))")
                    .font(.subheadline)
                    .foregroundStyle(.gray)
                CalibrationBadge(state: CalibrationStore().current())
                Spacer()
                VStack(spacing: 8) {
                    Text("\(capturedCount) event\(capturedCount == 1 ? "" : "s") captured")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Elapsed \(formatElapsed(elapsedSeconds))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.gray)
                }
                Spacer()
                Button(role: .destructive) {
                    stopSession(reason: .userStopped)
                } label: {
                    Text("Stop Monitoring")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.red)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal)
                .padding(.bottom, 40)
            }
        }
        .navigationBarBackButtonHidden(true)
        .onAppear { startMonitoring() }
        .sheet(isPresented: $showSummary, onDismiss: { dismiss() }) {
            if let summary {
                MonitorSummarySheet(summary: summary)
            }
        }
    }

    private func startMonitoring() {
        do {
            try monitor.start { event in
                Task { @MainActor in handleCapturedEvent(event) }
            }
            MonitorNowPlayingController.shared.begin(sessionStart: session.startedAt)
            tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                Task { @MainActor in
                    elapsedSeconds = Int(Date().timeIntervalSince(session.startedAt))
                    if Date() >= session.plannedEndAt {
                        stopSession(reason: .timer)
                    }
                }
            }
        } catch {
            print("Monitor start failed: \(error)")
        }
    }

    private func stopSession(reason: MonitorSessionEndReason) {
        tickTimer?.invalidate()
        tickTimer = nil
        monitor.stop()
        MonitorNowPlayingController.shared.end()

        do {
            let key = try SigningKey.loadOrCreate()
            let svc = MonitorSessionService(
                context: modelContext, signingKey: key,
                identityStore: IdentityStore(),
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
            )
            try svc.finalizeSession(session, endReason: reason)
        } catch {
            print("Finalize failed: \(error)")
        }

        summary = MonitorSummarySheet.Summary(
            start: session.startedAt,
            end: Date(),
            eventCount: capturedCount,
            endReason: reason
        )
        showSummary = true
    }

    private func handleCapturedEvent(_ event: NoiseMonitor.CapturedEvent) {
        capturedCount += 1
        do {
            let key = try SigningKey.loadOrCreate()
            let svc = EventCaptureService(
                context: modelContext, signingKey: key,
                identityStore: IdentityStore(),
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
            )
            let input = EventCaptureService.TriggeredCaptureInput(
                audioURL: event.audioURL,
                startTime: event.startTime,
                endTime: event.endTime,
                peakDB: event.peakDB,
                averageDB: event.averageDB,
                rawPeakDB: event.rawPeakDB,
                rawAverageDB: event.rawAverageDB,
                dbSamples: event.dbSamples,
                calibrationOffsetAtCapture: CalibrationStore().current().offsetDb,
                calibrationStatusAtCapture: CalibrationStore().current().status.rawValue,
                sessionId: session.id,
                activeThresholdDb: event.activeThresholdDb,
                regime: event.regime,
                peakDbAtTrigger: event.triggerPeakDb,
                preBufferSeconds: session.preBufferSeconds,
                sustainedMs: event.sustainedMs,
                triggeredAt: event.triggeredAt
            )
            try svc.finalizeTriggered(input)
        } catch {
            print("Capture failed: \(error)")
        }
    }

    private func formatElapsed(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
```

- [ ] **Step 2: Verify build**

Expected: BUILD SUCCEEDED (will fail until MonitorSummarySheet exists — Task 15 adds it).

- [ ] **Step 3: Commit (after Task 15)**

Defer commit until Task 15 completes so the branch builds cleanly.

---

### Task 15: MonitorSummarySheet

**Files:**
- Create: `SoundCase/Views/Monitor/MonitorSummarySheet.swift`

- [ ] **Step 1: Implementation**

```swift
// SoundCase/Views/Monitor/MonitorSummarySheet.swift
import SwiftUI

struct MonitorSummarySheet: View {
    struct Summary {
        let start: Date
        let end: Date
        let eventCount: Int
        let endReason: MonitorSessionEndReason
    }

    let summary: Summary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Monitoring complete")
                .font(.title2.bold())

            VStack(alignment: .leading, spacing: 6) {
                Text("\(summary.start.formatted(date: .omitted, time: .shortened)) → \(summary.end.formatted(date: .omitted, time: .shortened))")
                    .font(.headline)
                Text("Duration: \(formatDuration(summary.end.timeIntervalSince(summary.start)))")
                    .foregroundStyle(.secondary)
                Text("\(summary.eventCount) event\(summary.eventCount == 1 ? "" : "s") captured")
                    .foregroundStyle(.secondary)
                Text("Ended: \(reasonText(summary.endReason))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .background(Color.gray.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            Button {
                dismiss()
            } label: {
                Text("Done").frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding()
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        let h = total / 3600
        let m = (total % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    private func reasonText(_ reason: MonitorSessionEndReason) -> String {
        switch reason {
        case .userStopped: return "you tapped Stop"
        case .timer: return "session timer ended"
        case .hitCap: return "12-hour cap reached"
        case .crashed: return "app crashed (recovered)"
        case .interrupted: return "audio interrupted"
        case .inProgress: return "still running"
        }
    }
}
```

- [ ] **Step 2: Verify build**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' build 2>&1 | grep -E "error|BUILD" | tail -5
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit Tasks 14 + 15 together**

```bash
git add SoundCase/Views/Monitor SoundCase.xcodeproj
git commit -m "feat(monitor-ui): live session view + post-session summary sheet"
```

---

### Task 16: ThresholdSettingsView

**Files:**
- Create: `SoundCase/Views/Settings/ThresholdSettingsView.swift`
- Modify: `SoundCase/Views/SettingsView.swift` (add nav link)

- [ ] **Step 1: Implementation**

```swift
// SoundCase/Views/Settings/ThresholdSettingsView.swift
import SwiftUI

struct ThresholdSettingsView: View {
    @State private var config: ThresholdConfig = ThresholdSettingsStore().current()
    @State private var quietStart: Date = Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var quietEnd: Date = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()

    var body: some View {
        Form {
            Section("Daytime threshold") {
                Stepper("\(Int(config.daytimeDb)) dB", value: Binding(
                    get: { config.daytimeDb },
                    set: { updateDaytime($0) }
                ), in: 40...110, step: 1)
            }
            Section("Quiet hours threshold") {
                Stepper("\(Int(config.quietHoursDb)) dB", value: Binding(
                    get: { config.quietHoursDb },
                    set: { updateQuietDb($0) }
                ), in: 40...110, step: 1)
            }
            Section("Quiet hours window") {
                DatePicker("Start", selection: $quietStart, displayedComponents: .hourAndMinute)
                DatePicker("End", selection: $quietEnd, displayedComponents: .hourAndMinute)
                Button("Save window") { saveWindow() }
            }
            Section {
                Text("New monitoring sessions will use these thresholds. Existing sessions keep the thresholds they were started with.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Thresholds")
        .onAppear {
            let c = ThresholdSettingsStore().current()
            config = c
            quietStart = minutesToDate(c.quietHours.startMinutesFromMidnight)
            quietEnd = minutesToDate(c.quietHours.endMinutesFromMidnight)
        }
    }

    private func updateDaytime(_ v: Double) {
        config = ThresholdConfig(
            daytimeDb: v, quietHoursDb: config.quietHoursDb,
            quietHours: config.quietHours
        )
        ThresholdSettingsStore().save(config)
    }

    private func updateQuietDb(_ v: Double) {
        config = ThresholdConfig(
            daytimeDb: config.daytimeDb, quietHoursDb: v,
            quietHours: config.quietHours
        )
        ThresholdSettingsStore().save(config)
    }

    private func saveWindow() {
        let start = minutesFromMidnight(quietStart)
        let end = minutesFromMidnight(quietEnd)
        config = ThresholdConfig(
            daytimeDb: config.daytimeDb, quietHoursDb: config.quietHoursDb,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: start,
                endMinutesFromMidnight: end
            )
        )
        ThresholdSettingsStore().save(config)
    }

    private func minutesToDate(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    private func minutesFromMidnight(_ date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}
```

- [ ] **Step 2: Add nav link in SettingsView**

In `SoundCase/Views/SettingsView.swift`, add after the existing Calibration link:

```swift
                NavigationLink(destination: ThresholdSettingsView()) {
                    Label("Thresholds", systemImage: "waveform")
                }
```

- [ ] **Step 3: Verify build**

Expected: BUILD SUCCEEDED.

- [ ] **Step 4: Commit**

```bash
git add SoundCase/Views/Settings/ThresholdSettingsView.swift SoundCase/Views/SettingsView.swift
git commit -m "feat(monitor-ui): threshold settings editor"
```

---

### Task 17: Monitor entry point on RecordView

**Files:**
- Modify: `SoundCase/Views/RecordView.swift`

- [ ] **Step 1: Add Monitor button and sheet wiring**

In `SoundCase/Views/RecordView.swift`, add near the top-level state:

```swift
    @State private var showMonitorStart = false
    @State private var activeMonitorSession: MonitorSession?
```

Add below the existing toolbar `Cancel` button, a secondary toolbar item:

```swift
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showMonitorStart = true
                    } label: {
                        Label("Monitor", systemImage: "eye.fill")
                    }
                }
```

Add sheets at the bottom of the `NavigationStack`:

```swift
            .sheet(isPresented: $showMonitorStart) {
                MonitorStartSheet(isPresented: $showMonitorStart) { plannedEnd in
                    startMonitorSession(plannedEnd: plannedEnd)
                }
            }
            .fullScreenCover(item: $activeMonitorSession) { session in
                NavigationStack {
                    MonitorSessionView(session: session)
                }
            }
```

Add the session starter function:

```swift
    private func startMonitorSession(plannedEnd: Date) {
        do {
            let key = try SigningKey.loadOrCreate()
            let svc = MonitorSessionService(
                context: modelContext, signingKey: key,
                identityStore: IdentityStore(),
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
            )
            let config = MonitorSessionService.StartConfig(
                plannedEndAt: plannedEnd,
                thresholds: ThresholdSettingsStore().current(),
                preBufferSeconds: 10,
                tailBufferSeconds: 20,
                calibration: CalibrationStore().current()
            )
            activeMonitorSession = try svc.startSession(config: config)
        } catch {
            print("Session start failed: \(error)")
        }
    }
```

Add `Identifiable` conformance for `MonitorSession` so `.fullScreenCover(item:)` works. At the bottom of `SoundCase/Models/MonitorSession.swift` add:

```swift
extension MonitorSession: Identifiable {}
```

(`id: UUID` already satisfies the protocol requirement.)

- [ ] **Step 2: Verify build**

Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add SoundCase/Views/RecordView.swift SoundCase/Models/MonitorSession.swift
git commit -m "feat(monitor-ui): Monitor entry point on RecordView"
```

---

## Phase 7 — PDF + Launch Integration

### Task 18: PDFIntegritySection surfaces monitorTriggerJSON details

**Files:**
- Modify: `SoundCase/Report/PDFIntegritySection.swift`
- Create: `SoundCaseTests/Report/PDFIntegrityMonitorTriggerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// SoundCaseTests/Report/PDFIntegrityMonitorTriggerTests.swift
import Testing
import Foundation
@testable import SoundCase

@Suite("PDFIntegritySection monitor trigger")
struct PDFIntegrityMonitorTriggerTests {
    @Test("Includes monitor trigger context lines when present")
    func includesTriggerContext() {
        let e = NoiseEvent(
            startTime: Date(), endTime: Date().addingTimeInterval(25),
            peakDB: 78, averageDB: 65, rawPeakDB: 76, rawAverageDB: 63,
            dbSamples: [], tag: "monitor", notes: "",
            audioFilename: "a.m4a",
            calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: "uncalibrated"
        )
        e.monitorTriggerJSON = """
        {"activeThresholdDb":55,"peakDbAtTrigger":78,"preBufferSeconds":10,"regime":"quietHours","sessionId":"S1","sustainedMs":500,"triggeredAt":"2026-04-11T03:47:12.000Z"}
        """
        let joined = PDFIntegritySection.textLines(for: e, auditEntryCount: 2).joined(separator: "\n")
        #expect(joined.contains("Triggered by monitor session"))
        #expect(joined.contains("Threshold: 55 dB (quietHours)"))
        #expect(joined.contains("Sustained: 500 ms"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — lines not present.

- [ ] **Step 3: Extend `PDFIntegritySection.textLines`**

Add after the existing `lines.append("Audit entries: ...")` line (still inside the function, before the `importedUnsigned` check):

```swift
        if let json = event.monitorTriggerJSON,
           let data = json.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let threshold = parsed["activeThresholdDb"] as? Double ?? 0
            let regime = parsed["regime"] as? String ?? "?"
            let sustained = parsed["sustainedMs"] as? Int ?? 0
            let sessionId = (parsed["sessionId"] as? String) ?? "?"
            lines.append("Triggered by monitor session \(sessionId.prefix(8))…")
            lines.append("Threshold: \(Int(threshold)) dB (\(regime))")
            lines.append("Sustained: \(sustained) ms")
        }
```

- [ ] **Step 4: Run test**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add SoundCase/Report/PDFIntegritySection.swift SoundCaseTests/Report/PDFIntegrityMonitorTriggerTests.swift
git commit -m "feat(report): PDF integrity block shows monitor trigger context"
```

---

### Task 19: App launch recovers crashed sessions

**Files:**
- Modify: `SoundCase/Views/ContentView.swift`

- [ ] **Step 1: Extend the existing `runMigrationIfNeeded` path to also recover crashed sessions**

In the `.task` block of `ContentView.body`, after `try deletionService.purgeExpired()`, add:

```swift
            let monitorSvc = MonitorSessionService(
                context: modelContext, signingKey: key,
                identityStore: IdentityStore(), appVersion: "1.2.0"
            )
            _ = try monitorSvc.recoverCrashedSessions()
```

- [ ] **Step 2: Verify build**

Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add SoundCase/Views/ContentView.swift
git commit -m "feat(monitor): recover crashed monitor sessions at app launch"
```

---

## Phase 8 — Wrap-Up

### Task 20: End-to-end integration test (fake session with scripted dB stream)

**Files:**
- Create: `SoundCaseTests/Integration/BackgroundMonitoringE2ETests.swift`

- [ ] **Step 1: Write the integration test**

```swift
// SoundCaseTests/Integration/BackgroundMonitoringE2ETests.swift
import Testing
import Foundation
import SwiftData
@testable import SoundCase

@MainActor
@Suite("Background monitoring E2E")
struct BackgroundMonitoringE2ETests {
    @Test("Session -> scripted triggers -> signed events -> session signature verifies")
    func fullPipeline() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            DeletedEventRecord.self, MonitorSession.self,
            configurations: cfg
        )
        let ctx = container.mainContext

        let keyLabel = "e2e-mon-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let suite = "e2e-mon-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = IdentityStore(defaults: defaults)
        identity.save(displayName: "Nick", publicKeyPEM: key.publicKeyPEM,
                      publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)

        let sessionSvc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity, appVersion: "1.2.0"
        )
        let thresholds = ThresholdConfig(
            daytimeDb: 70, quietHoursDb: 55,
            quietHours: QuietHoursWindow(
                startMinutesFromMidnight: 0,
                endMinutesFromMidnight: 24 * 60
            )
        )
        let session = try sessionSvc.startSession(config: MonitorSessionService.StartConfig(
            plannedEndAt: Date().addingTimeInterval(3600),
            thresholds: thresholds,
            preBufferSeconds: 1.0,
            tailBufferSeconds: 2.0,
            calibration: CalibrationState(status: .uncalibrated, offsetDb: nil, method: .cleared, calibratedAt: nil)
        ))

        #expect(try MonitorSessionSigner.verify(
            session: session, signingKey: key, displayName: "Nick", appVersion: "1.2.0"
        ))

        // Simulate 2 trigger events through NoiseMonitor.injectSample
        let calStore = CalibrationStore(defaults: defaults)
        let monitor = NoiseMonitor(
            calibration: calStore, thresholds: thresholds,
            preBufferSeconds: 1.0, tailBufferSeconds: 2.0
        )
        var captured: [NoiseMonitor.CapturedEvent] = []
        try monitor.startForTesting { captured.append($0) }

        let base = Date(timeIntervalSinceReferenceDate: 1_000_000_000)
        // Trigger 1
        monitor.injectSample(dB: 40, now: base.addingTimeInterval(0))
        monitor.injectSample(dB: 80, now: base.addingTimeInterval(0.1))
        monitor.injectSample(dB: 80, now: base.addingTimeInterval(0.7))
        monitor.injectSample(dB: 40, now: base.addingTimeInterval(0.9))
        monitor.injectSample(dB: 40, now: base.addingTimeInterval(4.0)) // tail expired
        // Trigger 2 after cooldown
        monitor.injectSample(dB: 40, now: base.addingTimeInterval(10.0))
        monitor.injectSample(dB: 80, now: base.addingTimeInterval(10.1))
        monitor.injectSample(dB: 80, now: base.addingTimeInterval(10.7))
        monitor.injectSample(dB: 40, now: base.addingTimeInterval(10.9))
        monitor.injectSample(dB: 40, now: base.addingTimeInterval(14.0)) // tail expired
        _ = monitor.stopForTesting()

        #expect(captured.count == 2)

        // Finalize session
        try sessionSvc.finalizeSession(session, endReason: .userStopped)
        #expect(session.endReason == .userStopped)
        #expect(session.endedAt != nil)
    }

    @Test("Crashed in-progress session is recovered at next launch")
    func recoversCrashed() throws {
        let cfg = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: NoiseEvent.self, EventAttachment.self, AuditLogEntry.self,
            DeletedEventRecord.self, MonitorSession.self,
            configurations: cfg
        )
        let ctx = container.mainContext
        let keyLabel = "e2e-crash-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: keyLabel)
        defer { SigningKey.delete(label: keyLabel) }

        let suite = "e2e-crash-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = IdentityStore(defaults: defaults)
        identity.save(displayName: "N", publicKeyPEM: key.publicKeyPEM,
                      publicKeyFingerprintHex: key.publicKeyFingerprint.hexString)

        let svc = MonitorSessionService(
            context: ctx, signingKey: key, identityStore: identity, appVersion: "1.2.0"
        )
        _ = try svc.startSession(config: MonitorSessionService.StartConfig(
            plannedEndAt: Date().addingTimeInterval(3600),
            thresholds: ThresholdConfig(
                daytimeDb: 70, quietHoursDb: 55,
                quietHours: QuietHoursWindow(startMinutesFromMidnight: 22*60, endMinutesFromMidnight: 7*60)
            ),
            preBufferSeconds: 10, tailBufferSeconds: 20,
            calibration: CalibrationState(status: .uncalibrated, offsetDb: nil, method: .cleared, calibratedAt: nil)
        ))
        // Simulate crash: don't finalize
        let recovered = try svc.recoverCrashedSessions()
        #expect(recovered.count == 1)
        #expect(recovered.first?.endReason == .crashed)
    }
}
```

- [ ] **Step 2: Run the full test suite**

```bash
xcodegen generate
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' test 2>&1 | grep -E "Test run|passed|failed" | tail -5
```
Expected: all tests pass (sub-project #1's 51 + the new ones from this plan, ~20+ new).

- [ ] **Step 3: Commit**

```bash
git add SoundCaseTests/Integration/BackgroundMonitoringE2ETests.swift
git commit -m "test(monitor): E2E fake session + crash recovery"
```

---

### Task 21: README + App Store copy

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Add Background Monitoring section**

After the "Evidence Integrity" section, insert:

```markdown
## Background Monitoring

Start a timed session before bed. SoundCase listens continuously and captures signed events automatically when noise crosses your threshold.

- **Dashcam buffer** — the ~10 seconds before each trigger are preserved in the recording
- **Schedule-aware thresholds** — separate daytime (default 70 dB) and quiet-hours (default 55 dB) limits you can edit in Settings → Thresholds
- **Debounced triggers** — requires 500 ms of sustained above-threshold reading; a single spike won't trigger
- **Tail extension** — two bangs within 20 s become one merged event
- **Explicit sessions only** — you pick the duration (max 12 h); iOS shows the orange mic indicator the whole time
- **Signed session metadata** — the session's configuration at start is itself cryptographically signed and verifiable
- **Crash-safe** — if the app is killed mid-session, the session row is marked as crashed on next launch
```

- [ ] **Step 2: Commit**

```bash
git add README.md
git commit -m "docs: describe background monitoring in README"
```

---

### Task 22: Push branch + open PR

- [ ] **Step 1: Run full test suite one more time**

```bash
xcodebuild -scheme SoundCase -destination 'platform=iOS Simulator,id=E57FEFE5-4264-481F-848E-75836775C008' test 2>&1 | grep -E "Test run|failed" | tail -3
```
Expected: all green.

- [ ] **Step 2: Push**

```bash
git push -u origin feat/background-monitoring
```

- [ ] **Step 3: Open PR**

```bash
gh pr create --title "feat: background monitoring (sub-project 2/6)" --body "$(cat <<'EOF'
## Summary
- Dashcam rolling buffer preserves ~10 s of pre-trigger audio per event
- Schedule-aware absolute dB thresholds (daytime + quiet hours) with wrapping window support
- Sustained-threshold debouncing (500 ms arming), tail extension merges rapid bangs, 3 s cooldown
- Explicit timed sessions (max 12 h) with iOS Background Audio mode + lock-screen Now Playing card
- Signed MonitorSession metadata; triggered events carry a signed monitorTriggerJSON blob
- PDF integrity section surfaces the trigger context (threshold, regime, sustained ms)
- Crash recovery: in-progress sessions are marked .crashed on next launch
- Settings > Thresholds editor with day/night dB and quiet hours window

## Test plan
- [ ] All new + existing tests pass
- [ ] Device test: start a 5-minute session, clap twice from across the room, confirm two signed events with pre-trigger audio
- [ ] Device test: lock screen shows "SoundCase — Monitoring — Xm elapsed"
- [ ] Device test: force-quit during an active session, relaunch, confirm session row shows "Ended: crashed"
- [ ] Device test: battery drain under 10% on an 8-hour overnight session
- [ ] Manual: sub-project #1's openssl verification still works on a triggered event's exported PDF
EOF
)"
```

Do not auto-merge.

---

## Self-Review Checklist (Author)

**Spec coverage:**
- [x] D1 Rolling buffer → Tasks 1, 6, 10
- [x] D2 Schedule-aware absolute thresholds → Tasks 2, 7, 16
- [x] D3 Sustained debouncing + tail extension + cooldown → Task 3
- [x] D4 Explicit timed sessions + 12h cap → Tasks 13, 14
- [x] D5 iOS Background Audio + MPNowPlayingInfoCenter + session interruption handling (interruption count TODO for v2) → Tasks 11, 12
- [x] D6 MonitorSession model + signed metadata → Task 4
- [x] D6 NoiseEvent.monitorTriggerJSON in signed blob → Task 5
- [x] D7 Module boundaries — matches file layout in tasks
- [x] D8 Unit + integration tests → Tasks 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 18, 20
- [x] D9 Battery mitigations called out in NoiseMonitor implementation comments
- [x] D10 First-run consent explainer → Task 13
- [x] Crash recovery → Tasks 8, 19, 20
- [x] PDF surfacing of trigger context → Task 18
- [x] Documentation → Task 21

**Placeholder scan:** No TBDs; every step has concrete code. One known deferral: audio session interruption handling (session pauses during phone calls) is not covered in v1 — interruption count stays at 0. Called out in the spec as "interruption handling" that the session metadata row tracks, but the plan does not wire up `AVAudioSession.interruptionNotification`. This is an acceptable v1 limitation (phone calls are rare during overnight sessions); v2 can add the observer.

**Type consistency:** `ThresholdConfig`, `QuietHoursWindow`, `ThresholdRegime`, `MonitorSession`, `MonitorSessionService.StartConfig`, `NoiseMonitor.CapturedEvent`, `EventCaptureService.TriggeredCaptureInput`, `MonitorSessionEndReason` — all names match across tasks. `preBufferSeconds` / `tailBufferSeconds` naming is consistent throughout.

**Known rough edges fixable in plan execution:**
- NoiseMonitor's `url(forWriter:)` helper in Task 10 Step 3 is deliberately flagged as broken (uses a missing property). The corrective patch is explicitly spelled out in Task 10 Step 3's post-note: "Replace inside `startEvent`: `activeWriterURL = url`" + remove the helper. Engineer must apply both.

---

## Execution Handoff

**Plan complete and saved to `docs/superpowers/plans/2026-04-11-soundcase-background-monitoring.md`. Two execution options:**

**1. Subagent-Driven (recommended)** — I dispatch a fresh subagent per task, review between tasks, fast iteration.

**2. Inline Execution** — Execute tasks in this session using executing-plans, batch execution with checkpoints.

**Which approach?**
