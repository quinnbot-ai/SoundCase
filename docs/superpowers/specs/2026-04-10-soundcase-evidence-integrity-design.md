# SoundCase Evidence Integrity — Design Spec

**Date:** 2026-04-10
**Sub-project:** #1 of 6 (see `2026-04-10-soundcase-improvements-roadmap.md`)
**Status:** Approved (decisions locked by user, remaining details by author judgment)

## Goal

Make SoundCase recordings defensible in a legal context by giving every event three properties:

1. **Tamper-evident** — any modification to the recording or its capture-time metadata is detectable.
2. **Attributable** — each recording is cryptographically bound to a specific device and user-claimed identity.
3. **Calibrated** — dB readings carry an explicit offset and calibration status that appears on every report.

Plus a fourth property for the app as a whole:

4. **Auditable** — every action taken on an event (view, edit, export, photo-add) is logged in a hash-chained, append-only log that appears in the PDF.

## Non-Goals

- Server-side verification, cloud anchoring, timestamp authority integration.
- Blockchain or third-party attestation.
- Protecting against a jailbroken device or a modified build (out of scope for v1; App Attest is deferred to a future sub-project).
- Encrypting event data at rest (SwiftData + iOS file protection is sufficient).

## Architecture Overview

```
┌────────────────────────────────────────────────────────────┐
│                      SoundCaseApp                          │
│  - First-launch identity flow (name + create SE key)       │
└────────────────────────────────────────────────────────────┘
           │                          │
           ▼                          ▼
┌──────────────────────┐   ┌──────────────────────────────┐
│   Identity (Keychain)│   │ Calibration (UserDefaults)   │
│   - displayName      │   │   - offsetDb (Double?)       │
│   - signingKeyRef    │   │   - calibratedAt (Date?)     │
│   - publicKeyPEM     │   │   - referenceMethod (enum)   │
└──────────┬───────────┘   └──────────────┬───────────────┘
           │                              │
           ▼                              ▼
┌────────────────────────────────────────────────────────────┐
│                     Crypto Layer                           │
│  SigningKey (Secure Enclave P-256 wrapper)                 │
│  EventSigner (canonical blob → signature)                  │
│  AuditChain (hash-chained append-only log)                 │
│  Hasher (SHA-256 streaming for audio files)                │
└─────────────────┬──────────────────────────────────────────┘
                  │
                  ▼
┌────────────────────────────────────────────────────────────┐
│                       Data Models                         │
│  NoiseEvent  (+ signature, publicKeyFingerprint,           │
│                canonicalBlobHash, calibrationOffsetAtCapture)│
│  EventAttachment (photo) + attachmentSignature             │
│  AuditLogEntry (chained, per-action)                       │
└─────────────────┬──────────────────────────────────────────┘
                  │
                  ▼
┌────────────────────────────────────────────────────────────┐
│                 Views + Reporting                          │
│  RecordView  (shows calibration badge)                     │
│  EventDetailView  (shows signature status, audit log)      │
│  Settings/CalibrationView  (set/clear offset)              │
│  Settings/IdentityView  (display name + public key)        │
│  PDFReportGenerator  (signature block, audit appendix,     │
│                       offline verification instructions)   │
└────────────────────────────────────────────────────────────┘
```

## Key Decisions

### D1. Signing Key Custody — Secure Enclave P-256 with Identity Binding

- Generate an ECDSA P-256 key pair in the Secure Enclave on first launch.
- The private key is non-exportable; it lives in the Enclave forever.
- The public key is exported as PEM and stored in Keychain alongside a user-entered `displayName`.
- First-launch flow: one screen, "Your evidence reports will be signed with this name: [text field]. You can change it later, but older reports will keep the name they were signed with."
- Identity is **advisory, not verified** — we don't check it against anything. The legal story is "the user attests this name; the hardware attests this key; the combination is what gets embedded."
- Key rotation: not supported in v1. If the user reinstalls the app, a new key is generated; old signatures remain valid against the old public key stored in old PDFs.

### D2. What Gets Signed — Canonical Blob at Capture Time

The signed payload is a deterministic JSON serialization of:

```
{
  "schemaVersion": 1,
  "eventId": "<uuid>",
  "capturedAt": "<ISO8601 with ms>",
  "audio": {
    "sha256": "<hex>",
    "durationSeconds": <float>,
    "sampleRate": <int>,
    "format": "m4a-aac"
  },
  "db": {
    "peak": <float>,
    "average": <float>,
    "rawPeak": <float>,
    "rawAverage": <float>,
    "weighting": "A",
    "calibrationOffsetDb": <float or null>,
    "calibrationStatus": "calibrated" | "uncalibrated"
  },
  "location": {
    "latitude": <float or null>,
    "longitude": <float or null>,
    "horizontalAccuracyMeters": <float or null>,
    "capturedAt": "<ISO8601>"
  } or null,
  "device": {
    "model": "<iPhone15,3>",
    "osVersion": "<17.4.1>",
    "appVersion": "<1.1.0>",
    "publicKeyFingerprintSha256": "<hex>"
  },
  "identity": {
    "displayName": "<user-entered>"
  }
}
```

