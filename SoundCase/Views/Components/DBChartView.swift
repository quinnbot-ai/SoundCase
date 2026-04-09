import SwiftUI
import Charts

struct DBChartView: View {
    let samples: [Double]

    var body: some View {
        Chart {
            ForEach(Array(samples.enumerated()), id: \.offset) { index, db in
                LineMark(
                    x: .value("Time", index),
                    y: .value("dB", db)
                )
                .foregroundStyle(colorForDB(db))

                AreaMark(
                    x: .value("Time", index),
                    y: .value("dB", db)
                )
                .foregroundStyle(
                    .linearGradient(
                        colors: [colorForDB(db).opacity(0.3), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic) { value in
                AxisValueLabel {
                    if let seconds = value.as(Int.self) {
                        Text("\(seconds)s")
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: [0, 30, 60, 80, 100, 130]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let db = value.as(Int.self) {
                        Text("\(db)")
                    }
                }
            }
        }
        .frame(height: 180)
    }

    private func colorForDB(_ db: Double) -> Color {
        if db >= 80 { return .red }
        if db >= 60 { return .yellow }
        return .green
    }
}
