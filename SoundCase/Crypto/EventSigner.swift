import Foundation
import UIKit

enum EventSigner {
    static func sign(
        event: NoiseEvent,
        audioURL: URL,
        signingKey: SigningKey,
        displayName: String,
        appVersion: String,
        now: Date = Date()
    ) throws {
        let audioHash = try Hasher.sha256OfFile(at: audioURL)
        event.audioSha256 = audioHash
        event.publicKeyFingerprint = signingKey.publicKeyFingerprint

        let blob = try CanonicalJSON.encode(canonicalDict(
            event: event, audioHash: audioHash, displayName: displayName,
            appVersion: appVersion, fingerprint: signingKey.publicKeyFingerprint
        ))
        let blobHash = Hasher.sha256(blob)
        event.canonicalBlobHash = blobHash
        event.signatureDer = try signingKey.sign(blobHash)
        event.signedAt = now
    }

    static func verify(
        event: NoiseEvent,
        audioURL: URL,
        signingKey: SigningKey,
        displayName: String,
        appVersion: String
    ) throws -> Bool {
        let audioHash = try Hasher.sha256OfFile(at: audioURL)
        guard audioHash == event.audioSha256 else { return false }
        let blob = try CanonicalJSON.encode(canonicalDict(
            event: event, audioHash: audioHash, displayName: displayName,
            appVersion: appVersion, fingerprint: signingKey.publicKeyFingerprint
        ))
        let blobHash = Hasher.sha256(blob)
        guard blobHash == event.canonicalBlobHash else { return false }
        return try signingKey.verify(signature: event.signatureDer, payload: blobHash)
    }

    private static func canonicalDict(
        event: NoiseEvent,
        audioHash: Data,
        displayName: String,
        appVersion: String,
        fingerprint: Data
    ) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var location: Any = NSNull()
        if let lat = event.latitude, let lon = event.longitude {
            location = [
                "latitude": lat,
                "longitude": lon,
                "capturedAt": iso.string(from: event.startTime)
            ] as [String: Any]
        }
        let audio: [String: Any] = [
            "sha256": audioHash.hexString,
            "durationSeconds": event.duration,
            "sampleRate": 44100,
            "format": "m4a-aac"
        ]
        let db: [String: Any] = [
            "peak": event.peakDB,
            "average": event.averageDB,
            "rawPeak": event.rawPeakDB,
            "rawAverage": event.rawAverageDB,
            "weighting": "A",
            "calibrationOffsetDb": event.calibrationOffsetAtCapture as Any? ?? NSNull(),
            "calibrationStatus": event.calibrationStatusAtCapture
        ]
        let device: [String: Any] = [
            "model": UIDevice.current.model,
            "osVersion": UIDevice.current.systemVersion,
            "appVersion": appVersion,
            "publicKeyFingerprintSha256": fingerprint.hexString
        ]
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