**Explicitly NOT in the signed payload:** user-editable title, notes, tags, attached photos (they have their own signatures — see D3).

Canonicalization: JSON with sorted keys, no whitespace, UTF-8, newline terminator. Hash the bytes, sign the hash. Store `canonicalBlobHash` and `signatureDer` on the `NoiseEvent`.

### D3. Photos Signed On Add

Each attached photo gets its own signature entry at attach time:

```
{
  "eventId": "<parent uuid>",
  "attachmentId": "<uuid>",
  "addedAt": "<ISO8601>",
  "sha256": "<hex of image bytes>",
  "exifCapturedAt": "<ISO8601 or null>",
  "publicKeyFingerprintSha256": "<hex>"
}
```

The `addedAt` vs `exifCapturedAt` gap is shown honestly in the PDF. A photo attached days after the event still has integrity from the moment it was attached, and the delay is visible.

### D4. Calibration — Manual Offset with "Uncalibrated" Default

- Default state: `calibrationOffsetDb = nil`, badge reads **UNCALIBRATED** in orange everywhere it matters (RecordView, EventDetailView, PDF cover page, PDF per-event).
- User can set an offset in Settings → Calibration via two paths:
  - **Quick entry:** "I compared to a reference meter, my phone reads X dB lower/higher. Enter offset:" → single signed Double.
  - **Guided:** "Play a steady reference source. Let your reference meter stabilize. Enter its reading, then tap 'Capture my reading'. We'll compute the offset." → 10-second capture, compute average, store difference.
- Offset is stored in `UserDefaults` with `calibratedAt` date and `referenceMethod` enum (`.manual`, `.guided`, `.cleared`).
- The offset **in effect at capture time** is baked into the signed blob. Changing calibration later does NOT retroactively re-sign old events. The PDF shows both raw and calibrated values and explains the offset.
- PDF copy: "This recording was made with a calibration offset of +2.0 dB applied, set via guided calibration on 2026-04-10. Calibration cannot be retroactively changed. Readings shown as (calibrated / raw)."

### D5. Audit Log — Hash-Chained Append-Only

`AuditLogEntry` SwiftData model:

```
@Model AuditLogEntry {
  id: UUID
  eventId: UUID        // parent NoiseEvent
  sequence: Int        // per-event, starting at 0 (the "created" entry)
  timestamp: Date
  action: Action       // enum
  actorDeviceModel: String
  actorDisplayName: String
  details: String?     // e.g., "notes updated: 'was blank'"
  previousHash: Data   // SHA-256 of previous entry's canonical bytes (empty for sequence=0)
  entryHash: Data      // SHA-256 of this entry's canonical bytes (incl. previousHash)
  signature: Data      // Secure Enclave signature over entryHash
}

enum Action {
  case created
  case viewed
  case notesEdited
  case titleEdited
  case photoAdded
  case photoRemoved       // soft delete, entry preserved
  case exportedPdf
  case exportedBundle
}
```

- Every interaction appends an entry. `viewed` is debounced: one per session per event.
- The chain is per-event, not global, to keep PDF appendices compact and enable per-event tamper proofs.
- Verification: recompute each `entryHash` in order, check `previousHash` references, check signature against stored public key. Any break = "audit log tampered at entry N."
- Deletion: users can delete an event, but deletion writes a final `deleted` entry first and then removes the `NoiseEvent` row. The orphaned audit log is retained for 90 days in a `DeletedEventsAudit` store so accidental deletions are recoverable and intentional ones are documented.

### D6. PDF Verification Appendix

Every generated PDF (existing `PDFReportGenerator`) gains three new sections:

1. **Integrity summary** (cover page, under the report title): "Signed by [displayName] · Device [model] · Key fingerprint [first 16 hex chars]... · Calibration: [status]."
2. **Per-event integrity block** (on each event page): raw peak/avg, calibrated peak/avg (if applicable), capture signature (base64, wrapped), audit log entry count.
3. **Appendix A: Offline Verification** (final pages): full public key PEM, canonical blob schema, OpenSSL verification commands the reader can run:
   ```
   openssl dgst -sha256 -verify public_key.pem \
     -signature event_abc.sig \
     event_abc.canonical.json
   ```
   Plus the audit chain for each event, printed as a table with sequence, timestamp, action, and truncated hashes.

This is the core of the "defensible in court" story: a hostile verifier with nothing but the PDF and OpenSSL can check every signature themselves.

## Data Model Changes

### `NoiseEvent` (modify `Models/NoiseEvent.swift`)

Add:
```
var canonicalBlobHash: Data          // SHA-256 of signed blob
var signatureDer: Data               // ECDSA signature
var publicKeyFingerprint: Data       // SHA-256 of public key (16-byte prefix shown to user)
var calibrationOffsetAtCapture: Double?
var calibrationStatusAtCapture: String   // "calibrated" | "uncalibrated"
var audioSha256: Data
var rawPeakDb: Double
var rawAverageDb: Double
var signedAt: Date
@Relationship(deleteRule: .cascade) var attachments: [EventAttachment]
@Relationship(deleteRule: .noAction) var auditLog: [AuditLogEntry]
```

