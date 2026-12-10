import Foundation

struct LibraryItem: Codable, Identifiable, Equatable {
    enum Status: Codable, Equatable {
        case ready
        case fetching
        case failed(String)
    }

    let id: String
    var kind: SharedItem.Kind
    var title: String
    var url: URL?
    var created: Date
    var status: Status
    var heard = 0         // sentences fully heard, for Continue
    var sentenceCount = 0
}

/// Saved items: `Application Support/Library/<id>/item.json` plus
/// `content.txt`. Text stays on disk so a long article isn't held in memory
/// next to Kokoro.
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    let root: URL
    private let fm = FileManager.default

    init(root: URL? = nil) {
        let base = root ?? (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true))!
            .appendingPathComponent("Library", isDirectory: true)
        self.root = base
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        load()
    }

    func contains(_ id: String) -> Bool { items.contains { $0.id == id } }
    func item(_ id: String) -> LibraryItem? { items.first { $0.id == id } }

    /// Adds a shared item. Returns nil if that id was already imported.
    @discardableResult
    func add(_ shared: SharedItem) -> LibraryItem? {
        guard !contains(shared.id) else { return nil }
        let text = shared.text.map(Self.clean)
        var item = LibraryItem(id: shared.id, kind: shared.kind,
                               title: Self.title(for: shared, text: text),
                               url: shared.url, created: shared.created,
                               status: shared.kind == .link ? .fetching : .ready)
        if let text {
            item.sentenceCount = SpeechText.sentences(text, kind: shared.kind).count
            write(text, for: item.id)
        }
        save(item)
        items.insert(item, at: 0)
        items.sort { $0.created > $1.created }
        return item
    }

    func text(_ id: String) -> String? {
        try? String(contentsOf: folder(id).appendingPathComponent("content.txt"), encoding: .utf8)
    }

    /// A fetched link becomes an article.
    func setArticle(_ id: String, title: String?, text: String) {
        let text = Self.clean(text)
        write(text, for: id)
        update(id) {
            $0.kind = .article
            if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { $0.title = t }
            $0.status = .ready
            $0.sentenceCount = SpeechText.sentences(text, kind: .article).count
        }
    }

    func update(_ id: String, _ change: (inout LibraryItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[i]
        change(&item)
        guard item != items[i] else { return }
        items[i] = item
        save(item)
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        try? fm.removeItem(at: folder(id))
    }

    // MARK: - Files

    private func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        items = dirs.compactMap { dir -> LibraryItem? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("item.json")) else { return nil }
            return try? decoder.decode(LibraryItem.self, from: data)
        }
        .map { (item: LibraryItem) -> LibraryItem in
            // A fetch interrupted by quitting the app can be retried.
            var item = item
            if item.status == .fetching { item.status = .failed("The download was interrupted.") }
            return item
        }
        .sorted { $0.created > $1.created }
    }

    private func save(_ item: LibraryItem) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? fm.createDirectory(at: folder(item.id), withIntermediateDirectories: true)
        try? encoder.encode(item).write(to: folder(item.id).appendingPathComponent("item.json"), options: .atomic)
    }

    private func write(_ text: String, for id: String) {
        try? fm.createDirectory(at: folder(id), withIntermediateDirectories: true)
        try? text.write(to: folder(id).appendingPathComponent("content.txt"), atomically: true, encoding: .utf8)
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func title(for shared: SharedItem, text: String?) -> String {
        if let t = shared.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, shared.kind != .selection {
            return t
        }
        if let text, !text.isEmpty {
            let words = text.split(whereSeparator: \.isWhitespace).prefix(8).joined(separator: " ")
            return words.count < text.count ? words + "…" : words
        }
        return shared.url?.host() ?? "Untitled"
    }
}

/// Turns saved text into sentences to speak. Articles arrive as light
/// markdown from the page extractor: headings stay as their own sentence
/// and the markers aren't read aloud.
enum SpeechText {
    static func sentences(_ text: String, kind: SharedItem.Kind) -> [String] {
        Speaker.split(kind == .selection ? text : spoken(text))
    }

    static func spoken(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { raw -> String in
            var line = raw.trimmingCharacters(in: .whitespaces)
            var heading = false
            if line.hasPrefix("#") {
                line = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                heading = true
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = String(line.dropFirst(2))
                heading = true // list items read as separate sentences too
            }
            if heading, let last = line.last, !".!?:;".contains(last) { line += "." }
            return line
        }
        .joined(separator: "\n")
    }
}
