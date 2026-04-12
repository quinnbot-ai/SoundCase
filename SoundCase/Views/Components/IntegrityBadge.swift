import SwiftUI

struct IntegrityBadge: View {
    let verified: Bool

    var body: some View {
        Label(
            verified ? "Audit log verified" : "Audit log BROKEN",
            systemImage: verified ? "checkmark.shield.fill" : "xmark.shield.fill"
        )
        .foregroundStyle(verified ? Color.green : Color.red)
        .font(.caption.bold())
    }
}
