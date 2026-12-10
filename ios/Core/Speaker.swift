import AVFoundation
import Foundation
import MediaPlayer
import NaturalLanguage
import UIKit

enum EngineMode: String, CaseIterable, Identifiable {
    case auto = "Metal, CPU when locked"
    case cpu = "CPU only"
    case metal = "Metal only"
    var id: String { rawValue }
}

/// Streams speech a sentence at a time: the first sentence plays as soon as it
/// is synthesized, and synthesis keeps going to the end of the text. In `auto`
/// mode it uses Metal in the foreground and swaps to a CPU engine when the app
/// goes to the background, where iOS refuses GPU work.
final class Speaker: NSObject, ObservableObject {
    let library: PreparedLibrary
    @Published private(set) var preparedID: String?
    private var filePlayer: AVAudioPlayer?
    private var lastCheckpoint = 0.0
    private var resumeAfterInterruption = false

    // UI state (main thread)
    @Published var isRunning = false
    @Published var isPaused = false
    @Published var heard = 0           // sentences fully played
    @Published var synthesized = 0     // sentences ready
    @Published var total = 0
    @Published var leadSeconds = 0.0   // audio scheduled but not yet played
    @Published var engineLabel = "–"
    @Published var firstQueuedSeconds: Double?
    @Published var firstPlayedSeconds: Double?
    @Published var playbackError: String?
    @Published var gaps = 0
    @Published var peakFootprint = 0.0
    @Published var footprint = 0.0
    @Published var available = 0.0
    @Published var thermal = Device.thermal
    @Published var currentSentence = ""

    private let log = Log.shared
    private let audio = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?

    // Shared with the worker thread, guarded by `lock`.
    private let lock = NSLock()
    private var generation = 0
    private var background = false
    private var forceCPU = false       // a Metal sentence failed; stay on CPU until foreground

    // Playback state and AVAudioEngine are owned by the main thread.
    private var pendingDurations: [Double] = []
    private var scheduledCount = 0
    private var playedCount = 0
    private var playedSeconds = 0.0
    private var synthDone = false
    private var gapStart: Date?

    private var sentences: [String] = []
    private var textKey = ""
    private var startTime = Date()
    private var sampler: Timer?

