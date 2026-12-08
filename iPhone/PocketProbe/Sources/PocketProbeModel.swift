import AVFoundation
import CoreMotion
import Speech
import SwiftUI

@MainActor
final class PocketProbeModel: NSObject, ObservableObject, @preconcurrency AVSpeechSynthesizerDelegate {
    enum Mode: String, CaseIterable, Identifiable {
        case playback, microphoneThenPlayback, phoneMicrophoneThenPlayback, airPodsStereo, airPodsSpeech, measuredWalk
        var id: String { rawValue }
        var duration: Int {
            switch self {
            case .airPodsStereo: return 10
            case .airPodsSpeech: return 30
            case .measuredWalk: return 57
            default: return 60
            }
        }
        var title: String {
            switch self {
            case .playback: return "Motion + speech playback"
            case .microphoneThenPlayback: return "AirPods microphone → playback"
            case .phoneMicrophoneThenPlayback: return "Phone microphone → playback"
            case .airPodsStereo: return "AirPods mic + left/right"
            case .airPodsSpeech: return "AirPods spoken question"
            case .measuredWalk: return "Measured walk"
            }
        }

        var checksHighQualityStereo: Bool { self == .airPodsSpeech || self == .measuredWalk }
        var stopsCaptureForPlayback: Bool { self == .microphoneThenPlayback || self == .phoneMicrophoneThenPlayback }
    }

    @Published var mode: Mode = .playback
    @Published var pocket = "right"
    @Published var requestHighQualityBluetooth = false
    @Published private(set) var isRunning = false
    @Published private(set) var isPreparing = false
    @Published private(set) var status = "Ready. No sensors or microphone are running."
    @Published private(set) var elapsed = 0.0
    @Published private(set) var outputRoute = "Not checked"
    @Published private(set) var inputRoute = "Not checked"
    @Published private(set) var phoneSummary = "Phone: not tested"
    @Published private(set) var headphoneSummary = "AirPods: not tested"
    @Published private(set) var microphoneSummary = "Microphone: not tested"
    @Published private(set) var speechTranscript = ""
    @Published private(set) var report: String?
    @Published private(set) var exportURL: URL?

