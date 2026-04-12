import Foundation
import SwiftData

@Model
final class NoiseEvent {
    var id: UUID
    var createdAt: Date
    var startTime: Date
    var endTime: Date
    var peakDB: Double        // calibrated (== raw if uncalibrated)
    var averageDB: Double
    var rawPeakDB: Double
    var rawAverageDB: Double
    var dbSamples: [Double]
    var tag: String
    var notes: String
    var latitude: Double?
    var longitude: Double?
    var address: String?
    var audioFilename: String
    var photoFilename: String?

    // Integrity
    var audioSha256: Data
    var canonicalBlobHash: Data
    var signatureDer: Data
    var publicKeyFingerprint: Data
    var signedAt: Date?
    var calibrationOffsetAtCapture: Double?
    var calibrationStatusAtCapture: String
    var importedUnsigned: Bool
    var monitorTriggerJSON: String?

    var duration: TimeInterval { endTime.timeIntervalSince(startTime) }

    /// Designated init with full integrity + calibration context.
    init(
        startTime: Date,
        endTime: Date,
        peakDB: Double,
        averageDB: Double,
        rawPeakDB: Double,
        rawAverageDB: Double,
        dbSamples: [Double],
        tag: String,
        notes: String,
        audioFilename: String,
        calibrationOffsetAtCapture: Double?,
        calibrationStatusAtCapture: String
    ) {
        self.id = UUID()
        self.createdAt = Date()
        self.startTime = startTime
        self.endTime = endTime
        self.peakDB = peakDB
        self.averageDB = averageDB
        self.rawPeakDB = rawPeakDB
        self.rawAverageDB = rawAverageDB
        self.dbSamples = dbSamples
        self.tag = tag
        self.notes = notes
        self.audioFilename = audioFilename
        self.audioSha256 = Data()
        self.canonicalBlobHash = Data()
        self.signatureDer = Data()
        self.publicKeyFingerprint = Data()
        self.calibrationOffsetAtCapture = calibrationOffsetAtCapture
        self.calibrationStatusAtCapture = calibrationStatusAtCapture
        self.importedUnsigned = false
        self.monitorTriggerJSON = nil
    }

    /// Convenience init for callers that don't yet thread calibration through.
    /// Treats readings as uncalibrated and sets raw == calibrated.
    convenience init(
        startTime: Date,
        endTime: Date,
        peakDB: Double,
        averageDB: Double,
        dbSamples: [Double],
        tag: String,
        notes: String,
        audioFilename: String
    ) {
        self.init(
            startTime: startTime,
            endTime: endTime,
            peakDB: peakDB,
            averageDB: averageDB,
            rawPeakDB: peakDB,
            rawAverageDB: averageDB,
            dbSamples: dbSamples,
            tag: tag,
            notes: notes,
            audioFilename: audioFilename,
            calibrationOffsetAtCapture: nil,
            calibrationStatusAtCapture: CalibrationStatus.uncalibrated.rawValue
        )
    }
}
