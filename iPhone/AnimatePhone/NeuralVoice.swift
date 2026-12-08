import AVFoundation
import FluidAudio

/// Built-in character voices (build 23). Paradee-8M, a distillation of the Kokoro-82M neural voice model (both
/// Apache-2.0), run on the phone through FluidAudio. The model files (about 37 MB) ship inside the app, so the
/// figurines sound the same on any iPhone with no settings, downloads or network. Copied once into Application Support
/// because the library expects a writable folder. If anything fails, the app falls back to the system voice and says so.
@MainActor
final class NeuralVoice {
    static let shared = NeuralVoice()
    /// On by default; Options can turn it off (falls back to the installed system voices).
    static var enabled: Bool { (UserDefaults.standard.string(forKey: "voiceEngine") ?? "eleven") != "system" }

    private var manager: ParadeeManager?
    private var loading: Task<ParadeeManager, Error>?
    private(set) var note = "built-in voice not loaded yet"

    /// Loads the model (first call copies the bundled files; later calls are instant). Safe to call early.
    func prepare() async throws -> ParadeeManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        let task = Task { () throws -> ParadeeManager in
            let directory = try Self.installModels()
            let manager = ParadeeManager(directory: directory)
            try await manager.initialize(voices: [.bmFable, .amPuck, .emAlex])
            return manager
        }
        loading = task
        do {
            let ready = try await task.value
            manager = ready; loading = nil; note = "built-in voice ready (Paradee-8M)"
            return ready
        } catch {
            loading = nil; note = "built-in voice failed: \((error as NSError).domain) \((error as NSError).code)"
            throw error
        }
    }

    /// Speaks `text` in `style.neuralVoice` with the pronunciation of `style.neuralPronunciation`, converted to `format`.
    func render(_ text: String, style: ObjectProfile.VoiceStyle, format: AVAudioFormat) async throws -> AVAudioPCMBuffer {
        let manager = try await prepare()
        let sound = ParadeeVoice(rawValue: style.neuralVoice) ?? .bmFable
        let pronunciation = ParadeeVoice(rawValue: style.neuralPronunciation) ?? sound
        let phonemes = try await manager.phonemes(for: text, voice: pronunciation)
        let samples = try await manager.synthesize(phonemes: phonemes, voice: sound, speed: style.neuralSpeed, noiseSeed: 0)
        guard !samples.isEmpty, let source = AVAudioFormat(standardFormatWithSampleRate: Double(manager.sampleRate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw NSError(domain: "NeuralVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: "The built-in voice produced no audio."])
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let scale: Float = peak > 0.98 ? 0.98 / peak : 1
        samples.withUnsafeBufferPointer { from in
            for i in 0..<samples.count { buffer.floatChannelData![0][i] = from[i] * scale }
        }
        return try SpeechBufferRenderer.combine([buffer], format: format)
    }

    static func installModels() throws -> URL {
        let files = FileManager.default
        let target = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("VoiceModels", isDirectory: true)
        let marker = target.appendingPathComponent(".installed-paradee-v1.3")
        if files.fileExists(atPath: marker.path) { return target }
        guard let bundled = Bundle.main.url(forResource: "VoiceModels", withExtension: nil) else {
            throw NSError(domain: "NeuralVoice", code: 2, userInfo: [NSLocalizedDescriptionKey: "The built-in voice files are missing from the app."])
        }
        try? files.removeItem(at: target)
        try files.copyItem(at: bundled, to: target)
        files.createFile(atPath: marker.path, contents: Data())
        var url = target
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return target
    }
}
