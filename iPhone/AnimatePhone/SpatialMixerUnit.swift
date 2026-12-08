import AVFoundation
import AudioToolbox

/// AUSpatialMixer hosted outside the AVAudioEngine graph (build 26). Connecting any node to the mixer inside
/// AVAudioEngine crashes (EXC_BAD_ACCESS in AVAudioNodeImplBase::DidConnectToMixer: device crash report of
/// 4 Dec 2026, reproduced on the Mac). Instead the mixer is a plain audio unit: its input pulls mono audio either from
/// a source engine's manual-rendering block (live playback) or from a sample array (offline check), and an
/// AVAudioSourceNode in the main engine pulls the mixer's binaural output with AudioUnitRender.
final class SpatialMixerUnit: @unchecked Sendable {
    /// The room reverb share (build 42: 5% at 1 m, +10% per doubling, at most 32%). Build 62: a constant 10%. The
    /// mixer's reverb is not attenuated with distance, like the reverberant field of a real room, so the direct sound's
    /// share already falls with distance; raising the blend as well washed far voices out twice, and they lost their
    /// left-right difference (Mac-measured, noise at 90°: 6.9 m 5.7 dB with 32%, 9.2 dB with 10%; 15.7 dB dry; test C
    /// run 22: a call-out from behind-left nearly centred). 10% is about what 1.4 m had, which Aris found natural.
    static func roomReverbBlend(distance: Float) -> Float { 0.10 }

    /// Build 50: the mixer's internal reverb is not attenuated with distance, so with the blend above the overall level
    /// stopped falling past about 2 m (Mac-measured: −2.1 dB at 1.5 m, −3.4 dB at 4 m, −3.0 dB at 8 m against 1 m; the
    /// recording of test C run 13 showed about −1 dB per doubling). This gain, measured on the Mac with that blend, brings
    /// the whole back to the intended −5 dB per doubling, while the reverb's share still grows with distance.
    /// Build 51: aimed at −3.5 dB per doubling (was −5): in test C run 14 a figurine across the room was too faint (Aris).
    /// About 6 dB between 1.5 m and 4.6 m, a little more than a real room, so the distance stays easy to hear.
    /// Build 62: re-measured on the Mac for the constant 10% blend so the level at each distance matches build 61's
    /// (speech at 22.05 kHz with the app's mixer settings, which reproduce the phone's own level match, R/L 1.57).
    /// Build 77: −3.0 dB per doubling (was −3.5; run 30, Aris: far voices a little too quiet for a room this size):
    /// build 62's table plus 0.5 dB per doubling past 1 m, so +1 dB at 4 m and +1.5 dB at 8 m.
    /// Build 83: −2.5 dB per doubling (run 31: the Guitarist at 7.2 m sat 7 dB below a figurine at 1.5 m on the recording of
    /// what Aris heard; a furnished room is nearer 5 dB). Another 0.5 dB per doubling past 1 m.
    static let distanceCorrection: [(metres: Float, db: Float)] = [(1, -0.2), (1.5, 0.7), (2, 1.2), (3, 1.3), (4, 1.1), (6, 0.6), (8, 0.0)]
    static func distanceCorrectionDB(distance: Float) -> Float {
        let table = distanceCorrection
        guard distance.isFinite, distance > table[0].metres else { return table[0].db }
        guard distance < table[table.count - 1].metres else { return table[table.count - 1].db }
        for i in 1..<table.count where distance <= table[i].metres {
            let a = table[i - 1], b = table[i]
            let f = (log2(distance) - log2(a.metres)) / (log2(b.metres) - log2(a.metres))
            return a.db + f * (b.db - a.db)
        }
        return table[table.count - 1].db
    }

    let unit: AudioUnit
    /// Live input: the source engine's realtime manual-rendering block (set before playback).
    var pull: AVAudioEngineManualRenderingBlock?
    /// Offline input, used when `pull` is nil.
    var samples: [Float] = []
    var cursor = 0
    private var time = AudioTimeStamp()

