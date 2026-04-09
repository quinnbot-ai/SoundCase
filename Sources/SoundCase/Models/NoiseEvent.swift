import Foundation
import SwiftData

@Model
public final class NoiseEvent {
    public var id: UUID
    public var createdAt: Date
    public var startTime: Date
    public var endTime: Date
    public var peakDB: Double
    public var averageDB: Double
    public var dbSamples: [Double]
    public var tag: String
    public var notes: String
    public var latitude: Double?
    public var longitude: Double?
    public var address: String?
    public var audioFilename: String
    public var photoFilename: String?

    public var duration: TimeInterval {
        endTime.timeIntervalSince(startTime)
    }

    public init(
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
