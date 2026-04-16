import SwiftUI
import PhotosUI
import AVFoundation

struct RecordView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var recorder = AudioRecorder()
    @State private var locationManager = LocationManager()

    @State private var showForm = false
    @State private var selectedTag = "neighbor"
    @State private var notes = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var showMicDeniedAlert = false
    @State private var showRecordingErrorAlert = false
    @State private var recordingErrorMessage = ""
    @State private var showSaveErrorAlert = false
    @State private var saveErrorMessage = ""

    private let tags = ["neighbor", "construction", "dog", "bar", "other"]

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 32) {
                    if !showForm {
                        recordingView
                    } else {
                        postRecordingForm
                    }
                }
                .padding()
            }
            .navigationTitle("Record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if recorder.isRecording {
                            _ = recorder.stopRecording()
                        }
                        dismiss()
                    }
                    .foregroundStyle(.gray)
                }
            }
        }
        .interactiveDismissDisabled(recorder.isRecording)
        .alert("Microphone Access Required", isPresented: $showMicDeniedAlert) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("SoundCase needs microphone access to record noise events. Please enable it in Settings > Privacy > Microphone.")
        }
        .alert("Recording Error", isPresented: $showRecordingErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recordingErrorMessage)
        }
        .alert("Failed to Save Event", isPresented: $showSaveErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage)
        }
    }

    private var recordingView: some View {
        VStack(spacing: 32) {
            Spacer()

            DBMeterView(currentDB: recorder.currentDB, peakDB: recorder.peakDB)

            Text(formatTime(recorder.elapsedTime))
                .font(.system(size: 24, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)

            Text("Avg: \(Int(recorder.averageDB)) dB")
                .font(.subheadline)
                .foregroundStyle(.gray)

            CalibrationBadge(state: CalibrationStore().current())

            Spacer()

            Button {
                if recorder.isRecording {
                    handleStopRecording()
                } else {
                    handleStartRecording()
                }
            } label: {
                Circle()
                    .fill(recorder.isRecording ? .red : .white)
                    .frame(width: 80, height: 80)
                    .overlay {
                        if recorder.isRecording {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(.white)
                                .frame(width: 28, height: 28)
                        }
                    }
            }
            .padding(.bottom, 40)
        }
    }

    private var postRecordingForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Add Details")
                    .font(.title2.bold())
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Source")
                        .font(.subheadline)
                        .foregroundStyle(.gray)
                    Picker("Tag", selection: $selectedTag) {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag.capitalized).tag(tag)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Notes")
                        .font(.subheadline)
                        .foregroundStyle(.gray)
                    TextEditor(text: $notes)
                        .frame(minHeight: 80)
                        .scrollContentBackground(.hidden)
                        .background(Color.gray.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(.white)
                }

                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label("Attach Photo", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.gray.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(.white)
                }
                .onChange(of: selectedPhoto) { _, newItem in
                    Task {
                        photoData = try? await newItem?.loadTransferable(type: Data.self)
                    }
                }

                Button {
                    saveEvent()
                } label: {
                    Text("Save Evidence")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.red)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.top)
            }
        }
    }

    private func handleStartRecording() {
        let permission = AVAudioSession.sharedInstance().recordPermission
        switch permission {
        case .denied:
            showMicDeniedAlert = true
            return
        case .undetermined:
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    if granted {
                        self.startRecordingWithErrorHandling()
                    } else {
                        self.showMicDeniedAlert = true
                    }
                }
            }
            return
        case .granted:
            startRecordingWithErrorHandling()
        @unknown default:
            startRecordingWithErrorHandling()
        }
    }

    private func startRecordingWithErrorHandling() {
        locationManager.requestLocation()
        do {
            try recorder.startRecording()
        } catch {
            recordingErrorMessage = error.localizedDescription
            showRecordingErrorAlert = true
        }
    }

    private func handleStopRecording() {
        _ = recorder.stopRecording()
        showForm = true
    }

    private func saveEvent() {
        guard let url = recorder.audioURL else { return }
        let filename = url.lastPathComponent

        var photoFilename: String?
        if let photoData {
            let photoName = filename.replacingOccurrences(of: ".m4a", with: ".jpg")
            let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let photoURL = documentsPath.appendingPathComponent(photoName)
            try? photoData.write(to: photoURL)
            photoFilename = photoName
        }

        let calibration = CalibrationStore().current()
        let input = EventCaptureService.CaptureInput(
            audioURL: url,
            startTime: Date().addingTimeInterval(-recorder.elapsedTime),
            endTime: Date(),
            peakDB: recorder.peakDB,
            averageDB: recorder.averageDB,
            rawPeakDB: recorder.rawPeakDB == 0 ? recorder.peakDB : recorder.rawPeakDB,
            rawAverageDB: recorder.rawAverageDB == 0 ? recorder.averageDB : recorder.rawAverageDB,
            dbSamples: recorder.dbSamples,
            tag: selectedTag,
            notes: notes,
            calibrationOffsetAtCapture: calibration.offsetDb,
            calibrationStatusAtCapture: calibration.status.rawValue,
            latitude: locationManager.latitude,
            longitude: locationManager.longitude,
            address: locationManager.address
        )

        do {
            let key = try SigningKey.loadOrCreate()
            let service = EventCaptureService(
                context: modelContext, signingKey: key,
                identityStore: IdentityStore(),
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
            )
            let event = try service.finalize(input)
            event.photoFilename = photoFilename
            try modelContext.save()
            dismiss()
        } catch {
            saveErrorMessage = "Could not save evidence: \(error.localizedDescription)"
            showSaveErrorAlert = true
        }
    }

    private func formatTime(_ interval: TimeInterval) -> String {
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