    init?() {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Mixer, componentSubType: kAudioUnitSubType_SpatialMixer,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return nil }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let instance else { return nil }
        unit = instance
        time.mFlags = .sampleTimeValid
    }

    deinit {
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    /// Mono in, stereo out at `sampleRate` (the stream-format property is refused; the sample-rate property works),
    /// up to 4096 frames per render, input from `pull` or `samples`. Returns the first failing status, or noErr.
    func prepare(sampleRate: Double) -> OSStatus {
        var rate = sampleRate
        var frames: UInt32 = 4096
        var callback = AURenderCallbackStruct(inputProc: spatialMixerInput, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        let steps: [OSStatus] = [
            AudioUnitSetProperty(unit, kAudioUnitProperty_SampleRate, kAudioUnitScope_Input, 0, &rate, 8),
            AudioUnitSetProperty(unit, kAudioUnitProperty_SampleRate, kAudioUnitScope_Output, 0, &rate, 8),
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, 4),
            AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                 UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
            AudioUnitInitialize(unit),
        ]
        return steps.first { $0 != noErr } ?? noErr
    }

    /// Renders `frames` of binaural output into `output` (two non-interleaved float channels).
    func render(_ frames: AVAudioFrameCount, into output: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        var flags = AudioUnitRenderActionFlags()
        let status = AudioUnitRender(unit, &flags, &time, 0, frames, output)
        time.mSampleTime += Double(frames)
        // Build 61: output gain after the mixer (the player volumes before it are already near 1.0).
        let gain = outputGain
        if gain != 1 {
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(buffer.mDataByteSize) / 4 { data[i] = max(-1, min(1, data[i] * gain)) }
            }
        }
        return status
    }
    /// Linear gain on the mixer's output (live playback only; the offline checks leave it at 1).
    var outputGain: Float = 1

    func setPosition(azimuth: Float, elevation: Float, distance: Float, reverbPercent: Float) {
        AudioUnitSetParameter(unit, kSpatialMixerParam_Azimuth, kAudioUnitScope_Input, 0, azimuth, 0)
        AudioUnitSetParameter(unit, kSpatialMixerParam_Elevation, kAudioUnitScope_Input, 0, elevation, 0)
        AudioUnitSetParameter(unit, kSpatialMixerParam_Distance, kAudioUnitScope_Input, 0, distance, 0)
        AudioUnitSetParameter(unit, kSpatialMixerParam_ReverbBlend, kAudioUnitScope_Input, 0, reverbPercent, 0)
    }

    /// A source node for the main engine that plays this mixer's output.
    static func sourceNode(for mixer: SpatialMixerUnit, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frames, output in mixer.render(frames, into: output) }
    }

    /// Offline: renders `input` (mono) at a fixed position and returns the RMS of the left and right channels.
    func measure(_ input: [Float], sampleRate: Double, azimuth: Float, distance: Float, reverbPercent: Float) -> (left: Double, right: Double)? {
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 4096) else { return nil }
        pull = nil; samples = input; cursor = 0
        let savedGain = outputGain; outputGain = 1
        defer { outputGain = savedGain }
        AudioUnitReset(unit, kAudioUnitScope_Global, 0)
        setPosition(azimuth: azimuth, elevation: 0, distance: distance, reverbPercent: reverbPercent)
        var left = 0.0, right = 0.0, done = 0
        while done < input.count {
            let n = AVAudioFrameCount(min(4096, input.count - done))
            buffer.frameLength = n
            let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            for k in 0..<list.count { list[k].mDataByteSize = n * 4 }
            guard render(n, into: buffer.mutableAudioBufferList) == noErr, let data = buffer.floatChannelData else { return nil }
            for i in 0..<Int(n) { left += Double(data[0][i] * data[0][i]); right += Double(data[1][i] * data[1][i]) }
            done += Int(n)
        }
        samples = []
        guard done > 0 else { return nil }
        return ((left / Double(done)).squareRoot(), (right / Double(done)).squareRoot())
    }
}

/// The mixer's input: live audio from the source engine, or the offline samples.
private func spatialMixerInput(_ refCon: UnsafeMutableRawPointer, _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                               _ time: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ frames: UInt32,
                               _ data: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    guard let data else { return noErr }
    let mixer = Unmanaged<SpatialMixerUnit>.fromOpaque(refCon).takeUnretainedValue()
    if let pull = mixer.pull {
        var status = OSStatus(noErr)
        let result = pull(frames, data, &status)
        if result != .success {
            for buffer in UnsafeMutableAudioBufferListPointer(data) { if let p = buffer.mData { memset(p, 0, Int(buffer.mDataByteSize)) } }
        }
        return noErr
    }
    let list = UnsafeMutableAudioBufferListPointer(data)
    for buffer in list { if let p = buffer.mData { memset(p, 0, Int(buffer.mDataByteSize)) } }
    guard let out = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
    for i in 0..<Int(frames) {
        out[i] = mixer.cursor < mixer.samples.count ? mixer.samples[mixer.cursor] : 0
        mixer.cursor += 1
    }
    return noErr
}
