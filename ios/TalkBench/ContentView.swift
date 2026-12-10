import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var speaker: Speaker
    @ObservedObject var library: PreparedLibrary
    @ObservedObject var bench: Bench
    @ObservedObject var log: Log

    @AppStorage("preparePlayback") private var preparePlayback = false
    @AppStorage("mode") private var mode: EngineMode = .auto
    @AppStorage("threads") private var threads = 4
    @AppStorage("repeats") private var repeats = 1
    @AppStorage("customText") private var customText = ""

    private var text: String {
        if !customText.isEmpty { return customText }
        if repeats == 0 { return "The ferry left the harbor just after seven." }
        return Array(repeating: SampleText.passage, count: repeats).joined(separator: "\n\n")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    if customText.isEmpty {
                        Picker("Length", selection: $repeats) {
                            Text("One sentence").tag(0)
                            Text("~2 min").tag(1)
                            Text("~10 min").tag(4)
                            Text("~30 min").tag(12)
                        }
                    } else {
                        Text("Pasted text, \(customText.count) characters").foregroundStyle(.secondary)
                        Button("Use sample text instead") { customText = "" }
                    }
                    Button("Paste text to read") { customText = UIPasteboard.general.string ?? "" }
                }

                Section {
                    Picker("Listening mode", selection: $preparePlayback) {
                        Text("Stream").tag(false)
                        Text("Prepare").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(speaker.isRunning || library.preparing)
                }

                Section("Engine") {
                    Picker("Mode", selection: $mode) {
                        ForEach(EngineMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("CPU threads: \(threads == 0 ? "default" : String(threads))", value: $threads, in: 0...6)
                }

                if preparePlayback {
                    PreparedAudioView(library: library, speaker: speaker, text: text, suggestedTitle: suggestedTitle,
                                      mode: mode, threads: threads, benchRunning: bench.running)
                } else {
                    streamingControls
                }

                Section("Device") {
                    LabeledContent("Memory", value: "\(fmt(speaker.footprint)) MB (peak \(fmt(speaker.peakFootprint)))")
                    LabeledContent("Left before iOS kills the app", value: "\(fmt(speaker.available)) MB")
                    LabeledContent("Thermal", value: speaker.thermal)
                }

                Section("Speed test") {
                    Button(bench.running ? "Running…" : "Run speed test (Metal, CPU×2, CPU×4, CPU×6)") {
                        bench.run(threads: [2, 4, 6])
                    }
                    .disabled(bench.running || speaker.isRunning || library.preparing)
                    ForEach(bench.results) { r in
                        LabeledContent(r.label, value: String(format: "%.2f× · load %d ms · %.0f MB", r.realTime, r.loadMs, r.peakMB))
                    }
                }

                Section("Log") {
                    ShareLink("Share log file", item: log.url)
                    Button("Clear log", role: .destructive) { log.clear() }
                    ForEach(Array(log.lines.suffix(40).reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2.monospaced())
                    }
                }
            }
            .navigationTitle("TalkBench")
        }
    }

    private var suggestedTitle: String {
        if !customText.isEmpty { return String(customText.split(whereSeparator: { $0.isWhitespace }).prefix(7).joined(separator: " ").prefix(64)) }
        if repeats == 0 { return "Ferry crossing · opening line" }
        return "Ferry crossing · " + (repeats == 1 ? "short" : repeats == 4 ? "medium" : "long")
    }

    private var streamingControls: some View {
        Section("Playback") {
            let saved = speaker.savedPosition(for: text)
            if speaker.isRunning {
                HStack {
                    Button(speaker.isPaused ? "Resume" : "Pause") {
                        speaker.isPaused ? speaker.resume() : speaker.pause()
                    }
                    Spacer()
                    Button("Stop", role: .destructive) { speaker.stop() }
                }
                .buttonStyle(.borderless)
            } else {
                Button("Start from the beginning") {
                    speaker.start(text: text, from: 0, mode: mode, threads: Int32(threads))
                }
                if saved > 0 {
                    Button("Continue from sentence \(saved + 1)") {
                        speaker.start(text: text, from: saved, mode: mode, threads: Int32(threads))
                    }
                }
            }
            LabeledContent("Played / ready / total", value: "\(speaker.heard) / \(speaker.synthesized) / \(speaker.total)")
            LabeledContent("Engine", value: speaker.engineLabel)
            LabeledContent("Buffered ahead", value: String(format: "%.1f s", speaker.leadSeconds))
            LabeledContent("First buffer queued", value: speaker.firstQueuedSeconds.map { String(format: "%.2f s", $0) } ?? "–")
            LabeledContent("First buffer finished playing", value: speaker.firstPlayedSeconds.map { String(format: "%.2f s", $0) } ?? "–")
            if let error = speaker.playbackError {
                Text(error).foregroundStyle(.red)
            }
            LabeledContent("Gaps", value: "\(speaker.gaps)")
            if !speaker.currentSentence.isEmpty {
                Text(speaker.currentSentence).font(.callout).foregroundStyle(.secondary)
            }
        }
        .disabled(bench.running)
    }

}

enum SampleText {
    // About 330 words, roughly two minutes of speech.
    static let passage = """
    The ferry left the harbor a little after seven, while the fog was still sitting low over the water. \
    Most of the passengers stayed inside, where the windows were fogged and the coffee was cheap and too hot to drink. \
    A few of us stood on the open deck anyway, holding the rail and watching the town shrink behind us until only the church tower showed above the mist.

    The crossing takes about forty minutes on a calm day. \
    That morning it took nearly an hour, because the captain slowed twice to let a line of fishing boats pass. \
    Nobody seemed to mind. \
    A man in a green coat read a paperback with the cover folded back. \
    Two children counted gulls and argued about whether the same bird could be counted twice. \
    An older woman beside me said she had made this trip every Tuesday for eleven years, and that she still could not tell, from the deck, which way the island lay until it appeared.

    When it did appear, it came all at once. \
    One moment there was nothing ahead but grey, and the next there was a dark line of cliffs with white houses scattered along the top like spilled sugar. \
    The engines dropped to a low hum. \
    Someone opened the cabin door, and the smell of diesel and toast drifted out across the deck.

    The harbor on the island is small, just a concrete pier and a row of stacked lobster pots. \
    A boy in rubber boots caught the rope that was thrown to him and looped it around a post without looking. \
    The ramp came down with a bang. \
    Cars rolled off first, then bicycles, then the rest of us, a little unsteady on legs that had grown used to the swell.

    I stood on the pier for a while after everyone else had gone. \
    The fog was lifting now, peeling back from the water in long strips, and for the first time I could see how far we had come.
    """
}
