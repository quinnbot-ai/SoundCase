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
