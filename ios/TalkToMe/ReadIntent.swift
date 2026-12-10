import AppIntents
import Foundation

/// "Read in TalkToMe": a foreground action for Shortcuts, including
/// share-sheet shortcuts, for when the listener wants speech right away.
struct ReadInTalkToMe: AppIntent {
    static let title: LocalizedStringResource = "Read in TalkToMe"
    static let description = IntentDescription("Saves text or a web page to TalkToMe, opens it and starts reading.")
    static let openAppWhenRun = true

    @Parameter(title: "Text")
    var text: String?

    @Parameter(title: "Web page")
    var url: URL?

    static var parameterSummary: some ParameterSummary {
        Summary("Read \(\.$text) or \(\.$url) in TalkToMe")
    }

    struct NothingToRead: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "There’s nothing to read. Pass some text or a web page link." }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let input = ShareClassifier.Input(text: text, url: url)
        guard let item = ShareClassifier.classify(input) else { throw NothingToRead() }
        await AppModel.shared.addAndRead(item)
        return .result()
    }
}

struct TalkToMeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ReadInTalkToMe(),
                    phrases: ["Read in \(.applicationName)", "Read this with \(.applicationName)"],
                    shortTitle: "Read in TalkToMe",
                    systemImageName: "text.bubble")
    }
}
