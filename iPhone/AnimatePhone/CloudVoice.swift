import AVFoundation
import CryptoKit
import Security

/// ElevenLabs character voices (build 24, optional, online). Only the figurine's words are sent, never the listener's.
/// The API key is typed by the user into Options and kept in the iOS Keychain on this phone; it is never written to a
/// file or exported. If there is no key, no voice ID, no network or an error, the built-in voice (Paradee) speaks instead.
@MainActor
enum CloudVoice {
    /// ElevenLabs default voices available to every account: George (British, warm, mature) for Alexander; Antoni
    /// (warm male) for the Guitarist until Aris picks a Spanish-accented voice. Either can be replaced in Options.
    static let defaultVoiceIDs = ["alexander": "JBFqnCBsd6RMkjVDRZzb", "guitarist": "ErXwobaYiN019PkySvjV"]
    static let model = "eleven_multilingual_v2"

    /// "eleven" (ElevenLabs, falling back to built-in), "builtin" (Paradee, offline) or "system" (Apple voices).
    static var engine: String { UserDefaults.standard.string(forKey: "voiceEngine") ?? "eleven" }
    static var hasKey: Bool { !(Keychain.read() ?? "").isEmpty }
    static var usable: Bool { engine == "eleven" && hasKey && refusedStatus == nil }
    /// Build 77: when ElevenLabs refuses (run 30: HTTP 402 on every line), stop asking for the rest of the session, so
    /// no line waits for a refused request. Reset at each session start. `refusedDetail` is ElevenLabs' own reason.
    static var refusedStatus: Int?
    private(set) static var refusedDetail = ""
    private(set) static var lastNote = ""

    static func voiceID(for objectID: String) -> String? {
        let custom = (UserDefaults.standard.string(forKey: "elevenVoice.\(objectID)") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? defaultVoiceIDs[objectID] : custom
    }

    static func render(_ text: String, objectID: String, format: AVAudioFormat) async throws -> AVAudioPCMBuffer {
        guard let key = Keychain.read(), !key.isEmpty, let voice = voiceID(for: objectID),
              let encoded = voice.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(encoded)?output_format=pcm_24000") else {
            throw failure(1, "No ElevenLabs key or voice.")
        }
        // Build 74: a line already rendered with this voice and model is read from the phone, costing no credits.
        // Only the audio is stored (Application Support/VoiceCache), keyed by a hash of voice, model and text.
        let file = cacheFile(voice: voice, text: text)
        if let file, let data = try? Data(contentsOf: file), data.count >= 2 {
            lastNote = "cached"
            return try buffer(fromPCM: data, format: format)
        }
        var request = URLRequest(url: url, timeoutInterval: 8)   // build 81: a try gives up after 8 s and is retried (up to 4 tries; normal lines take 0.2–2.3 s)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "model_id": model])
        let started = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, data.count >= 2 else {
            if (400..<500).contains(status), status != 429 {
                refusedStatus = status
                let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let detail = body?["detail"] as? [String: Any]
                refusedDetail = (detail?["status"] as? String) ?? (detail?["code"] as? String) ?? (body?["detail"] as? String) ?? ""
            }
            throw failure(status, "ElevenLabs returned HTTP \(status).")
        }
        lastNote = String(format: "%.2f s", Date().timeIntervalSince(started))
        if let file { try? data.write(to: file, options: .atomic) }
        return try buffer(fromPCM: data, format: format)
    }

    /// Lines in the cache (Options can show this).
    static var cachedLineCount: Int {
        guard let dir = cacheDirectory else { return 0 }
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".pcm") }.count) ?? 0
    }

    private static var cacheDirectory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("VoiceCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cacheKey(voice: String, text: String) -> String {
        let digest = SHA256.hash(data: Data("\(voice)|\(model)|pcm_24000|\(text)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func cacheFile(voice: String, text: String) -> URL? {
        cacheDirectory?.appendingPathComponent(cacheKey(voice: voice, text: text) + ".pcm")
    }

    private static func buffer(fromPCM data: Data, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let count = data.count / 2
        guard let source = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(count)) else {
            throw failure(2, "ElevenLabs audio could not be read.")
        }
        buffer.frameLength = AVAudioFrameCount(count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                buffer.floatChannelData![0][i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            }
        }
        level(buffer.floatChannelData![0], count: count)
        return try SpeechBufferRenderer.combine([buffer], format: format)
    }

    /// Build 78: ElevenLabs lines are levelled to the built-in voice. Run 30's built-in Alexander lines sat at a median
    /// −31.9 dBFS (speech frames, dry track); the first designed ElevenLabs voice came in about 7.5 dB louder (−23.6 to
    /// −25.4), and Aris heard it as shouting. Every level in the app (distance law, rear lift, loudness) was tuned on
    /// the built-in voice, so each line is scaled to that level: RMS over 1024-sample frames louder than a tenth of the
    /// loudest frame, gain limited to −18…+6 dB.
    /// Build 79: −24.0. Levelled to −31.9 inside the app, the lines came out about 8 dB below the built-in voice on the dry
    /// track (check on build 78: median −40 dBFS; Aris: "a bit quiet"), so the target is raised by that offset.
    static let targetSpeechDBFS: Float = -24.0
    static func level(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        let frame = 1024
        guard count >= frame else { return }
        var energies: [Float] = []
        for start in stride(from: 0, to: count - frame + 1, by: frame) {
            var sum: Float = 0
            for i in start..<(start + frame) { sum += samples[i] * samples[i] }
            energies.append(sum / Float(frame))
        }
        let loudest = energies.max() ?? 0
        let active = energies.filter { $0.squareRoot() > loudest.squareRoot() * 0.1 }
        guard loudest > 0, !active.isEmpty else { return }
        let rms = (active.reduce(0, +) / Float(active.count)).squareRoot()
        let gainDB = min(6, max(-18, targetSpeechDBFS - 20 * log10(rms)))
        let gain = pow(10, gainDB / 20)
        for i in 0..<count { samples[i] = max(-1, min(1, samples[i] * gain)) }
    }

    private static func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "CloudVoice", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

/// The ElevenLabs key in the Keychain (this device only, readable while the phone is locked in a pocket).
enum Keychain {
    private static let service = "org.aris.animate-inanimate.elevenlabs"
    private static var cached: String??

    static func read() -> String? {
        if let cached { return cached }
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var result: AnyObject?
        let value = SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
            ? (result as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
        cached = .some(value)
        return value
    }

    static func save(_ value: String) {
        delete()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                     kSecValueData: Data(trimmed.utf8),
                                     kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
        cached = .some(trimmed)
    }

    static func delete() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        cached = .some(nil)
    }
}
