import SwiftUI
import SwiftData

@main
struct SoundCaseApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [NoiseEvent.self, EventAttachment.self, AuditLogEntry.self, DeletedEventRecord.self, MonitorSession.self])
    }
}
