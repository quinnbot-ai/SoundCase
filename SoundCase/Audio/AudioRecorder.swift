import AVFoundation
import Observation

@MainActor
@Observable
final class AudioRecorder {
    var isRecording = false
    var currentDB: Double = 0.0
    var peakDB: Double = 0.0
    var averageDB: Double = 0.0
    var rawPeakDB: Double = 0.0
    var rawAverageDB: Double = 0.0
    var elapsedTime: TimeInterval = 0.0
    var dbSamples: [Double] = []

    private let calibration: CalibrationStore
    private var audioRecorder: AVAudioRecorder?
    private var audioEngine: AVAudioEngine?
    private var timer: Timer?
    private var sampleTimer: Timer?
    private var startTime: Date?
    private var runningTotal: Double = 0.0
    private var sampleCount: Int = 0
    private(set) var audioURL: URL?

    init(calibration: CalibrationStore = CalibrationStore()) {
        self.calibration = calibration
    }

    func generateFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        return "event_\(formatter.string(from: Date())).m4a"
    }

    func startRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default)
        try session.setActive(true)

        let filename = generateFilename()
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = documentsPath.appendingPathComponent(filename)
        audioURL = url

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        audioRecorder = try AVAudioRecorder(url: url, settings: settings)
        audioRecorder?.record()

        audioEngine = AVAudioEngine()
        guard let engine = audioEngine else { return }
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.processAudioBuffer(buffer)
        }

        try engine.start()

        startTime = Date()
        isRecording = true
        peakDB = 0.0
        averageDB = 0.0
        rawPeakDB = 0.0
        rawAverageDB = 0.0
        dbSamples = []
        runningTotal = 0.0
        sampleCount = 0

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let start = self.startTime else { return }
            self.elapsedTime = Date().timeIntervalSince(start)
        }

        sampleTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dbSamples.append(self.currentDB)
        }
    }

    struct StopResult {
        let url: URL
        let peakDB: Double
        let averageDB: Double
        let rawPeakDB: Double
        let rawAverageDB: Double
        let dbSamples: [Double]
        let duration: TimeInterval
    }

    func stopRecording() -> StopResult? {
        audioRecorder?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        timer?.invalidate()
        sampleTimer?.invalidate()
        isRecording = false

        guard let url = audioURL, let start = startTime else { return nil }
        let duration = Date().timeIntervalSince(start)
        let result = StopResult(
            url: url,
            peakDB: peakDB, averageDB: averageDB,
            rawPeakDB: rawPeakDB, rawAverageDB: rawAverageDB,
            dbSamples: dbSamples, duration: duration
        )

        currentDB = 0.0
        elapsedTime = 0.0

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        return result
    }

    nonisolated private func processAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)

        var sum: Float = 0
        for i in 0..<frameLength {
            sum += channelData[i] * channelData[i]
        }
        let rms = sqrt(sum / Float(frameLength))
        let db = max(0, 20 * log10(rms) + 120)
        let clampedDB = min(Double(db), 130.0)

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.currentDB = self.calibration.apply(raw: clampedDB)
            if clampedDB > self.rawPeakDB {
                self.rawPeakDB = clampedDB
                self.peakDB = self.calibration.apply(raw: clampedDB)
            }
            self.runningTotal += clampedDB
            self.sampleCount += 1
            self.rawAverageDB = self.runningTotal / Double(self.sampleCount)
            self.averageDB = self.calibration.apply(raw: self.rawAverageDB)
        }
    }

    #if DEBUG
    func injectRaw(peakDb: Double, averageDb: Double) {
        rawPeakDB = peakDb
        rawAverageDB = averageDb
        peakDB = calibration.apply(raw: peakDb)
        averageDB = calibration.apply(raw: averageDb)
    }
    #endif
}