Existing `peakDb` and `averageDb` now mean "calibrated" values; a migration populates `rawPeakDb`/`rawAverageDb` = existing values and `calibrationStatusAtCapture = "uncalibrated"` for pre-migration rows.

### `EventAttachment` (new, `Models/EventAttachment.swift`)

```
@Model EventAttachment {
  id: UUID
  parentEventId: UUID
  addedAt: Date
  exifCapturedAt: Date?
  imageFileRelPath: String
  sha256: Data
  signatureDer: Data
  publicKeyFingerprint: Data
}
```

Existing photo handling (currently inline bytes on `NoiseEvent`, per current code) migrates to this model.

### `AuditLogEntry` (new, `Models/AuditLogEntry.swift`)

See D5.

## Module Boundaries

New files, grouped by responsibility:

```
SoundCase/
├── Crypto/
│   ├── SigningKey.swift           // Secure Enclave key lifecycle
│   ├── EventSigner.swift          // canonical blob → signed NoiseEvent
│   ├── AttachmentSigner.swift     // photo signing
│   ├── AuditChain.swift           // append + verify hash chain
│   └── Hasher.swift               // SHA-256 streaming
├── Calibration/
│   ├── CalibrationStore.swift     // offset persistence
│   └── CalibrationService.swift   // guided capture logic
├── Identity/
│   └── IdentityStore.swift        // displayName + public key PEM
├── Models/
│   ├── NoiseEvent.swift           // modified
│   ├── EventAttachment.swift      // new
│   └── AuditLogEntry.swift        // new
├── Report/
│   ├── PDFReportGenerator.swift   // modified
│   ├── PDFIntegritySection.swift  // new: per-event block + cover summary
│   └── PDFVerificationAppendix.swift  // new: Appendix A
└── Views/
    ├── Settings/
    │   ├── IdentityView.swift     // new
    │   ├── CalibrationView.swift  // new
    │   └── FirstLaunchSheet.swift // new
    └── Components/
        ├── CalibrationBadge.swift // new
        └── IntegrityBadge.swift   // new (verified/unverified/tampered)
```

Each file is <300 lines. Each has one clear purpose and a test peer in `SoundCaseTests/`.

## Testing Strategy

**TDD. Every task writes the test first.**

- **Unit tests for Crypto/**: key generation idempotent, sign → verify round-trip, modified blob fails verification, audit chain verifies intact, audit chain detects single-entry tamper, audit chain detects reorder.
- **Unit tests for Calibration/**: offset applied correctly to raw readings, cleared offset returns to uncalibrated, guided capture computes correct delta.
- **Unit tests for Models**: migration from old schema populates raw fields and uncalibrated status, deletion writes final audit entry.
- **Integration tests**: full capture → sign → export PDF → re-read PDF → verify signature using OpenSSL-compatible output (via a helper that reproduces the canonical blob from stored fields).
- **Snapshot tests** for the PDF verification appendix layout.

Existing 8 tests across 4 suites continue to pass; migration test ensures old events survive.

## Migration

On first launch of the new version:

1. If no identity exists: show first-launch sheet (blocking modal) — enter display name, generate Secure Enclave key, write identity record.
2. Run SwiftData migration: for each existing `NoiseEvent`, copy `peakDb`/`averageDb` to `rawPeakDb`/`rawAverageDb`, set `calibrationStatusAtCapture = "uncalibrated"`, compute `audioSha256` by re-reading the stored file, generate a synthetic `signatureDer` with action `importedUnsigned` (clearly marked in the PDF as "imported from pre-signing version"), create an initial `AuditLogEntry` with action `importedUnsigned`.
3. Migrate any existing inline photo bytes to `EventAttachment` rows, hash + sign each with `addedAt = now`, mark in audit log as `importedUnsigned`.

The honest framing: pre-v1.1 events are not forgeries, but they also aren't cryptographically attested for the capture moment. The PDF says so.

## Success Criteria

1. A user can record an event, export a PDF, hand that PDF to a third party, and the third party can verify every signature offline using only OpenSSL and the instructions in Appendix A.
2. A modified audio file, modified capture time, or modified dB reading causes verification to fail with a clear message.
3. The audit log for any event is internally consistent (every `entryHash` verifies, every `previousHash` links correctly).
4. A user who deletes an event can recover it within 90 days; after recovery, the audit log shows both the deletion and recovery.
5. RecordView and every PDF clearly shows calibration status; an uncalibrated reading is never presented as authoritative.
6. All existing tests pass; new tests cover sign/verify, chain integrity, chain tamper detection, migration, and calibration math.
7. First-launch flow for new users adds at most one screen and 15 seconds.
8. Existing users see a one-time migration screen explaining why their old events show "imported from pre-signing version."

## Open Questions (resolved by author discretion for spec, revisit in plan if any arise)

None — remaining details (exact SwiftData predicate syntax, canonical JSON library, PEM encoding helper) are implementation choices for the plan phase.
