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
