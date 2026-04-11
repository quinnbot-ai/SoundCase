import SwiftUI
import SwiftData

struct ReportView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \NoiseEvent.startTime, order: .reverse) private var allEvents: [NoiseEvent]

    @State private var selectedRange = DateRangeOption.last7Days
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var customEnd = Date()
    @State private var showShareSheet = false
    @State private var pdfData: Data?

    enum DateRangeOption: String, CaseIterable {
        case last7Days = "Last 7 Days"
        case last30Days = "Last 30 Days"
        case allTime = "All Time"
        case custom = "Custom"
    }

    private var filteredEvents: [NoiseEvent] {
        let now = Date()
        switch selectedRange {
        case .last7Days:
            let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: now)!
            return allEvents.filter { $0.startTime >= cutoff }
        case .last30Days:
            let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now)!
            return allEvents.filter { $0.startTime >= cutoff }
        case .allTime:
            return allEvents
        case .custom:
            return allEvents.filter { $0.startTime >= customStart && $0.startTime <= customEnd }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Picker("Period", selection: $selectedRange) {
                            ForEach(DateRangeOption.allCases, id: \.self) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)

                        if selectedRange == .custom {
                            DatePicker("From", selection: $customStart, displayedComponents: .date)
                            DatePicker("To", selection: $customEnd, displayedComponents: .date)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Report Preview")
                                .font(.headline)
                                .foregroundStyle(.white)

                            HStack {
                                PreviewStat(label: "Events", value: "\(filteredEvents.count)")
                                PreviewStat(label: "Peak dB", value: "\(Int(filteredEvents.map(\.peakDB).max() ?? 0))")
                                PreviewStat(label: "Period", value: selectedRange.rawValue)
                            }
                        }
                        .padding()
                        .background(Color.gray.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button {
                            generateAndShare()
                        } label: {
                            Label("Generate PDF Report", systemImage: "doc.text")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(filteredEvents.isEmpty ? Color.gray : Color.red)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(filteredEvents.isEmpty)
                    }
                    .padding()
                }
            }
            .navigationTitle("Report")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .sheet(isPresented: $showShareSheet) {
                if let data = pdfData {
                    ShareSheet(items: [data])
                }
            }
        }
    }

    private func generateAndShare() {
        let generator = PDFReportGenerator()
        let events = filteredEvents
        let counts = auditCountsByEventId(for: events)
        pdfData = generator.generateReport(
            events: events,
            dateRange: selectedRange.rawValue,
            auditCountProvider: { counts[$0.id] ?? 0 }
        )
        showShareSheet = true

        // Record exportedPdf audit entry for each event
        if let key = try? SigningKey.loadOrCreate() {
            let name = IdentityStore().current()?.displayName ?? "Unknown"
            let log = AuditLogService(
                context: modelContext, signingKey: key,
                actorName: name, actorDevice: UIDevice.current.model
            )
            for event in events {
                try? log.record(eventId: event.id, action: .exportedPdf, details: nil)
            }
        }
    }

    private func auditCountsByEventId(for events: [NoiseEvent]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for event in events {
            let id = event.id
            let fetch = FetchDescriptor<AuditLogEntry>(predicate: #Predicate { $0.eventId == id })
            counts[id] = (try? modelContext.fetchCount(fetch)) ?? 0
        }
        return counts
    }
}

struct PreviewStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.bold().monospaced())
                .foregroundStyle(.white)
            Text(label)
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
