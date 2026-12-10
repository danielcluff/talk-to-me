import Foundation
import UIKit

/// Appends timestamped lines to Documents/talkbench-log.txt (visible in Files
/// and Finder) and keeps the latest lines for the screen.
final class Log: ObservableObject {
    static let shared = Log()

    @Published private(set) var lines: [String] = []
    let url: URL
    private let queue = DispatchQueue(label: "talkbench.log")
    private let start = Date()

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = docs.appendingPathComponent("talkbench-log.txt")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    /// Thread-safe. `appState` is read on the main thread by the caller's
    /// choice; worker threads pass the state they last saw.
    func add(_ message: String) {
        let t = String(format: "%8.2f", Date().timeIntervalSince(start))
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(t)s \(message)"
        queue.async { [url] in
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data("\(stamp) \(line)\n".utf8))
                try? h.close()
            }
        }
        DispatchQueue.main.async {
            self.lines.append(line)
            if self.lines.count > 200 { self.lines.removeFirst(self.lines.count - 200) }
        }
    }

    func clear() {
        queue.async { [url] in try? Data().write(to: url) }
        DispatchQueue.main.async { self.lines.removeAll() }
    }
}
