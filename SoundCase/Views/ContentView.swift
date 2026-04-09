import SwiftUI

struct ContentView: View {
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
        }
        .preferredColorScheme(.dark)
    }
}