    init(library: PreparedLibrary = PreparedLibrary()) {
        self.library = library
        super.init()
        audio.attach(node)
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.savePreparedPosition()
            self?.log.add("app: will resign active")
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            lock.withLock { self.background = true }
            log.add("app: background (lead \(fmt(leadSeconds))s)")
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            lock.withLock { self.background = false; self.forceCPU = false }
            log.add("app: foreground")
        }
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            self?.handleInterruption(n)
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            guard let self,
                  let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            log.add("audio: headphones disconnected, pausing")
            pause()
        }
        setupRemoteCommands()
        sampler = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.sample() }
    }

    // MARK: - Controls

    static func split(_ text: String) -> [String] {
        let tok = NLTokenizer(unit: .sentence)
        tok.string = text
        var out: [String] = []
        tok.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let s = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        return out
    }

    /// The sentence to resume from for this text, if any was heard before.
    func savedPosition(for text: String) -> Int {
        let d = UserDefaults.standard
        return d.string(forKey: "textKey") == Self.key(text) ? d.integer(forKey: "heard") : 0
    }

    func start(text: String, from startIndex: Int, mode: EngineMode, threads: Int32) {
        guard !library.preparing else { return }
        stop()
        playbackError = nil
        startTime = Date()
        sentences = Self.split(text)
        textKey = Self.key(text)
        guard startIndex < sentences.count else { log.add("nothing to read"); return }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch { failPlayback(error.localizedDescription); return }

        let gen: Int = lock.withLock {
            generation += 1
            forceCPU = false
            return generation
        }
        scheduledCount = 0
        playedCount = 0
        playedSeconds = 0
        synthDone = false
        gapStart = nil
        total = sentences.count
        heard = startIndex
        synthesized = startIndex
        firstQueuedSeconds = nil
        firstPlayedSeconds = nil
        gaps = 0
        isRunning = true
        isPaused = false
        log.add("start: \(sentences.count) sentences from #\(startIndex), mode \(mode.rawValue), threads \(threads), \(Device.model), iOS \(UIDevice.current.systemVersion)")

        let list = sentences
        let thread = Thread { [weak self] in
            self?.work(list, from: startIndex, mode: mode, threads: threads, gen: gen)
        }
        thread.qualityOfService = .userInitiated
        thread.stackSize = 8 << 20
        thread.start()
        updateNowPlaying()
    }

    func pause() {
        guard isRunning, !isPaused else { return }
        if let filePlayer { filePlayer.pause(); savePreparedPosition() }
        else { node.pause() }
        resumeAfterInterruption = false
        isPaused = true
        log.add("paused at #\(heard)")
        updateNowPlaying()
    }

    func resume() {
        guard isRunning, isPaused else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if let filePlayer {
                guard filePlayer.play() else { failPlayback("Couldn’t resume the recording."); return }
            } else if !pendingDurations.isEmpty {
                if !audio.isRunning { try audio.start() }
                node.play()
            }
        } catch { failPlayback(error.localizedDescription); return }
        isPaused = false
        log.add("resumed")
        updateNowPlaying()
    }

    func stop() {
        let wasPreparedPlayback = filePlayer != nil
        savePreparedPosition()
        filePlayer?.delegate = nil
        filePlayer?.stop()
        filePlayer = nil
        preparedID = nil
        resumeAfterInterruption = false
        lock.withLock { generation += 1 }
        node.stop()
        audio.stop()
        if wasPreparedPlayback {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        pendingDurations.removeAll()
        if isRunning { log.add("stopped at #\(heard)") }
        isRunning = false
        isPaused = false
        leadSeconds = 0
        engineLabel = "–"
        updateNowPlaying()
    }

    func playPrepared(_ record: PreparedRecording) {
        guard !library.preparing, let url = library.store?.audioURL(record) else { return }
        stop()
        playbackError = nil
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            // A checkpoint close to EOF still needs an actual playback completion.
            player.currentTime = min(record.position, max(0, player.duration - 0.1))
            guard player.play() else { failPlayback("Couldn’t start the recording."); return }
            filePlayer = player
            preparedID = record.id
            lastCheckpoint = player.currentTime
            isRunning = true
            log.add("prepared playback started at " + fmt(lastCheckpoint) + " seconds")
            updateNowPlaying()
        } catch { failPlayback(error.localizedDescription) }
    }

    private func savePreparedPosition() {
        guard let id = preparedID, let player = filePlayer else { return }
        let position = player.currentTime
        // AVAudioPlayer can reset currentTime to zero on interruption or EOF.
        guard position > lastCheckpoint else { return }
        lastCheckpoint = position
        library.checkpoint(id: id, position: position)
    }

    // MARK: - Worker thread

    private func current(_ gen: Int) -> Bool { lock.withLock { generation == gen } }

    private func failPlayback(_ message: String) {
        log.add("playback failed: \(message)")
        stop()
        playbackError = message
    }

    // Keep sentence navigation stable while giving a long opening sentence a
    // chance to start speaking at its first natural pause.
    private static func openingPhrases(_ sentence: String) -> [String] {
        guard sentence.count > 60 else { return [sentence] }
        for end in sentence.indices.dropFirst(12).prefix(60) where ",;:—–".contains(sentence[end]) {
            let next = sentence.index(after: end)
            guard next < sentence.endIndex, sentence[next].isWhitespace else { continue }
            let rest = sentence[next...].trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.count >= 12 { return [String(sentence[...end]), rest] }
        }
        return [sentence]
    }

    private func work(_ sentences: [String], from startIndex: Int, mode: EngineMode, threads: Int32, gen: Int) {
        TEEngine.workerLock.lock()
        defer { TEEngine.workerLock.unlock() }
        let opening = Self.openingPhrases(sentences[startIndex])
        var part = 0
        var engine: TEEngine?
        var i = startIndex
        while i < sentences.count, current(gen) {
            let (bg, cpuForced) = lock.withLock { (background, forceCPU) }
            let wantGPU: Bool = switch mode {
            case .cpu: false
            case .metal: true
            case .auto: !bg && !cpuForced
            }
            if engine == nil || engine!.useGPU != wantGPU {
                let old = engine?.label
                engine = nil
                let t0 = Date()
                do {
                    engine = try TEEngine(useGPU: wantGPU, threads: wantGPU ? 0 : threads)
                } catch {
                    DispatchQueue.main.async { if self.current(gen) { self.failPlayback("Model load failed: \(error)") } }
                    return
                }
                let label = engine!.label
                log.add("engine: \(old ?? "none") → \(label) in \(ms(t0)) ms, bg=\(bg), footprint \(fmt(Device.footprintMB())) MB, available \(fmt(Device.availableMB())) MB")
                DispatchQueue.main.async { if self.current(gen) { self.engineLabel = label } }
            }

            let t0 = Date()
            let pcm: [Float]
            let phrase = i == startIndex ? opening[part] : sentences[i]
            let endsSentence = i != startIndex || part == opening.count - 1
            do {
                pcm = try engine!.synthesize(phrase)
            } catch {
                guard current(gen) else { return }
                let nowBG = lock.withLock { background }
                log.add("synth #\(i) failed on \(engine!.label) (bg=\(nowBG)): \(error)")
                if engine!.useGPU && mode == .auto {
                    lock.withLock { forceCPU = true }
                    continue
                }
                DispatchQueue.main.async { if self.current(gen) { self.failPlayback("Speech generation failed: \(error)") } }
                return
            }
            guard current(gen) else { return }
            let wall = Date().timeIntervalSince(t0)
            let secs = engine!.seconds(of: pcm)
            let buffer = engine!.buffer(for: pcm)
            let lead: Double? = DispatchQueue.main.sync {
                guard current(gen) else { return nil }
                guard let buffer else { failPlayback("No playable speech samples were produced."); return nil }
                return schedule(buffer, index: i, endsSentence: endsSentence,
                                last: endsSentence && i == sentences.count - 1, seconds: secs, gen: gen)
            }
            guard let lead else { return }
            let bgNow = lock.withLock { background }
            log.add(String(format: "#%d %@ synth %.2fs audio %.2fs (%.2f× real time) lead %.1fs bg=%@ %.0f MB %@",
                           i, engine!.label, wall, secs, secs / max(wall, 0.001), lead, bgNow ? "y" : "n",
                           Device.footprintMB(), Device.thermal))
            if endsSentence { i += 1 } else { part += 1 }
        }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, index: Int, endsSentence: Bool, last: Bool,
                          seconds: Double, gen: Int) -> Double? {
        if format != buffer.format {
            audio.connect(node, to: audio.mainMixerNode, format: buffer.format)
            format = buffer.format
        }
        // stop() retains the format and connections but stops both the engine
        // and player. Start them for every run, including a replay or resume.
        if !audio.isRunning {
            do { try audio.start() } catch { failPlayback(error.localizedDescription); return nil }
        }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.played(index: index, endsSentence: endsSentence, gen: gen) }
        }
        pendingDurations.append(seconds)
        scheduledCount += 1
        synthDone = last
        if endsSentence { synthesized = index + 1 }
        if !isPaused && !node.isPlaying { node.play() }
        if scheduledCount == 1 {
            let elapsed = Date().timeIntervalSince(startTime)
            firstQueuedSeconds = elapsed
            let session = AVAudioSession.sharedInstance()
            let ports = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
            log.add(String(format: "first buffer queued after %.2fs, output %@, volume %.0f%%", elapsed, ports, session.outputVolume * 100))
        }
        if let gapStart {
            log.add(String(format: "gap ended after %.2fs before #%d", Date().timeIntervalSince(gapStart), index))
            self.gapStart = nil
        }
        return pendingDurations.reduce(0, +)
    }

    private func played(index: Int, endsSentence: Bool, gen: Int) {
        // stop() can trigger a completion for a discarded buffer. Only the
        // current run may count it or change the saved sentence.
        guard current(gen), !pendingDurations.isEmpty else { return }
        playedSeconds += pendingDurations.removeFirst()
        playedCount += 1
        if playedCount == 1 {
            let elapsed = Date().timeIntervalSince(startTime)
            firstPlayedSeconds = elapsed
            log.add(String(format: "first buffer playback completed after %.2fs", elapsed))
        }
        if endsSentence {
            heard = index + 1
            UserDefaults.standard.set(textKey, forKey: "textKey")
            UserDefaults.standard.set(heard, forKey: "heard")
        }
        if pendingDurations.isEmpty {
            if synthDone {
                log.add("finished: last sentence #\(index) played, \(gaps) gaps")
                stop()
                return
            }
            gaps += 1
            gapStart = Date()
            log.add("GAP: playback drained at sentence #\(index)")
        }
        updateNowPlaying()
    }

    // MARK: - System integration

    private func handleInterruption(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            log.add("audio: interruption began")
            if isRunning && !isPaused {
                pause()
                resumeAfterInterruption = true
            }
        } else {
            let opts = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init) ?? []
            log.add("audio: interruption ended, shouldResume=\(opts.contains(.shouldResume))")
            if opts.contains(.shouldResume) && resumeAfterInterruption { resume() }
            resumeAfterInterruption = false
        }
    }

    private func setupRemoteCommands() {
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.resume() }
            return .success
        }
        rc.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pause() }
            return .success
        }
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            DispatchQueue.main.async { self.isPaused ? self.resume() : self.pause() }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard isRunning else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        if let filePlayer, let record = library.items.first(where: { $0.id == preparedID }) {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = [
                MPMediaItemPropertyTitle: record.title,
                MPMediaItemPropertyPlaybackDuration: filePlayer.duration,
                MPNowPlayingInfoPropertyElapsedPlaybackTime: filePlayer.currentTime,
                MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0.0 : 1.0
            ]
            return
        }
        let played = playedSeconds
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Sentence \(heard + 1) of \(total)",
            MPMediaItemPropertyArtist: "TalkBench",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: played,
            MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0.0 : 1.0,
        ]
    }

    private func sample() {
        if let filePlayer, filePlayer.isPlaying, filePlayer.currentTime - lastCheckpoint >= 5 {
            savePreparedPosition()
        }
        footprint = Device.footprintMB()
        peakFootprint = max(peakFootprint, footprint)
        available = Device.availableMB()
        let t = Device.thermal
        if t != thermal { log.add("thermal: \(thermal) → \(t)") }
        thermal = t
        leadSeconds = pendingDurations.reduce(0, +)
        currentSentence = heard < sentences.count ? sentences[heard] : ""
    }

    /// Stable across launches (String.hashValue is not).
    private static func key(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}

extension Speaker: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === filePlayer, let id = preparedID else { return }
        guard flag else { failPlayback("Playback ended before the recording finished."); return }
        stop()
        library.finished(id: id)
        log.add("prepared playback finished")
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard player === filePlayer else { return }
        failPlayback(error?.localizedDescription ?? "Couldn’t decode the recording.")
    }
}

func fmt(_ x: Double) -> String { String(format: "%.0f", x) }
func ms(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }
