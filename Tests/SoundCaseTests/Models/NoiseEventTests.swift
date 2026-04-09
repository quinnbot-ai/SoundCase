import Foundation
import Testing
import SwiftData
@testable import SoundCase

@Suite("NoiseEvent Model")
struct NoiseEventTests {
    @Test("Create event with required fields")
    func createEvent() throws {
        let event = NoiseEvent(
            startTime: Date(),
            endTime: Date().addingTimeInterval(30),
            peakDB: 78.5,
            averageDB: 65.2,
            dbSamples: [60.0, 65.0, 78.5, 70.0],
            tag: "neighbor",
            notes: "Loud music at 2am",
            audioFilename: "event_2026-04-08_0214.m4a"
        )
        #expect(event.peakDB == 78.5)
        #expect(event.tag == "neighbor")
        #expect(event.latitude == nil)
        #expect(event.photoFilename == nil)
    }

    @Test("Create event with location and photo")
    func createEventWithOptionals() throws {
        let event = NoiseEvent(
            startTime: Date(),
            endTime: Date().addingTimeInterval(60),
            peakDB: 85.0,
            averageDB: 72.0,
            dbSamples: [70.0, 85.0, 75.0],
            tag: "construction",
            notes: "Jackhammer outside",
            audioFilename: "event_2026-04-08_0900.m4a"
        )
        event.latitude = 37.7749
        event.longitude = -122.4194
        event.address = "123 Main St, San Francisco, CA"
        event.photoFilename = "event_2026-04-08_0900.jpg"

        #expect(event.latitude == 37.7749)
        #expect(event.address == "123 Main St, San Francisco, CA")
        #expect(event.photoFilename == "event_2026-04-08_0900.jpg")
    }

    @Test("Duration computed correctly")
    func duration() throws {
        let start = Date()
        let end = start.addingTimeInterval(45)
        let event = NoiseEvent(
            startTime: start,
            endTime: end,
            peakDB: 70.0,
            averageDB: 65.0,
            dbSamples: [],
            tag: "dog",
            notes: "",
            audioFilename: "test.m4a"
        )
        #expect(event.duration == 45.0)
    }
}
