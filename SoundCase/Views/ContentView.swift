import SwiftUI
import SwiftData
import UIKit

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var showFirstLaunch = IdentityStore().current() == nil
    @State private var migrationAttempted = false

    var body: some View {
        TabView {
            TimelineView()
                .tabItem {
                    Label("Timeline", systemImage: "list.bullet")
                }

            ReportView()
                .tabItem {
                    Label("Report", systemImage: "doc.text")
                }

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showFirstLaunch) {
            FirstLaunchSheet(isPresented: $showFirstLaunch) { name in
                do {
                    let key = try SigningKey.loadOrCreate()
                    IdentityStore().save(
                        displayName: name,
                        publicKeyPEM: key.publicKeyPEM,
                        publicKeyFingerprintHex: key.publicKeyFingerprint.hexString
                    )
                } catch {
                    print("Identity setup failed: \(error)")
                }
            }
        }
        .task {
            await runMigrationIfNeeded()
        }
    }

    private func runMigrationIfNeeded() async {
        guard !migrationAttempted,
              !UserDefaults.standard.bool(forKey: "migration.v1_1.done"),
              IdentityStore().current() != nil else { return }
        migrationAttempted = true
        do {
            let key = try SigningKey.loadOrCreate()
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let migrator = LegacyEventMigrator(
                context: modelContext, signingKey: key,
                actorName: IdentityStore().current()?.displayName ?? "Unknown",
                actorDevice: UIDevice.current.model,
                documentsURL: docs
            )
            try migrator.run()
            let deletionService = EventDeletionService(
                context: modelContext,
                auditLog: AuditLogService(
                    context: modelContext, signingKey: key,
                    actorName: IdentityStore().current()?.displayName ?? "Unknown",
                    actorDevice: UIDevice.current.model
                )
            )
            try deletionService.purgeExpired()
            UserDefaults.standard.set(true, forKey: "migration.v1_1.done")
        } catch {
            print("Migration failed: \(error)")
        }
    }
}
