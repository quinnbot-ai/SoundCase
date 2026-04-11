import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink(destination: IdentityView()) {
                    Label("Identity", systemImage: "person.crop.circle")
                }
                NavigationLink(destination: CalibrationView()) {
                    Label("Calibration", systemImage: "tuningfork")
                }
            }
            .navigationTitle("Settings")
        }
    }
}
