import SwiftUI
import AVFoundation

struct EventDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let event: NoiseEvent

    @State private var audioPlayer: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var showDeleteConfirmation = false
    @State private var isEditing = false
    @State private var editedNotes = ""
    @State private var editedTag = ""

    private let tags = ["neighbor", "construction", "dog", "bar", "other"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    StatBlock(label: "Peak", value: "\(Int(event.peakDB)) dB", color: event.peakDB >= 80 ? .red : .yellow)
                    StatBlock(label: "Average", value: "\(Int(event.averageDB)) dB", color: .gray)
                    StatBlock(label: "Duration", value: formatDuration(event.duration), color: .gray)
                }

                if !event.dbSamples.isEmpty {
                    VStack(alignment: .leading) {
                        Text("Noise Level Over Time")
                            .font(.subheadline.bold())
                            .foregroundStyle(.gray)
                        DBChartView(samples: event.dbSamples)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    MetadataRow(icon: "clock", label: "Started", value: event.startTime.formatted(date: .abbreviated, time: .shortened))
                    MetadataRow(icon: "tag", label: "Source", value: event.tag.capitalized)

                    if let address = event.address {
                        MetadataRow(icon: "location", label: "Location", value: address)
                    } else if let lat = event.latitude, let lon = event.longitude {
                        MetadataRow(icon: "location", label: "GPS", value: String(format: "%.4f, %.4f", lat, lon))
                    }
                }

                Button {
                    togglePlayback()
                } label: {
                    Label(isPlaying ? "Stop Playback" : "Play Recording", systemImage: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.gray.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(.white)
                }

                if let photoFilename = event.photoFilename {
                    let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    let photoURL = documentsPath.appendingPathComponent(photoFilename)
                    if let data = try? Data(contentsOf: photoURL), let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                if !event.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notes")
                            .font(.subheadline.bold())
                            .foregroundStyle(.gray)
                        Text(event.notes)
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding()
        }
        .background(Color.black)
        .navigationTitle("Event Detail")
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Edit") {
                        editedNotes = event.notes
                        editedTag = event.tag
                        isEditing = true
                    }
                    Button("Delete", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("Delete this event?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteEvent() }
        }
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                Form {
                    Picker("Source", selection: $editedTag) {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag.capitalized).tag(tag)
                        }
                    }
                    Section("Notes") {
                        TextEditor(text: $editedNotes)
                            .frame(minHeight: 80)
                    }
                }
                .navigationTitle("Edit Event")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isEditing = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            event.notes = editedNotes
                            event.tag = editedTag
                            isEditing = false
                        }
                    }
                }
            }
        }
    }

    private func togglePlayback() {
        if isPlaying {
            audioPlayer?.stop()
            isPlaying = false
            return
        }
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = documentsPath.appendingPathComponent(event.audioFilename)
        audioPlayer = try? AVAudioPlayer(contentsOf: url)
        audioPlayer?.play()
        isPlaying = true
    }

    private func deleteEvent() {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: documentsPath.appendingPathComponent(event.audioFilename))
        if let photoFilename = event.photoFilename {
            try? FileManager.default.removeItem(at: documentsPath.appendingPathComponent(photoFilename))
        }
        modelContext.delete(event)
        dismiss()
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

struct StatBlock: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.bold().monospaced())
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color.gray.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct MetadataRow: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(.gray)
                .frame(width: 24)
            Text(label)
                .foregroundStyle(.gray)
            Spacer()
            Text(value)
                .foregroundStyle(.white)
        }
    }
}
