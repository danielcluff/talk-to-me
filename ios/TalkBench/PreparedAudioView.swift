import SwiftUI

struct PreparedAudioView: View {
    @ObservedObject var library: PreparedLibrary
    @ObservedObject var speaker: Speaker
    let text: String
    let suggestedTitle: String
    let mode: EngineMode
    let threads: Int
    let benchRunning: Bool

    @State private var name = ""
    @State private var minutes = 0
    @AppStorage("deletePreparedAfterListening") private var deleteAfter = true
    @State private var removal: PreparedRecording?

    private static func time(_ seconds: Double) -> String {
        Duration.seconds(Int(seconds)).formatted(.time(pattern: .minuteSecond))
    }

    var body: some View {
        Section {
            TextField(suggestedTitle, text: $name)
                .accessibilityLabel("Recording name")
            Picker("Prepare", selection: $minutes) {
                Text("Whole section").tag(0)
                Text("About 5 minutes").tag(5)
                Text("About 15 minutes").tag(15)
            }
            Toggle("Delete after listening", isOn: $deleteAfter)
            if library.preparing {
                ProgressView(value: library.progress)
                Button("Cancel preparation", role: .cancel) { library.cancel() }
            } else {
                Button("Prepare audio") {
                    let entered = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    var title = String((entered.isEmpty ? suggestedTitle : entered).prefix(120))
                    if minutes > 0 { title += " · First \(minutes) min" }
                    library.prepare(text: text, title: title, minutes: minutes, deleteWhenFinished: deleteAfter,
                                    mode: mode, threads: Int32(threads))
                }
                .disabled(speaker.isRunning || benchRunning || library.store == nil)
            }
            if !library.status.isEmpty { Text(library.status).font(.footnote) }
        } header: {
            Text("Prepare a section")
        } footer: {
            Text("Keep TalkBench open while it prepares speech. Once ready, the recording can play with the screen locked.")
        }

        Section {
            if library.items.isEmpty { Text("No prepared recordings").foregroundStyle(.secondary) }
            ForEach(library.items) { record in
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.title).font(.headline)
                    Text("\(Self.time(record.duration)) · \(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file)) · \(record.deleteWhenFinished ? "Delete after listening" : "Keep after listening")")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        if speaker.preparedID == record.id {
                            Button(speaker.isPaused ? "Resume" : "Pause") {
                                speaker.isPaused ? speaker.resume() : speaker.pause()
                            }
                            Button("Stop") { speaker.stop() }
                        } else {
                            Button(record.position > 0 ? "Resume at \(Self.time(record.position))" : "Play recording") {
                                speaker.playPrepared(record)
                            }
                            .disabled(library.preparing || benchRunning)
                        }
                        Spacer()
                        Menu {
                            Button(record.deleteWhenFinished ? "Keep after listening" : "Delete after listening") {
                                library.setRetention(id: record.id, deleteWhenFinished: !record.deleteWhenFinished)
                            }
                            Button("Delete recording", role: .destructive) { removal = record }
                        } label: {
                            Image(systemName: "ellipsis.circle").accessibilityLabel("Options for \(record.title)")
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            if let error = speaker.playbackError { Text(error).foregroundStyle(.red) }
        } header: {
            let bytes = library.items.reduce(Int64(0)) { $0 + $1.bytes }
            Text("Prepared audio · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
        }
        .alert("Delete this recording?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { record in
            Button("Delete audio", role: .destructive) {
                if speaker.preparedID == record.id { speaker.stop() }
                library.remove(record)
            }
            Button("Cancel", role: .cancel) {}
        } message: { record in Text(record.title) }
    }
}
