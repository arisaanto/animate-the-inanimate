import AVFoundation
import AudioToolbox
import Foundation
import simd

/// Which binaural renderer plays the figurines (build 19).
enum RenderMode: String, CaseIterable, Identifiable {
    /// AVAudioEnvironmentNode with Apple's high-quality generic HRTF (builds 11–18).
    case hrtfHQ
    /// AVAudioEnvironmentNode with Apple's automatic choice (undocumented whether it uses the personal profile).
    case auto
    /// AUSpatialMixer rendering for headphones with personalized HRTF requested: the documented route to the
    /// listener's Personalized Spatial Audio profile. The app supplies direction and distance; the mixer's own
    /// AirPods head tracking stays off (the app already tracks the head).
    case personal
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hrtfHQ: return "Generic HRTF (HQ)"
        case .auto: return "Apple automatic"
        case .personal: return "Your ear profile"
        }
    }
}

@MainActor
final class PhoneAudio {
    private let engine = AVAudioEngine()
    private let environment = AVAudioEnvironmentNode()
    private let spatial = AVAudioPlayerNode()
    private let ordinary = AVAudioPlayerNode()
    /// Build 38: a second sound with its own place in the room (the Guitarist playing quietly while Alexander
    /// talks). Spatial in the same renderer as the voice; `ambientOrdinary` plays it for the ordinary condition.
    private let ambient = AVAudioPlayerNode()
    private let ambientOrdinary = AVAudioPlayerNode()
    /// Build 69: the ordinary condition (voice and guitar, mono, no direction or distance) has its own submix, recorded
    /// as the clean voice track. It is muted in what you hear while the voices are anchored, but always rendered.
    private let ordinaryBus = AVAudioMixerNode()
    private var dryFile: LockedAudioFile?
    private var ambientMixer: SpatialMixerUnit?
    private var ambientEngine: AVAudioEngine?
    private var ambientNode: AVAudioSourceNode?
    /// Current and target level of the second sound (dB relative to a voice at the same place), faded over time.
    private var ambientDB: Float = Duet.silentDB
    private var ambientTargetDB: Float = Duet.silentDB
    private var ambientFadeSeconds: Float = 1
    private var ambientTime = 0.0
    private var ambientID = UUID()
    /// Build 74: a voice on the second player (both figurines answering at once) gets the same rear lift and distance
    /// correction as the main voice, so the two follow one loudness law. Guitar playing keeps its fixed level as before.
    private var ambientCompensated = false
    private var ambientCompensationDB: Float = 0
    private(set) var ambientPlaying = false
    private let speech: AVAudioPCMBuffer
    private var compensationDB: Float = 0
    private var compensationTime: TimeInterval = 0
    private var playbackID = UUID()
    /// Spatial gain that makes a voice 1 m ahead as loud as ordinary playback, measured on this phone (build 17).
    private var spatialBase: Float = 0.25
    private(set) var levelMatchNote = "level match not measured"
    private var recordingFile: LockedAudioFile?
    var speechFormat: AVAudioFormat { speech.format }
    var isPlaying = false
    /// Buffers scheduled on the current playback and not yet played; playback is over when this reaches zero.
    private var queued = 0
    var anchored = true { didSet { updateGains() } }
    var compensate = true
    var volume: Float = 0.65 { didSet { updateGains() } }
    var roomCues = true {
        didSet {
            environment.reverbParameters.enable = roomCues
            spatial.reverbBlend = roomCues ? Self.reverbBlend(distance: 1) : 0
        }
    }
    let rendererName: String
    /// AUSpatialMixer in the personal mode, hosted outside the engine graph (build 26); nil otherwise.
    private var mixer: SpatialMixerUnit?
    /// Personal mode: the engine that plays `spatial` and is pulled by the mixer, and the node that plays the mixer.
    private var sourceEngine: AVAudioEngine?
    private var mixerNode: AVAudioSourceNode?
    /// +1 if positive mixer azimuth is to the right, −1 if to the left; checked offline at start.
    private var azimuthSign: Float = 1
    private(set) var mixerNote = ""
    /// The offline check rendered sound through the spatial mixer (if false, use another renderer).
    private(set) var mixerCheckPassed = false

