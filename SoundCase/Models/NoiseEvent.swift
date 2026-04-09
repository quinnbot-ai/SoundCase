import Foundation
import SwiftData

@Model
final class NoiseEvent {
    var id: UUID
    var createdAt: Date
    var startTime: Date
    var endTime: Date
    var peakDB: Double
    var averageDB: Double
    var dbSamples: [Double]
    var tag: String
    var notes: String
    var latitude: Double?
    var longitude: Double?
    var address: String?
    var audioFilename: String
    var photoFilename: String?

    var duration: TimeInterval {
        endTime.timeIntervalSince(startTime)
    }

    init(
        startTime: Date,
        endTime: Date,
        peakDB: Double,
        averageDB: Double,
        dbSamples: [Double],
        tag: String,
        notes: String,
        audioFilename: String
    ) {
        self.id = UUID()
        self.createdAt = Date()
        self.startTime = startTime
        self.endTime = endTime
        self.peakDB = peakDB
        self.averageDB = averageDB
        self.dbSamples = dbSamples
        self.tag = tag
        self.notes = notes
        self.audioFilename = audioFilename
    }
}
