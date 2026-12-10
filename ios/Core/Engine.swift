import AVFoundation
import Foundation

/// Thin wrapper over engine/talk_engine.h. Not thread-safe: create, use and
/// free an engine on one thread.
final class TEEngine {
    struct LoadError: Error, CustomStringConvertible { let description: String }

    static let workerLock = NSLock() // one model in memory across streaming, preparation and speed tests

    let useGPU: Bool
    let threads: Int32
    let sampleRate: Double
    let channels: Int
    private let handle: OpaquePointer

    static var modelPath: String? { Bundle.main.path(forResource: "Kokoro-82M-F32", ofType: "gguf") }
    static var mmprojPath: String? { Bundle.main.path(forResource: "mmproj-Kokoro-82M-F16", ofType: "gguf") }

    init(useGPU: Bool, threads: Int32) throws {
        guard let model = TEEngine.modelPath, let mmproj = TEEngine.mmprojPath else {
            throw LoadError(description: "Kokoro files are not in the app bundle")
        }
        var params = te_load_params_default()
        params.use_gpu = useGPU ? 1 : 0
        params.n_threads = threads
        var err = [CChar](repeating: 0, count: 512)
        let errCount = err.count
        let h: OpaquePointer? = model.withCString { m in
            mmproj.withCString { p in
                params.model_path = m
                params.mmproj_path = p
                return te_load(&params, &err, errCount)
            }
        }
        guard let h else { throw LoadError(description: TEEngine.string(err)) }
        handle = h
        self.useGPU = useGPU
        self.threads = threads
        sampleRate = Double(te_sample_rate(h))
        channels = Int(max(1, te_channels(h)))
    }

    deinit { te_free(handle) }

    var label: String { useGPU ? "Metal" : (threads > 0 ? "CPU×\(threads)" : "CPU") }

    /// Synthesizes one sentence. Returns interleaved float PCM.
    func synthesize(_ text: String, voice: String? = nil) throws -> [Float] {
        final class Sink { var samples: [Float] = [] }
        let sink = Sink()
        let cb: te_audio_cb = { user, pcm, n in
            let sink = Unmanaged<Sink>.fromOpaque(user!).takeUnretainedValue()
            if let pcm, n > 0 { sink.samples.append(contentsOf: UnsafeBufferPointer(start: pcm, count: n)) }
            return 0
        }
        var params = te_synth_params_default()
        var timings = te_timings()
        var err = [CChar](repeating: 0, count: 512)
        let errCount = err.count
        let rc: Int32 = text.withCString { t in
            (voice ?? "").withCString { v in
                params.text = t
                params.voice = v
                return te_synthesize(handle, &params, cb, Unmanaged.passUnretained(sink).toOpaque(),
                                     &timings, &err, errCount)
            }
        }
        if rc != 0 { throw LoadError(description: rc == 2 ? "cancelled" : TEEngine.string(err)) }
        return sink.samples
    }

    func buffer(for pcm: [Float]) -> AVAudioPCMBuffer? {
        let frames = pcm.count / channels
        guard frames > 0, pcm.count.isMultiple(of: channels),
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<channels {
            for frame in 0..<frames { data[channel][frame] = pcm[frame * channels + channel] }
        }
        return buffer
    }

    func seconds(of pcm: [Float]) -> Double { Double(pcm.count / channels) / sampleRate }

    private static func string(_ buf: [CChar]) -> String {
        buf.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }
}

enum Device {
    /// The figure iOS uses for jetsam limits.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// Memory left before iOS terminates the app.
    static func availableMB() -> Double { Double(os_proc_available_memory()) / 1_048_576 }

    static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "?"
        }
    }

    static var model: String {
        var sys = utsname()
        uname(&sys)
        return withUnsafeBytes(of: &sys.machine) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }
}
