import AVFoundation

@MainActor
final class SpeechBufferRenderer {
    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<AVAudioPCMBuffer, Error>?
    private var chunks: [AVAudioPCMBuffer] = []
    private var renderID = UUID()
    private var timeout: Timer?

    /// Which engine produced the last buffer: "built-in" (Paradee neural voice) or "system".
    private(set) var lastEngine = "none yet"

    /// `preferred` (build 23) is tried first, e.g. the built-in neural voice; the system voice is the fallback.
    /// Build 81: the preferred voice failed and no other voice may stand in (ElevenLabs chosen).
    struct NoFallback: Error { let underlying: Error }

    func render(_ text: String, voiceID: String, format: AVAudioFormat, pitch: Float = 1, rate: Float = 1,
                preferred: (() async throws -> AVAudioPCMBuffer)? = nil) async throws -> AVAudioPCMBuffer {
        if let preferred {
            cancel()
            let id = UUID()
            renderID = id
            do {
                let buffer = try await preferred()
                guard renderID == id else { throw CancellationError() }
                lastEngine = "built-in"
                return buffer
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as NoFallback {
                throw error                                       // build 81: ElevenLabs only, never another voice
            } catch {
                guard renderID == id else { throw CancellationError() }
                lastEngine = "system (built-in failed: \((error as NSError).domain) \((error as NSError).code))"
            }
        } else {
            lastEngine = "system"
        }
        cancel()
        try Task.checkCancellation()
        let id = UUID()
        renderID = id
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 0.95 * rate))
        utterance.pitchMultiplier = min(2, max(0.5, pitch))
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            timeout = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.renderID == id else { return }
                    self.finish(.failure(self.failure("Voice preparation timed out. Try another installed voice.")))
                    self.synthesizer.stopSpeaking(at: .immediate)
                }
            }
            synthesizer.write(utterance) { [weak self] audioBuffer in
                // The synthesizer may reuse a callback buffer. Copy before handing it to the main actor.
                let copied = (audioBuffer as? AVAudioPCMBuffer).flatMap(Self.copy)
                DispatchQueue.main.async {
                    guard let self, self.renderID == id, self.continuation != nil else { return }
                    guard let copied else {
                        self.finish(.failure(self.failure("The installed voice returned unsupported audio.")))
                        return
                    }
                    if copied.frameLength == 0 {
                        do { self.finish(.success(try Self.combine(self.chunks, format: format))) }
                        catch { self.finish(.failure(error)) }
                    } else {
                        self.chunks.append(copied)
                    }
                }
            }
        }
    }

    func cancel() {
        renderID = UUID()
        finish(.failure(CancellationError()))
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func finish(_ result: Result<AVAudioPCMBuffer, Error>) {
        timeout?.invalidate()
        timeout = nil
        let pending = continuation
        continuation = nil
        chunks = []
        pending?.resume(with: result)
    }

    nonisolated private static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let result = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: max(1, source.frameLength)) else { return nil }
        result.frameLength = source.frameLength
        let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: source.audioBufferList))
        let output = UnsafeMutableAudioBufferListPointer(result.mutableAudioBufferList)
        for index in input.indices {
            if let from = input[index].mData, let to = output[index].mData {
                memcpy(to, from, Int(input[index].mDataByteSize))
            }
        }
        return result
    }

    nonisolated static func combine(_ chunks: [AVAudioPCMBuffer], format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let first = chunks.first, chunks.allSatisfy({ $0.format == first.format }) else {
            throw NSError(domain: "SpeechBufferRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "The voice returned inconsistent audio formats."])
        }
        let count = chunks.reduce(UInt64(0)) { $0 + UInt64($1.frameLength) }
        guard count > 0, count <= UInt64(first.format.sampleRate * 60),
              let joined = AVAudioPCMBuffer(pcmFormat: first.format, frameCapacity: AVAudioFrameCount(count)) else {
            throw NSError(domain: "SpeechBufferRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "The voice returned an empty or oversized reply."])
        }
        joined.frameLength = AVAudioFrameCount(count)
        let output = UnsafeMutableAudioBufferListPointer(joined.mutableAudioBufferList)
        let bytesPerFrame = Int(first.format.streamDescription.pointee.mBytesPerFrame)
        var frameOffset = 0
        for chunk in chunks {
            let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: chunk.audioBufferList))
            for index in input.indices {
                if let from = input[index].mData, let to = output[index].mData {
                    memcpy(to.advanced(by: frameOffset * bytesPerFrame), from, Int(input[index].mDataByteSize))
                }
            }
            frameOffset += Int(chunk.frameLength)
        }
        if joined.format == format { return joined }
        guard let converter = AVAudioConverter(from: joined.format, to: format),
              let converted = AVAudioPCMBuffer(pcmFormat: format,
                  frameCapacity: AVAudioFrameCount(ceil(Double(count) * format.sampleRate / joined.format.sampleRate)) + 256) else {
            throw NSError(domain: "SpeechBufferRenderer", code: 3, userInfo: [NSLocalizedDescriptionKey: "The voice audio could not be converted for spatial playback."])
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            supplied = true
            state.pointee = .haveData
            return joined
        }
        if let error { throw error }
        guard status != .error, converted.frameLength > 0 else {
            throw NSError(domain: "SpeechBufferRenderer", code: 4, userInfo: [NSLocalizedDescriptionKey: "The voice produced no playable audio."])
        }
        return converted
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "SpeechBufferRenderer", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
