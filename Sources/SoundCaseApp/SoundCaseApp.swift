import SwiftUI
import SwiftData
import SoundCase

@main
struct SoundCaseApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: NoiseEvent.self)
    }
}
