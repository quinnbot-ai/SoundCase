import SwiftUI

struct EventCard: View {
    let event: NoiseEvent

    private var dbColor: Color {
        if event.peakDB >= 80 { return .red }
        if event.peakDB >= 60 { return .yellow }
        return .green
    }

    private var tagIcon: String {
        switch event.tag {
        case "neighbor": return "person.2.fill"
        case "construction": return "hammer.fill"
        case "dog": return "dog.fill"
        case "bar": return "music.note"
        default: return "waveform"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack {
                Text("\(Int(event.peakDB))")
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                Text("dB")
                    .font(.caption2)
            }
            .foregroundStyle(dbColor)
            .frame(width: 50)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: tagIcon)
                        .font(.caption)
                        .foregroundStyle(.gray)
                    Text(event.tag.capitalized)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                }

                Text(event.startTime, style: .date)
                    .font(.caption)
                    .foregroundStyle(.gray)
                +
                Text(" ")
                +
                Text(event.startTime, style: .time)
                    .font(.caption)
                    .foregroundStyle(.gray)

                if !event.notes.isEmpty {
                    Text(event.notes)
                        .font(.caption)
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(formatDuration(event.duration))
                .font(.caption.monospaced())
                .foregroundStyle(.gray)
        }
        .padding()
        .background(Color.gray.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
