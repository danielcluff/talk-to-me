import Foundation

/// What the Share extension hands to the app. The extension may run while the
/// app is closed, so items wait in the App Group's Inbox until the app imports
/// them.
struct SharedItem: Codable, Equatable {
    enum Kind: String, Codable {
        case selection  // exactly the text the listener selected
        case article    // readable text extracted from the open page
        case link       // only a URL; the app fetches and extracts it
    }

    var id: String = UUID().uuidString
    var created: Date = Date()
    var kind: Kind
    var title: String?
    var url: URL?
    var text: String?
}

/// One directory per item: `Inbox/<id>/item.json`. The extension writes into
/// `Inbox/.staging-<id>` and renames it into place, so the app never sees a
/// half-written item. The app imports by id (a repeat import is a no-op) and
/// then deletes the directory, so an item is imported once even if either
/// process dies in between.
struct Inbox {
    static let appGroup = "group.dev.talktome"

    let root: URL
    private let fm = FileManager.default

    /// nil when the App Group isn't available (entitlement missing).
    static func shared() -> Inbox? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        return Inbox(root: container.appendingPathComponent("Inbox", isDirectory: true))
    }

    init(root: URL) { self.root = root }

    func write(_ item: SharedItem) throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".staging-\(item.id)", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(item).write(to: staging.appendingPathComponent("item.json"), options: .atomic)
        try fm.moveItem(at: staging, to: root.appendingPathComponent(item.id, isDirectory: true))
        Self.postArrival()
    }

    // MARK: - Arrival notice
    // A Darwin notification tells a running app to import now. It carries no
    // data; the inbox is the source of truth.

    static let arrivalName = "dev.talktome.inbox.arrived" as CFString

    static func postArrival() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(arrivalName), nil, nil, true)
    }

    /// Calls `handler` on the main queue whenever an item arrives. One observer per process.
    static func observeArrivals(_ handler: @escaping () -> Void) {
        arrivalHandler = handler
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { Inbox.arrivalHandler?() }
        }, arrivalName, nil, .deliverImmediately)
    }

    private nonisolated(unsafe) static var arrivalHandler: (() -> Void)?

    /// Ready items, oldest first, with the directory to remove once imported.
    func pending() -> [(item: SharedItem, directory: URL)] {
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return dirs
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .compactMap { dir in
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("item.json")),
                      let item = try? decoder.decode(SharedItem.self, from: data) else { return nil }
                return (item, dir)
            }
            .sorted { $0.item.created < $1.item.created }
    }

    func remove(_ directory: URL) { try? fm.removeItem(at: directory) }

    /// Staging directories left by an extension that was killed mid-write.
    func removeAbandonedStaging(olderThan age: TimeInterval = 3600) {
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for dir in dirs where dir.lastPathComponent.hasPrefix(".staging-") {
            let modified = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(modified) > age { try? fm.removeItem(at: dir) }
        }
    }
}

/// Decides what a share means. Kept free of extension APIs so it can be tested.
enum ShareClassifier {
    struct Input {
        var pageTitle: String?
        var pageURL: URL?
        var pageSelection: String?   // from Safari's preprocessing script
        var pageArticle: String?     // from Safari's preprocessing script
        var text: String?            // plain text from the host app
        var url: URL?                // a URL from the host app
    }

    static func classify(_ input: Input) -> SharedItem? {
        let url = input.pageURL ?? input.url ?? input.text.flatMap(bareURL)
        if let sel = nonEmpty(input.pageSelection) {
            return SharedItem(kind: .selection, title: nonEmpty(input.pageTitle), url: url, text: sel)
        }
        if let text = nonEmpty(input.text), bareURL(text) == nil, !isTitleOnly(text, for: input) {
            // A host that shares a selection may add a link to its source;
            // the selection is still what to read.
            return SharedItem(kind: .selection, title: nonEmpty(input.pageTitle), url: url, text: text)
        }
        if let article = nonEmpty(input.pageArticle), article.count >= 200 {
            return SharedItem(kind: .article, title: nonEmpty(input.pageTitle), url: url, text: article)
        }
        if let url, url.scheme == "http" || url.scheme == "https" {
            return SharedItem(kind: .link, title: nonEmpty(input.pageTitle) ?? nonEmpty(input.text), url: url)
        }
        return nil
    }

    /// Apps that share a link often add the page title as text. Reading the
    /// title alone is never what was meant.
    private static func isTitleOnly(_ text: String, for input: Input) -> Bool {
        guard input.url != nil || input.pageURL != nil else { return false }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let title = input.pageTitle, t == title.trimmingCharacters(in: .whitespacesAndNewlines) { return true }
        return t.count < 120 && !t.contains("\n") && !t.contains(". ")
    }

    static func bareURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace), let url = URL(string: t),
              url.scheme == "http" || url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
