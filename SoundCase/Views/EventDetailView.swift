import SwiftUI
import SwiftData
import AVFoundation
import UIKit

struct EventDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let event: NoiseEvent

    @State private var audioPlayer: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var playerDelegate = AudioPlayerDelegate()
    @State private var showDeleteConfirmation = false
    @State private var isEditing = false
    @State private var editedNotes = ""
    @State private var editedTag = ""
    @State private var auditEntries: [AuditLogEntry] = []
    @State private var chainVerified: Bool = false
    @State private var viewLogged = false

    private let tags = ["neighbor", "construction", "dog", "bar", "other"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    StatBlock(label: "Peak", value: "\(Int(event.peakDB)) dB", color: event.peakDB >= 80 ? .red : .yellow)
                    StatBlock(label: "Average", value: "\(Int(event.averageDB)) dB", color: .gray)
                    StatBlock(label: "Duration", value: formatDuration(event.duration), color: .gray)
                }

                HStack {
                    CalibrationBadge(state: calibrationStateAtCapture)
                    if !auditEntries.isEmpty {
                        IntegrityBadge(verified: chainVerified)
                    }
                }

                if event.importedUnsigned {
                    Text("Imported from pre-signing version")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.15))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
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

                if !auditEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Audit Log")
                            .font(.subheadline.bold())
                            .foregroundStyle(.gray)
                        ForEach(auditEntries, id: \.id) { entry in
                            HStack(alignment: .top) {
                                Text("#\(entry.sequence)")
                                    .foregroundStyle(.gray)
                                    .frame(width: 28, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(entry.action.rawValue) · \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))")
                                        .foregroundStyle(.white)
                                    if let details = entry.details, !details.isEmpty {
                                        Text(details)
                                            .font(.caption)
                                            .foregroundStyle(.gray)
                                    }
                                }
                            }
                            .font(.caption.monospaced())
                        }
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
            Button("Delete", role: .destructive) { softDeleteEvent() }
        } message: {
            Text("This will permanently delete this event.")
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
                        Button("Save") { commitEdits() }
                    }
                }
            }
        }
        .onAppear {
            reloadAuditEntries()
            logViewedOnce()
        }
    }

    private var calibrationStateAtCapture: CalibrationState {
        let status: CalibrationStatus = event.calibrationStatusAtCapture == "calibrated" ? .calibrated : .uncalibrated
        return CalibrationState(
            status: status,
            offsetDb: event.calibrationOffsetAtCapture,
            method: .manual,
            calibratedAt: nil
        )
    }

    private func auditLogService() -> AuditLogService? {
        guard let key = try? SigningKey.loadOrCreate() else { return nil }
        let name = IdentityStore().current()?.displayName ?? "Unknown"
        return AuditLogService(
            context: modelContext, signingKey: key,
            actorName: name, actorDevice: UIDevice.current.model
        )
    }

    private func reloadAuditEntries() {
        guard let service = auditLogService() else { return }
        let entries = (try? service.entries(forEventId: event.id)) ?? []
        auditEntries = entries
        if let key = try? SigningKey.loadOrCreate() {
            chainVerified = (try? AuditChain.verify(entries: entries, signingKey: key)) ?? false
        }
    }

    private func logViewedOnce() {
        guard !viewLogged else { return }
        viewLogged = true
        try? auditLogService()?.record(eventId: event.id, action: .viewed, details: nil)
        reloadAuditEntries()
    }

    private func commitEdits() {
        let notesChanged = editedNotes != event.notes
        let tagChanged = editedTag != event.tag
        let oldNotes = event.notes
        let oldTag = event.tag
        event.notes = editedNotes
        event.tag = editedTag
        if notesChanged {
            try? auditLogService()?.record(
                eventId: event.id, action: .notesEdited,
                details: "from \"\(oldNotes.prefix(40))\" to \"\(editedNotes.prefix(40))\""
            )
        }
        if tagChanged {
            try? auditLogService()?.record(
                eventId: event.id, action: .titleEdited,
                details: "tag: \(oldTag) → \(editedTag)"
            )
        }
        reloadAuditEntries()
        isEditing = false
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
        playerDelegate.onFinish = { isPlaying = false }
        audioPlayer?.delegate = playerDelegate
        audioPlayer?.play()
        isPlaying = true
    }

    private func softDeleteEvent() {
        guard let service = auditLogService() else {
            modelContext.delete(event)
            dismiss()
            return
        }
        let deletion = EventDeletionService(context: modelContext, auditLog: service)
        do {
            try deletion.softDelete(event: event)
        } catch {
            print("Soft delete failed: \(error)")
            modelContext.delete(event)
        }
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

class AudioPlayerDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: (() -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish?()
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
