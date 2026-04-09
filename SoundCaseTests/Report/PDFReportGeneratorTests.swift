import Foundation
import Testing
@testable import SoundCase

@Suite("PDFReportGenerator")
struct PDFReportGeneratorTests {

    @Test("Generate PDF with events returns non-empty data")
    func generatePDF() throws {
        let events = [
            NoiseEvent(
                startTime: Date().addingTimeInterval(-3600),
                endTime: Date().addingTimeInterval(-3570),
                peakDB: 85.0,
                averageDB: 72.0,
                dbSamples: [70, 80, 85, 75],
                tag: "neighbor",
                notes: "Loud party upstairs",
                audioFilename: "test1.m4a"
            ),
            NoiseEvent(
                startTime: Date().addingTimeInterval(-7200),
                endTime: Date().addingTimeInterval(-7140),
                peakDB: 68.0,
                averageDB: 55.0,
                dbSamples: [50, 60, 68],
                tag: "dog",
                notes: "Barking next door",
                audioFilename: "test2.m4a"
            )
        ]

        let generator = PDFReportGenerator()
        let data = generator.generateReport(events: events, dateRange: "Last 7 Days")
        #expect(data.count > 0)
    }

    @Test("Generate PDF with no events returns data")
    func generateEmptyPDF() throws {
        let generator = PDFReportGenerator()
        let data = generator.generateReport(events: [], dateRange: "All Time")
        #expect(data.count > 0)
    }
}
