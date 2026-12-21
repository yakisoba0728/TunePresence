import SwiftUI
import TunePresenceCore

@main
struct TunePresenceApp: App {
    var body: some Scene {
        MenuBarExtra("TunePresence", systemImage: "music.note") {
            Text("TunePresence is starting…")
                .padding()
        }
        .menuBarExtraStyle(.window)
    }
}
