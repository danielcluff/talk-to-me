import SwiftUI

@main
struct TalkBenchApp: App {
    @StateObject private var speaker = Speaker()
    @StateObject private var bench = Bench()

    var body: some Scene {
        WindowGroup {
            ContentView(speaker: speaker, library: speaker.library, bench: bench, log: Log.shared)
        }
    }
}
