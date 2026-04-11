import SwiftUI

struct FirstLaunchSheet: View {
    @Binding var isPresented: Bool
    @State private var name: String = ""
    let onSave: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 48))
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top)

            Text("Welcome to SoundCase")
                .font(.title2).bold()

            Text("Your evidence reports will be signed with this name. You can change it later, but older reports keep the name they were signed with.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField("Your name", text: $name)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

            Button {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return }
                onSave(trimmed)
                isPresented = false
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)

            Spacer()
        }
        .padding()
        .interactiveDismissDisabled(true)
    }
}
