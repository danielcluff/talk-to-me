import SwiftUI

@main
struct TalkToMeApp: App {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            LibraryView(model: model, library: model.library, speaker: model.speaker, prepared: model.prepared)
                .onChange(of: phase, initial: true) { _, phase in
                    if phase == .active { model.importInbox() }
                }
        }
    }
}
