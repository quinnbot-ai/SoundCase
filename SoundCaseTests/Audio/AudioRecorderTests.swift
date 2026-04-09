import Testing
@testable import SoundCase

@Suite("AudioRecorder")
struct AudioRecorderTests {

    @MainActor
    @Test("Initial state is idle")
    func initialState() {
        let recorder = AudioRecorder()
        #expect(recorder.isRecording == false)
        #expect(recorder.currentDB == 0.0)
        #expect(recorder.peakDB == 0.0)
        #expect(recorder.elapsedTime == 0.0)
        #expect(recorder.dbSamples.isEmpty)
    }

    @MainActor
    @Test("Filename generated with timestamp format")
    func filenameFormat() {
        let recorder = AudioRecorder()
        let filename = recorder.generateFilename()
        #expect(filename.hasPrefix("event_"))
        #expect(filename.hasSuffix(".m4a"))
    }
}
