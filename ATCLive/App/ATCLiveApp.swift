import SwiftUI

@main
struct ATCLiveApp: App {
    @State private var session = FlightSession()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .preferredColorScheme(.dark)
                .task { await session.loadSelectedModel() }
        }
    }
}

struct RootView: View {
    @Environment(FlightSession.self) private var session

    var body: some View {
        TabView {
            LiveView()
                .tabItem { Label("Live", systemImage: "waveform") }
            FlightsView()
                .tabItem { Label("Flights", systemImage: "list.bullet.rectangle") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(Theme.accent)
    }
}
