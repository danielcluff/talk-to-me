import SwiftUI
import UIKit

struct LibraryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryStore
    @ObservedObject var speaker: Speaker
    @ObservedObject var prepared: PreparedLibrary

    var body: some View {
        NavigationStack(path: $model.path) {
            List {
                if let error = model.inboxError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if library.items.isEmpty {
                    ContentUnavailableView("Nothing saved yet",
                                           systemImage: "text.bubble",
                                           description: Text("Select text or open a web page in another app, tap Share, then TalkToMe."))
                }
                ForEach(library.items) { item in
                    NavigationLink(value: item.id) { ItemRow(item: item, reading: model.nowReading == item.id) }
                }
                .onDelete { offsets in
                    for i in offsets { library.remove(library.items[i].id) }
                }
            }
            .navigationTitle("TalkToMe")
            .toolbar {
                // PasteButton reads the clipboard without the system's paste prompt.
                PasteButton(payloadType: String.self) { strings in
                    if let s = strings.first { model.addPasted(s) }
                }
                .labelStyle(.iconOnly)
            }
            .navigationDestination(for: String.self) { id in
                ItemView(model: model, library: library, speaker: speaker, prepared: prepared, id: id)
            }
        }
        // On the stack, not the list, so it stays visible on pushed screens.
        .safeAreaInset(edge: .bottom) {
            if speaker.isRunning { PlayerBar(model: model, speaker: speaker) }
        }
    }
}

private struct ItemRow: View {
    let item: LibraryItem
    let reading: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).lineLimit(2)
                HStack(spacing: 6) {
                    if let host = item.url?.host() { Text(host) }
                    switch item.status {
                    case .fetching: Text("Fetching…")
                    case .failed: Text("Couldn’t fetch").foregroundStyle(.red)
                    case .ready:
                        if item.heard > 0 && item.heard < item.sentenceCount {
                            Text("\(item.heard * 100 / max(1, item.sentenceCount))% heard")
                        }
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            if reading { Spacer(); Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
        }
    }

    private var icon: String {
        switch item.kind {
        case .selection: "text.quote"
        case .article: "doc.richtext"
        case .link: "link"
        }
    }
}

struct PlayerBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var speaker: Speaker

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(model.nowReading.flatMap { model.library.item($0)?.title } ?? "Prepared audio").lineLimit(1)
                if speaker.total > 0 {
                    Text("Sentence \(min(speaker.heard + 1, speaker.total)) of \(speaker.total)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(speaker.isPaused ? "Resume" : "Pause", systemImage: speaker.isPaused ? "play.fill" : "pause.fill") {
                speaker.isPaused ? speaker.resume() : speaker.pause()
            }
            .labelStyle(.iconOnly)
            Button("Stop", systemImage: "stop.fill") { speaker.stop() }
                .labelStyle(.iconOnly)
        }
        .font(.body)
        .padding()
        .background(.bar)
    }
}

struct ItemView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryStore
    @ObservedObject var speaker: Speaker
    @ObservedObject var prepared: PreparedLibrary
    let id: String

    var body: some View {
        if let item = library.item(id) {
            List {
                Section {
                    Text(item.title).font(.headline)
                    if let url = item.url { Link(url.host() ?? url.absoluteString, destination: url).font(.footnote) }
                }
                switch item.status {
                case .fetching:
                    Section { HStack { ProgressView(); Text("Fetching the page…") } }
                case .failed(let message):
                    Section {
                        Text(message).foregroundStyle(.red)
                        Button("Try again") { model.fetch(id) }
                    }
                case .ready:
                    listenSection(item)
                    Section("Text") {
                        Text(library.text(id) ?? "").font(.callout).textSelection(.enabled)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Removed", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func listenSection(_ item: LibraryItem) -> some View {
        Section {
            let partway = item.heard > 0 && item.heard < item.sentenceCount
            Button(partway ? "Continue from sentence \(item.heard + 1)" : "Listen now", systemImage: "play.fill") {
                model.listen(id)
            }
            if partway {
                Button("Start over", systemImage: "backward.end.fill") { model.listen(id, fromStart: true) }
            }
        } footer: {
            Text("Starts after one sentence. On iPhone 12 speech may pause between sentences, and it stops when the phone locks.")
        }
        Section {
            if let record = model.preparedRecording(for: id) {
                Button("Play prepared audio (\(Int(record.duration / 60)) min)", systemImage: "headphones") {
                    model.playPrepared(id)
                }
            } else if prepared.preparing {
                ProgressView(value: prepared.progress) { Text(prepared.status) }
                Button("Cancel", role: .destructive) { prepared.cancel() }
            } else {
                Button("Prepare for locked listening", systemImage: "waveform") { model.prepare(id) }
            }
        } footer: {
            Text("Keep TalkToMe open while it prepares. Then the whole text plays with the phone locked.")
        }
    }
}