    /// Two AUSpatialMixer instances (one plays, one is used for the offline level and direction check).
    static func makeSpatialMixers() async -> (SpatialMixerUnit, SpatialMixerUnit)? {
        guard let a = SpatialMixerUnit(), let b = SpatialMixerUnit() else { return nil }
        return (a, b)
    }

    /// Headphone rendering with personalized HRTF requested, point source, small-room reverb, inverse distance law.
    private static func configureMixer(_ unit: SpatialMixerUnit) -> String {
        let au = unit.unit
        let size = UInt32(MemoryLayout<UInt32>.size)
        func set(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: UInt32) -> OSStatus {
            var value = value
            return AudioUnitSetProperty(au, property, scope, 0, &value, size)
        }
        var results: [String] = []
        results.append("algorithm \(set(kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input, 7))")
        results.append("source \(set(kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input, 2))")
        results.append("headphones \(set(kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global, 1))")
        results.append("personal \(set(kAudioUnitProperty_SpatialMixerPersonalizedHRTFMode, kAudioUnitScope_Global, AUSpatialMixerPersonalizedHRTFMode.auto.rawValue))")
        results.append("own head tracking off \(set(kAudioUnitProperty_SpatialMixerEnableHeadTracking, kAudioUnitScope_Global, 0))")
        results.append("reverb \(set(kAudioUnitProperty_UsesInternalReverb, kAudioUnitScope_Global, 1))")
        results.append("room \(set(kAudioUnitProperty_ReverbRoomType, kAudioUnitScope_Global, 0 /* kReverbRoomType_SmallRoom */))")
        // Build 28: a room-like distance law. Indoors, past about a metre the reverberant sound keeps a voice audible,
        // so the level falls far less than in open air; the inverse law to 18 dB (builds 26–27) made a voice across
        // the room hard to follow. Build 28's linear law (−0.9 dB at 2 m, −3 dB at 4 m) was too flat: in test C run 4
        // Aris found it loud everywhere, whatever the distance. Build 33: exponential to 12 dB, which the Mac measures
        // as an even −4 dB per doubling (−4 dB at 2 m, −8 dB at 4 m, −12 dB at 8 m), between the two.
        results.append("curve \(set(kAudioUnitProperty_SpatialMixerAttenuationCurve, kAudioUnitScope_Input, 1 /* kSpatialMixerAttenuationCurve_Exponential */))")
        // Build 42: 15 dB at 8 m (about −5 dB per doubling). In test C run 8 a figurine 5 m away still sounded next to Aris:
        // −4 dB per doubling left only about 4 dB between 1.4 m and 5 m. A voice's direct sound falls 6 dB per doubling;
        // indoors the room's reverberation makes the whole fall somewhat less, so 5 dB, with the reverb rising with distance.
        var distance = MixerDistanceParams(mReferenceDistance: 1, mMaxDistance: 8, mMaxAttenuation: 15)
        results.append("distance \(AudioUnitSetProperty(au, kAudioUnitProperty_SpatialMixerDistanceParams, kAudioUnitScope_Input, 0, &distance, UInt32(MemoryLayout<MixerDistanceParams>.size)))")
        return results.joined(separator: ", ")
    }

    /// Whether the mixer reports using the listener's personalized HRTF right now (read while audio plays).
    func personalizedHRTFInUse() -> String {
        guard let mixer else { return "not the personal renderer" }
        var using: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(mixer.unit, kAudioUnitProperty_SpatialMixerAnyInputIsUsingPersonalizedHRTF,
                                          kAudioUnitScope_Global, 0, &using, &size)
        return status == noErr ? (using != 0 ? "yes" : "no") : "unknown (\(status))"
    }

    /// The direct-to-reverberant cue: more room sound as the source gets farther. Build 27: drier up close (0.06 at
    /// 1 m or nearer, 0.22 at 2 m, 0.4 by about 5 m), because at 0.2 a figurine 1.4 m away sounded far (test C run 1).
    /// Build 28: half the reverb of builds 26–27 (at most 25%, was 40%): with the generic HRTF, a far voice behind you
    /// was heard as unintelligible in test C run 2. Room cues stay, but the words come first.
    static func rearLiftDB(azimuthDegrees: Float) -> Float {
        guard azimuthDegrees.isFinite else { return 0 }
        // Build 33: 2 dB (was 4): in test C run 4 the voice behind the head was too loud, so turning changed little.
        return 2 * min(1, max(0, (abs(azimuthDegrees) - 90) / 90))
    }

