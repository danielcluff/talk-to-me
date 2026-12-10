import AVFoundation
import UIKit

final class PreparedLibrary: ObservableObject {
    @Published private(set) var items: [PreparedRecording] = []
    @Published private(set) var preparing = false
    @Published private(set) var progress = 0.0
    @Published private(set) var status = ""
    private(set) var store: PreparedAudioStore?
    private var cancellation: Progress?
    private var previousIdleSetting = false

    init(root: URL? = nil) {
        do {
            let directory = try root ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("TalkToMe Prepared Audio", isDirectory: true)
            let store = try PreparedAudioStore(root: directory)
            items = try store.recordings()
            self.store = store
        } catch { status = "Couldn’t open prepared audio. \(error.localizedDescription)" }

        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancel()
        }
    }

    func prepare(text: String, title: String, minutes: Int, deleteWhenFinished: Bool, mode: EngineMode, threads: Int32) {
        guard let store, !preparing, UIApplication.shared.applicationState == .active else { return }
        let sentences = Speaker.split(text)
        guard !sentences.isEmpty else { status = "Choose some text to prepare."; return }
        let id = PreparedRecording.identifier(text: text, minutes: minutes)
        if let existing = items.first(where: { $0.id == id }) {
            status = "Already prepared: \(existing.title)"
            return
        }
        preparing = true
        progress = 0
        status = "Preparing \(title)…"
        previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        let cancellation = Progress(totalUnitCount: 1)
        self.cancellation = cancellation
        let thread = Thread {
            let result = Result {
                try TEEngine.workerLock.withLock {
                    try Self.render(store: store, id: id, title: title, sentences: sentences, minutes: minutes,
                                    deleteWhenFinished: deleteWhenFinished, mode: mode, threads: threads, cancellation: cancellation) { fraction in
                        DispatchQueue.main.async { self.progress = fraction }
                    }
                }
            }
            DispatchQueue.main.async {
                defer {
                    self.cancellation = nil
                    self.preparing = false
                    UIApplication.shared.isIdleTimerDisabled = self.previousIdleSetting
                }
                switch result {
                case .success(let (record, staging)):
                    defer { if FileManager.default.fileExists(atPath: staging.path) { try? FileManager.default.removeItem(at: staging) } }
                    guard !cancellation.isCancelled else { self.status = "Preparation cancelled."; return }
                    do {
                        try store.publish(record, from: staging)
                        self.items.insert(record, at: 0)
                        self.status = "Ready: \(record.title)"
                        Log.shared.add("prepared: \(record.bytes) bytes, \(Int(record.duration)) seconds")
                    } catch { self.status = "Couldn’t save audio. \(error.localizedDescription)" }
                case .failure(let error):
                    self.status = cancellation.isCancelled ? "Preparation cancelled." : "Couldn’t prepare audio. \(error.localizedDescription)"
                }
            }
        }
        thread.qualityOfService = .userInitiated
        thread.stackSize = 8 << 20
        thread.start()
    }

    func cancel() {
        guard let cancellation else { return }
        cancellation.cancel()
        status = "Cancelling preparation…"
    }

    func checkpoint(id: String, position: Double) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var record = items[i]
        record.position = min(max(0, position), record.duration)
        update(record, at: i)
    }

    func setRetention(id: String, deleteWhenFinished: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var record = items[i]
        record.deleteWhenFinished = deleteWhenFinished
        update(record, at: i)
    }

    func finished(id: String) {
        guard let record = items.first(where: { $0.id == id }) else { return }
        if record.deleteWhenFinished { remove(record) }
        else { checkpoint(id: id, position: 0) }
    }

    func remove(_ record: PreparedRecording) {
        guard let store else { return }
        do {
            try store.remove(record)
            items.removeAll { $0.id == record.id }
            status = "Removed \(record.title)."
        } catch { status = "Couldn’t remove audio. \(error.localizedDescription)" }
    }

    private func update(_ record: PreparedRecording, at index: Int) {
        guard let store else { return }
        do { try store.save(record); items[index] = record }
        catch { status = "Couldn’t save recording details. \(error.localizedDescription)" }
    }

    private static func render(store: PreparedAudioStore, id: String, title: String, sentences: [String], minutes: Int,
                               deleteWhenFinished: Bool, mode: EngineMode, threads: Int32, cancellation: Progress,
                               progress: (Double) -> Void) throws -> (PreparedRecording, URL) {
        func checkCancellation() throws { if cancellation.isCancelled { throw CancellationError() } }
        try checkCancellation()
        let staging = try store.makeStagingDirectory()
        do {
            var engine: TEEngine?
            do { engine = try TEEngine(useGPU: mode != .cpu, threads: mode == .cpu ? threads : 0) }
            catch {
                try checkCancellation()
                guard mode == .auto else { throw error }
                engine = try TEEngine(useGPU: false, threads: threads)
            }
            let tempAudio = staging.appendingPathComponent("audio.m4a")
            guard let format = AVAudioFormat(standardFormatWithSampleRate: engine!.sampleRate,
                                             channels: AVAudioChannelCount(engine!.channels)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                           AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 64_000]
            var duration = 0.0
            // Release the encoder here so the M4A trailer is on disk before publication.
            do {
                let file = try AVAudioFile(forWriting: tempAudio, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                defer { if #available(iOS 18.0, *) { file.close() } }
                for (i, sentence) in sentences.enumerated() {
                    try checkCancellation()
                    try autoreleasepool {
                        let pcm: [Float]
                        do { pcm = try engine!.synthesize(sentence) }
                        catch {
                            try checkCancellation()
                            guard mode == .auto, engine!.useGPU else { throw error }
                            engine = nil
                            engine = try TEEngine(useGPU: false, threads: threads)
                            pcm = try engine!.synthesize(sentence)
                        }
                        try checkCancellation()
                        guard let buffer = engine!.buffer(for: pcm) else { throw CocoaError(.fileReadCorruptFile) }
                        try file.write(from: buffer)
                        duration += Double(buffer.frameLength) / format.sampleRate
                    }
                    let sectionFraction = Double(i + 1) / Double(sentences.count)
                    let target = Double(minutes * 60)
                    progress(max(sectionFraction, target > 0 ? min(1, duration / target) : 0))
                    if target > 0 && duration >= target { break }
                }
            }
            try checkCancellation()
            let bytes = try tempAudio.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard duration > 0, bytes > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let record = PreparedRecording(id: id, title: title, created: Date(), duration: duration, bytes: Int64(bytes),
                                           deleteWhenFinished: deleteWhenFinished)
            try FileManager.default.moveItem(at: tempAudio, to: staging.appendingPathComponent(record.filename))
            return (record, staging)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }
}
