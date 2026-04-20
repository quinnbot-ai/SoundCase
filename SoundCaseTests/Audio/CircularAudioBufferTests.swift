import Testing
import Foundation
@testable import SoundCase

@Suite("CircularAudioBuffer")
struct CircularAudioBufferTests {
    @Test("Empty buffer returns empty snapshot")
    func emptySnapshot() {
        let buf = CircularAudioBuffer(sampleRate: 44100, seconds: 1.0)
        #expect(buf.snapshot().isEmpty)
    }

    @Test("Write less than capacity returns exactly what was written")
    func partialWrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0)
        let frames: [Float] = [1, 2, 3, 4, 5]
        frames.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 5)
        }
        #expect(buf.snapshot() == [1, 2, 3, 4, 5])
    }

    @Test("Write to capacity returns the full buffer oldest-first")
    func fullWrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0)
        let input = (0..<100).map { Float($0) }
        input.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 100)
        }
        #expect(buf.snapshot() == input)
    }

    @Test("Overwrite discards oldest frames")
    func overwrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0)
        let first = (0..<100).map { Float($0) }
        let second: [Float] = [1000, 1001, 1002]
        first.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 100)
        }
        second.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 3)
        }
        let snap = buf.snapshot()
        #expect(snap.count == 100)
        #expect(snap.first == 3)
        #expect(snap.last == 1002)
    }

    @Test("Large overwrite that exceeds capacity keeps only the last capacity frames")
    func largeOverwrite() {
        let buf = CircularAudioBuffer(sampleRate: 100, seconds: 1.0)
        let input = (0..<250).map { Float($0) }
        input.withUnsafeBufferPointer { ptr in
            buf.write(ptr.baseAddress!, frameCount: 250)
        }
        let snap = buf.snapshot()
        #expect(snap.count == 100)
        #expect(snap.first == 150)
        #expect(snap.last == 249)
    }
}
