import AVFoundation

/// The single owner of the app's audio session for object conversations.
///
/// Listening, the spatial reply and follow-ups all use the same configuration: the one that worked on the
/// device in build 11 (two output channels with the AirPods microphone, high-quality Bluetooth recording).
/// iOS still reports that route's port as `BluetoothHFP`, so routes are judged by channel count and
/// high-quality recording, never by port name. Nothing else in the app should call `setCategory` for
/// object conversations. (Pocket Sensor Check keeps its own explicit test configurations.)
@MainActor
final class AudioSessionController {
    static let shared = AudioSessionController()
    static let options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .mixWithOthers, .allowBluetoothHFP, .bluetoothHighQualityRecording]

    private init() {}

    /// Idempotent: changes the category only if it differs, so a reply does not end recording.
    func activateConversationRoute() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord || session.mode != .default || session.categoryOptions != Self.options {
            try session.setCategory(.playAndRecord, mode: .default, options: Self.options)
        }
        try session.setActive(true)
        if let microphone = airPodsMicrophone, session.preferredInput?.uid != microphone.uid {
            try session.setPreferredInput(microphone)
        }
        if session.outputNumberOfChannels < 2, session.maximumOutputNumberOfChannels >= 2 {
            try? session.setPreferredOutputNumberOfChannels(2)
        }
    }

    var airPodsMicrophone: AVAudioSessionPortDescription? {
        AVAudioSession.sharedInstance().availableInputs?.first {
            $0.bluetoothMicrophoneExtension?.highQualityRecording.isSupported == true || $0.portType == .bluetoothHFP
        }
    }

    var usingAirPodsMicrophone: Bool {
        AVAudioSession.sharedInstance().currentRoute.inputs.contains {
            $0.bluetoothMicrophoneExtension != nil || $0.portType == .bluetoothHFP
        }
    }

    var hasHeadphoneOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }

    var highQualityRecordingEnabled: Bool {
        AVAudioSession.sharedInstance().currentRoute.inputs.contains {
            $0.bluetoothMicrophoneExtension?.highQualityRecording.isEnabled == true
        }
    }

    /// The conversation route gate (see `StereoGate`). Meaningful only while the microphone is running.
    var passesStereoGate: Bool {
        hasHeadphoneOutput && StereoGate.passes(outputChannels: AVAudioSession.sharedInstance().outputNumberOfChannels,
                                                highQualityRecordingEnabled: highQualityRecordingEnabled)
    }

    /// Port types only, so exported logs carry no personal device names.
    var routeSummary: String {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
        let inputs = session.currentRoute.inputs.map { $0.portType.rawValue }.joined(separator: ", ")
        return "output \(outputs.isEmpty ? "none" : outputs); input \(inputs.isEmpty ? "none" : inputs); " +
            "Output channels: \(session.outputNumberOfChannels) active, \(session.maximumOutputNumberOfChannels) available; " +
            "High-quality recording supported: \(airPodsMicrophone?.bluetoothMicrophoneExtension?.highQualityRecording.isSupported == true); enabled: \(highQualityRecordingEnabled)"
    }
}
