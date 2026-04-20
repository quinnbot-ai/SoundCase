import Foundation
import SwiftData
import UIKit

@MainActor
final class EventCaptureService {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let identityStore: IdentityStore
    private let appVersion: String

    init(context: ModelContext, signingKey: SigningKey, identityStore: IdentityStore, appVersion: String) {
        self.context = context
        self.signingKey = signingKey
        self.identityStore = identityStore
        self.appVersion = appVersion
    }

    struct CaptureInput {
        let audioURL: URL
        let startTime: Date
        let endTime: Date
        let peakDB: Double
        let averageDB: Double
        let rawPeakDB: Double
        let rawAverageDB: Double
        let dbSamples: [Double]
        let tag: String
        let notes: String
        let calibrationOffsetAtCapture: Double?
        let calibrationStatusAtCapture: String
        let latitude: Double?
        let longitude: Double?
        let address: String?
    }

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

    @discardableResult
    func finalize(_ input: CaptureInput) throws -> NoiseEvent {
        let event = NoiseEvent(
            startTime: input.startTime, endTime: input.endTime,
            peakDB: input.peakDB, averageDB: input.averageDB,
            rawPeakDB: input.rawPeakDB, rawAverageDB: input.rawAverageDB,
            dbSamples: input.dbSamples, tag: input.tag, notes: input.notes,
            audioFilename: input.audioURL.lastPathComponent,
            calibrationOffsetAtCapture: input.calibrationOffsetAtCapture,
            calibrationStatusAtCapture: input.calibrationStatusAtCapture
        )
        event.latitude = input.latitude
        event.longitude = input.longitude
        event.address = input.address

        let displayName = identityStore.current()?.displayName ?? "Unknown"
        try EventSigner.sign(
            event: event, audioURL: input.audioURL, signingKey: signingKey,
            displayName: displayName, appVersion: appVersion
        )
        context.insert(event)

        let createdEntry = try AuditChain.append(
            eventId: event.id, action: .created, details: nil,
            previousEntries: [], actorName: displayName, actorDevice: UIDevice.current.model,
            signingKey: signingKey
        )
        context.insert(createdEntry)
        try context.save()
        return event
    }
}
