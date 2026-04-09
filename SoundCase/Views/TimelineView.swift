import SwiftUI
import SwiftData

struct TimelineView: View {
    @Query(sort: \NoiseEvent.startTime, order: .reverse) private var events: [NoiseEvent]
    @State private var showRecordSheet = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if events.isEmpty {
                    emptyState
                } else {
                    eventList
                }
            }
            .navigationTitle("SoundCase")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Text("\(events.count) events")
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                recordButton
            }
            .sheet(isPresented: $showRecordSheet) {
                RecordView()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.badge.plus")
                .font(.system(size: 48))
                .foregroundStyle(.gray)
            Text("Tap + to log your first noise event")
                .foregroundStyle(.gray)
        }
    }

    private var eventList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(events) { event in
                    NavigationLink(value: event) {
                        EventCard(event: event)
                    }
                }
            }
            .padding()
        }
        .navigationDestination(for: NoiseEvent.self) { event in
            EventDetailView(event: event)
        }
    }

    private var recordButton: some View {
        Button {
            showRecordSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.title2.bold())
                .frame(width: 56, height: 56)
                .background(Color.red)
                .foregroundStyle(.white)
                .clipShape(Circle())
                .shadow(radius: 4)
        }
        .padding(24)
    }
}
