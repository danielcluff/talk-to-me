import Foundation

/// Measures Kokoro's speed relative to real time on Metal and on the CPU.
final class Bench: ObservableObject {
    struct Result: Identifiable {
        let id = UUID()
        let label: String
        let loadMs: Int
        let realTime: Double   // seconds of audio per second of synthesis
        let firstSentence: Double
        let peakMB: Double
    }

    @Published var running = false
    @Published var results: [Result] = []

    private let sentences = [
        "The library opened at nine, and by ten every table near the windows was taken.",
        "She folded the map along its old creases and slid it back into the glove box.",
        "When the rain stopped, the street smelled of wet stone, coffee, and cut grass.",
    ]

    func run(threads: [Int32]) {
        guard !running else { return }
        running = true
        results = []
        let log = Log.shared
        let configs: [(Bool, Int32)] = [(true, 0)] + threads.map { (false, $0) }
        let thread = Thread { [sentences] in
            TEEngine.workerLock.lock()
            defer { TEEngine.workerLock.unlock() }
            log.add("bench: \(Device.model), iOS \(ProcessInfo.processInfo.operatingSystemVersionString), thermal \(Device.thermal)")
            for (gpu, n) in configs {
                autoreleasepool {
                    let t0 = Date()
                    guard let engine = try? TEEngine(useGPU: gpu, threads: n) else {
                        log.add("bench: load failed (gpu=\(gpu), threads=\(n))")
                        return
                    }
                    let load = ms(t0)
                    var peak = Device.footprintMB()
                    _ = try? engine.synthesize("Warm up.")
                    var wall = 0.0, audio = 0.0, first = 0.0
                    for (k, s) in sentences.enumerated() {
                        let t = Date()
                        guard let pcm = try? engine.synthesize(s) else { continue }
                        let w = Date().timeIntervalSince(t)
                        if k == 0 { first = w }
                        wall += w
                        audio += engine.seconds(of: pcm)
                        peak = max(peak, Device.footprintMB())
                    }
                    let r = Result(label: engine.label, loadMs: load, realTime: audio / max(wall, 0.001),
                                   firstSentence: first, peakMB: peak)
                    log.add(String(format: "bench: %@ load %d ms, %.2f× real time, first sentence %.2fs, peak %.0f MB, thermal %@",
                                   r.label, r.loadMs, r.realTime, r.firstSentence, r.peakMB, Device.thermal))
                    DispatchQueue.main.async { self.results.append(r) }
                }
            }
            DispatchQueue.main.async { self.running = false }
        }
        thread.stackSize = 8 << 20
        thread.start()
    }
}
