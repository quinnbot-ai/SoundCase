import Foundation
import SwiftData

@MainActor
final class LegacyEventMigrator {
    private let context: ModelContext
    private let signingKey: SigningKey
    private let actorName: String
    private let actorDevice: String
    private let documentsURL: URL

    init(context: ModelContext, signingKey: SigningKey, actorName: String, actorDevice: String, documentsURL: URL) {
        self.context = context
        self.signingKey = signingKey
        self.actorName = actorName
        self.actorDevice = actorDevice
        self.documentsURL = documentsURL
    }

    func run() throws {
        let events = try context.fetch(FetchDescriptor<NoiseEvent>())
        for event in events where event.signatureDer.isEmpty {
            if event.rawPeakDB == 0 { event.rawPeakDB = event.peakDB }
            if event.rawAverageDB == 0 { event.rawAverageDB = event.averageDB }
            event.calibrationStatusAtCapture = "uncalibrated"
            event.calibrationOffsetAtCapture = nil
            event.importedUnsigned = true

            let audioURL = documentsURL.appendingPathComponent(event.audioFilename)
            if FileManager.default.fileExists(atPath: audioURL.path) {
                event.audioSha256 = (try? Hasher.sha256OfFile(at: audioURL)) ?? Data()
            }
            event.publicKeyFingerprint = signingKey.publicKeyFingerprint
            event.signedAt = Date()

            let entry = try AuditChain.append(
                eventId: event.id, action: .importedUnsigned,
                details: "Migrated from pre-v1.1 SoundCase",
                previousEntries: [], actorName: actorName, actorDevice: actorDevice,
                signingKey: signingKey
            )
            context.insert(entry)
        }
        try context.save()
    }
}
