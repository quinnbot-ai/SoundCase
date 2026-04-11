import SwiftUI

struct CalibrationView: View {
    @State private var state: CalibrationState = CalibrationStore().current()
    @State private var offsetInput: String = ""

    var body: some View {
        Form {
            Section("Status") {
                CalibrationBadge(state: state)
                if let date = state.calibratedAt {
                    Text("Set on \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Manual offset") {
                TextField("Offset in dB (e.g. 2.0 or -1.5)", text: $offsetInput)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                Button("Apply") {
                    if let v = Double(offsetInput) {
                        CalibrationStore().setOffset(v, method: .manual)
                        state = CalibrationStore().current()
                        offsetInput = ""
                    }
                }
                .disabled(Double(offsetInput) == nil)
            }

            Section {
                Button("Clear calibration", role: .destructive) {
                    CalibrationStore().clear()
                    state = CalibrationStore().current()
                }
            }

            Section {
                Text("Calibration adjusts your phone's microphone reading to match a reference meter. Set this once with a reference device; all new recordings will use it. Existing recordings keep the calibration they were captured with.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Calibration")
    }
}
