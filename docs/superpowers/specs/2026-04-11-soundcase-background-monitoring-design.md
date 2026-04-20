# SoundCase Background Monitoring — Design Spec

**Date:** 2026-04-11
**Sub-project:** #2 of 6 (see `2026-04-10-soundcase-improvements-roadmap.md`)
**Depends on:** #1 Evidence Integrity (merged in `4096f22`)
**Status:** Approved (user delegated remaining decisions to author)

## Goal

Let a user start a monitoring session before bed and wake up to a timeline of signed, tamper-evident events triggered automatically when noise crossed a configured threshold — without holding the phone and without losing the 2 seconds of audio before each trigger.

A good session answers three questions the next morning:

1. **Did anything happen?** (count of captured events)
2. **How loud was it?** (peak/average per event, plus the threshold that was active)
3. **What did it sound like?** (audio preserved starting ~10s before the trigger, so the initial bang/scream/thud is actually in the recording)

## Non-Goals

- 24/7 always-on monitoring (privacy, battery, iOS ToS concerns — explicit sessions only)
- Remote / push-based alerts during the session (v1 is "look at it in the morning")
- Cloud sync of sessions or triggered events
- Automatic noise-type classification beyond dB and duration (FFT classification is sub-project #4)
- Scheduled recurring monitor windows (deferred to v2; manual start only in v1)
- Watch/Siri session control (deferred to sub-project #5)

## Core Architecture Decisions

### D1. Dashcam Rolling Buffer

`AVAudioEngine` runs continuously for the whole session with a tap on the input node. Every PCM buffer flows through two pipes:

1. **dB meter** — existing calculation in `AudioRecorder.processAudioBuffer` stays as-is (nonisolated RMS → clamped dB → MainActor hop for state updates)
2. **Circular sample buffer** — a new fixed-size `CircularAudioBuffer` holding the last `preBufferSeconds` (default 10s) of raw `Float32` frames in memory. Older frames are overwritten as new frames arrive.

When the threshold logic decides an event has started:

1. Allocate an `AVAudioFile` for the new event
2. Write the entire current contents of the circular buffer to the file (this is the 10s of pre-event audio)
3. Continue writing live PCM buffers to the same file for `tailBufferSeconds` (default 20s) after the last above-threshold reading
4. Close the file, run the standard `EventCaptureService.finalize(...)` path — this signs the event and writes the initial audit entry just like a manual capture

The circular buffer keeps filling continuously during the capture-and-tail phase so the next event can still get its pre-trigger context if another bang happens two seconds later.

**Memory bound:** at 44.1 kHz mono Float32, 10s = ~1.7 MB. Negligible. Tail window writes directly to disk, no memory accumulation.

### D2. Schedule-Aware Thresholds with Absolute dB

Two stored thresholds (both absolute dB numbers, calibration-adjusted at evaluation time):

```
daytimeThresholdDb:   Double = 70.0
quietHoursThresholdDb: Double = 55.0
quietHoursStart:      DateComponents (e.g. 22:00)
quietHoursEnd:        DateComponents (e.g. 07:00)
```

At every dB sample, the monitor picks the active threshold based on the current wall-clock time vs. the quiet-hours window. The choice is captured in the triggered event's `monitorTrigger` blob so the PDF can cite "exceeded 55 dB nighttime limit" vs "exceeded 70 dB daytime limit."

**Baseline capture** is an optional helper in Settings, NOT a threshold mechanism:

- User taps "Capture ambient baseline"
- 30-second guided capture with a "stay quiet, normal background only" prompt
- Computes mean and standard deviation of raw dB readings
- Shows: "Your ambient level is 48.2 dB (±2.1). We suggest thresholds of 63 dB (day) and 58 dB (night). [Apply] [Cancel]"
- If applied, writes the two suggested numbers into the stored thresholds — but they're now just plain stored numbers, not live-linked to the baseline

This keeps the "judge can reason about absolute numbers" property while still helping users who have no idea what 60 dB feels like.

### D3. Sustained-Threshold Debouncing (Anti-Glitch)

A single 85 dB spike from dropping a spoon should not trigger a captured event. The monitor uses a sustained-threshold state machine:

```
States: idle, arming, triggered, cooldown

idle:
  on reading >= threshold → start armingTimer (500 ms), move to arming
  on reading <  threshold → stay idle

arming:
  on reading >= threshold for 500 ms continuous → fire trigger, move to triggered
  on reading <  threshold at any point          → cancel armingTimer, return to idle

triggered:
  - pre-buffer already flushed, tail recording active
  - last-above-threshold timestamp updated on every reading >= threshold
  - when (now - lastAboveThreshold) >= tailBufferSeconds: close file, finalize event, move to cooldown

cooldown:
  - 3 s dead time; readings ignored, no new triggers
  - after 3 s: move to idle
```

This produces a minimum event duration of `armingWindow + tailBufferSeconds` = ~20.5 s (10 s pre-buffer + 500 ms arming + 20 s tail starting from last-above-threshold). Events shorter than 2 s of actually-above-threshold content are rejected at finalize time (measured by counting samples above threshold in the stored audio).

**Re-trigger during an active event:** if dB drops below threshold, then climbs back above within the tail window, the tail is extended. Two separate bangs within 20 s become one event. This matches how people perceive noise episodes.

### D4. Explicit Timed Sessions

A `MonitorSession` is started by the user from a new "Monitor" button on RecordView, with a duration picker:

- Until I stop it
- 30 minutes
- 1 hour
- 4 hours
- **Until time**: user picks an end time (default tomorrow 7:00 AM)

**Hard caps:** max 12 hours per session. The UI won't let you pick longer. Rationale: matches overnight use case, prevents runaway battery drain from a forgotten session.

The session shows a full-screen **MonitorSessionView** with:

- Live dB reading + calibration badge
- Active threshold (with day/night indicator)
- Time elapsed / time remaining
- Session start timestamp
- Triggered event counter + compact list (tap → event detail)
- Big "Stop Monitoring" button

The session continues running in background (iOS Background Audio entitlement — see D5). When session ends via timer, button, or 12h cap, a summary sheet appears:

> Session: 22:14 → 07:03 (8h 49m)
> 4 events captured
> Loudest: 78 dB for 1m 23s at 03:47
> [View events] [Start new session]

Every session is itself persisted as a `MonitorSession` SwiftData row (signed, audit-logged) so the PDF can say "this event was captured during a monitoring session the user started at 22:14."

### D5. iOS Background Audio Mode

Info.plist changes:

```xml
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
</array>
```

Audio session configuration when a session starts:

```swift
let session = AVAudioSession.sharedInstance()
try session.setCategory(.record,
                        mode: .measurement,
                        options: [.mixWithOthers])
try session.setActive(true, options: [.notifyOthersOnDeactivation])
```

`.record` (not `.playAndRecord`) because we never need to play during a session. `.measurement` mode disables AGC and processing, giving the rawest possible dB readings. `.mixWithOthers` lets the phone still play sleep sounds / white noise if the user wants.

**Lock-screen integration:** set `MPNowPlayingInfoCenter` with the session metadata so iOS shows a "SoundCase — Monitoring" card on the lock screen. This makes the orange mic indicator honest (user sees what's listening) and gives a quick "stop" affordance. The Now Playing info does NOT include audio (it's a meter, not a player) — just a title/subtitle and an updating elapsed time.

**Session termination edges:**

| Cause | Handling |
|---|---|
| User taps Stop | Normal shutdown, write summary, run finalize on any in-flight event |
| Session timer fires | Same as Stop |
| 12h cap hit | Same as Stop, summary notes the cap |
| App killed (force-quit, OOM) | Session row marked `.crashed` on next launch; in-flight event (if audio file exists) is still finalized with a note |
| Audio session interrupted (call, alarm) | Pause monitoring, keep session row open; resume when interruption ends; note gap in session metadata |
| Phone rebooted | Session marked `.crashed`, treated like force-quit |

### D6. Data Model Additions

**`MonitorSession`** (new SwiftData model):

```swift
@Model
final class MonitorSession {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var plannedEndAt: Date       // what the user asked for at start
    var endReason: String        // "userStopped" | "timer" | "hitCap" | "crashed" | "interrupted"
    var daytimeThresholdDb: Double
    var quietHoursThresholdDb: Double
    var quietHoursStartMinutesFromMidnight: Int   // e.g. 22*60
    var quietHoursEndMinutesFromMidnight: Int     // e.g. 7*60
    var preBufferSeconds: Double
    var tailBufferSeconds: Double
    var calibrationOffsetAtStart: Double?
    var calibrationStatusAtStart: String
    var publicKeyFingerprintAtStart: Data
    var signatureDer: Data       // signs session start metadata
    var canonicalBlobHash: Data
    var interruptionCount: Int
    var totalInterruptionSeconds: Double
}
```

The session signature covers the session start metadata (not the events — those have their own signatures). This proves the session was configured as stated at the time it began.

**`NoiseEvent`** gains one new optional field:

```swift
var monitorTriggerJSON: String?
```

When a session triggers an event, this stores a canonical blob:

```json
{
  "sessionId": "...",
  "triggeredAt": "2026-04-11T03:47:12.445Z",
  "activeThresholdDb": 55.0,
  "thresholdRegime": "quietHours",
  "peakDbAtTrigger": 78.0,
  "preBufferSeconds": 10.0,
  "sustainedMs": 500
}
```

The field is part of the canonical blob that gets signed, so triggered events prove their trigger context was genuine.

### D7. Module Boundaries

New files:

```
SoundCase/
├── Audio/
│   ├── AudioRecorder.swift        (unchanged — manual capture)
│   ├── CircularAudioBuffer.swift  (new — PCM ring buffer)
│   ├── NoiseMonitor.swift         (new — session owner, threshold state machine, event producer)
│   └── MonitorAudioWriter.swift   (new — AVAudioFile wrapper for pre-buffer flush + tail streaming)
├── Calibration/
│   └── CalibrationStore.swift     (unchanged)
├── Models/
│   ├── MonitorSession.swift       (new)
│   └── NoiseEvent.swift           (add monitorTriggerJSON)
├── Services/
│   ├── EventCaptureService.swift  (extend with finalizeTriggered(...) path that accepts a pre-populated audio file + monitorTrigger payload)
│   └── MonitorSessionService.swift (new — session lifecycle, persistence, signing, summary)
├── Views/
│   ├── Monitor/
│   │   ├── MonitorStartSheet.swift       (new — duration picker + confirm)
│   │   ├── MonitorSessionView.swift      (new — live view during session)
│   │   └── MonitorSummarySheet.swift     (new — post-session summary)
│   ├── Settings/
│   │   ├── ThresholdSettingsView.swift   (new — day/night dB and quiet-hours editor)
│   │   └── BaselineCaptureView.swift     (new — 30s guided baseline + apply suggestions)
│   └── RecordView.swift            (add "Monitor" entry point)
```

Each new file is <400 lines. `NoiseMonitor` is the largest and most complex — it owns the state machine and coordinates buffer, dB meter, threshold evaluator, and audio writer.

### D8. Testing Strategy

**Unit:**

- `CircularAudioBuffer`: write/overwrite/flush semantics with synthetic Float32 buffers
- `ThresholdEvaluator`: picks correct threshold for a given clock time + quiet hours config (edge cases: midnight wrap, quiet hours crossing DST)
- `NoiseMonitor` state machine: fed a scripted sequence of dB readings, emits expected trigger/end callbacks
- `MonitorSessionService`: session creation, signing, finalize, crash recovery (fed a mock crashed session row)
- `MonitorSession` model: designated init, sign/verify round-trip

**Integration:**

- Full fake session: script dB samples with three threshold crossings, assert exactly three `NoiseEvent` rows created, each with a valid signature and non-nil `monitorTriggerJSON`, and the `MonitorSession` signature verifies
- Interruption injection: simulate an audio session interruption mid-event, assert the event finalizes correctly and the session records the interruption

**No simulator background-audio test:** iOS simulator doesn't respect `UIBackgroundModes`, so real background behavior will only be verifiable on a physical device. This is called out in the plan's manual test checklist.

### D9. Battery & Thermal Budget

Target: **<10% battery drain per 8-hour overnight session** on a 2-year-old iPhone with a typical overnight scenario (phone on nightstand, screen off, mostly quiet with 2-5 triggered events). This is a north-star target, not a test assertion.

Cost drivers and mitigations:

| Driver | Mitigation |
|---|---|
| AVAudioEngine input tap always running | Unavoidable, but `.measurement` mode minimizes DSP overhead |
| Circular buffer allocation churn | Single pre-allocated `UnsafeMutablePointer<Float>`, no per-sample allocations |
| dB updates hitting MainActor 10×/sec | Throttle UI updates to 4×/sec when session view is background (no visible meter to update) |
| AVAudioFile writes during tail | Buffered, async on a dedicated queue |
| SwiftData saves per event | Batch: save once per triggered event, not per dB sample |
| Lock screen MPNowPlayingInfoCenter updates | Update once per minute (elapsed time), not continuously |
| Background heartbeat for session timer | Single repeating `Timer` on MainActor, fires every 30 s |

If battery drain exceeds target in device testing, first optimization is reducing the dB sampling rate from 10 Hz to 5 Hz (still enough for 500 ms sustained detection).

### D10. Privacy & Consent

- First-time a user starts a monitoring session, show a one-time explainer: "SoundCase will listen to your microphone until this session ends or you stop it. iOS will show an orange dot in the status bar while this is active. Audio is only saved when the threshold is crossed — quiet times are not recorded." User must tap "I understand" to proceed. Dismissed-once flag in UserDefaults.
- The existing `NSMicrophoneUsageDescription` string in Info.plist is updated from the current generic copy to explicitly mention background listening: "SoundCase records noise evidence and can monitor continuously during user-initiated sessions. The orange indicator in the status bar shows when the mic is active."
- Session start/stop, every trigger fire, and every interruption are written to the session's own chained audit log (new per-session `AuditChain` parallel to the per-event one used in sub-project #1). This makes "prove the app wasn't secretly listening outside the session" defensible.

## Success Criteria

1. A user can start a monitoring session before bed, wake up 8 hours later, and find a signed event for each time the noise crossed the threshold, each with ~10 s of pre-trigger audio included.
2. A single door slam (1 sample spike) does NOT create an event.
3. Two separate bangs within 20 s create one event (merged via tail extension), not two.
4. Quiet-hours threshold applies automatically when the system clock is inside the configured window; daytime applies outside it.
5. A monitoring session killed by OOM or force-quit is recoverable: the session row is marked `.crashed`, any in-flight audio file that survived is finalized as an event with a note.
6. Battery drain during a typical 8-hour overnight session is under 10% on a 2-year-old iPhone.
7. Every triggered event's `monitorTriggerJSON` verifies as part of the event's signature. Every `MonitorSession`'s own metadata signature verifies independently.
8. The PDF report for a triggered event includes the session context ("Captured by monitoring session started 2026-04-11 22:14; threshold 55 dB nighttime; sustained 500 ms before trigger").
9. iOS Background Audio mode is active for the entire session duration; the lock-screen Now Playing card shows "SoundCase — Monitoring — 2h 14m elapsed" and updates at least once per minute.
10. All existing unit and integration tests from sub-project #1 still pass.

## Out of Scope — Explicit Punts

- **Live push/local notifications during session.** A user who asked to be woken up by SoundCase is a v2 feature. v1 is "look at it in the morning."
- **Automatic noise classification.** Is it a dog, a neighbor, or a train? Sub-project #4 handles FFT analysis; v2 here doesn't attempt classification.
- **Multi-device session handoff.** Start monitoring on iPhone, continue on Apple Watch. Sub-project #5.
- **Session recovery after phone reboot without user interaction.** If phone reboots, session is marked `.crashed`, period. No auto-restart.
- **Editing day/night quiet-hours per day of week.** v1 has a single weekly quiet-hours window. Weekday/weekend split deferred.

## Open Points for Plan Phase

- Exact `CircularAudioBuffer` API shape (write frames vs write buffer; how to flush to an `AVAudioFile` atomically while new frames are arriving)
- Where to put the "Monitor" entry point — new tab vs button on existing RecordView vs Timeline header
- Whether `MonitorSessionView` lives inside the RecordView NavigationStack or presents as a full-screen `.fullScreenCover`
- Whether to use Swift Structured Concurrency (`AsyncStream` of dB samples) or keep Observation-based pattern like `AudioRecorder`

These are implementation choices for the plan phase, not spec decisions.
