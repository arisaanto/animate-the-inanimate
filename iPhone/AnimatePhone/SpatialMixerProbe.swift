import AudioToolbox
import Foundation

/// Asks Apple's spatial mixer (AUSpatialMixer, iOS 18+) whether it would use the listener's personalized
/// spatial-audio profile when rendering for headphones. A probe only: the app still renders with
/// AVAudioEnvironmentNode. The answer decides whether switching renderers is worth a perceptual test.
///
/// Header facts (iPhoneOS SDK): personalized HRTF needs `kSpatializationAlgorithm_UseOutputType` with
/// `kSpatialMixerOutputType_Headphones`; the read-back property should be queried after initialization.
enum SpatialMixerProbe {
    static func run() -> String {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Mixer,
                                                    componentSubType: kAudioUnitSubType_SpatialMixer,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple,
                                                    componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return "spatial mixer probe: component not found" }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let unit = instance else {
            return "spatial mixer probe: could not create the unit"
        }
        defer { AudioComponentInstanceDispose(unit) }
        let size = UInt32(MemoryLayout<UInt32>.size)
        func set(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: UInt32) -> OSStatus {
            var value = value
            return AudioUnitSetProperty(unit, property, scope, 0, &value, size)
        }
        let algorithm = set(kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input, 7 /* kSpatializationAlgorithm_UseOutputType */)
        let sourceMode = set(kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input, 2 /* kSpatialMixerSourceMode_PointSource */)
        let output = set(kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global, 1 /* kSpatialMixerOutputType_Headphones */)
        let personalized = set(kAudioUnitProperty_SpatialMixerPersonalizedHRTFMode, kAudioUnitScope_Global, AUSpatialMixerPersonalizedHRTFMode.auto.rawValue)
        let initialized = AudioUnitInitialize(unit)
        defer { if initialized == noErr { AudioUnitUninitialize(unit) } }
        var using: UInt32 = 0
        var readSize = size
        let read = AudioUnitGetProperty(unit, kAudioUnitProperty_SpatialMixerAnyInputIsUsingPersonalizedHRTF,
                                        kAudioUnitScope_Global, 0, &using, &readSize)
        return "spatial mixer probe: set algorithm \(algorithm), source mode \(sourceMode), headphones \(output), personalized auto \(personalized); initialize \(initialized); read \(read); using personalized HRTF: \(read == noErr ? (using != 0 ? "yes" : "no") : "unknown")"
    }
}