    static func reverbBlend(distance: Float) -> Float {
        // Build 42: rose to 32% with distance. Build 62: a constant 10% (see SpatialMixerUnit.roomReverbBlend).
        SpatialMixerUnit.roomReverbBlend(distance: distance)
    }

    init(mode: RenderMode = .hrtfHQ, mixers: (SpatialMixerUnit, SpatialMixerUnit)? = nil, measureLevel: Bool = false) throws {
        let preferAuto = mode == .auto
        guard let url = Bundle.main.url(forResource: "speech", withExtension: "aiff") else {
            throw NSError(domain: "AnimatePhone", code: 1, userInfo: [NSLocalizedDescriptionKey: "The local speech resource is missing."])
        }
        let file = try AVAudioFile(forReading: url)
        guard file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw NSError(domain: "AnimatePhone", code: 2, userInfo: [NSLocalizedDescriptionKey: "The speech resource must be mono."])
        }
        try file.read(into: buffer)
        speech = buffer
        engine.attach(environment); engine.attach(ordinary)
        let stereo = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 2)!
        let usesMixer = mode == .personal && mixers != nil
        if usesMixer, let mixers {
            // Build 26: the mixer is not connected inside the engine (that crashed, 4 Dec 2026). `spatial` plays in a
            // source engine in realtime manual rendering; the mixer pulls it; a source node plays the mixer's output.
            let play = mixers.0
            let rate = buffer.format.sampleRate
            mixerNote = "mixer setup: " + Self.configureMixer(play) + ", prepare \(play.prepare(sampleRate: rate))"
            _ = Self.configureMixer(mixers.1); _ = mixers.1.prepare(sampleRate: rate)
            let source = AVAudioEngine()
            try source.enableManualRenderingMode(.realtime, format: buffer.format, maximumFrameCount: 4096)
            source.attach(spatial)
            source.connect(spatial, to: source.mainMixerNode, format: buffer.format)
            try source.start()
            play.pull = source.manualRenderingBlock
            let node = SpatialMixerUnit.sourceNode(for: play, format: stereo)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: stereo)
            mixer = play; sourceEngine = source; mixerNode = node
            play.outputGain = pow(10, Self.outputBoostDB / 20)
            // Build 38: the second sound gets its own spatial mixer, source engine and output node, set up the same way.
            if let second = SpatialMixerUnit() {
                let note = Self.configureMixer(second) + ", prepare \(second.prepare(sampleRate: rate))"
                let engine2 = AVAudioEngine()
                try engine2.enableManualRenderingMode(.realtime, format: buffer.format, maximumFrameCount: 4096)
                engine2.attach(ambient)
                engine2.connect(ambient, to: engine2.mainMixerNode, format: buffer.format)
                try engine2.start()
                second.pull = engine2.manualRenderingBlock
                let node2 = SpatialMixerUnit.sourceNode(for: second, format: stereo)
                engine.attach(node2)
                engine.connect(node2, to: engine.mainMixerNode, fromBus: 0, toBus: 2, format: stereo)
                ambientMixer = second; ambientEngine = engine2; ambientNode = node2
                second.outputGain = pow(10, Self.outputBoostDB / 20)
                mixerNote += "; second source: " + note
            } else {
                mixerNote += "; second source: mixer unavailable"
            }
        } else {
            engine.attach(spatial)
            engine.connect(spatial, to: environment, format: buffer.format)
            engine.connect(environment, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: stereo)
            engine.attach(ambient)
            engine.connect(ambient, to: environment, fromBus: 0, toBus: environment.nextAvailableInputBus, format: buffer.format)
        }
        engine.attach(ordinaryBus); engine.attach(ambientOrdinary)
        engine.connect(ordinary, to: ordinaryBus, fromBus: 0, toBus: 0, format: buffer.format)
        engine.connect(ambientOrdinary, to: ordinaryBus, fromBus: 0, toBus: 1, format: buffer.format)
        engine.connect(ordinaryBus, to: engine.mainMixerNode, fromBus: 0, toBus: 1, format: buffer.format)
        environment.outputType = .headphones
        environment.distanceAttenuationParameters.distanceAttenuationModel = .inverse
        environment.distanceAttenuationParameters.referenceDistance = 1
        environment.distanceAttenuationParameters.maximumDistance = 8
        environment.distanceAttenuationParameters.rolloffFactor = 1
        environment.reverbParameters.loadFactoryReverbPreset(.smallRoom)
        environment.reverbParameters.level = -14
        environment.reverbParameters.enable = true
        spatial.reverbBlend = Self.reverbBlend(distance: 1)
        spatial.sourceMode = .spatializeIfMono
        ambient.sourceMode = .spatializeIfMono
        ambient.reverbBlend = Self.reverbBlend(distance: 1)
        let algorithms = environment.applicableRenderingAlgorithms.map { $0.intValue }
        if usesMixer {
            spatial.renderingAlgorithm = .HRTFHQ; rendererName = "Spatial mixer, personalized HRTF requested"
        } else if preferAuto, algorithms.contains(AVAudio3DMixingRenderingAlgorithm.auto.rawValue) {
            spatial.renderingAlgorithm = .auto; rendererName = "Apple automatic"
        } else if algorithms.contains(AVAudio3DMixingRenderingAlgorithm.HRTFHQ.rawValue) {
            spatial.renderingAlgorithm = .HRTFHQ; rendererName = "HRTF HQ"
        } else if algorithms.contains(AVAudio3DMixingRenderingAlgorithm.HRTF.rawValue) {
            spatial.renderingAlgorithm = .HRTF; rendererName = "HRTF"
        } else {
            throw NSError(domain: "AnimatePhone", code: 3, userInfo: [NSLocalizedDescriptionKey: "Headphone binaural rendering is unavailable on this audio route."])
        }
        ambient.renderingAlgorithm = spatial.renderingAlgorithm
        if mixer != nil, let check = mixers?.1 {
            if let result = Self.measureMixer(speech, unit: check) {
                spatialBase = min(1.0, max(0.1, 0.25 * 0.6205205 * result.ratio))
                azimuthSign = result.rightLouderForPositive ? 1 : -1
                mixerCheckPassed = true
                levelMatchNote = String(format: "spatial mixer level match on this phone: ordinary/spatial RMS %.2f, gain %.3f; +90° azimuth is %@ (R/L %.2f)",
                                        result.ratio, spatialBase, result.rightLouderForPositive ? "right" : "left, sign flipped", result.rightOverLeft)
            } else {
                levelMatchNote = "spatial mixer offline check failed; gain 0.25, azimuth sign assumed positive = right"
            }
        } else if measureLevel {
            if let ratio = Self.measureOrdinaryToSpatial(speech, algorithm: spatial.renderingAlgorithm) {
                // Spatial at 1 m ahead should match ordinary playback (gain 0.25 × 0.6205, the Mac-measured ordinary level).
                spatialBase = min(1.0, max(0.1, 0.25 * 0.6205205 * ratio))
                levelMatchNote = String(format: "level match measured on this phone: ordinary/spatial RMS %.2f, spatial gain %.3f (was 0.25)", ratio, spatialBase)
            } else {
                levelMatchNote = "level match could not be measured; spatial gain stays 0.25"
            }
        }
        updateGains()
    }

    /// Renders the same speech offline as ordinary playback and as a source 1 m straight ahead (with the app's room
    /// settings) and returns RMS(ordinary) / RMS(spatial). Offline manual rendering: nothing is heard.
    private static func measureOrdinaryToSpatial(_ speech: AVAudioPCMBuffer, algorithm: AVAudio3DMixingRenderingAlgorithm) -> Float? {
        func render(spatialised: Bool) -> Float? {
            let engine = AVAudioEngine()
            let environment = AVAudioEnvironmentNode()
            let player = AVAudioPlayerNode()
            let stereo = AVAudioFormat(standardFormatWithSampleRate: speech.format.sampleRate, channels: 2)!
            do { try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096) } catch { return nil }
            engine.attach(player)
            if spatialised {
                engine.attach(environment)
                engine.connect(player, to: environment, format: speech.format)
                engine.connect(environment, to: engine.mainMixerNode, format: stereo)
                environment.outputType = .headphones
                environment.distanceAttenuationParameters.distanceAttenuationModel = .inverse
                environment.distanceAttenuationParameters.referenceDistance = 1
                environment.distanceAttenuationParameters.rolloffFactor = 1
                environment.reverbParameters.loadFactoryReverbPreset(.smallRoom)
                environment.reverbParameters.level = -14
                environment.reverbParameters.enable = true
                player.reverbBlend = reverbBlend(distance: 1)
                player.sourceMode = .spatializeIfMono
                player.renderingAlgorithm = algorithm
                player.position = AVAudio3DPoint(x: 0, y: 0, z: -1)
                environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: speech.format)
            }
            do { try engine.start() } catch { return nil }
            player.scheduleBuffer(speech)
            player.play()
            guard let out = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else { return nil }
            var sum = 0.0, count = 0
            let total = min(Int(speech.frameLength), Int(speech.format.sampleRate * 6))
            while count < total * 2 {
                let frames = AVAudioFrameCount(min(4096, total - count / 2))
                guard frames > 0, (try? engine.renderOffline(frames, to: out)) == .success, let data = out.floatChannelData else { break }
                for channel in 0..<Int(out.format.channelCount) {
                    for n in 0..<Int(out.frameLength) { let v = Double(data[channel][n]); sum += v * v }
                }
                count += Int(out.frameLength) * Int(out.format.channelCount)
            }
            player.stop(); engine.stop()
            return count > 0 ? Float((sum / Double(count)).squareRoot()) : nil
        }
        guard let ordinary = render(spatialised: false), let spatial = render(spatialised: true), spatial > 0 else { return nil }
        return ordinary / spatial
    }

    /// Offline check of the spatial mixer: RMS(ordinary)/RMS(mixer, 1 m ahead), and which ear is louder at +90°.
    /// Ordinary playback of mono speech is taken as the speech RMS on both channels (build 26).
    private static func measureMixer(_ speech: AVAudioPCMBuffer, unit: SpatialMixerUnit) -> (ratio: Float, rightLouderForPositive: Bool, rightOverLeft: Float)? {
        guard let channel = speech.floatChannelData?[0] else { return nil }
        let count = min(Int(speech.frameLength), Int(speech.format.sampleRate * 4))
        let input = Array(UnsafeBufferPointer(start: channel, count: count))
        guard count > 0 else { return nil }
        let ordinary = (input.reduce(0.0) { $0 + Double($1 * $1) } / Double(count)).squareRoot()
        let reverb = reverbBlend(distance: 1) * 100
        guard let ahead = unit.measure(input, sampleRate: speech.format.sampleRate, azimuth: 0, distance: 1, reverbPercent: reverb),
              let side = unit.measure(input, sampleRate: speech.format.sampleRate, azimuth: 90, distance: 1, reverbPercent: reverb),
              ahead.left + ahead.right > 0, side.left > 0 else { return nil }
        return (Float(2 * ordinary / (ahead.left + ahead.right)), side.right > side.left, Float(side.right / side.left))
    }

    /// Colours a mono speech buffer in place for a figurine's material (VoiceTimbre).
    static func colour(_ buffer: AVAudioPCMBuffer, material: ObjectProfile.Material) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        VoiceTimbre.apply(&samples, sampleRate: buffer.format.sampleRate, material: material)
        for (n, v) in samples.enumerated() { channel[n] = v }
    }

    /// Build 54: everything 9 dB louder. In test C run 16 Aris had the phone at about 50% and it was far too quiet,
    /// although the app's output matched run 13 to 0.1 dB (Alexander at 1.5 m: −46 dBFS, peak −23.6 dBFS). With +9 dB the
    /// peak would be about −15 dBFS (arithmetic), and the voice player stays below full scale even with the 4 dB rear
    /// lift (0.216 × 2.82 × 1.58 = 0.96). Relative levels (distance, direction, guitar under voice) do not change.
    static let loudnessDB: Float = 9
    /// Build 61: 6 dB more, after the spatial mixer (Aris, run 21: still too quiet up close at about 60%). With the 9 dB
    /// above, the loudest peak expected is about −9 dBFS (arithmetic from run 16's −23.6 dBFS); samples are clipped at
    /// full scale as a guard. Relative levels do not change.
    static let outputBoostDB: Float = 6

    private func updateGains() {
        let loud = pow(10, Self.loudnessDB / 20)
        spatial.volume = anchored ? min(1, spatialBase * loud * pow(10, compensationDB / 20)) : 0
        // Build 69: the ordinary players keep their level; the submix is what is muted (so it can still be recorded).
        ordinary.volume = min(1, 0.25 * 0.6205205 * loud)
        ordinaryBus.volume = anchored ? 0 : 1
        engine.mainMixerNode.outputVolume = volume
        let level = ambientDB <= Duet.silentDB ? 0 : pow(10, ambientDB / 20)
        let lift = ambientCompensated ? pow(10, ambientCompensationDB / 20) : 1
        ambient.volume = anchored ? min(1, spatialBase * loud * level * lift) : 0
        ambientOrdinary.volume = min(1, 0.25 * 0.6205205 * loud * level)
    }

    /// Direction and distance of a source for the spatial mixer (degrees, metres).
    private func mixerCoordinates(source: SIMD3<Float>, listener: SIMD3<Float>, forward: SIMD3<Float>, up: SIMD3<Float>)
        -> (azimuth: Float, elevation: Float, distance: Float) {
        let offset = source - listener
        let f = simd_normalize(forward), u = simd_normalize(up), right = simd_normalize(simd_cross(f, u))
        let x = simd_dot(offset, right), y = simd_dot(offset, u), z = simd_dot(offset, f)
        return (azimuthSign * atan2(x, z) * 180 / .pi, max(-90, min(90, atan2(y, (x * x + z * z).squareRoot()) * 180 / .pi)),
                max(0.2, simd_length(offset)))
    }

    // MARK: Second sound (build 38)

    /// Starts the second sound (mono, speech format) at `levelDB`, faded in over `fadeSeconds`; it stops by itself
    /// at its end. Position it with `updateAmbient` (it keeps its own place while the voice moves between figurines).
    func playAmbient(_ buffer: AVAudioPCMBuffer, levelDB: Float, fadeSeconds: Float = 1.5, voice: Bool = false) {
        stopAmbientNow()
        ambientCompensated = voice; ambientCompensationDB = 0
        if let ambientEngine, !ambientEngine.isRunning { try? ambientEngine.start() }
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        let id = UUID()
        ambientID = id
        ambientDB = Duet.silentDB; ambientTargetDB = levelDB; ambientFadeSeconds = fadeSeconds
        ambientTime = ProcessInfo.processInfo.systemUptime
        ambient.scheduleBuffer(buffer, completionCallbackType: ambientEngine == nil ? .dataPlayedBack : .dataRendered) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.ambientID == id else { return }
                self.ambientPlaying = false
            }
        }
        ambientOrdinary.scheduleBuffer(buffer)
        let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        ambient.play(at: start); ambientOrdinary.play(at: start)
        ambientPlaying = true
        updateGains()
    }

    /// Fades the second sound to `levelDB` (Duet.silentDB fades it out and then stops it).
    func fadeAmbient(to levelDB: Float, seconds: Float) {
        guard ambientPlaying else { return }
        ambientTargetDB = levelDB; ambientFadeSeconds = max(0.05, seconds)
    }

    private func stopAmbientNow() {
        ambientID = UUID()
        ambient.stop(); ambientOrdinary.stop()
        ambientPlaying = false; ambientDB = Duet.silentDB; ambientTargetDB = Duet.silentDB
        updateGains()
    }

    /// Moves the second sound with your head and position, and advances its fade. Call it as often as the voice.
    func updateAmbient(source: SIMD3<Float>, listener: SIMD3<Float>, forward: SIMD3<Float>, up: SIMD3<Float>) {
        guard ambientPlaying else { return }
        let t = ProcessInfo.processInfo.systemUptime
        let dt = Float(max(0, min(0.5, t - ambientTime))); ambientTime = t
        // Linear in dB: a full 50 dB fade takes `ambientFadeSeconds`.
        let step = 50 * dt / ambientFadeSeconds
        if ambientDB < ambientTargetDB { ambientDB = min(ambientTargetDB, ambientDB + step) }
        else { ambientDB = max(ambientTargetDB, ambientDB - step) }
        if ambientTargetDB <= Duet.silentDB, ambientDB <= Duet.silentDB { stopAmbientNow(); return }
        if let ambientMixer {
            let c = mixerCoordinates(source: source, listener: listener, forward: forward, up: up)
            ambientMixer.setPosition(azimuth: c.azimuth, elevation: c.elevation, distance: c.distance,
                                     reverbPercent: roomCues ? Self.reverbBlend(distance: c.distance) * 100 : 0)
            if ambientCompensated {
                let target = Self.rearLiftDB(azimuthDegrees: c.azimuth)
                    + (roomCues ? SpatialMixerUnit.distanceCorrectionDB(distance: c.distance) : 0)
                ambientCompensationDB += (target - ambientCompensationDB) * (1 - exp(-dt / 0.12))
            }
        } else {
            ambient.position = AVAudio3DPoint(x: source.x, y: source.y, z: source.z)
            if roomCues { ambient.reverbBlend = Self.reverbBlend(distance: simd_distance(source, listener)) }
        }
        updateGains()
    }

    func update(source: SIMD3<Float>, listener: SIMD3<Float>, forward: SIMD3<Float>, up: SIMD3<Float>) {
        if let mixer {
            let (azimuth, elevation, distance) = mixerCoordinates(source: source, listener: listener, forward: forward, up: up)
            mixer.setPosition(azimuth: azimuth, elevation: elevation, distance: distance,
                              reverbPercent: roomCues ? Self.reverbBlend(distance: distance) * 100 : 0)
            // Build 28: no vocal-effort boost on top of the room-like law; together they left almost no level change
            // between 1 and 4 m (measured on the Mac: law −3.0 dB at 4 m, boost +4 dB).
            // Build 31: a rear lift instead. The generic HRTF dulls a voice behind the head, and in test C run 3 it was
            // still hard to follow over footsteps in transparency mode; up to +4 dB directly behind, from 90° on.
            // Build 50: plus the distance correction for the reverb (SpatialMixerUnit.distanceCorrectionDB).
            let target = Self.rearLiftDB(azimuthDegrees: azimuth)
                + (roomCues ? SpatialMixerUnit.distanceCorrectionDB(distance: distance) : 0)
            // Build 52: smoothed on the clock (0.12 s), not per call: bursts of calls made it move in steps.
            let t = ProcessInfo.processInfo.systemUptime
            let dt = Float(max(0, min(0.5, t - compensationTime))); compensationTime = t
            compensationDB += (target - compensationDB) * (1 - exp(-dt / 0.12))
            updateGains()
            return
        }
        spatial.position = AVAudio3DPoint(x: source.x, y: source.y, z: source.z)
        environment.listenerPosition = AVAudio3DPoint(x: listener.x, y: listener.y, z: listener.z)
        environment.listenerVectorOrientation = AVAudio3DVectorOrientation(
            forward: AVAudio3DVector(x: forward.x, y: forward.y, z: forward.z),
            up: AVAudio3DVector(x: up.x, y: up.y, z: up.z))
        let distance = simd_distance(source, listener)
        if roomCues { spatial.reverbBlend = Self.reverbBlend(distance: distance) }
        let target = SpatialMath.compensationDB(distance: distance, enabled: compensate)
        compensationDB += (target - compensationDB) * 0.12
        updateGains()
    }

    func play() throws {
        try play(speech, looping: true, completion: nil)
    }

    func play(_ buffer: AVAudioPCMBuffer, looping: Bool = false, completion: (() -> Void)?) throws {
        stop()
        // Do not switch to .playback: that ended recording (integration gap found 3 Dec 2026).
        try AudioSessionController.shared.activateConversationRoute()
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.01)
        if let sourceEngine, !sourceEngine.isRunning { try sourceEngine.start() }
        if !engine.isRunning { engine.prepare(); try engine.start() }
        let id = UUID()
        playbackID = id
        if looping {
            spatial.scheduleBuffer(buffer, at: nil, options: .loops)
            ordinary.scheduleBuffer(buffer, at: nil, options: .loops)
        } else {
            queued = 1
            spatial.scheduleBuffer(buffer, completionCallbackType: completionType) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.playbackID == id else { return }
                    self.queued -= 1
                    if self.queued <= 0 { self.isPlaying = false }
                    completion?()
                }
            }
            ordinary.scheduleBuffer(buffer)
        }
        let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.1))
        spatial.play(at: start); ordinary.play(at: start)
        isPlaying = true
    }

    /// In the personal mode `spatial` plays in a manual-rendering engine, where .dataPlayedBack never fires (checked on
    /// the Mac, build 26); .dataRendered fires when the mixer has pulled the audio, a few milliseconds before it is heard.
    private var completionType: AVAudioPlayerNodeCompletionCallbackType { sourceEngine == nil ? .dataPlayedBack : .dataRendered }

    /// Queues a buffer after whatever is playing, on the same playback (used to play a reply sentence by sentence).
    func enqueue(_ buffer: AVAudioPCMBuffer, completion: (() -> Void)?) {
        guard isPlaying else { try? play(buffer, completion: completion); return }
        let id = playbackID
        queued += 1
        spatial.scheduleBuffer(buffer, completionCallbackType: completionType) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playbackID == id else { return }
                self.queued -= 1
                if self.queued <= 0 { self.isPlaying = false }
                completion?()
            }
        }
        ordinary.scheduleBuffer(buffer)
    }

    /// A mono buffer in the speech format, for synthesized sounds such as the Guitarist's piece.
    func buffer(from samples: [Float]) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: speech.format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        for (n, value) in samples.enumerated() { channel[n] = value }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    /// Records what the listener hears (the app's own binaural mix, before the system) to a file on the phone.
    /// Build 69: `dry` also records the ordinary submix (mono): the same words at the same moments, without direction
    /// or distance, so the ordinary version and any re-voicing can be made from the one take.
    func startRecording(to url: URL, dry: URL? = nil) throws {
        stopRecording()
        if let dry {
            let file = LockedAudioFile(url: dry)
            dryFile = file
            ordinaryBus.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, when in file.write(buffer, at: when) }
        }
        // Build 41: the file takes the format of the first buffer actually delivered. Run 7's recording was labelled
        // 44.1 kHz while the AirPods route ran at 48 kHz, so it played 8.8% slow (265 s for a 245 s run).
        let file = LockedAudioFile(url: url)
        recordingFile = file
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, when in file.write(buffer, at: when) }
        if !engine.isRunning { engine.prepare(); try engine.start() }
    }

    /// Uptime (seconds) of the first sample in each recording, so both line up with the poses and events.
    var recordingStarts: (heard: Double?, dry: Double?) { (recordingFile?.firstSampleUptime, dryFile?.firstSampleUptime) }

    func stopRecording() {
        if let dry = dryFile { ordinaryBus.removeTap(onBus: 0); dry.close(); dryFile = nil }
        guard let file = recordingFile else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        file.close()
        recordingFile = nil
    }

    func stop() {
        playbackID = UUID()
        spatial.stop(); ordinary.stop(); isPlaying = false; queued = 0
    }

    func suspend() {
        stop()
        stopAmbientNow()
        ambientEngine?.stop()
        stopRecording()
        engine.stop()
        sourceEngine?.stop()
    }
}

/// Lets the audio thread write the recording while the main actor closes it.
final class LockedAudioFile: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var url: URL?
    private var firstUptime: Double?
    init(url: URL) { self.url = url }
    /// Uptime of the first sample written (from the render time stamp), nil before any audio.
    var firstSampleUptime: Double? { lock.lock(); defer { lock.unlock() }; return firstUptime }
    func write(_ buffer: AVAudioPCMBuffer, at when: AVAudioTime? = nil) {
        lock.lock(); defer { lock.unlock() }
        if file == nil, let url {
            if let when, when.isHostTimeValid { firstUptime = AVAudioTime.seconds(forHostTime: when.hostTime) }
            let format = buffer.format
            file = try? AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat,
                                    interleaved: format.isInterleaved)
            self.url = nil
        }
        guard let file, buffer.format.sampleRate == file.processingFormat.sampleRate else { return }
        try? file.write(from: buffer)
    }
    func close() { lock.lock(); file = nil; url = nil; lock.unlock() }
}
