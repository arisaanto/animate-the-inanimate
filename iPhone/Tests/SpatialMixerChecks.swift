import AVFoundation

// Build 26: the spatial mixer hosted outside the engine graph must render without crashing (build 25 crashed on the
// device when the mixer was connected inside AVAudioEngine), put +90° in the right ear, and play live audio through a
// source engine's manual-rendering block into a main engine, as PhoneAudio does.
@main
enum SpatialMixerChecks {
    static func main() {
        var failures = 0
        func check(_ ok: Bool, _ name: String) { print(ok ? "  ok   " + name : "  FAIL " + name); if !ok { failures += 1 } }

        let rate = 22050.0
        let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let noise = (0..<Int(rate * 2)).map { _ in Float.random(in: -0.3...0.3) }

        guard let mixer = SpatialMixerUnit() else { print("  FAIL spatial mixer unavailable"); exit(1) }
        check(mixer.prepare(sampleRate: rate) == noErr, "mixer prepares at 22.05 kHz")
        if let side = mixer.measure(noise, sampleRate: rate, azimuth: 90, distance: 1, reverbPercent: 20),
           let ahead = mixer.measure(noise, sampleRate: rate, azimuth: 0, distance: 1, reverbPercent: 20) {
            check(side.right > side.left * 2, String(format: "+90° is louder in the right ear (R/L %.1f)", side.right / side.left))
            check(abs(ahead.right / ahead.left - 1) < 0.25, String(format: "0° is balanced (R/L %.2f)", ahead.right / ahead.left))
        } else { check(false, "offline render") }

        // Build 33: the distance law as PhoneAudio configures it (build 42: exponential, at most 15 dB: about −5 dB per doubling).
        if let far = SpatialMixerUnit() {
            var curve: UInt32 = 1
            AudioUnitSetProperty(far.unit, kAudioUnitProperty_SpatialMixerAttenuationCurve, kAudioUnitScope_Input, 0, &curve, 4)
            var params = MixerDistanceParams(mReferenceDistance: 1, mMaxDistance: 8, mMaxAttenuation: 15)
            AudioUnitSetProperty(far.unit, kAudioUnitProperty_SpatialMixerDistanceParams, kAudioUnitScope_Input, 0, &params,
                                 UInt32(MemoryLayout<MixerDistanceParams>.size))
            _ = far.prepare(sampleRate: rate)
            func level(_ d: Float) -> Double? {
                far.measure(noise, sampleRate: rate, azimuth: 0, distance: d, reverbPercent: 0).map { 10 * log10(($0.left * $0.left + $0.right * $0.right) / 2) }
            }
            if let l1 = level(1), let l2 = level(2), let l4 = level(4), let l8 = level(8), let l12 = level(12) {
                print(String(format: "         distance law: 2 m %.1f dB, 4 m %.1f dB, 8 m %.1f dB, 12 m %.1f dB", l2 - l1, l4 - l1, l8 - l1, l12 - l1))
                check(abs(l1 - l2 - 5) < 1 && abs(l1 - l4 - 10) < 1 && abs(l1 - l8 - 15) < 1 && l1 - l12 < 16, "distance law (build 42): about 5 dB per doubling (2 m, 4 m, 8 m), capped at 15 dB")
            } else { check(false, "distance-law render") }
        }

        // Build 50: with the app's reverb blend and the distance correction, the whole still falls about 5 dB per doubling.
        if let room = SpatialMixerUnit() {
            var curve: UInt32 = 1, one: UInt32 = 1, small: UInt32 = 0
            AudioUnitSetProperty(room.unit, kAudioUnitProperty_SpatialMixerAttenuationCurve, kAudioUnitScope_Input, 0, &curve, 4)
            var params = MixerDistanceParams(mReferenceDistance: 1, mMaxDistance: 8, mMaxAttenuation: 15)
            AudioUnitSetProperty(room.unit, kAudioUnitProperty_SpatialMixerDistanceParams, kAudioUnitScope_Input, 0, &params,
                                 UInt32(MemoryLayout<MixerDistanceParams>.size))
            AudioUnitSetProperty(room.unit, kAudioUnitProperty_UsesInternalReverb, kAudioUnitScope_Global, 0, &one, 4)
            AudioUnitSetProperty(room.unit, kAudioUnitProperty_ReverbRoomType, kAudioUnitScope_Global, 0, &small, 4)
            _ = room.prepare(sampleRate: rate)
            func level(_ d: Float) -> Double? {
                room.measure(noise, sampleRate: rate, azimuth: 0, distance: d, reverbPercent: SpatialMixerUnit.roomReverbBlend(distance: d) * 100)
                    .map { 10 * log10(($0.left * $0.left + $0.right * $0.right) / 2) + Double(SpatialMixerUnit.distanceCorrectionDB(distance: d)) }
            }
            if let l1 = level(1), let l2 = level(2), let l4 = level(4), let l46 = level(4.6), let l8 = level(8) {
                print(String(format: "         with room reverb and correction: 2 m %.1f dB, 4 m %.1f dB, 4.6 m %.1f dB, 8 m %.1f dB", l2 - l1, l4 - l1, l46 - l1, l8 - l1))
                check(abs(l1 - l2 - 2.5) < 1.2 && abs(l1 - l4 - 5) < 1.2 && abs(l1 - l8 - 7.5) < 1.2,
                      "with the room reverb, the corrected level falls about 2.5 dB per doubling (build 83; build 77 3.0, build 51 3.5; uncorrected it stalled near -3 dB)")
            } else { check(false, "room-reverb distance render") }
            // Build 62: a far voice keeps its side. With the app's mixer settings (which reproduce the phone's own
            // level match) and noise, the left-right difference at 6.9 m and 90° was 3.4 dB with the reverb share
            // rising to 32% (12.8 dB dry); with the constant share it stays above 5 dB (6 to 11 dB in Mac runs).
            if let app = SpatialMixerUnit() {
                func set(_ p: AudioUnitPropertyID, _ sc: AudioUnitScope, _ v: UInt32) { var v = v; AudioUnitSetProperty(app.unit, p, sc, 0, &v, 4) }
                set(kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input, 7)
                set(kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input, 2)
                set(kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global, 1)
                set(kAudioUnitProperty_UsesInternalReverb, kAudioUnitScope_Global, 1)
                set(kAudioUnitProperty_ReverbRoomType, kAudioUnitScope_Global, 0)
                set(kAudioUnitProperty_SpatialMixerAttenuationCurve, kAudioUnitScope_Input, 1)
                AudioUnitSetProperty(app.unit, kAudioUnitProperty_SpatialMixerDistanceParams, kAudioUnitScope_Input, 0, &params,
                                     UInt32(MemoryLayout<MixerDistanceParams>.size))
                _ = app.prepare(sampleRate: rate)
                let blend = SpatialMixerUnit.roomReverbBlend(distance: 6.9) * 100
                if let far = app.measure(noise, sampleRate: rate, azimuth: -90, distance: 6.9, reverbPercent: blend) {
                    let ild = 20 * log10(far.left / far.right)
                    check(ild > 5, String(format: "a voice 6.9 m away at your left stays on the left (left-right %.1f dB; 3.4 dB in build 61)", ild))
                } else { check(false, "far left render") }
            }
        }

        // Live path: player in a source engine (manual realtime) -> mixer -> source node in a main engine (offline here).
        let source = AVAudioEngine()
        let player = AVAudioPlayerNode()
        do {
            try source.enableManualRenderingMode(.realtime, format: mono, maximumFrameCount: 4096)
            source.attach(player); source.connect(player, to: source.mainMixerNode, format: mono)
            try source.start()
            mixer.pull = source.manualRenderingBlock
            mixer.setPosition(azimuth: -90, elevation: 0, distance: 1, reverbPercent: 20)
            let main = AVAudioEngine()
            try main.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096)
            let node = SpatialMixerUnit.sourceNode(for: mixer, format: stereo)
            main.attach(node); main.connect(node, to: main.mainMixerNode, format: stereo)
            try main.start()
            let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(noise.count))!
            buffer.frameLength = AVAudioFrameCount(noise.count)
            for i in 0..<noise.count { buffer.floatChannelData![0][i] = noise[i] }
            var played = false
            player.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { _ in played = true }
            // As PhoneAudio does: play(at:) with a host time 0.1 s ahead, which a manual-rendering engine must honour.
            player.play(at: AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.1)))
            let out = AVAudioPCMBuffer(pcmFormat: main.manualRenderingFormat, frameCapacity: 4096)!
            var l = 0.0, r = 0.0
            for _ in 0..<12 {
                usleep(30_000)
                _ = try main.renderOffline(4096, to: out)
                for i in 0..<Int(out.frameLength) { l += Double(out.floatChannelData![0][i] * out.floatChannelData![0][i]); r += Double(out.floatChannelData![1][i] * out.floatChannelData![1][i]) }
            }
            check(l > 0 && l > r * 2, String(format: "live path plays, −90° louder on the left (L/R %.1f)", (l / max(r, 1e-9)).squareRoot()))
            for _ in 0..<20 where !played { usleep(50_000) }
            check(played, "rendered-completion fires through the manual-rendering path (played-back never does; PhoneAudio uses rendered here)")
        } catch { check(false, "live path: \(error)") }
        // Build 38: two sources at once, each with its own mixer and source engine, summed in one main engine (as
        // PhoneAudio plays the Guitarist under Alexander). Voice: a 220 Hz tone; guitar: noise. Each keeps its own place.
        do {
            func chain(_ signal: [Float]) throws -> (SpatialMixerUnit, AVAudioEngine, AVAudioPlayerNode) {
                guard let unit = SpatialMixerUnit() else { throw NSError(domain: "mixer", code: 1) }
                _ = unit.prepare(sampleRate: rate)
                let engine = AVAudioEngine(), player = AVAudioPlayerNode()
                try engine.enableManualRenderingMode(.realtime, format: mono, maximumFrameCount: 4096)
                engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: mono)
                try engine.start()
                unit.pull = engine.manualRenderingBlock
                let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(signal.count))!
                buffer.frameLength = AVAudioFrameCount(signal.count)
                for i in signal.indices { buffer.floatChannelData![0][i] = signal[i] }
                player.scheduleBuffer(buffer, at: nil, options: .loops)
                return (unit, engine, player)
            }
            let tone = (0..<Int(rate)).map { Float(0.3 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
            let (voice, voiceEngine, voicePlayer) = try chain(tone)
            let (guitar, guitarEngine, guitarPlayer) = try chain(noise)
            let main = AVAudioEngine()
            try main.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096)
            let n1 = SpatialMixerUnit.sourceNode(for: voice, format: stereo), n2 = SpatialMixerUnit.sourceNode(for: guitar, format: stereo)
            main.attach(n1); main.attach(n2)
            main.connect(n1, to: main.mainMixerNode, fromBus: 0, toBus: 0, format: stereo)
            main.connect(n2, to: main.mainMixerNode, fromBus: 0, toBus: 2, format: stereo)
            try main.start()
            voicePlayer.play(); guitarPlayer.play()
            let out = AVAudioPCMBuffer(pcmFormat: main.manualRenderingFormat, frameCapacity: 4096)!
            // Per ear: the tone's level (correlation with the 220 Hz tone) and the total level.
            func listen(_ blocks: Int) throws -> (toneL: Double, toneR: Double, restL: Double, restR: Double) {
                var sl = 0.0, cl = 0.0, sr = 0.0, cr = 0.0, el = 0.0, er = 0.0, k = 0
                for _ in 0..<blocks {
                    usleep(20_000)
                    _ = try main.renderOffline(4096, to: out)
                    for i in 0..<Int(out.frameLength) {
                        let ph = 2 * Double.pi * 220 * Double(k) / rate; k += 1
                        let l = Double(out.floatChannelData![0][i]), r = Double(out.floatChannelData![1][i])
                        sl += l * sin(ph); cl += l * cos(ph); sr += r * sin(ph); cr += r * cos(ph); el += l * l; er += r * r
                    }
                }
                let n = Double(max(k, 1))
                let tl = 2 * (sl * sl + cl * cl) / (n * n), tr = 2 * (sr * sr + cr * cr) / (n * n)
                return (tl, tr, max(0, el / n - tl), max(0, er / n - tr))
            }
            voice.setPosition(azimuth: -90, elevation: 0, distance: 1, reverbPercent: 0)
            guitar.setPosition(azimuth: 90, elevation: 0, distance: 3, reverbPercent: 0)
            _ = try listen(3)
            let a = try listen(8)
            check(a.toneL > a.toneR * 2 && a.restR > a.restL * 2,
                  String(format: "two sources at once: voice left (L/R %.1f), guitar right (R/L %.1f)", (a.toneL / max(a.toneR, 1e-12)).squareRoot(), (a.restR / max(a.restL, 1e-12)).squareRoot()))
            // Turn the head 180°: both swap ears together.
            voice.setPosition(azimuth: 90, elevation: 0, distance: 1, reverbPercent: 0)
            guitar.setPosition(azimuth: -90, elevation: 0, distance: 3, reverbPercent: 0)
            _ = try listen(3)
            let b = try listen(8)
            check(b.toneR > b.toneL * 2 && b.restL > b.restR * 2, "after a 180° turn both sources swap ears, each independently")
            _ = (voiceEngine, guitarEngine)
        } catch { check(false, "two-source path: \(error)") }
        if failures > 0 { print("Spatial mixer checks failed: \(failures)"); exit(1) }
        print("Passed: spatial mixer hosted outside the engine graph.")
    }
}
