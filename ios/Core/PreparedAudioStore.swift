import CryptoKit
import Foundation

struct PreparedRecording: Codable, Identifiable {
    let id: String
    let title: String
    let created: Date
    let duration: Double
    let bytes: Int64
    var position: Double = 0
    var deleteWhenFinished: Bool

    var filename: String {
        // Keep the filename readable, bounded and a single filesystem component.
        let words = title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let stem = String(words.joined(separator: "-").unicodeScalars.prefix(44))
        return "TalkToMe-\(stem.isEmpty ? "Section" : stem)-\(id.prefix(8)).m4a"
    }

    static func identifier(text: String, minutes: Int) -> String {
        let key = "kokoro-82m-default-v1/aac64/\(minutes)\n" + text
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Only generated audio lives under this root. Each completed directory is
/// published in a single rename after both the audio and manifest are closed.
struct PreparedAudioStore {
    let root: URL
    private let fm = FileManager.default

    init(root: URL) throws {
        self.root = root
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: root.path)
        #endif
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    func recordings() throws -> [PreparedRecording] {
        var results: [PreparedRecording] = []
        for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let name = folder.lastPathComponent
            if name.hasPrefix(".preparing-") || name.hasPrefix(".deleting-") {
                try fm.removeItem(at: folder)
                continue
            }
            guard name.count == 64, name.allSatisfy(\.isHexDigit) else { continue }
            let record = try JSONDecoder().decode(PreparedRecording.self, from: Data(contentsOf: manifest(in: folder)))
            guard record.id == name, fm.fileExists(atPath: audioURL(record).path) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            results.append(record)
        }
        return results.sorted { $0.created > $1.created }
    }

    func makeStagingDirectory() throws -> URL {
        let url = root.appendingPathComponent(".preparing-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func publish(_ record: PreparedRecording, from staging: URL) throws {
        try write(record, in: staging)
        try fm.moveItem(at: staging, to: directory(record))
    }

    func save(_ record: PreparedRecording) throws { try write(record, in: directory(record)) }

    func remove(_ record: PreparedRecording) throws {
        let discarded = root.appendingPathComponent(".deleting-" + record.id)
        if fm.fileExists(atPath: directory(record).path) {
            try fm.moveItem(at: directory(record), to: discarded)
        }
        // If removal is interrupted, startup finishes deleting this directory.
        if fm.fileExists(atPath: discarded.path) { try fm.removeItem(at: discarded) }
    }

    func audioURL(_ record: PreparedRecording) -> URL { directory(record).appendingPathComponent(record.filename) }

    private func directory(_ record: PreparedRecording) -> URL { root.appendingPathComponent(record.id, isDirectory: true) }
    private func manifest(in folder: URL) -> URL { folder.appendingPathComponent("recording.json") }
    private func write(_ record: PreparedRecording, in folder: URL) throws {
        try JSONEncoder().encode(record).write(to: manifest(in: folder), options: .atomic)
    }
}
