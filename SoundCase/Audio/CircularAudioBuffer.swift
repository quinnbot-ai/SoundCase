import Foundation

/// Fixed-capacity ring buffer of Float32 audio frames (mono).
/// Writes that exceed capacity overwrite the oldest frames.
/// `snapshot()` returns frames in chronological order, oldest first.
final class CircularAudioBuffer {
    let capacityFrames: Int
    let sampleRate: Double
    private var storage: [Float]
    private var head: Int = 0
    private var filled: Int = 0

    init(sampleRate: Double, seconds: Double) {
        self.sampleRate = sampleRate
        self.capacityFrames = Int((sampleRate * seconds).rounded())
        self.storage = Array(repeating: 0, count: max(1, capacityFrames))
    }

    func write(_ frames: UnsafePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        var srcIndex = 0
        var remaining = frameCount
        if remaining > capacityFrames {
            srcIndex = remaining - capacityFrames
            remaining = capacityFrames
        }
        for i in 0..<remaining {
            storage[head] = frames[srcIndex + i]
            head = (head + 1) % capacityFrames
        }
        filled = min(capacityFrames, filled + remaining)
    }

    func snapshot() -> [Float] {
        guard filled > 0 else { return [] }
        if filled < capacityFrames {
            return Array(storage[0..<filled])
        }
        let tail = Array(storage[head..<capacityFrames])
        let front = Array(storage[0..<head])
        return tail + front
    }

    func clear() {
        head = 0
        filled = 0
    }
}
