import Foundation

enum PDFVerificationAppendix {
    static func text(publicKeyPEM: String, displayName: String) -> String {
        """
        APPENDIX A — OFFLINE VERIFICATION

        This report was signed by "\(displayName)" using an ECDSA P-256 key bound to
        the recording device. Signatures cover the audio hash, timestamp, GPS
        coordinates (if captured), raw and calibrated dB readings, and the
        calibration offset in effect at capture time. They do NOT cover
        user-editable fields (title, notes, tags).

        To verify any event's signature offline with OpenSSL:

        1. Save the public key below as public_key.pem
        2. Reconstruct the canonical JSON blob from this report's per-event fields
           (see schema below) and save as event.canonical.json
        3. Save the base64-decoded signature bytes as event.sig
        4. Run:

           openssl dgst -sha256 -verify public_key.pem \\
             -signature event.sig \\
             event.canonical.json

        A successful verification prints "Verified OK".

        PUBLIC KEY:

        \(publicKeyPEM)

        CANONICAL BLOB SCHEMA (v1):

        Keys sorted alphabetically, no whitespace, UTF-8, LF terminator.
        Fields: audio {sha256, durationSeconds, sampleRate, format},
                capturedAt, db {peak, average, rawPeak, rawAverage, weighting,
                calibrationOffsetDb, calibrationStatus},
                device {model, osVersion, appVersion, publicKeyFingerprintSha256},
                eventId, identity {displayName},
                location {latitude, longitude, capturedAt} (nullable),
                schemaVersion.

        AUDIT CHAIN

        Each event has a hash-chained audit log. Entries are signed individually
        and chained via previousHash. A broken chain indicates tampering.
        """
    }
}
