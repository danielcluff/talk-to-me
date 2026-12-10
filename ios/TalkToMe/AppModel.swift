import Combine
import Foundation
import UIKit

/// App-wide state: the library, the speech player, and imports from the
/// Share extension's inbox.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let library = LibraryStore()
    let prepared = PreparedLibrary()
    let speaker: Speaker
    @Published var path: [String] = []           // item ids pushed in the navigation stack
    @Published private(set) var nowReading: String? // item being streamed
    @Published var inboxError: String?

    /// Foreground Metal synthesis: the phone's CPU can't keep up in the
    /// background (iPhone 12 mini test, docs/IOS_PLAN.md). Prepare for locked listening.
    #if targetEnvironment(simulator)
    let streamMode: EngineMode = .cpu   // the simulator's Metal driver crashes allocating ggml buffers
    #else
    let streamMode: EngineMode = .metal
    #endif
    let cpuThreads: Int32 = 4

    private var fetches: Set<String> = []
    private var bag: Set<AnyCancellable> = []

    private init() {
        speaker = Speaker(library: prepared)
        Inbox.observeArrivals { [weak self] in
            guard UIApplication.shared.applicationState != .background else { return }
            self?.importInbox()
        }
        // Keep each item's place as sentences are heard.
        speaker.$heard
            .removeDuplicates()
            .sink { [weak self] heard in
                guard let self, let id = nowReading else { return }
                library.update(id) { $0.heard = max(0, heard) }
            }
            .store(in: &bag)
        speaker.$isRunning
            .sink { [weak self] running in if !running { self?.nowReading = nil } }
            .store(in: &bag)
    }

    // MARK: - Inbox

    func importInbox() {
        guard let inbox = Inbox.shared() else {
            inboxError = "Shared storage isn’t available, so items shared from other apps can’t arrive. Check the App Group in Signing & Capabilities."
            return
        }
        inboxError = nil
        inbox.removeAbandonedStaging()
        for (item, dir) in inbox.pending() {
            if let added = library.add(item), added.status == .fetching { fetch(added.id) }
            inbox.remove(dir) // also when it was imported before and only the delete was lost
        }
    }

    // MARK: - Adding and fetching

    /// From the Shortcuts action: save, open it, and start reading.
    func addAndRead(_ shared: SharedItem) async {
        guard let item = library.add(shared) else { return }
        path = [item.id]
        if item.status == .fetching { await fetchNow(item.id) }
        if library.item(item.id)?.status == .ready { listen(item.id) }
    }

    func addPasted(_ text: String) {
        let input = ShareClassifier.Input(text: text)
        guard let shared = ShareClassifier.classify(input), let item = library.add(shared) else { return }
        if item.status == .fetching { fetch(item.id) }
    }

    func fetch(_ id: String) {
        Task { await fetchNow(id) }
    }

    private func fetchNow(_ id: String) async {
        guard !fetches.contains(id), let url = library.item(id)?.url else { return }
        fetches.insert(id)
        defer { fetches.remove(id) }
        library.update(id) { $0.status = .fetching }
        do {
            let page = try await ArticleFetcher.fetch(url)
            library.setArticle(id, title: page.title, text: page.text)
        } catch {
            let message = (error as? URLError)?.code == .notConnectedToInternet
                ? "You’re offline. Try again when you’re connected."
                : error.localizedDescription
            library.update(id) { $0.status = .failed(message) }
        }
    }

    // MARK: - Listening

    func spokenText(_ id: String) -> String? {
        guard let item = library.item(id), let text = library.text(id) else { return nil }
        return item.kind == .selection ? text : SpeechText.spoken(text)
    }

    func listen(_ id: String, fromStart: Bool = false) {
        guard let item = library.item(id), let text = spokenText(id) else { return }
        let start = fromStart || item.heard >= item.sentenceCount ? 0 : item.heard
        speaker.start(text: text, from: start, mode: streamMode, threads: cpuThreads)
        nowReading = speaker.isRunning ? id : nil
    }

    func preparedRecording(for id: String) -> PreparedRecording? {
        guard let text = spokenText(id) else { return nil }
        let key = PreparedRecording.identifier(text: text, minutes: 0)
        return prepared.items.first { $0.id == key }
    }

    func prepare(_ id: String) {
        guard let item = library.item(id), let text = spokenText(id) else { return }
        prepared.prepare(text: text, title: item.title, minutes: 0, deleteWhenFinished: true,
                         mode: streamMode, threads: cpuThreads)
    }

    func playPrepared(_ id: String) {
        guard let record = preparedRecording(for: id) else { return }
        speaker.playPrepared(record)
    }
}
