import SwiftUI

struct CalibrationBadge: View {
    let state: CalibrationState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.status == .calibrated ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            Text(labelText)
                .font(.caption2.bold())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(state.status == .calibrated ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))
        .foregroundStyle(state.status == .calibrated ? Color.green : Color.orange)
        .clipShape(Capsule())
    }

    private var labelText: String {
        switch state.status {
        case .calibrated:
            let offset = state.offsetDb ?? 0
            return "CALIBRATED \(String(format: "%+.1f", offset)) dB"
        case .uncalibrated:
            return "UNCALIBRATED"
        }
    }
}
