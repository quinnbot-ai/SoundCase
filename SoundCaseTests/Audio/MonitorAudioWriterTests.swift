import Testing
import Foundation
import AVFoundation
@testable import SoundCase

@Suite("MonitorAudioWriter")
struct MonitorAudioWriterTests {
    @Test("Flushing a circular buffer writes frames to a readable m4a file")
    func flushAndWrite() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monwriter-\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try MonitorAudioWriter(url: url, sampleRate: 44100, channels: 1)
        let buffer = CircularAudioBuffer(sampleRate: 44100, seconds: 1.0)
        let tone = (0..<44100).map { Float(sin(2.0 * .pi * 440.0 * Double($0) / 44100.0) * 0.5) }
        tone.withUnsafeBufferPointer { ptr in
            buffer.write(ptr.baseAddress!, frameCount: 44100)
        }
        try writer.writeFramesFromBuffer(buffer)
        try writer.close()

        #expect(FileManager.default.fileExists(atPath: url.path))
        let audioFile = try AVAudioFile(forReading: url)
        #expect(audioFile.length > 0)
    }

    @Test("Writing additional live frames appends to the same file")
    func appendLiveFrames() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monwriter-\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try MonitorAudioWriter(url: url, sampleRate: 44100, channels: 1)
        let first = [Float](repeating: 0.1, count: 4410)
        let second = [Float](repeating: 0.2, count: 4410)

        try first.withUnsafeBufferPointer { ptr in
            try writer.writeFrames(ptr.baseAddress!, frameCount: 4410)
        }
        try second.withUnsafeBufferPointer { ptr in
            try writer.writeFrames(ptr.baseAddress!, frameCount: 4410)
        }
        try writer.close()

        let audioFile = try AVAudioFile(forReading: url)
        let duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
        #expect(duration >= 0.15)
    }
}
