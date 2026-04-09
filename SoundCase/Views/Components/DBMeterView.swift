import SwiftUI

struct DBMeterView: View {
    let currentDB: Double
    let peakDB: Double

    private var meterColor: Color {
        if currentDB >= 80 { return .red }
        if currentDB >= 60 { return .yellow }
        return .green
    }

    private var normalizedValue: Double {
        min(currentDB / 130.0, 1.0)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.gray.opacity(0.3), lineWidth: 12)

            Circle()
                .trim(from: 0, to: normalizedValue)
                .stroke(meterColor, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.1), value: currentDB)

            VStack(spacing: 4) {
                Text("\(Int(currentDB))")
                    .font(.system(size: 48, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                Text("dB")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text("Peak: \(Int(peakDB)) dB")
                    .font(.caption2)
                    .foregroundStyle(peakDB >= 80 ? .red : .gray)
            }
        }
        .frame(width: 200, height: 200)
    }
}