    private let phone = CMMotionManager()
    private let headphones = CMHeadphoneMotionManager()
    private var player: AVAudioPlayer?
    private var microphone = AVAudioEngine()
    private var microphoneHasTap = false
    private var phoneMetrics = StreamMetrics()
    private var headphoneMetrics = StreamMetrics()
    private var records: [MotionRecord] = []
    private var events: [ProbeEvent] = []
    private var microphoneBuffers = 0
    private var microphonePeak: Float?
    private var startedAt = Date()
    private var startUptime = 0.0
    private var timer: Timer?
    private var requestID = UUID()
    private var inputFinished = false
    private var speechRecognizer: SFSpeechRecognizer?
    private var speechRecognition: SFSpeechRecognitionTask?
    private var speechInput: ProbeSpeechInput?
    private var lastSpeechActivity = 0.0
    private var speechFinalizationDeadline: Double?
    private var speechReply: AVSpeechUtterance?
    private lazy var speechSynthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = true
        synthesizer.delegate = self
        return synthesizer
    }()
    private var playbackTransition: Task<Void, Never>?
    private var completed: ProbeReport?
    private var observers: [NSObjectProtocol] = []
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop("Audio interrupted; no automatic restart") }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                guard let self else { return }
                guard self.isRunning else { return }
                self.refreshRoute()
                self.event("audio route changed: \(reason ?? 0)")
                // The handoff checks the settled route before starting any playback.
                if self.playbackTransition != nil { return }
                if !self.hasHeadphoneOutput {
                    self.stop("Headphone output lost")
                } else if self.mode.checksHighQualityStereo, !self.hasHighQualityStereoRoute {
                    self.stop("AirPods microphone and stereo route lost")
                } else if !self.inputFinished,
                          !AVAudioSession.sharedInstance().currentRoute.inputs.contains(where: self.matchesSelectedMicrophone) {
                    self.stop("Selected microphone input lost")
                }
            }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver); timer?.invalidate() }

    func start() {
        guard !isRunning, !isPreparing else { return }
        clear()
        isPreparing = true
        let id = UUID()
        requestID = id
        let needsMic = mode != .playback
        Task { [weak self] in
            guard let self else { return }
            if self.mode == .airPodsSpeech {
                let allowed = await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
                }
                guard self.requestID == id else { return }
                guard allowed else {
                    self.stop("Allow speech recognition in iPhone Settings to run this check.")
                    return
                }
            }
            if needsMic {
                let allowed = await withCheckedContinuation { continuation in
                    AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
                }
                guard self.requestID == id else { return }
                guard allowed else {
                    self.isPreparing = false
                    self.status = "Microphone access was not allowed. You can use the playback-only test."
                    return
                }
            }
            guard self.requestID == id else { return }
            do { try self.begin(id: id, needsMic: needsMic) }
            catch { self.stop("Could not start: \(error.localizedDescription)") }
        }
    }

    private func begin(id: UUID, needsMic: Bool) throws {
        guard phone.isDeviceMotionAvailable else { throw failure("Phone motion is unavailable.") }
        let session = AVAudioSession.sharedInstance()
        if needsMic {
            var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .mixWithOthers]
            if expectedMicrophonePort == .bluetoothHFP { options.insert(.allowBluetoothHFP) }
            if prefersHighQualityBluetooth { options.insert(.bluetoothHighQualityRecording) }
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true)
            guard let input = session.availableInputs?.first(where: matchesSelectedMicrophone) else {
                throw failure("The selected microphone is unavailable. Check the test mode and connected devices.")
            }
            try session.setPreferredInput(input)
        } else {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        }
        refreshRoute()
        guard hasHeadphoneOutput else { throw failure("Choose AirPods output before starting. The test will not play through the phone speaker.") }
        if mode == .phoneMicrophoneThenPlayback, !hasBluetoothStereoOutput {
            throw failure("Select AirPods stereo output before starting the phone microphone test.")
        }
        startedAt = Date()
        startUptime = now
        isPreparing = false
        isRunning = true
        elapsed = 0
        inputFinished = !needsMic
        event("start: \(mode.rawValue); pocket: \(pocket)")
        event("app build: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")")
        event("phone reference frame: xArbitraryZVertical; headphone reference frame: framework supplied, not aligned")
        if mode == .airPodsStereo {
            event("high-quality recording requested: \(prefersHighQualityBluetooth)")
            if session.outputNumberOfChannels < 2, session.maximumOutputNumberOfChannels >= 2 {
                do { try session.setPreferredOutputNumberOfChannels(2) }
                catch { event("could not request two output channels: \(error.localizedDescription)") }
            }
        }
        if mode == .airPodsSpeech { try prepareSpeechRecognition(id: id) }
        if needsMic { try startMicrophone(id: id) }
        else { try startPlayback() }
        if mode == .airPodsStereo { try startPromptClip("stereo-cues", eventName: "stereo cue started") }
        if mode.checksHighQualityStereo {
            guard hasHighQualityStereoRoute else {
                throw failure("This check requires the AirPods microphone and two active output channels.")
            }
            event("headset route ready; \(stereoOutputStatus()); \(highQualityBluetoothStatus())")
        }

        phone.deviceMotionUpdateInterval = 1.0 / 50
        phone.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, error in
            let record = motion.map { Self.record($0, stream: "phone") }
            let message = error?.localizedDescription
            Task { @MainActor in self?.receive(record, error: message, id: id) }
        }
        headphones.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            let record = motion.map { Self.record($0, stream: "headphones") }
            let message = error?.localizedDescription
            Task { @MainActor in self?.receive(record, error: message, id: id) }
        }
        if mode == .measuredWalk { try startPromptClip("measured-walk", eventName: "measured walk prompts started") }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.tick()
                if self.isRunning, self.mode == .airPodsStereo, let player = self.player,
                   player.isPlaying, player.currentTime >= 4 {
                    self.refreshRoute()
                    self.event("stereo cue at \(player.currentTime) s; \(self.stereoOutputStatus()); output: \(self.outputRoute); input: \(self.inputRoute); mic running: \(self.microphone.isRunning); \(self.highQualityBluetoothStatus())")
                }
            }
        }
        if mode == .airPodsStereo {
            status = "Lock the screen and listen for two short tones."
        } else if mode == .airPodsSpeech {
            status = "Lock the screen, ask one short question, then pause."
        } else if mode == .measuredWalk {
            status = "Stand on A facing B. Lock the screen, pocket the phone, and follow the prompts."
        } else {
            status = needsMic ? "Microphone check: speak normally for 20 seconds, then the clip will play. Lock and pocket the phone." : "Speech clip playing. Lock and pocket the phone for a short walk."
        }
    }

    nonisolated private static func record(_ motion: CMDeviceMotion, stream: String) -> MotionRecord {
        let a = motion.userAcceleration, g = motion.gravity, r = motion.rotationRate
        let q = motion.attitude.quaternion, m = motion.attitude.rotationMatrix
        return MotionRecord(stream: stream, sampleTime: motion.timestamp,
            deliveredUptime: ProcessInfo.processInfo.systemUptime,
            userAccelerationG: [a.x, a.y, a.z], gravityG: [g.x, g.y, g.z],
            rotationRateRadiansPerSecond: [r.x, r.y, r.z], quaternionXYZW: [q.x, q.y, q.z, q.w],
            rotationMatrixRowMajor: [m.m11, m.m12, m.m13, m.m21, m.m22, m.m23, m.m31, m.m32, m.m33])
    }

    private func receive(_ record: MotionRecord?, error: String?, id: UUID) {
        guard isRunning, requestID == id else { return }
        tick()
        guard isRunning else { return }
        if let error {
            event("motion error: \(error)")
            stop("Motion error: \(error)")
            return
        }
        guard let record else { return }
        guard records.count < 20_000 else { stop("Motion sample cap reached"); return }
        records.append(record)
        if record.stream == "phone" { phoneMetrics.add(sample: record.sampleTime, delivery: record.deliveredUptime) }
        else { headphoneMetrics.add(sample: record.sampleTime, delivery: record.deliveredUptime) }
    }

    private func tick() {
        guard isRunning else { return }
        elapsed = now - startUptime
        // Check the overall deadline before changing audio routes after a suspension.
        if elapsed >= Double(mode.duration) {
            stop(mode == .airPodsSpeech ? "Speech check reached its time limit" : "Completed")
            return
        }
        if mode == .airPodsSpeech {
            checkForSpeechPause()
        } else if mode.stopsCaptureForPlayback, !inputFinished, elapsed >= 20 {
            inputFinished = true
            event("microphone interval ended; switching to playback")
            stopMicrophone()
            switchToPlayback()
        }
        refreshSummaries(end: now)
    }

    private func switchToPlayback() {
        let id = requestID
        status = "Microphone stopped. Waiting for Bluetooth stereo output."
        playbackTransition = Task { [weak self] in
            guard let self, self.isRunning, self.requestID == id, !Task.isCancelled else { return }
            defer {
                if self.requestID == id { self.playbackTransition = nil }
            }
            do {
                let session = AVAudioSession.sharedInstance()
                if self.mode == .microphoneThenPlayback {
                    // HFP takes priority when both profiles are allowed. Capture is stopped,
                    // so remove HFP eligibility while keeping the same audio category active.
                    self.event("clearing preferred microphone input; capture stopped")
                    try session.setPreferredInput(nil)
                    self.event("disabling HFP; retaining playAndRecord with A2DP and mixing")
                    try session.setCategory(.playAndRecord, mode: .default,
                                            options: [.allowBluetoothA2DP, .mixWithOthers])
                    self.event("A2DP-only options configured; waiting for Bluetooth stereo")
                } else {
                    self.event("phone capture stopped; keeping existing A2DP session without routing changes")
                }
                for _ in 0..<50 {
                    try Task.checkCancellation()
                    guard self.isRunning, self.requestID == id else { return }
                    self.tick()
                    guard self.isRunning, self.requestID == id else { return }
                    self.refreshRoute()
                    if self.hasBluetoothStereoOutput {
                        try self.startPlayback()
                        self.event("microphone ended; Bluetooth stereo clip playback started")
                        self.status = "Microphone ended. Clip playback is running for the rest of the test."
                        return
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                throw self.failure("Bluetooth stereo output did not become available after the microphone stopped.")
            } catch is CancellationError {
                return
            } catch {
                guard self.isRunning, self.requestID == id else { return }
                let audioError = error as NSError
                self.event("playback transition error: \(audioError.domain), code \(audioError.code)")
                self.stop("Playback transition failed: \(error.localizedDescription)")
            }
        }
    }

    private func startPlayback() throws {
        // The handoff configures routing; playback itself does not reactivate the session.
        event("starting clip in existing audio session; app state: \(UIApplication.shared.applicationState.rawValue)")
        refreshRoute()
        guard hasHeadphoneOutput else { throw failure("Headphone output is unavailable.") }
        guard let url = Bundle.main.url(forResource: "speech", withExtension: "aiff") else { throw failure("The test clip is missing.") }
        let player = try AVAudioPlayer(contentsOf: url)
        // A finite loop count also bounds playback if the main run loop stops servicing the timer.
        let remaining = max(1, 60 - (now - startUptime))
        player.numberOfLoops = max(0, Int(ceil(remaining / max(player.duration, 0.1))) - 1)
        player.volume = 0.25
        player.prepareToPlay()
        guard player.play() else { throw failure("The test clip could not start.") }
        self.player = player
        event("playback route: \(outputRoute)")
    }

    private func startPromptClip(_ resource: String, eventName: String) throws {
        refreshRoute()
        guard hasHeadphoneOutput else { throw failure("Headphone output is unavailable.") }
        guard let url = Bundle.main.url(forResource: resource, withExtension: "wav") else {
            throw failure("The test prompt file is missing.")
        }
        let player = try AVAudioPlayer(contentsOf: url)
        player.volume = 0.25
        player.prepareToPlay()
        guard player.play() else { throw failure("The test prompts could not start.") }
        self.player = player
        event("\(eventName); \(stereoOutputStatus()); \(highQualityBluetoothStatus()); system mono audio: \(UIAccessibility.isMonoAudioEnabled)")
    }

    private func stereoOutputStatus() -> String {
        let session = AVAudioSession.sharedInstance()
        return "Output channels: \(session.outputNumberOfChannels) active, \(session.maximumOutputNumberOfChannels) available"
    }

    private func highQualityBluetoothStatus() -> String {
        let inputs = AVAudioSession.sharedInstance().currentRoute.inputs
        guard let capability = inputs.first?.bluetoothMicrophoneExtension?.highQualityRecording else {
            return "High-quality recording capability unavailable on selected input"
        }
        return "High-quality recording supported: \(capability.isSupported); enabled: \(capability.isEnabled)"
    }

    private func prepareSpeechRecognition(id: UUID) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw failure("On-device English speech recognition is unavailable.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        speechRecognizer = recognizer
        speechInput = ProbeSpeechInput(request)
        lastSpeechActivity = now
        speechRecognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let errorMessage = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.isRunning, self.requestID == id, self.speechReply == nil else { return }
                if let transcript, !transcript.isEmpty {
                    if self.speechTranscript.isEmpty { self.event("first speech text received") }
                    let text = String(transcript.prefix(240))
                    if self.speechTranscript != text {
                        self.speechTranscript = text
                        self.lastSpeechActivity = self.now
                    }
                }
                if isFinal {
                    self.readBackSpeech(trigger: "recognizer finalized")
                } else if let errorMessage {
                    self.stop("Speech recognition ended with an error: \(errorMessage)")
                }
            }
        }
    }

    private func checkForSpeechPause() {
        if let deadline = speechFinalizationDeadline, now >= deadline {
            readBackSpeech(trigger: "finalization deadline reached")
        } else if !inputFinished, !speechTranscript.isEmpty, now - lastSpeechActivity >= 1.5 {
            inputFinished = true
            speechFinalizationDeadline = now + 2
            speechInput?.finish()
            status = "Finishing on-device transcription."
            event("speech pause detected; transcription input ended")
        }
    }

    private func readBackSpeech(trigger: String) {
        guard speechReply == nil else { return }
        guard !speechTranscript.isEmpty else { stop("No question was transcribed"); return }
        guard hasHighQualityStereoRoute else { stop("AirPods microphone and stereo route lost"); return }
        inputFinished = true
        speechFinalizationDeadline = nil
        let utterance = AVSpeechUtterance(string: "I heard: \(speechTranscript)")
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.volume = 0.5
        speechReply = utterance
        speechInput?.finish()
        speechRecognition?.cancel()
        status = "Reading back the question."
        event("speech readback requested; \(trigger); \(stereoOutputStatus()); mic running: \(microphone.isRunning)")
        speechSynthesizer.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard isRunning, utterance === speechReply else { return }
        guard hasHighQualityStereoRoute else { stop("AirPods microphone and stereo route lost"); return }
        event("speech readback started; \(stereoOutputStatus()); \(highQualityBluetoothStatus()); mic running: \(microphone.isRunning)")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard isRunning, utterance === speechReply else { return }
        stop("Speech check completed")
    }

    private func startMicrophone(id: UUID) throws {
        microphone = AVAudioEngine()
        let input = microphone.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw failure("Microphone format unavailable.") }
        guard format.commonFormat == .pcmFormatFloat32 else { throw failure("This microphone returned an unsupported level-meter format.") }
        let speechInput = self.speechInput
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, speechInput] buffer, _ in
            if let speechInput, !speechInput.append(buffer) { return }
            var peak: Float = 0
            if let channels = buffer.floatChannelData {
                if buffer.format.isInterleaved {
                    for index in 0..<(Int(buffer.frameLength) * Int(buffer.format.channelCount)) {
                        peak = max(peak, abs(channels[0][index]))
                    }
                } else {
                    for channel in 0..<Int(buffer.format.channelCount) {
                        for index in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channels[channel][index])) }
                    }
                }
            }
            let db = 20 * log10(max(peak, 0.000_001))
            Task { @MainActor in
                guard let self, self.isRunning, self.requestID == id, !self.inputFinished else { return }
                if self.mode == .airPodsSpeech, db > -35 { self.lastSpeechActivity = self.now }
                self.tick()
                guard self.isRunning, !self.inputFinished else { return }
                self.microphoneBuffers += 1
                self.microphonePeak = max(self.microphonePeak ?? -120, db)
            }
        }
        microphoneHasTap = true
        microphone.prepare()
        try microphone.start()
        refreshRoute()
        guard AVAudioSession.sharedInstance().currentRoute.inputs.contains(where: matchesSelectedMicrophone) else {
            throw failure("The active microphone does not match the selected test mode.")
        }
        if mode == .phoneMicrophoneThenPlayback, !hasBluetoothStereoOutput {
            throw failure("AirPods stereo output was lost when phone microphone capture started.")
        }
        event("microphone route: \(inputRoute); sample rate: \(format.sampleRate)")
    }

    private func stopMicrophone() {
        microphone.stop()
        if microphoneHasTap { microphone.inputNode.removeTap(onBus: 0); microphoneHasTap = false }
    }

    func stop(_ outcome: String) {
        guard isRunning || isPreparing else { return }
        let wasRunning = isRunning
        let end = now
        let checksStereo = mode == .airPodsStereo || mode.checksHighQualityStereo
        let channelSummary = wasRunning && checksStereo ? "\n\(stereoOutputStatus())\n\(highQualityBluetoothStatus())" : ""
        if wasRunning {
            refreshRoute()
            event("route at stop: output \(outputRoute); input \(inputRoute)")
            if checksStereo { event(stereoOutputStatus()) }
        }
        requestID = UUID()
        isRunning = false
        isPreparing = false
        timer?.invalidate(); timer = nil
        playbackTransition?.cancel(); playbackTransition = nil
        phone.stopDeviceMotionUpdates()
        headphones.stopDeviceMotionUpdates()
        speechInput?.finish(); speechInput = nil
        speechRecognition?.cancel(); speechRecognition = nil
        speechRecognizer = nil
        speechFinalizationDeadline = nil
        if speechReply != nil {
            speechReply = nil
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        stopMicrophone()
        player?.stop(); player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = outcome
        guard wasRunning else { return }
        event("stop: \(outcome)")
        elapsed = end - startUptime
        refreshSummaries(end: end)
        let text = "\(outcome). \(Int(elapsed)) s observed.\n\(phoneSummary)\n\(headphoneSummary)\n\(microphoneSummary)\(channelSummary)\nTiming continuity is not position accuracy. Review gaps and scene/route events before interpreting this test."
        report = text
        completed = ProbeReport(schemaVersion: 1, device: UIDevice.current.model,
            osVersion: UIDevice.current.systemVersion, mode: mode.rawValue, pocket: pocket,
            startedAt: startedAt, startUptime: startUptime, endUptime: end, outcome: outcome,
            phone: phoneMetrics, headphones: headphoneMetrics, microphoneBuffers: microphoneBuffers,
            microphonePeakDBFS: microphonePeak, events: events, records: records,
            interpretation: "Raw framework motion, no position estimate. Phone acceleration is in g; rotations are radians/s. Quaternion is x,y,z,w. Matrices are row-major framework attitudes. Sensor timestamp epochs/reference frames have not been aligned; deliveredUptime is phone system uptime at callback entry. Background scene events do not uniquely identify screen locking. Microphone peak level is not a transcription or recognition-quality measure.")
    }

    func sceneChanged(_ phase: String) {
        guard isRunning else { return }
        event("scene: \(phase)")
        tick()
    }

    func prepareExport() {
        guard !isRunning, !isPreparing, let completed else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-motion-diagnostics.json")
            try encoder.encode(completed).write(to: url, options: .atomic)
            exportURL = url
            status = "Diagnostic file prepared locally. Share only if you choose."
        } catch { status = "Export failed: \(error.localizedDescription)" }
    }

    func clear() {
        guard !isRunning, !isPreparing else { return }
        let old = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-motion-diagnostics.json")
        try? FileManager.default.removeItem(at: old)
        exportURL = nil
        completed = nil
        records = []; events = []
        phoneMetrics = StreamMetrics(); headphoneMetrics = StreamMetrics()
        microphoneBuffers = 0; microphonePeak = nil
        speechTranscript = ""
        report = nil
        elapsed = 0
        phoneSummary = "Phone: not tested"
        headphoneSummary = "AirPods: not tested"
        microphoneSummary = "Microphone: not tested"
        status = "Ready. No sensors or microphone are running."
    }

    private var hasHeadphoneOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }

    private var hasBluetoothStereoOutput: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return !outputs.isEmpty && outputs.allSatisfy { $0.portType == .bluetoothA2DP }
    }

    private var expectedMicrophonePort: AVAudioSession.Port {
        mode == .phoneMicrophoneThenPlayback ? .builtInMic : .bluetoothHFP
    }

    private var prefersHighQualityBluetooth: Bool {
        mode.checksHighQualityStereo || (mode == .airPodsStereo && requestHighQualityBluetooth)
    }

    private var hasHighQualityStereoRoute: Bool {
        let session = AVAudioSession.sharedInstance()
        return microphone.isRunning && hasHeadphoneOutput && session.outputNumberOfChannels >= 2 &&
            session.currentRoute.inputs.contains { input in
                input.bluetoothMicrophoneExtension?.highQualityRecording.isEnabled == true
            }
    }

    private func matchesSelectedMicrophone(_ port: AVAudioSessionPortDescription) -> Bool {
        port.portType == expectedMicrophonePort ||
            (prefersHighQualityBluetooth && port.bluetoothMicrophoneExtension?.highQualityRecording.isSupported == true)
    }

    private func refreshRoute() {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        // Port types avoid including personal device names in exported event logs.
        let output = route.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
        let input = route.inputs.map { $0.portType.rawValue }.joined(separator: ", ")
        let displayedInput = input.isEmpty ? "None" : input
        if isRunning, output != outputRoute || displayedInput != inputRoute {
            event("route observed: output \(output); input \(displayedInput); category \(session.category.rawValue); options \(session.categoryOptions.rawValue)")
        }
        outputRoute = output
        inputRoute = displayedInput
    }

    private func refreshSummaries(end: Double) {
        func summary(_ name: String, _ metrics: StreamMetrics) -> String {
            let hz = metrics.observedHz.map { String(format: "%.1f Hz", $0) } ?? "no rate"
            let gap = metrics.largestUncoveredInterval(start: startUptime, end: end)
            return String(format: "%@: %d samples, %@; largest delivery/edge gap %.2f s; non-increasing timestamps %d", name, metrics.count, hz, gap, metrics.nonIncreasingSamples)
        }
        phoneSummary = summary("Phone", phoneMetrics)
        headphoneSummary = summary("AirPods", headphoneMetrics)
        microphoneSummary = "Microphone: \(microphoneBuffers) buffers" + (microphonePeak.map { String(format: ", peak %.0f dBFS", $0) } ?? ", no level measured")
    }

    private func event(_ name: String) {
        if events.count < 200 { events.append(ProbeEvent(uptime: now, name: name)) }
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "PocketProbe", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private final class ProbeSpeechInput: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }

    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let request else { return false }
        request.append(buffer)
        return true
    }

    func finish() {
        lock.lock()
        let request = self.request
        self.request = nil
        lock.unlock()
        request?.endAudio()
    }
}
