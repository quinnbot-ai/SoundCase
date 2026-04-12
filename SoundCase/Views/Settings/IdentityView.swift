import SwiftUI

struct IdentityView: View {
    @State private var identity: Identity? = IdentityStore().current()
    @State private var editedName: String = ""

    var body: some View {
        Form {
            Section("Display name") {
                TextField("Name", text: $editedName)
                Button("Save") {
                    let trimmed = editedName.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    IdentityStore().updateDisplayName(trimmed)
                    identity = IdentityStore().current()
                }
                .disabled(editedName.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Section("Signing key") {
                LabeledContent("Fingerprint") {
                    Text(identity?.publicKeyFingerprintHex.prefix(32).description ?? "—")
                        .font(.footnote.monospaced())
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let pem = identity?.publicKeyPEM {
                    ShareLink(item: pem, preview: SharePreview("SoundCase public key")) {
                        Label("Share public key (PEM)", systemImage: "square.and.arrow.up")
                    }
                }
            }

            Section {
                Text("Older reports keep the name and key they were signed with. Reinstalling the app generates a new key — existing reports still verify against their embedded key.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Identity")
        .onAppear {
            identity = IdentityStore().current()
            editedName = identity?.displayName ?? ""
        }
    }
}
