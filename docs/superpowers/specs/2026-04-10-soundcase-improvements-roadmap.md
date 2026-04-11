# SoundCase Improvements Roadmap

**Date:** 2026-04-10
**Status:** Roadmap — individual sub-projects still need specs
**Scope:** 15 improvements grouped into 6 sub-projects, sequenced by dependency and value

## Context

SoundCase v1 shipped Apr 8, 2026: dB metering, audio recording, GPS, photos, notes, PDF reports, SwiftData persistence. Current structure:

```
SoundCase/
├── Audio/AudioRecorder.swift
├── Location/
├── Models/NoiseEvent.swift
├── Report/PDFReportGenerator.swift
└── Views/{ContentView, RecordView, TimelineView, EventDetailView, ReportView, Components/}
```

Positioning: **legal evidence software**, not a meter toy. Every improvement should reinforce that framing.

## Sub-Projects

### 1. Evidence Integrity (foundation)

**Features:** Cryptographic signing · Chain-of-custody log · Calibration mode

**Goal:** Make recordings defensible against "you edited this" and "your readings are wrong" attacks.

**Touches:** `NoiseEvent` model (add hash + signature fields), `AudioRecorder` (hash on write + calibration offset), `PDFReportGenerator` (append hashes, chain-of-custody appendix, calibration attestation), new `Models/AuditLog.swift`, new `Settings/CalibrationView.swift`.

**Why first:** Every other sub-project either (a) produces evidence that needs to be signed, or (b) reads data that should be tamper-evident. Build the trust layer once.

**Rough size:** ~30 tasks.

---

### 2. Background Monitoring

**Features:** Background recording with threshold triggers · Quiet hours (local ordinance) · Ambient baseline capture

**Goal:** Catch events overnight without the user holding the phone, and frame readings as "delta above baseline" instead of raw dB.

**Touches:** `AudioRecorder` (continuous monitoring mode, background audio capability, threshold state machine), new `Audio/NoiseMonitor.swift`, new `Models/MonitorSession.swift`, `Info.plist` (background modes), `NoiseEvent` (baseline + delta fields, quiet-hours violation flag), new `Settings/QuietHoursView.swift`, new `Audio/BaselineCapture.swift`.

**Depends on:** #1 (baseline + monitor events should be signed).

**Rough size:** ~35 tasks. Background audio + battery + interruption handling is the hard part.

---

### 3. Report System v2

**Features:** Report templates (Landlord, HOA, Police, Small Claims) · Date-range reports · Shareable evidence bundle (zip with PDF + audio + JSON manifest)

**Goal:** One tap to produce the exact document a given audience expects, plus a portable bundle a lawyer can archive.

**Touches:** `PDFReportGenerator` (split into `ReportComposer` + per-template renderers), new `Report/Templates/{LandlordTemplate, HOATemplate, PoliceTemplate, SmallClaimsTemplate}.swift`, new `Report/EvidenceBundle.swift` (zip + manifest), new `Views/ReportBuilderView.swift`, new `Views/DateRangePickerView.swift`.

**Depends on:** #1 (templates embed signatures + chain-of-custody; bundle manifest includes hashes).

**Rough size:** ~25 tasks.

---

### 4. Analysis Views

**Features:** Calendar heatmap · Location clustering · Frequency analysis (FFT)

**Goal:** Turn a flat timeline into pattern discovery — "every Saturday 2am from this address, bass-heavy."

**Touches:** New `Views/HeatmapView.swift`, new `Views/LocationClusterView.swift`, new `Analysis/LocationClusterer.swift`, new `Analysis/FFTAnalyzer.swift` (Accelerate framework), `NoiseEvent` (cached FFT summary), `TimelineView` (filter chips for cluster/date/frequency band), `EventDetailView` (spectrum sparkline).

**Depends on:** #1 (event data), no hard dependency on #2 but benefits from more events.

**Rough size:** ~30 tasks. FFT is self-contained; clustering needs a simple algorithm (DBSCAN on lat/lon).

---

### 5. Quick Capture

**Features:** Apple Watch companion · Siri Shortcut / Control Center widget

**Goal:** Log an event in under 2 seconds from wrist or lock screen, before the noise stops.

**Touches:** New watchOS target in `project.yml`, new `SoundCaseWatch/` target (WatchKit app + extension), App Group for shared SwiftData container, new `Intents/LogNoiseEventIntent.swift` (App Intents framework), `Info.plist` entitlements, new `Widgets/ControlCenterWidget.swift`.

**Depends on:** #1 (watch events need signing), #2 (watch can trigger phone's monitor mode).

**Rough size:** ~40 tasks. New targets + App Intents + data sharing is the overhead.

---

### 6. On-Device Transcription

**Features:** Speech/Whisper transcription of audio recordings with searchable output

**Goal:** Turn audio into searchable text and stronger evidence ("the recording contains the word 'shut up' at 02:14:33").

**Touches:** New `Analysis/Transcriber.swift` (Apple Speech framework first, Whisper.cpp as fallback for non-English/offline), `NoiseEvent` (transcript field + segments), `EventDetailView` (transcript display + tap-to-seek), `TimelineView` (full-text search), report templates #3 (transcript appendix), `PDFReportGenerator` (include transcript in signed hash).

**Depends on:** #1 (transcript included in signature), #3 (report templates render transcripts).

**Rough size:** ~25 tasks.

## Build Order

```
1. Evidence Integrity     ← foundation, unblocks everything
2. Background Monitoring  ← biggest user value
3. Report System v2       ← monetizes 1+2 (templates sell the app)
4. Analysis Views         ← pattern discovery over richer dataset
5. Quick Capture          ← distribution surface expansion
6. Transcription          ← polish, depends on 1 and 3
```

**Rationale:** 1 is non-negotiable foundation. 2 before 3 because templates need real data structures from monitoring (quiet-hours violations, baseline deltas). 4 after 3 because analysis works better with more events. 5 last among features because new targets add maintenance weight. 6 last because it's the most isolated and lowest urgency.

## Process

Each sub-project follows the full brainstorming → spec → plan → implement cycle independently. No sub-project starts until the previous one is merged and its spec's success criteria are met. Each gets its own:

- `docs/superpowers/specs/YYYY-MM-DD-soundcase-<subproject>-design.md`
- `docs/superpowers/plans/YYYY-MM-DD-soundcase-<subproject>.md`
- Dedicated feature branch
- Independent TestFlight build for validation

## Out of Scope (for now)

- Cloud sync / account system (conflicts with "fully offline, trust")
- Android port
- Multi-device chain-of-custody (one phone = one evidence source)
- AI-powered noise classification beyond FFT bands (defer until 4 ships)
- In-app purchases / subscription tiers (stay one-time $4.99)

## Next Action

Begin brainstorming sub-project #1 (Evidence Integrity).
