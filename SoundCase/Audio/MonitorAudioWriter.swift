import AVFoundation
import Foundation

final class MonitorAudioWriter {
    private var audioFile: AVAudioFile?
    private let format: AVAudioFormat
    private(set) var framesWritten: AVAudioFramePosition = 0

    init(url: URL, sampleRate: Double, channels: Int) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ) else {
            throw NSError(domain: "MonitorAudioWriter", code: 1)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        self.audioFile = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        self.format = format
    }

    func writeFramesFromBuffer(_ buffer: CircularAudioBuffer) throws {
        let frames = buffer.snapshot()
        guard !frames.isEmpty else { return }
        try frames.withUnsafeBufferPointer { ptr in
            try writeFrames(ptr.baseAddress!, frameCount: frames.count)
        }
    }

    func writeFrames(_ frames: UnsafePointer<Float>, frameCount: Int) throws {
        guard frameCount > 0, let audioFile else { return }
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw NSError(domain: "MonitorAudioWriter", code: 2)
        }
        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)
        if let channelData = pcmBuffer.floatChannelData?[0] {
            for i in 0..<frameCount {
                channelData[i] = frames[i]
            }
        }
        try audioFile.write(from: pcmBuffer)
        framesWritten += AVAudioFramePosition(frameCount)
    }

    func close() throws {
        // Release file reference so AVAudioFile finalizes the M4A header on dealloc
        audioFile = nil
    }
}
