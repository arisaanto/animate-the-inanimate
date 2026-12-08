import AVFoundation
import CoreMotion
import Speech
import SwiftUI
import simd

/// What the pocket conversation inherits from the hand-held camera session.
struct PocketHandover {
    let source: SIMD3<Float>
    let listener: SIMD3<Float>
    let referenceYaw: Float
    let referenceHeading: Float
    let yawAtHandover: Float
    let reverseYaw: Bool
    let objectName: String
    let voiceID: String
    let volume: Float
    /// Every placed figurine (build 17). The conversation starts with `startObjectID`, which the listener faces.
    let objects: [PocketObject]
    let startObjectID: String
    let record: Bool
    let renderMode: RenderMode
    /// Colour each figurine's voice by its material (build 19).
    let materialVoices: Bool
    /// Used in greetings only; never exported.
    let listenerName: String
}

struct PocketObject {
    let profile: ObjectProfile
    var position: SIMD3<Float>
    let voiceID: String
}

struct ObjectPose: Codable {
    let id: String
    let azimuthDegrees: Double
    let distanceMetres: Double
    let interest: Double
}

struct ReportObject: Codable {
    let id: String
    let x: Double
    let y: Double
    let z: Double
}

extension MotionRecord {
    static func from(_ motion: CMDeviceMotion, stream: String) -> MotionRecord {
        let a = motion.userAcceleration, g = motion.gravity, r = motion.rotationRate
        let q = motion.attitude.quaternion, m = motion.attitude.rotationMatrix
        return MotionRecord(stream: stream, sampleTime: motion.timestamp,
            deliveredUptime: ProcessInfo.processInfo.systemUptime,
            userAccelerationG: [a.x, a.y, a.z], gravityG: [g.x, g.y, g.z],
            rotationRateRadiansPerSecond: [r.x, r.y, r.z], quaternionXYZW: [q.x, q.y, q.z, q.w],
            rotationMatrixRowMajor: [m.m11, m.m12, m.m13, m.m21, m.m22, m.m23, m.m31, m.m32, m.m33])
    }
}

/// One rendered listener pose, logged every 0.1 s. Times are seconds since the conversation started.
struct RenderedPose: Codable {
    /// Build 65: the worn camera's horizontal facing (your hips), same convention as headHeadingDegrees; nil without the camera.
    var bodyHeadingDegrees: Double?
    let t: Double
    let listenerX: Double
    let listenerZ: Double
    let headHeadingDegrees: Double
    let walkingHeadingDegrees: Double
    /// Direction of the voice relative to the nose, positive = right.
    let voiceAzimuthDegrees: Double
    let distanceMetres: Double
    /// How old the newest AirPods orientation was when this pose was rendered.
    let airPodsAgeSeconds: Double
    let speaking: Bool
    let steps: Int
    /// The figurine whose voice is rendered (speaking, or last engaged).
    let activeObject: String
    let objects: [ObjectPose]
    /// Build 27: barometric height since the start, metres (nil without a barometer reading).
    var altitudeMetres: Double?
    /// Build 44: where the listener position came from: "camera" (worn phone, world tracking) or "steps".
    var positionSource: String?
}

/// One spoken turn. The facing label uses the tracked head direction at the first transcribed word.
struct AddressTurn: Codable {
    let speechStart: Double
    var speechEnd: Double
    let words: Int
    let mentionsName: Bool
    let voiceAzimuthAtSpeechStartDegrees: Double
    let label: String
    var replyStart: Double?
    var replyEnd: Double?
    var error: String?
    var addressee: String?
    var addresseeReason: String?
    var interestAtStart: [String: Double]?
    var song: String?
    /// Build 19: which figurine cut in after this reply, whether the reply was cut short because you walked away,
    /// and whether this turn moved a figurine ("I'm putting you here").
    var aside: String?
    var wrappedUp: Bool?
    var relocated: String?
    /// Build 62: the words the recogniser heard for this turn (to diagnose missed phrases; the karaoke transcript later).
    var heard: String?
    /// Build 22: you said goodbye on this turn and the conversation ended.
    var farewell: Bool?
    /// Build 25: how loudly you spoke (dBFS at the AirPods microphone: the loud end, 90th percentile of 1024-sample
    /// frames, and the median) and how far the addressed figurine was. Do people raise their voice for a figurine
    /// across the room, as they would for a person? Levels only; no audio is kept. AirPods processing may compress it.
    var speechLevelP90DBFS: Double?
    var speechLevelMedianDBFS: Double?
    var addresseeDistanceMetres: Double?
    /// Build 27: you greeted the figurine by name and the tracked position was re-anchored in front of it.
    var reanchored: Bool?
    /// Build 28: the model failed and was asked once more without tools (then a fallback line if that failed too).
    var retried: Bool?
    /// Build 33: you asked a figurine to continue a reply that was cut short, and it picked up where it stopped.
    var resumed: Bool?
    /// Build 36: answered with a scripted line instead of the model (e.g. "identity").
    var scripted: String?
    /// Build 37: the reply's closing question back to the visitor was dropped.
    var droppedQuestion: Bool?
    /// Build 38: what the two figurines did together after this turn ("exchange…", "music reaction", "jealousy…",
    /// "turned away…", "handed over to … (behind you)"), whether the Guitarist played under the reply, and how long,
    /// standing still, you faced away from the speaker (more than 110°) or towards the other figurine (within 45°).
    var duet: String?
    var guitarUnder: Bool?
    var facedAwaySeconds: Double?
    var facedOtherSeconds: Double?
    /// Build 39: you cut in ("wait", "stop") while this reply played; the reply came out in Spanish and was retried.
    var bargedIn: Bool?
    var spanishRetried: Bool?
    /// Build 74: both figurines answered this turn at once; the turn was a nod or head shake answering a question.
    var both: Bool?
    var gesture: String?
}

/// Build 74: one nod or head shake, with where each figurine was rendered relative to your nose at that moment. Looking
/// at a figurine and nodding makes the nearest figurine's azimuth a placement-accuracy marker (voice against object).
struct GestureMark: Codable {
    let t: Double
    let kind: String
    /// How long before detection the gesture began (AirPods sample clock), and its peak rotation rate.
    let startedSecondsBefore: Double
    let peakRadiansPerSecond: Double
    let listenerX: Double?
    let listenerZ: Double?
    let headHeadingDegrees: Double?
    let positionSource: String
    let objects: [ObjectPose]
    /// The figurine within 45° of the nose (the nearest in direction), if any.
    let lookedAt: String?
    var answered: String?
}

/// Microphone frame levels collected on the audio thread for the current turn (build 25).
final class VoiceLevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var levels: [Float] = []
    /// Build 67: when each frame starts, in seconds of audio since the last reset (the speech request's own clock).
    private var starts: [Double] = []
    private var cursor = 0.0
    func reset() { lock.lock(); levels.removeAll(keepingCapacity: true); starts.removeAll(keepingCapacity: true); cursor = 0; lock.unlock() }
    func add(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[0][i] * data[0][i] }
        let db = 10 * log10(max(sum / Float(buffer.frameLength), 1e-12))
        let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
        lock.lock(); if levels.count < 20_000 { levels.append(db); starts.append(cursor) }; cursor += seconds; lock.unlock()
    }
    /// Build 67: the 90th-percentile level while a word was being said (audio seconds since reset, from the
    /// recogniser's own word timing), or nil if no frames fall in it.
    func p90(from start: Double, to end: Double) -> Double? {
        lock.lock()
        let picked = zip(starts, levels).filter { $0.0 + 0.025 >= start && $0.0 <= end }.map(\.1).sorted()
        lock.unlock()
        guard picked.count >= 3 else { return nil }
        return Double(picked[Int(Double(picked.count - 1) * 0.9)])
    }
    /// Build 39: the 90th-percentile level over the last `frames` frames (about 21 ms each at 48 kHz), for cut-ins.
    func recentP90(frames: Int = 70) -> Double? {
        lock.lock(); let recent = levels.suffix(frames).sorted(); lock.unlock()
        guard recent.count >= 5 else { return nil }
        return Double(recent[Int(Double(recent.count - 1) * 0.9)])
    }
    /// 90th percentile and median of the frame levels, or nil if too few frames.
    func summary() -> (p90: Double, median: Double)? {
        lock.lock(); let sorted = levels.sorted(); lock.unlock()
        guard sorted.count >= 5 else { return nil }
        return (Double(sorted[Int(Double(sorted.count - 1) * 0.9)]), Double(sorted[sorted.count / 2]))
    }
}

/// Build 69: one piece of figurine audio as it was queued and played, for captions, the ordinary render and re-voicing.
/// Times are seconds since the conversation started. A piece cut off (barge-in, stop) has no `endedAt`.
struct SpokenLine: Codable {
    let speaker: String
    /// "sentence", "flourish", "song" (the Guitarist's piece) or "guitar" (quiet playing under or between lines).
    let kind: String
    let text: String
    /// Length of the rendered audio.
    let seconds: Double
    let queuedAt: Double
    /// Which call to speak this piece belongs to (pieces of one reply share it), and its place in that reply.
    let reply: Int
    let part: Int
    var endedAt: Double?
    let engine: String
}

struct PocketConversationReport: Codable {
    let schemaVersion: Int
    let mode: String
    let build: String
    let device: String
    let osVersion: String
    let startedAt: Date
    let startUptime: Double
    let endUptime: Double
    let outcome: String
    let stride: Double
    let settleUptime: Double?
    let phone: StreamMetrics
    let headphones: StreamMetrics
    let largestAirPodsGap: Double
    let objects: [ReportObject]
    let headingCorrectionDegrees: Double
    let renderer: String
    let levelMatch: String
    /// Positions after any "I'm putting you here" moves during the session.
    let finalObjects: [ReportObject]
    let personalizedHRTF: String
    let materialVoices: Bool
    let events: [ProbeEvent]
    let turns: [AddressTurn]
    let poses: [RenderedPose]
    let records: [MotionRecord]
    let interpretation: String
    /// Build 69: every figurine line and guitar piece, and the uptime of the first sample of each recording.
    var lines: [SpokenLine]? = nil
    var heardRecordingStartUptime: Double? = nil
    var dryRecordingStartUptime: Double? = nil
    /// Build 74: nods and head shakes.
    var gestures: [GestureMark]? = nil
}

/// Hands-free conversation with the placed figurines while the phone is locked in a pocket.
///
/// - The cameras are off. Listener position = camera position at handover + pocket step-and-heading (PocketTracker).
/// - Head direction = AirPods yaw relative to the camera calibration, re-referenced once when the pocket settles
///   (the listener is asked to face the start figurine then; build 17). Pitch is assumed level.
/// - One audio session (AudioSessionController) holds the AirPods microphone through listening and replies.
/// - Build 17: Fields-style engagement chooses who greets and who is addressed; the other figurine stays quiet.
@MainActor
final class PocketConversation: ObservableObject {
    enum State: String { case idle, pocketing, greeting, listening, finishing, thinking, speaking }

    static let maxDuration = 1_200.0
    /// A conversation with a figurine lasts until this long passes with nobody speaking (build 18).
    static let conversationTimeout = 60.0
    static let maxCorrectionOnEngageDegrees: Float = 15
    static let facingThresholdDegrees = 25.0
    static let exportName = "pocket-motion-diagnostics.json"
    static let sessionFolder = "participant-sessions"

    @Published private(set) var state = State.idle
    @Published private(set) var status = "Calibrate facing the object, then start the pocket conversation."
    @Published private(set) var summary: String?
    @Published private(set) var exportReady = false
    /// Build 75: for the participant view's closing screen: how long the last session ran and how many replies finished.
    @Published private(set) var lastSessionSeconds = 0
    @Published private(set) var lastSessionReplies = 0
    /// Figurines moved by voice during the last session, for the camera setup to keep (build 19).
    @Published private(set) var relocations: [String: SIMD3<Float>] = [:]
    var isRunning: Bool { state != .idle }

    private var handover: PocketHandover?
    private weak var conversation: LocalConversation?
    private let phoneMotion = CMMotionManager()
    /// Barometric height since the start (build 21): going upstairs ends the conversation with the figurines below.
    private let altimeter = CMAltimeter()
    private var altitudeChange: Double?
    /// Build 48: the worn camera's height against its height at the start (metres), for the floor rule.
    private var cameraBaseY: Float?
    private var cameraHeightChange: Double?
    private var leavingSince: Double?
    private var lastJumpLog = -Double.infinity
    private var onOtherFloor = false
    /// Last tracked position on the figurines' floor (build 27): coming back down puts you here (the foot of the
    /// stairs), because steps on the stairs are otherwise counted as horizontal walking.
    private var microphone = AVAudioEngine()
    private var microphoneHasTap = false
    private var audio: PhoneAudio?
    private let renderer = SpeechBufferRenderer()
    private var tracker = PocketTracker()
    private var freshness = MotionFreshness()
    private var phoneMetrics = StreamMetrics()
    private var headphoneMetrics = StreamMetrics()
    private var records: [MotionRecord] = []
    private var events: [ProbeEvent] = []
    private var poses: [RenderedPose] = []
    private var lines: [SpokenLine] = []
    private var replyCounter = 0
    static let dryName = "pocket-dry.caf"

    /// Build 69: logs one piece of audio; returns its index so its end can be filled in when it finishes playing.
    @discardableResult
    private func logLine(_ speaker: String, kind: String, text: String, buffer: AVAudioPCMBuffer, reply: Int, part: Int) -> Int {
        let engine = kind == "sentence" ? (renderer.lastEngine == "built-in" ? voiceEngineUsed : renderer.lastEngine) : "synth"
        lines.append(SpokenLine(speaker: speaker, kind: kind, text: text,
                                seconds: Double(buffer.frameLength) / buffer.format.sampleRate,
                                queuedAt: elapsed, reply: reply, part: part, endedAt: nil, engine: engine))
        return lines.count - 1
    }

    private func lineEnded(_ index: Int) {
        guard lines.indices.contains(index), lines[index].endedAt == nil else { return }
        lines[index].endedAt = elapsed
    }
    private var turns: [AddressTurn] = []
    private var currentYaw: Float?
    private var lastHeadphoneUptime = -Double.infinity
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var speechInput: LockedSpeechRequest?
    private var transcript = ""
    /// Build 64: a turn that ended on an unfinished word ("what do you think of the"), kept while listening once more
    /// for the rest (test C run 24: the recogniser closed the turn before "Guitarist", and Alexander answered generically).
    private var carryText: String?
    private var carryIsNameCut = false
    /// Build 82: one yes-or-no offer each, so a nod or a head shake has something to answer (run 31: nodding was never
    /// shown in the demo). Alexander offers his story after saying who he is; the Guitarist offers a song when he
    /// first greets you. Answered by voice, a nod or a shake; any other words drop it.
    private var pendingOffer: (id: String, kind: OfferKind, at: Double)?
    enum OfferKind { case story, song }
    static let offerAnswerSeconds = 30.0
    /// Build 67: you called a far figurine by name from beside the other (test C run 26: asked from Alexander, the
    /// Guitarist was wrapped up 3 s into his answer as if you had stopped at Alexander, and Alexander greeted you as
    /// back). While it lasts, standing at the near one is not leaving the far one or arriving at the near one.
    private var farCall: (speaker: String, near: String, at: SIMD2<Float>)?
    private var lastSpeechChange = 0.0
    private var finishDeadline: Double?
    private var pendingTurn: AddressTurn?
    private var listenID = UUID()
    private var runID = UUID()
    private var timer: Timer?
    private var replyTask: Task<Void, Never>?
    private var startUptime = 0.0
    private var startedAt = Date()
    private var completed: PocketConversationReport?
    private var observers: [NSObjectProtocol] = []
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var elapsed: Double { now - startUptime }
    private var objects: [PocketObject] = []
    private var activeID = ObjectProfile.alexander.id
    private var engagement = Engagement()
    private var headingCorrection: Float = 0
    private var correctionFrozen = false
    private var lastSpokeAt: [String: Double] = [:]
    private var lastGreetedAt: [String: Double] = [:]
    private var lastGreeting: [String: String] = [:]
    /// The figurine you are in conversation with: it answers without being faced or named until the conversation times out.
    private var partnerID: String?
    private var partnerActivity = 0.0
    /// Figurines whose conversation timed out while you stood there: they greet again only after you leave and come back.
    private var needsReapproach: Set<String> = []
    private var interestAtTurnStart: [String: Double] = [:]
    private var pendingParts = 0
    private var allPartsQueued = false
    private var speechID = UUID()
    /// The reply being spoken: its turn, figurine and the distance when it started (walk-away detection).
    private var speaking: (turn: Int, id: String, startDistance: Double, wrapped: Bool)?
    private var asideTask: Task<Void, Never>?
    private var pendingAside: (id: String, text: String)?
    private var turnFromNameCutIn = false
    private var awaitingAside = false
    /// Build 38: the two figurines together (Duet). Lines queued to play one after another, each from its speaker.
    private var duetQueue: [Duet.Line] = []
    private var duetActive = false
    /// A question handed to the other figurine: who answers, the question, its turn, and its prepared reply.
    private var pendingHandOver: (to: String, text: String, turn: Int, song: Bool)?
    private var handOverReply: Task<String?, Never>?
    private var lastDuetAt = -Double.infinity
    private var exchangesSoFar = 0
    private var lastUnderAt = -Double.infinity
    private var underPlays = 0
    private var underTurn: Int?
    private var turnedAwayUsed = false
    private var awaySeconds = 0.0
    private var towardOtherSeconds = 0.0
    private var lastAttentionTick = 0.0
    private var recentDuetPicks: [String: [Int]] = [:]
    /// Build 39: the reply to pick up after an interruption (guitar reaction, "over here"), when the guitar started
    /// under the current reply, how long you have faced away without a break, reactions per figurine, and approaches
    /// that came while the figurines were busy (greeted once they are free, up to 12 s later).
    private var pendingResume: (id: String, text: String, turn: Int)?
    private var underStartedAt: Double?
    private var awayRun = 0.0
    private var turnedAwayCount: [String: Int] = [:]
    private var lastTurnedAwayAt = -Double.infinity
    private var pendingApproach: (id: String, t: Double, walking: Bool)?
    /// Build 42: story beats (SceneBeats) on top of the free conversation, on when the "Story beats" option is set.
    private var beats = false
    /// The story part being told (nil when none), when it was asked for, the distance then, the next part to tell,
    /// what was left of a part cut short by walking away, and whether a visitor question came since the last part.
    private var storyPart: Int?
    private var storyPartAt = 0.0
    private var storyStartDistance = 0.0
    private var storyNext = 0
    private var storyHeld: String? { didSet { if storyHeld != nil { storyHeldAt = elapsed } } }
    private var askedSinceStory = false
    private var interruptionDone = false
    private var songPlayed = false
    private var invitationsGiven = 0
    private var lastInvitationAt = -Double.infinity
    private var callBackDone = false
    private var ending = false
    /// The Guitarist's quiet playing between conversations: not before this time.
    private var guitarRestUntil = 0.0
    private var idleGuitarOn = false
    /// When the last voice (or your own speech) ended: beats wait for quiet.
    private var lastVoiceEnd = 0.0
    /// Build 37: turn index of the last reply allowed to end with a question back.
    private var lastQuestionBackTurn = -10
    private var lastAsideTurn = -1
    private var personalizedHRTF = "not checked"
    /// Build 28: 0.8 s (was 1.1 s); Aris found replies slow to start in test C run 2.
    static let endOfTurnPause = 0.8
    /// Build 34, drift: test C run 4 showed two sources. On the floor, heading was right (1° off between anchors)
    /// but distance came out 32% short: Aris's steps are about 0.6–0.66 m, not the 0.50 m assumed (run 2: 14% short
    /// over a short walk). Now the step length starts at 0.60 m and is learned between anchors (greeting by name,
    /// arrival), and carried over to later sessions.
    static var learnedStride: Double {
        let saved = UserDefaults.standard.double(forKey: "pocketStrideMetres")
        return saved >= 0.4 && saved <= 0.85 ? saved : 0.60
    }
    /// The last place the position was known well: (step count, position, stairs used since).
    private var lastAnchor: (steps: Int, position: SIMD2<Double>, stairs: Bool)?

    /// Called when the position is corrected to a known place. If the walk since the last anchor was long and fairly
    /// straight, the ratio of true to tracked distance nudges the step length (half the error, within 0.45–0.80 m).
    private func noteAnchor(before: SIMD2<Double>, after: SIMD2<Double>, reason: String) {
        let steps = tracker.stepTimes.count
        defer { lastAnchor = (steps, after, false) }
        guard let anchor = lastAnchor, !anchor.stairs, steps - anchor.steps >= 6 else { return }
        let tracked = before - anchor.position, truth = after - anchor.position
        let trackedLength = simd_length(tracked), trueLength = simd_length(truth)
        guard trackedLength >= 1.5, trackedLength >= 0.6 * Double(steps - anchor.steps) * tracker.stride,
              simd_dot(tracked, truth) / (trackedLength * trueLength) > cos(30 * Double.pi / 180) else { return }
        let ratio = min(1.4, max(0.75, trueLength / trackedLength))
        let old = tracker.stride
        tracker.stride = min(0.80, max(0.45, old * (1 + 0.5 * (ratio - 1))))
        UserDefaults.standard.set(tracker.stride, forKey: "pocketStrideMetres")
        event(String(format: "step length %.2f → %.2f m (%@: true/tracked %.2f over %d steps)", old, tracker.stride, reason, ratio, steps - anchor.steps))
    }

    /// Build 33: arrival greeting (stopping after a walk, facing a figurine).
    static let arrivalFacingDegrees = 35.0
    static let arrivalMaxDistance = 5.0
    /// Build 48: with the camera the position is good to well under a metre, so an arrival must be close (2.5 m), and
    /// the walk must have brought you at least 1 m nearer to it in the last 6 s (not walking past or away).
    static let cameraArrivalMaxDistance = 2.5
    private var distanceLog: [(t: Double, d: [String: Double])] = []
    private var arrivalArmed = false
    /// Build 31: the pause when the words so far end like an unfinished sentence ("…about that").
    static let unfinishedPause = 1.8
    static let maxCorrectionDegrees: Float = 35
    static let heardName = "pocket-heard.caf"

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.event("audio route changed: \(reason); \(AudioSessionController.shared.routeSummary)")
                if !AudioSessionController.shared.hasHeadphoneOutput { self.stop("Headphone output lost") }
                else if !AudioSessionController.shared.passesStereoGate { self.event("stereo gate failed after route change") }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.stop("Audio interrupted; no automatic restart")
            }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: Start and stop

    func start(_ handover: PocketHandover, conversation: LocalConversation, mixers: (SpatialMixerUnit, SpatialMixerUnit)? = nil,
               cameraTracking: Bool = false) {
        guard !isRunning else { return }
        reset()
        self.cameraTracking = cameraTracking
        self.handover = handover
        self.conversation = conversation
        conversation.forgetRoom()
        beats = true   // Build 66: the option is gone; story and song on request are always on
        objects = handover.objects.isEmpty
            ? [PocketObject(profile: .profile(handover.startObjectID), position: handover.source, voiceID: handover.voiceID)]
            : handover.objects
        activeID = handover.startObjectID
        runID = UUID()
        startUptime = now
        startedAt = Date()
        currentYaw = handover.yawAtHandover
        yawSamples = []; renderedYaw = nil; lastPhoneUptime = -.infinity
        lastHeadphoneUptime = now
        do {
            guard phoneMotion.isDeviceMotionAvailable else { throw failure("Phone motion is unavailable.") }
            try AudioSessionController.shared.activateConversationRoute()
            try startMicrophone()
            event("start: pocketConversation; objects: \(objects.map(\.profile.id).joined(separator: ", ")); start: \(handover.startObjectID)")
            event("app build: \(Self.build)")
            event(beats ? "mode: free conversation; story and song on request (build 45: no unprompted lines)" : "mode: free conversation")
            event(cameraTracking ? "position: rear camera world tracking (phone worn, camera out); step counting only while the camera is not tracking"
                                 : "position: step counting (cameras off)")
            event("route at start: \(AudioSessionController.shared.routeSummary)")
            guard AudioSessionController.shared.usingAirPodsMicrophone else { throw failure("The AirPods microphone is not the active input.") }
            if !AudioSessionController.shared.passesStereoGate { event("stereo gate failed at start") }
            event(SpatialMixerProbe.run())
            if handover.renderMode == .personal, mixers == nil { event("personal renderer requested but the spatial mixer could not be created; using HRTF HQ") }
            var audio = try PhoneAudio(mode: handover.renderMode, mixers: mixers, measureLevel: true)
            if !audio.mixerNote.isEmpty { event(audio.mixerNote) }
            if handover.renderMode == .personal, mixers != nil, !audio.mixerCheckPassed {
                event("spatial mixer failed its offline check (\(audio.levelMatchNote)); falling back to HRTF HQ")
                audio = try PhoneAudio(mode: .hrtfHQ, measureLevel: true)
            }
            event("material voices: \(handover.materialVoices ? "on" : "off")")
            event("voice engine: \(CloudVoice.engine)\(CloudVoice.engine == "eleven" ? (CloudVoice.hasKey ? " (key present)" : " (no key; built-in)") : ""); \(NeuralVoice.shared.note)")
            if NeuralVoice.enabled { Task { _ = try? await NeuralVoice.shared.prepare() } }
            audio.anchored = true; audio.roomCues = true; audio.compensate = false; audio.volume = handover.volume
            self.audio = audio
            audioName = audio.rendererName; levelNote = audio.levelMatchNote
            event("renderer: \(audio.rendererName); \(audio.levelMatchNote)")
            if handover.record {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(Self.heardName)
                let dry = FileManager.default.temporaryDirectory.appendingPathComponent(Self.dryName)
                try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: dry)
                do { try audio.startRecording(to: url, dry: dry); event("recording what is heard to tmp/\(Self.heardName) and the clean voices to tmp/\(Self.dryName)") }
                catch { event("recording failed: \((error as NSError).code)") }
            }
            tracker = PocketTracker(origin: (Double(handover.listener.x), Double(handover.listener.z)),
                                    worldHeading: Double(headHeading ?? handover.referenceHeading), stride: Self.learnedStride)
            lastAnchor = (0, SIMD2(Double(handover.listener.x), Double(handover.listener.z)), false)
            event(String(format: "step length %.2f m (learned from earlier sessions, or the 0.60 m default)", Self.learnedStride))
            for object in objects {
                event(String(format: "handover: listener (%.2f, %.2f, %.2f), %@ at (%.2f, %.2f, %.2f), distance %.2f m",
                             handover.listener.x, handover.listener.y, handover.listener.z, object.profile.id,
                             object.position.x, object.position.y, object.position.z,
                             simd_distance(handover.listener, object.position)))
            }
            phoneMotion.deviceMotionUpdateInterval = 1.0 / 50
            let id = runID
            if CMAltimeter.isRelativeAltitudeAvailable() {
                altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                    guard let height = data?.relativeAltitude.doubleValue else { return }
                    Task { @MainActor in if self?.runID == id { self?.altitudeChange = height } }
                }
                event("barometer running (floor changes end conversations)")
            } else { event("barometer unavailable; floor changes are not detected") }
            phoneMotion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, error in
                let record = motion.map { MotionRecord.from($0, stream: "phone") }
                let message = error?.localizedDescription
                Task { @MainActor in self?.receivePhone(record, error: message, id: id) }
            }
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            state = .pocketing
            let screenOn = true   // Build 66: the option is gone
            status = cameraTracking
                ? "Put the phone in your breast pocket, screen towards you and camera looking out, without locking it,"
                : (screenOn ? "Put the phone in your pocket without locking it" : "Lock the phone, put it in your pocket")
                + " and stand still facing \(Self.profileName(handover.startObjectID)) until you hear “I’m here.”"
        } catch {
            stop("Could not start: \(error.localizedDescription)")
        }
    }

    func stop(_ outcome: String) {
        guard isRunning else { return }
        if cameraTracking {
            let total = max(0.1, cameraSeconds + stepSeconds)
            if let start = cameraGapStart { longestCameraGap = max(longestCameraGap, elapsed - start) }
            event(String(format: "position source: camera %.0f%% (%.0f s), step counting %.0f%% (%.0f s); longest camera gap %.1f s",
                         100 * cameraSeconds / total, cameraSeconds, 100 * stepSeconds / total, stepSeconds, longestCameraGap))
            logWalkOffsets("whole run")
        }
        event("route at stop: \(AudioSessionController.shared.routeSummary)")
        event("stop: \(outcome)")
        runID = UUID()
        listenID = UUID()
        timer?.invalidate(); timer = nil
        replyTask?.cancel(); replyTask = nil
        asideTask?.cancel(); asideTask = nil
        renderer.cancel()
        phoneMotion.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        altitudeChange = nil; onOtherFloor = false; lastAnchor = nil; cameraBaseY = nil; cameraHeightChange = nil; leavingSince = nil
        endRecognition()
        stopMicrophone()
        let starts = audio?.recordingStarts
        audio?.suspend(); audio = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if var turn = pendingTurn { turn.error = turn.error ?? "stopped: \(outcome)"; turns.append(turn); pendingTurn = nil }
        state = .idle
        let end = now
        completed = PocketConversationReport(
            schemaVersion: 5, mode: "pocketConversation", build: Self.build, device: UIDevice.current.model,
            osVersion: UIDevice.current.systemVersion, startedAt: startedAt, startUptime: startUptime, endUptime: end,
            outcome: outcome, stride: tracker.stride, settleUptime: tracker.settledAt,
            phone: phoneMetrics, headphones: headphoneMetrics, largestAirPodsGap: freshness.largestGap,
            objects: objects.map { ReportObject(id: $0.profile.id, x: Double($0.position.x), y: Double($0.position.y), z: Double($0.position.z)) },
            headingCorrectionDegrees: Double(headingCorrection) * 180 / .pi,
            renderer: audioName, levelMatch: levelNote,
            finalObjects: objects.map { ReportObject(id: $0.profile.id, x: Double($0.position.x), y: Double($0.position.y), z: Double($0.position.z)) },
            personalizedHRTF: personalizedHRTF, materialVoices: handover?.materialVoices ?? false,
            events: events, turns: turns, poses: poses, records: records,
            interpretation: "Build 86 pocket conversation with \(objects.count) figurine(s). Listener position is the last camera head position plus pocket step-and-heading (stride in the stride field: 0.50 m until build 33; from build 34 learned between anchors, starting at 0.60 m; provisional step threshold). Head direction is AirPods yaw relative to the camera calibration, re-referenced once at pocket settle by assuming the listener faces the start figurine (headingCorrectionDegrees; skipped if over 35°). Pitch is assumed level. Engagement interest = facing × nearness × pace (Fields-style, parameters untested). Stopping at a figurine starts a conversation (greeting, plus a head-direction re-reference capped at 15°); the conversation continues from anywhere until 60 s of silence. Poses are rendered values, not ground truth. Turn labels and addressees come from tracked head direction and names, not from an observer. Build 19 additions (all built, untested): when a figurine greets you after you stop at it, a tracked position farther than 1.5 m is pulled to 1.5 m along the same line (position snap, logged); a reply is cut short with a one-line goodbye only if you stop at the other figurine or go to another floor (barometric height change of 2 m or more); facing away and distance within the floor are not leaving (build 21 rule; wrappedUp); on another floor no figurine greets you; a short goodbye from you (eight words or fewer) gets a goodbye back and ends the conversation (build 22; farewell); voices come from ElevenLabs when chosen and a key is saved (only the figurine's words are sent), otherwise or on failure from the built-in Paradee-8M model, otherwise the system voice (engine and ElevenLabs round-trip logged per voice event); build 25 logs your speech level per turn (speechLevelP90DBFS, speechLevelMedianDBFS, dBFS at the AirPods microphone, levels only) with the addressee distance, to see whether people raise their voice for a distant figurine; build 27: greeting a figurine by name (“Hi Guitarist”) re-anchors the tracked position 1.2 m in front of it along the head direction (reanchored), coming back to the start floor resets the position to the last one on that floor, going to another floor ends a reply in progress, story requests get longer replies, asides wait 1.3 s, voices are drier up close and the app output level is 1.0; poses carry altitudeMetres; a second figurine may add a one-line aside (aside); saying you are putting a figurine here moves it 0.45 m ahead of you at its previous height relative to your head (relocated, finalObjects); voices may be coloured by material (VoiceTimbre); renderer may be AUSpatialMixer with personalized HRTF requested (personalizedHRTF is read while a voice plays). Build 28: the start figurine is the one the head faces at hand-over (within 60°, else the selection); unprompted asides are rarer (20%, at least four turns apart, mentions always); a song request plays the Guitarist’s piece without a model call; a failed reply is retried once without tools, then answered with a fallback line (retried; build 29: no retry after an on-device rate-limit error; build 30: an option keeps the app in the foreground with a black, touch-proof screen, so scene events show whether the app stayed active); build 31: approaching only counts when you are not in conversation with the other figurine and it is not speaking; a sentence ending like an unfinished one (about, that, the…) waits 1.8 s; replies are told their own recent openings and to vary them; scripted lines avoid the last two used; voices behind the head are lifted up to 4 dB; both figurines’ model sessions are prewarmed; build 33: Alexander speaks in the first person without introducing himself; stopping after a walk with your head within 35° of a figurine up to 5 m away greets you (arrived); the distance law is exponential to 12 dB (about −4 dB per doubling) and the rear lift 2 dB; the floor state returns below 0.8 m; a reply cut short can be resumed by asking to continue (resumed); build 34: no position reset at the stairs (it made run 4 worse in replay); build 35: the walking greeting needs 0.4 s of interest (not 1 s) and is blocked only while the other figurine is speaking; build 36: asking a figurine its name or who it is gets a scripted answer (scripted); build 37: a greeting followed by a question answers the question, and a closing question back is dropped from most replies (droppedQuestion); build 38: the two figurines together (Duet): standing between them (at least 110° apart, both within 5 m) they may talk across you after a reply (duet exchange); a question for one that belongs to the other is handed over with where the other is, and the other answers (duet handed over); the Guitarist may play quietly from his table under Alexander\u{2019}s reply as a second spatial sound (guitarUnder; it fades when you speak) and Alexander reacts, or reacts to you turning to the Guitarist (jealousy); standing with your back to Alexander for 4 s during a reply gets called back once (turned away); facedAwaySeconds and facedOtherSeconds per turn; build 41: a guided scene option (on by default; events scene n/N): scripted lines with question moments (ask, 12 s), the Guitarist\u{2019}s playing as a beacon for the walk to him, arrivals re-anchor the position 1.2 m in front of the figurine (walked enough steps, stopped, facing within 45° or tracked within 2.5 m; or naming it), nudges every 10 s, 45 s time-outs; one- or two-word fragments are not answered; recognition is biased to the names; a far partner yields to a near or faced figurine; the song and greeting strum are quieter; the recording takes the delivered sample rate; build 39: Alexander breaks off 4 s after the guitar starts (2 s into his reply, 18 dB below a voice) to react, the Guitarist stops, and the reply resumes; either figurine calls you back mid-reply after 3 s in a row with your back to it (twice each at most, 45 s apart); approaches made while busy are greeted up to 12 s later, and walking back to your partner after 15 s without talking greets you again; each figurine overhears what the other said or played (shared in the model prompt); a reply in Spanish is asked again in English (spanishRetried); saying wait, stop, hold on or interrupt while a figurine speaks cuts it off if your voice is above −42 dBFS (bargedIn; say continue to resume); the step length is learned between anchors and kept between sessions; the voice is rendered from the tracked position smoothed with a 0.6 s time constant (poses keep the unsmoothed tracked values); the distance law is linear to 10 dB down at 8 m with no distance boost, and reverb is at most 25%; walking towards a figurine counts as interest (build 32: the Fields Potential Interest, an ellipse stretched along your walking direction overlapping a 1.5 m field round the figurine, used only while walking; engaged events note the PI); the end-of-speech pause is 0.8 s (was 1.1 s) and the likely addressee’s model session is prewarmed when you start speaking. Build 20: each figurine has a character voice (preferred voice language, pitch and rate in ObjectProfile.voice); material colouring is off by default. Build 42: the guided timeline is replaced by story beats on top of the free conversation (option Story beats, on by default; events story part n/4, story beats ...): Alexander tells the Bucephalus story in four parts when you are near him (within 3 m, or his partner within 4 m) and quiet (6 s before the first part, 2.5 s between parts); in part 2 the Guitarist playing swells to 9 dB below a voice and Alexander breaks off 1.2 s later mid-sentence, then resumes the lost sentence; walking 1.5 m farther away (and at least 3 m off) mid-part breaks the story off (build 43: only walking clearly nearer the Guitarist, by 0.5 m, or over 6 m away breaks it off; wandering elsewhere keeps it going, and later parts start anywhere within 6 m and nearer Alexander) and it resumes when you come back or say continue; the Guitarist plays quietly (16 dB below a voice) for 30 s stretches with 15 to 25 s rests while nobody is with him, stops when you are within 2.2 m or he speaks, and plays his piece if you stay quiet near him for 6 s after he greeted you; Alexander calls you back after the piece if the story is unfinished; the Guitarist invites you over after the story; standing quietly between them starts an exchange; once story and piece are done, 10 s of quiet (or 6 minutes) brings a joint goodbye and the end, as does saying goodbye; the distance law is exponential to 15 dB at 8 m (about 5 dB per doubling; was 12 dB), reverb rises a little faster with distance (at most 32%), the voice follows the tracked position with a 0.25 s time constant (was 0.6 s), and the distance boost is off in the fallback renderer. Build 44: with the option Track position with the camera (default on) the phone is worn in a breast pocket, camera out, and ARKit world tracking keeps running in the world the figurines were placed in; the listener position is the camera position less 12 cm along the camera viewing direction (horizontal), and step counting is used only while the camera is not tracking (poses carry positionSource; events log camera tracking changes, gaps and the share of each source at the end); with the camera, no re-anchoring, pace from the measured speed, and walking up to the other figurine counts while one speaks; naming a figurine while one speaks (above -42 dBFS and not a name the speaker is saying) stops the speaker and the rest of what you say is your turn; greetings include I am here and it is me; story answers are four to six sentences and replies at most seven; asking Alexander for his story or about his horse starts the scripted story; Philip II is read Philip the Second. Build 45: nothing is said unasked: the story starts only when you ask for it (then continues part by part while you stay nearer Alexander, and can be broken off and resumed as before), no exchanges across you, no asides unless you mention the other figurine, no call-backs when you turn away, no invitations and no automatic goodbye (the session ends when you say goodbye or stop it); standing between them now needs the two at least 140\u{00B0} apart, both 1.2 to 5 m away and neither more than twice as far as the other; the Guitarist still plays quietly from his table between visits, and his piece when you linger with him after he greeted you or ask for it. Build 46: talking over a figurine cuts in with any words (three or more heard, at least 60% not words the figurine is saying, voice above -42 dBFS): it stops, keeps what it had left, and what you say is your turn (cut in: you talked over); standing between them needs the two about equally far (within 30%), within 5 m and 140\u{00B0} apart. Build 47: no idle guitar, no guitar swell and no song for lingering (the Guitarist plays only when asked); the story is told in one piece when asked (story part 1/4 now means the whole story from the start), breaks off only if you go to the Guitarist or talk over it, and resumes only on continue; saying only a figurine's name (with greeting or filler words) while with it gets a short scripted answer such as Yes? (scripted attention), and the first time a greeting; coming back to a figurine you met gets a return greeting; first greetings no longer invite a story or a song. Build 48: the calibration AR session keeps running unchanged at hand-over (builds 44 to 47 started a new configuration, the session re-initialised and in run 12 the camera path was rotated about 55 to 73 degrees against the room); the export logs the camera direction of travel against the AirPods heading while walking (camera vs head direction, median near 0 when they agree); a walking approach needs 1 s of Fields interest with your head within 40 degrees of the figurine; with the camera an arrival needs the figurine within 2.5 m and 1 m closed in the last 6 s; answers that open with a self-introduction drop it; an aside is a comeback to what the other figurine said about it; the recording is always on. Build 49: with the camera, the floor rule uses the camera height (up 0.5 m or down 0.8 m is another floor; back within 0.3 m), not the barometer; a figurine speaking wraps up as soon as you clearly head for the other one (closing in on it at 0.3 m/s or more while 1 m farther from the speaker than your nearest point in the last 8 s, held 0.6 s; event leaving X for Y), which also breaks off the story; the Guitarist has an imagined life to answer from; any play, strum or serenade (or a song or tune for me) to the Guitarist plays his piece; saying goodbye to one figurine gets its goodbye first, then the other's. Build 50: the spatial mixer's internal reverb is not attenuated with distance, so with the distance-rising reverb blend the overall level stopped falling past about 2 m (run 13 recording: about -1 dB per doubling); a Mac-measured gain correction (SpatialMixerUnit.distanceCorrectionDB) restores about -5 dB per doubling; a question about playing is answered rather than played. Build 51: the corrected distance law is about -3.5 dB per doubling (was -5); leaving also needs you moving away from the speaker (0.2 m/s or more); camera samples that jump farther than anyone can walk (ARKit restarting its world) are ignored and step counting holds the position until the camera agrees again (event camera jump ignored); the conversation model has no song tool (songs are caught by keyword before the model). Build 52: the head direction is rendered on the AirPods samples' own clock 0.15 s behind, with a 0.05 s glide (they arrive in bursts about every 0.19 s, so the voice moved in steps), and the source gain is smoothed on the clock; a heard name addresses its figurine only if said to it (not in passing, as in say hello to Alexander) and the figurine is within 3 m, within 45 degrees of your nose, or nearer than the one you are with; otherwise the one you are with answers (only a far name is not answered), and asked to say something to the other it says it to him by name, who may answer back (aside); questions about the Guitarist himself are no longer handed over, only questions about guitars and flamenco; each persona knows the other. Build 53: asking one figurine where the other is (where is, which way is, how far is) gets a scripted answer from where you stand now (direction off your nose and how far; scripted where is), then the other calls out from its place (Here!). Build 55: directions are clock directions (at your seven o'clock; behind you from 120 degrees); a question about the other figurine is answered about him, without a self-introduction or one's own life story (event a question about X). Build 68: calling across the room keeps you with the near figurine until you are nearer the far one or over 4 m from the near one; a name cutting in counts from -75 dBFS (practically any level), a name the speaker is saying still never counts. Build 67: a name cutting in is measured while the name was said (the recogniser\u{2019}s word timing), else the loudest 10% of the last 4 s; gonna, going, I\u{2019}m, let\u{2019}s and similar endings are unfinished, and the rest gets 3 s; calling a far figurine from beside the other keeps you with the near one (event you called X from beside Y): the far one is not wrapped up and the near one does not greet you, until you move 1.5 m. Build 66: no figurine is selected to start (the one you face, else the nearest), and the head direction is re-referenced at settle only within 2.5 m of it; the options for material voices, the pocket screen, camera tracking and story beats are gone (fixed at off, on, on, on). Build 65: clock directions are from your body (the worn camera\u{2019}s facing, logged as bodyHeadingDegrees in poses), not your head, when the camera tracks; a name said first with a question after it addresses that figurine from anywhere on the floor, and wins when both names are heard; a name cutting in is judged on the loudest 10% of the last 2.5 s (was 1.5 s). Build 64: a name cutting in counts from -50 dBFS (other cut-in words still -42); a turn ending on an unfinished word (the, of, about…) is not answered at once: the app listens once more and joins the rest on (event your words end unfinished). Build 63: continue (or continue the story) resumes whatever the figurine was saying when it was last cut short; the horse story only if it was broken off more recently. Build 62: the room reverb share is a constant 10% (was 5% rising to 32% with distance): the mixer\u{2019}s reverb already stays level with distance like a real room\u{2019}s, so far voices were doubly washed out and lost their left-right difference (Mac-measured at 6.9 m, 90\u{00B0}: 5.7 dB, now 9.2 dB; the loudness at every distance is unchanged); moving a figurine is caught in more wordings (I put you over here, you stay here, im putting you), a named figurine is the one moved, and each turn keeps the words heard (heard). Build 61: all sound 6 dB louder again (15 dB over build 53), applied after the spatial mixer; cutting in by name with at most one more word (not continue, a greeting, yes or no) is a request for quiet however the word was recognised. Build 60: call-outs are no longer raised (every voice follows the same distance law); leaving also needs you about halfway, the other figurine no more than 0.3 m farther than the speaker. Build 59: settling farther than 2.5 m from the start figurine starts quietly, and the first greeting comes when you walk up (event quiet start). Build 58: stop, wait or hold on (with or without a name) gets no answer, only quiet listening; only the where-is call-out is raised, not comebacks; asked to say something nice, a figurine is sincerely kind, and a comeback to kindness is warm. Build 57: a figurine answering back or calling out across the room raises its voice by up to 6 dB with distance (3.5 dB per doubling past 1.5 m; event calls across the room); an approach to a figurine you are leaving is forgotten, and a remembered approach is greeted only while your interest in it lasts; a retried reply is trimmed like a first one; answers about the other figurine or messages to him are at most four sentences. Build 56: tell me about X is a question, not a message for X. Build 54: all sound 9 dB louder (PhoneAudio.loudnessDB), relative levels unchanged. Build 74: a question for both figurines (both of you, you two, Alexander and Guitarist…) is answered by both at once, Alexander on the main voice and the Guitarist 0.3 s later on the second spatial player at his place, at a voice's level with the same rear lift and distance correction (turn both); nods and head shakes are detected from the AirPods rotation rate (gestures, each with every figurine's rendered direction off the nose at that moment, a placement-accuracy marker when you look at a figurine and nod), and a nod or shake within 8 s of a figurine's line ending in a question answers yes or no (turn gesture); ElevenLabs lines are cached on the phone by voice, model and text (engine ElevenLabs (cached)). Build 76: both answer at any distance on your floor. Build 77: a bare name that cut a figurine off is answered after 0.8 s of silence (was 3 s); walking off while both answer does not wrap up; answers for both avoid repeating; ElevenLabs is not asked again in a session once it refuses (event ElevenLabs refused, with its reason); the distance law is about -3.0 dB per doubling (was -3.5). Build 78: ElevenLabs lines are levelled to the built-in voice (speech frames at -31.9 dBFS). Build 79: ElevenLabs target raised to -24 dBFS inside the app (matches the built-in voice on the dry track); a bare name is answered after 0.4 s of silence. Build 80: the Guitarist\u{2019}s answer for both is one ElevenLabs request; an ElevenLabs request gives up after 6 s (was 10). Build 81: with ElevenLabs chosen no other voice ever stands in: a failed or slow line (8 s) is retried up to four times (events ElevenLabs try n failed); if every try fails or ElevenLabs refuses, the line is not spoken (voice failed). Build 82: Alexander ends his answer to who he is with an offer of his story, and the Guitarist his first greeting with an offer of a song; a yes (said, or a nod) tells or plays it, a no (said, or a head shake) gets a short decline (turn scripted story/song offer accepted/declined); any other words drop the offer. Build 83: a move said while walking places the figurine where you next stand still (0.8 s; event you said the move while walking); the distance law is about -2.5 dB per doubling (was -3.0). Build 84: asked whether it heard the other figurine, a figurine names one or two specific things the other said (build 85: the last thing overheard is quoted in the instruction; build 86: and the other figurine makes no comeback to it). Times in poses and turns are seconds since start; record times are framework timestamps and deliveredUptime.")
        completed?.lines = lines
        completed?.gestures = gestures
        completed?.heardRecordingStartUptime = starts?.heard
        completed?.dryRecordingStartUptime = starts?.dry
        let replied = turns.filter { $0.replyEnd != nil }.count
        lastSessionSeconds = Int(end - startUptime); lastSessionReplies = replied
        summary = "\(outcome). \(Int(end - startUptime)) s. Turns: \(turns.count), replies finished: \(replied). Steps: \(tracker.stepTimes.count). Largest AirPods gap: \(String(format: "%.2f", freshness.largestGap)) s."
        status = "\(outcome). Tap Prepare diagnostic export before starting anything else."
    }

    /// Build 75: `keepCopy` (the participant view, after every session) also keeps a dated copy in
    /// tmp/participant-sessions/, which a new session does not delete, so visitors in a row do not overwrite each other.
    func prepareExport(keepCopy: Bool = false) {
        guard !isRunning, let completed else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(Self.exportName)
            let data = try encoder.encode(completed)
            try data.write(to: url, options: .atomic)
            if keepCopy {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(Self.sessionFolder, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let stamp = DateFormatter()
                stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd-HHmmss"
                try data.write(to: folder.appendingPathComponent("pocket-conversation-\(stamp.string(from: completed.startedAt)).json"), options: .atomic)
            }
            exportReady = true
            status = "Diagnostic file prepared on this phone. Connect it to the Mac and say it is ready."
        } catch { status = "Export failed: \(error.localizedDescription)" }
    }

    func sceneChanged(_ phase: String) { if isRunning { event("scene: \(phase)") } }

    private func reset() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(Self.exportName))
        exportReady = false; completed = nil; summary = nil
        records = []; events = []; poses = []; turns = []; pendingTurn = nil; lines = []; replyCounter = 0
        phoneMetrics = StreamMetrics(); headphoneMetrics = StreamMetrics(); freshness = MotionFreshness()
        transcript = ""; finishDeadline = nil; carryText = nil
        pendingOffer = nil; CloudVoice.refusedStatus = nil; pendingRelocation = nil; headGestures = HeadGestureDetector(); gestures = []; lastAnsweredQuestionLine = -1; pendingBothVoice = nil; bothVoiceEndsAt = nil
        engagement = Engagement(); headingCorrection = 0; correctionFrozen = false
        lastSpokeAt = [:]; lastGreetedAt = [:]; interestAtTurnStart = [:]
        lastGreeting = [:]; partnerID = nil; partnerActivity = 0; needsReapproach = []
        pendingParts = 0; allPartsQueued = false; audioName = "—"; levelNote = "—"
        speaking = nil; asideTask?.cancel(); asideTask = nil; pendingAside = nil; awaitingAside = false; lastAsideTurn = -1; lastQuestionBackTurn = -10; audioListener = nil;
        duetQueue = []; duetActive = false; pendingHandOver = nil; handOverReply?.cancel(); handOverReply = nil
        lastDuetAt = -.infinity; exchangesSoFar = 0; lastUnderAt = -.infinity; underPlays = 0; underTurn = nil
        turnedAwayUsed = false; awaySeconds = 0; towardOtherSeconds = 0; lastAttentionTick = 0; recentDuetPicks = [:];
        pendingResume = nil; underStartedAt = nil; awayRun = 0; turnedAwayCount = [:]; lastTurnedAwayAt = -.infinity; pendingApproach = nil;
        cameraTracking = false; cameraHead = nil; cameraTime = -.infinity; cameraNormal = false; cameraState = ""
        cameraSeconds = 0; stepSeconds = 0; cameraGapStart = nil; longestCameraGap = 0; walkSample = nil; walkOffsets = []; walkOffsetLogged = false; distanceLog = []
        beats = false; storyPart = nil; storyPartAt = 0; storyStartDistance = 0; storyNext = 0; storyHeld = nil; askedSinceStory = false
        interruptionDone = false; songPlayed = false; invitationsGiven = 0; lastInvitationAt = -.infinity; callBackDone = false; ending = false
        guitarRestUntil = 0; idleGuitarOn = false; lastVoiceEnd = 0; positionHistory = []
        personalizedHRTF = "not checked"; relocations = [:]
    }

    private var audioName = "—"
    private var levelNote = "—"
    private static func profileName(_ id: String) -> String { ObjectProfile.profile(id).name }
    private func object(_ id: String) -> PocketObject? { objects.first { $0.profile.id == id } }

    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown" }

    // MARK: Motion

    func receiveHeadphone(_ record: MotionRecord, yaw: Float) {
        guard isRunning else { return }
        if records.count < 60_000 { records.append(record) }
        headphoneMetrics.add(sample: record.sampleTime, delivery: record.deliveredUptime)
        freshness.add(time: record.sampleTime)
        lastHeadphoneUptime = now
        currentYaw = yaw
        noteYaw(yaw, at: record.sampleTime)
        if let gesture = headGestures.add(time: record.sampleTime, gravity: record.gravityG, rotation: record.rotationRateRadiansPerSecond) {
            headGesture(gesture, ageSeconds: max(0, record.sampleTime - gesture.time))
        }
        // Until the pocket settles, the listener is asked to face the start figurine: re-reference the head direction
        // to it (within ±35°), and assume the body faces where the head faces.
        if tracker.phase == .waitingForStillness {
            // Build 66: only when you start near it (within the quiet-start distance); from the kitchen you face nothing.
            if !correctionFrozen, let raw = rawHeading, let start = object(activeID), let listener,
               simd_distance(start.position, listener) <= Float(Self.quietStartMetres) {
                let offset = start.position - listener
                let bearing = Float(atan2(Double(offset.x), Double(-offset.z)))
                let correction = SpatialMath.wrap(bearing - raw)
                headingCorrection = abs(correction) <= Self.maxCorrectionDegrees * .pi / 180 ? correction : 0
            }
            if let heading = headHeading { tracker.setWorldHeadingAtSettle(Double(heading)) }
        }
        // Build 52: the phone's 50 Hz motion drives the rendering; a burst of AirPods samples adds nothing new to render.
        if now - lastPhoneUptime > 0.1 { updateGeometry() }
    }

    // MARK: Nods and head shakes (build 74)

    private var headGestures = HeadGestureDetector()
    private var gestures: [GestureMark] = []
    private var lastAnsweredQuestionLine = -1
    static let gestureAnswerSeconds = 8.0

    private func headGesture(_ g: HeadGestureDetector.Gesture, ageSeconds: Double) {
        guard state != .idle, state != .pocketing, gestures.count < 500 else { return }
        let poses = objects.compactMap { o -> ObjectPose? in
            guard let geo = geometry(of: o.profile.id) else { return nil }
            return ObjectPose(id: o.profile.id, azimuthDegrees: geo.azimuth * 180 / .pi, distanceMetres: geo.distance,
                              interest: engagement.interest[o.profile.id] ?? 0)
        }
        let looked = poses.filter { abs($0.azimuthDegrees) <= 45 }.min { abs($0.azimuthDegrees) < abs($1.azimuthDegrees) }
        var mark = GestureMark(t: elapsed, kind: g.kind.rawValue, startedSecondsBefore: ageSeconds, peakRadiansPerSecond: g.peakRadiansPerSecond,
                               listenerX: listener.map { Double($0.x) }, listenerZ: listener.map { Double($0.z) },
                               headHeadingDegrees: headHeading.map { Double($0) * 180 / .pi },
                               positionSource: cameraFresh ? "camera" : "steps", objects: poses, lookedAt: looked?.id)
        event(String(format: "%@ (peak %.1f rad/s)%@", g.kind.rawValue, g.peakRadiansPerSecond,
                     looked.map { String(format: "; looking at %@, rendered %.0f° %@ of the nose at %.1f m", $0.id, abs($0.azimuthDegrees),
                                         $0.azimuthDegrees >= 0 ? "right" : "left", $0.distanceMetres) } ?? "; no figurine within 45° of the nose"))
        // A nod or shake answers a figurine's question (yes or no) within 8 s of its end, if you have not said anything.
        if state == .listening, pendingTurn == nil, carryText == nil, transcript.trimmingCharacters(in: .whitespaces).isEmpty,
           let k = lines.lastIndex(where: { $0.kind == "sentence" }), k != lastAnsweredQuestionLine,
           let ended = lines[k].endedAt, elapsed - ended <= Self.gestureAnswerSeconds,
           lines[k].text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
            lastAnsweredQuestionLine = k
            let speaker = lines[k].speaker, words = g.kind == .nod ? "Yes." : "No."
            mark.answered = "\(words) to \(speaker)"
            gestures.append(mark)
            event("you \(g.kind == .nod ? "nodded" : "shook your head") after \(speaker)'s question: answered \(words)")
            partnerID = speaker; partnerActivity = elapsed
            beginTurn()
            transcript = words; turnFromNameCutIn = false
            let before = turns.count
            finishTurn(trigger: g.kind.rawValue)
            if turns.count > before { turns[turns.count - 1].gesture = g.kind.rawValue }
            return
        }
        gestures.append(mark)
    }

    /// Build 52: the AirPods deliver head motion in bursts, about 10 samples every 0.19 s (device-measured in test C
    /// runs 12 to 15), on average 0.2 s after they were measured. Rendered as they arrived, the head direction jumped
    /// five times a second, which Aris heard as the level changing in steps (run 15). The voice now follows the head
    /// direction on the samples' own clock, 0.15 s behind; past the newest sample it carries on at the last turning
    /// speed for at most 0.12 s, and a 0.05 s glide joins each new burst. Replayed on run 15's AirPods samples (simulated):
    /// per 20 ms render tick the direction changed by at most 2.4° in 99% of ticks (was 9.4°, with 89% of ticks
    /// unchanged and jumps up to 37°), with the same error against the true head direction (median 2.8°, was 2.4°;
    /// 95th percentile 13° either way).
    static let headPlayoutDelay = 0.15
    static let headExtrapolationSeconds = 0.12
    static let headGlideSeconds = 0.05
    private var yawSamples: [(time: Double, yaw: Float)] = []
    private var renderedYaw: Float?   // unwrapped
    private var renderedYawTime = 0.0

    /// Advances the rendered head yaw towards the playout yaw (once per render tick).
    private func advanceHeadYaw() {
        guard let target = playoutTargetYaw else { return }
        let t = now
        if let r = renderedYaw {
            let dt = max(0, min(0.5, t - renderedYawTime))
            renderedYaw = r + SpatialMath.wrap(target - r) * Float(1 - exp(-dt / Self.headGlideSeconds))
        } else { renderedYaw = target }
        renderedYawTime = t
    }
    private var lastPhoneUptime = -Double.infinity

    private func noteYaw(_ yaw: Float, at time: Double) {
        guard time.isFinite, yaw.isFinite else { return }
        if let last = yawSamples.last {
            guard time > last.time else { return }
            yawSamples.append((time, last.yaw + SpatialMath.wrap(yaw - last.yaw)))   // unwrapped
        } else { yawSamples.append((time, yaw)) }
        if yawSamples.count > 150 { yawSamples.removeFirst(yawSamples.count - 150) }
    }

    /// The head yaw to render (wrapped), or the newest yaw before any samples have arrived.
    private var playoutYaw: Float? { renderedYaw.map(SpatialMath.wrap) ?? currentYaw }

    private var playoutTargetYaw: Float? {
        guard let last = yawSamples.last else { return nil }
        let t = now - Self.headPlayoutDelay
        if t >= last.time {
            guard yawSamples.count >= 2 else { return SpatialMath.wrap(last.yaw) }
            // Turning speed over the last ~0.1 s of samples.
            let earlier = yawSamples.last { last.time - $0.time >= 0.08 } ?? yawSamples[yawSamples.count - 2]
            let rate = (last.yaw - earlier.yaw) / Float(max(0.01, last.time - earlier.time))
            return SpatialMath.wrap(last.yaw + rate * Float(min(t - last.time, Self.headExtrapolationSeconds)))
        }
        guard let first = yawSamples.first, t > first.time else { return SpatialMath.wrap(yawSamples[0].yaw) }
        var hi = yawSamples.count - 1
        while hi > 0, yawSamples[hi - 1].time >= t { hi -= 1 }
        let a = yawSamples[hi - 1], b = yawSamples[hi]
        let f = Float((t - a.time) / max(1e-6, b.time - a.time))
        return SpatialMath.wrap(a.yaw + (b.yaw - a.yaw) * f)
    }

    private func receivePhone(_ record: MotionRecord?, error: String?, id: UUID) {
        guard isRunning, id == runID else { return }
        if let error { stop("Phone motion error: \(error)"); return }
        guard let record else { return }
        if records.count < 60_000 { records.append(record) }
        phoneMetrics.add(sample: record.sampleTime, delivery: record.deliveredUptime)
        lastPhoneUptime = now
        let wasWaiting = tracker.phase == .waitingForStillness
        let stepped = tracker.add(.init(time: record.deliveredUptime - startUptime, rotation: record.rotationMatrixRowMajor,
                                        userAccelerationG: record.userAccelerationG, rotationRate: record.rotationRateRadiansPerSecond))
        if stepped, tracker.stepTimes.count <= 400 {
            event(String(format: "step %d at %.2f s; walking heading %.0f°", tracker.stepTimes.count, tracker.stepTimes.last ?? 0, tracker.walkingHeading * 180 / .pi))
        }
        updateGeometry()
        if wasWaiting, tracker.phase == .tracking { settled() }
    }

    private var rawHeading: Float? {
        guard let handover, let yaw = playoutYaw else { return nil }
        return SpatialMath.headphoneHeading(referenceWorld: handover.referenceHeading, referenceYaw: handover.referenceYaw,
                                            currentYaw: yaw, reversed: handover.reverseYaw)
    }

    private var headHeading: Float? { rawHeading.map { SpatialMath.wrap($0 + headingCorrection) } }

    private var listener: SIMD3<Float>? {
        guard let handover else { return nil }
        if cameraFresh, let c = cameraHead { return SIMD3(c.x, handover.listener.y, c.y) }
        return SIMD3(Float(tracker.position.x), handover.listener.y, Float(tracker.position.z))
    }

    // MARK: Camera position (build 44)

    /// Run 9: step counting spread the position over 13 m in a room with the figurines 4.6 m apart. With the phone
    /// worn in a breast pocket, camera out, ARKit world tracking (the same world the figurines were placed in) gives
    /// the position; the head is taken as 12 cm behind the camera, horizontally (pitch from the AirPods is not used;
    /// the head height stays the calibrated one). Step counting carries on from the last camera position only while
    /// the camera is not tracking.
    private var cameraTracking = false
    private var cameraHead: SIMD2<Float>?
    /// Build 65: the horizontal direction the worn camera faces, i.e. your hips (phone at the belt, camera out).
    private var bodyFacing: SIMD2<Float>?
    private var cameraTime = -Double.infinity
    private var cameraNormal = false
    private var cameraState = ""
    private var cameraSeconds = 0.0, stepSeconds = 0.0
    private var cameraGapStart: Double?
    private var longestCameraGap = 0.0
    static let headBehindCamera: Float = 0.12
    var cameraFresh: Bool { cameraTracking && cameraNormal && now - cameraTime < 0.3 }

    func receiveCamera(position: SIMD3<Float>, viewing: SIMD3<Float>, tracking: String, normal: Bool) {
        guard isRunning, cameraTracking else { return }
        if tracking != cameraState {
            event("camera tracking: \(tracking)")
            cameraState = tracking
        }
        cameraNormal = normal
        guard normal else { return }
        if cameraBaseY == nil { cameraBaseY = position.y }
        cameraHeightChange = cameraBaseY.map { Double(position.y - $0) }
        var flat = SIMD2<Float>(viewing.x, viewing.z)
        let length = simd_length(flat)
        flat = length > 0.3 ? flat / length : .zero
        let head = SIMD2<Float>(position.x, position.z) - flat * Self.headBehindCamera
        // Build 51: a jump nobody can walk is ARKit restarting its world (test C run 14, 153.6 s: "initializing", and for
        // about a second the position read (0, 0.1), 5 m from where Aris stood). Ignore such samples, so step counting
        // carries on from the last good position, until the camera agrees with it again.
        let gap = cameraTime > 0 ? now - cameraTime : .infinity
        // The reference is the last camera position while fresh, else where step counting has the listener now.
        let reference = cameraFresh ? cameraHead : listener.map { SIMD2($0.x, $0.z) }
        if let reference, simd_distance(head, reference) > Float(min(3, 1.0 + 0.3 * min(gap, 10))) {
            if now - lastJumpLog > 2 { lastJumpLog = now
                event(String(format: "camera jump of %.1f m ignored (ARKit restarting its world?); step counting holds the position", simd_distance(head, reference))) }
            return
        }
        noteWalkDirection(head)
        if length > 0.3 { bodyFacing = flat }
        cameraHead = head
        cameraTime = now
        // The step tracker follows the camera, so a gap continues from the last good position.
        tracker.reposition(x: Double(head.x), z: Double(head.y))
    }

    /// Build 48: you are clearly heading for the other figurine while this one speaks (WalkAway.leaving, held 0.6 s).
    private func leavingFor(from speaker: String) -> Bool {
        guard cameraFresh, let other = objects.first(where: { $0.profile.id != speaker }), let last = distanceLog.last,
              let now = last.d[speaker], let otherNow = last.d[other.profile.id],
              let before = distanceLog.last(where: { last.t - $0.t >= 0.9 }), let otherBefore = before.d[other.profile.id]
        else { leavingSince = nil; return false }
        let closing = (otherBefore - otherNow) / max(0.5, last.t - before.t)
        let receding = (now - (before.d[speaker] ?? now)) / max(0.5, last.t - before.t)
        let nearest = distanceLog.filter { elapsed - $0.t <= 8 }.compactMap { $0.d[speaker] }.min() ?? now
        guard WalkAway.leaving(closingOnOther: closing, movedAwayMetres: now - nearest, recedingFromSpeaker: receding,
                               otherMinusSpeakerMetres: otherNow - now) else { leavingSince = nil; return false }
        let since = leavingSince ?? elapsed
        leavingSince = since
        guard elapsed - since >= WalkAway.leavingHoldSeconds else { return false }
        leavingSince = nil
        event(String(format: "leaving %@ for %@: closing in on it at %.1f m/s, %.1f m farther from %@ than your nearest in 8 s",
                     speaker, other.profile.id, closing, now - nearest, speaker))
        return true
    }

    /// How much nearer to a figurine you came in the last `seconds` (from the 0.5 s distance log).
    private func closedIn(_ id: String, by metres: Double, within seconds: Double) -> Bool {
        guard let now = distanceLog.last?.d[id] else { return false }
        let farthest = distanceLog.filter { elapsed - $0.t <= seconds }.compactMap { $0.d[id] }.max() ?? now
        return farthest - now >= metres
    }

    /// Build 48: while walking, the camera's direction of travel against the AirPods head heading, over 1 s windows.
    /// People mostly look where they walk, so the median should be near 0°; run 12 measured about 73° (the camera world
    /// rotated against the room), which this logs from now on.
    private var walkSample: (t: Double, p: SIMD2<Float>)?
    private var walkOffsets: [Double] = []
    private var walkOffsetLogged = false

    private func noteWalkDirection(_ head: SIMD2<Float>) {
        guard let sample = walkSample else { walkSample = (elapsed, head); return }
        let dt = elapsed - sample.t
        guard dt >= 1 else { return }
        walkSample = (elapsed, head)
        let d = head - sample.p
        guard Double(simd_length(d)) / dt >= 0.6, let heading = headHeading else { return }
        var diff = Double(atan2(d.x, -d.y) - heading) * 180 / .pi
        diff = (diff + 540).truncatingRemainder(dividingBy: 360) - 180
        walkOffsets.append(diff)
        if walkOffsets.count == 15, !walkOffsetLogged { walkOffsetLogged = true; logWalkOffsets("so far") }
    }

    private func logWalkOffsets(_ when: String) {
        guard walkOffsets.count >= 5 else { event("camera vs head direction while walking: too little walking to tell"); return }
        let s = walkOffsets.sorted(), n = s.count
        event(String(format: "camera vs head direction while walking (%@): median %.0f°, middle half %.0f° to %.0f° (%d s of walking); near 0° means the camera and the room agree",
                     when, s[n / 2], s[n / 4], s[(3 * n) / 4], n))
    }

    /// Called every 0.1 s: how long each source gave the position, and the longest camera gap.
    private func countPositionSource(_ dt: Double) {
        guard cameraTracking, tracker.phase == .tracking else { return }
        if cameraFresh {
            cameraSeconds += dt
            if let start = cameraGapStart {
                let gap = elapsed - start
                longestCameraGap = max(longestCameraGap, gap)
                event(String(format: "camera position back after %.1f s on step counting", gap))
                cameraGapStart = nil
            }
        } else {
            stepSeconds += dt
            if cameraGapStart == nil { cameraGapStart = elapsed; event("camera position lost; step counting until it returns") }
        }
    }

    /// Direction of the active figurine relative to the nose (radians, positive = right) and distance.
    private var voiceGeometry: (azimuth: Double, distance: Double)? { geometry(of: activeID) }

    /// Build 65: a figurine's direction off your body (the worn camera's facing), for clock directions: the head
    /// moves while you look around, the hips do not (test C run 25: "five o'clock" when it was seven or eight). Nil when
    /// the camera is not tracking; the head direction is used then.
    private func bodyAzimuth(of id: String) -> Double? {
        guard cameraFresh, let facing = bodyFacing, let target = object(id), let listener else { return nil }
        let offset = target.position - listener
        let relative = atan2(Double(offset.x), Double(-offset.z)) - atan2(Double(facing.x), Double(-facing.y))
        return atan2(sin(relative), cos(relative))
    }
    private var bodyHeadingDegrees: Double? {
        guard cameraFresh, let f = bodyFacing else { return nil }
        return atan2(Double(f.x), Double(-f.y)) * 180 / .pi
    }

    private func geometry(of id: String) -> (azimuth: Double, distance: Double)? {
        guard let target = object(id), let listener, let heading = headHeading else { return nil }
        let offset = target.position - listener
        let bearing = atan2(Double(offset.x), Double(-offset.z))
        let relative = bearing - Double(heading)
        return (atan2(sin(relative), cos(relative)), Double(simd_length(offset)))
    }

    /// The listener position the voice is rendered from (build 28). Pocket tracking moves the position 0.5 m at each
    /// detected step, and re-anchoring can move it metres at once; rendered directly, each step made the voice jump
    /// (up to 30° and 4 dB at 1 m), which Aris heard as the voice "shifting so drastically" in test C run 2. The voice
    /// now follows the tracked position with a 0.6 s time constant. Head turns are not smoothed (they must stay quick).
    /// Build 42: 0.25 s. In run 8, on top of the step detector's half-second delay, the 0.6 s glide left the voice of the
    /// figurine you had just walked away from sounding next to you; 0.25 s still spreads a 0.6 m step over a stride.
    private var audioListener: SIMD3<Float>?
    private var audioListenerTime: TimeInterval = 0
    static let listenerGlideSeconds: Double = 0.25

    private func updateGeometry() {
        advanceHeadYaw()
        guard let target = object(activeID), let raw = listener, let heading = headHeading, let audio else { return }
        let t = now
        var smooth = audioListener ?? raw
        let dt = max(0, min(1, t - audioListenerTime))
        // Build 44: the camera position is already smooth; a short glide only hides its small jitter.
        smooth += (raw - smooth) * Float(1 - exp(-dt / (cameraFresh ? 0.08 : Self.listenerGlideSeconds)))
        audioListener = smooth; audioListenerTime = t
        // Build 38: the second sound (the Guitarist playing) keeps its own place while the voice moves.
        if audio.ambientPlaying, let guitar = object(Duet.guitarist) {
            audio.updateAmbient(source: guitar.position, listener: smooth,
                                forward: SpatialMath.forward(heading: heading, pitch: 0), up: SIMD3(0, 1, 0))
        }
        // Past 8 m the mixer holds its far level; the voice keeps following instead of freezing where it was (build 28).
        guard simd_distance(target.position, smooth) >= 0.2 else { return }
        audio.update(source: target.position, listener: smooth,
                     forward: SpatialMath.forward(heading: heading, pitch: 0), up: SIMD3(0, 1, 0))
    }

    private func settled() {
        correctionFrozen = true
        event(String(format: "pocket settled at %.2f s; walking heading %.0f°; head direction re-referenced by %.0f° to face %@",
                     tracker.settledAt ?? 0, tracker.walkingHeading * 180 / .pi, Double(headingCorrection) * 180 / .pi, activeID))
        if let geometry = voiceGeometry {
            event(String(format: "first rendered direction: voice %.0f° %@ of the nose, %.2f m (expected near 0° when facing the object)",
                         abs(geometry.azimuth * 180 / .pi), geometry.azimuth >= 0 ? "right" : "left", geometry.distance))
        }
        guitarRestUntil = elapsed + 8
        // Build 59: settling farther than 2.5 m from the start figurine (Aris calibrates at Alexander, then walks back to
        // the kitchen) starts quietly; the first greeting comes when you walk up (Fields approach), as in the demo.
        // Build 72: with the camera, every start is quiet, wherever you settle. Aris calibrates at Alexander and walks
        // back to the kitchen during the countdown; settling happened before reaching the kitchen, so Alexander greeted
        // at once, and the walk-up then got his "you're back" line. The first greeting now always comes from walking up.
        if cameraFresh, let g = geometry(of: activeID) {
            event(String(format: "quiet start: %.1f m from %@; waiting for you to walk up to a figurine", g.distance, activeID))
            status = "Pocketed. Walk up to a figurine."
            startListening()
            return
        }
        engagement.engage(activeID)
        state = .greeting
        status = "Pocketed. \(Self.profileName(activeID)) is greeting you."
        greet(activeID)
    }
    static let quietStartMetres = 2.5

    // MARK: Timer

    /// Recent tracked positions, for the walking velocity over the last 1.5 s (build 32, Fields approach).
    private var positionHistory: [(t: Double, x: Double, z: Double)] = []
    private var listenerVelocity: (x: Double, z: Double)? {
        guard let first = positionHistory.first, let last = positionHistory.last, last.t - first.t >= 1.0 else { return nil }
        return ((last.x - first.x) / (last.t - first.t), (last.z - first.z) / (last.t - first.t))
    }
    private func recordPosition() {
        guard let listener else { return }
        positionHistory.append((elapsed, Double(listener.x), Double(listener.z)))
        positionHistory.removeAll { elapsed - $0.t > 1.5 }
    }

    private func tick() {
        guard isRunning else { return }
        if elapsed >= Self.maxDuration { stop("Completed (5-minute limit)"); return }
        recordPosition()
        let observations = objects.compactMap { o -> Engagement.Observation? in
            guard let g = geometry(of: o.profile.id) else { return nil }
            // Build 31: approaching counts only when you are not already talking with the other figurine; pacing the
            // corridor during Alexander's story must not hand over (test C run 3). Mid-conversation, only stopping at
            // the other figurine hands over. Build 32: approach is the Fields Potential Interest along your walking
            // direction (velocity of the tracked position), used only while walking.
            // Build 35: only while the other figurine is actually speaking. Walking towards the Guitarist after
            // Alexander has finished hands over, as in Fields, even within Alexander's 60 s conversation window.
            // Build 44: with the camera, the position is good enough that walking up to the other figurine counts even
            // while one speaks (run 9: Aris stood at the Guitarist through Alexander's reply and was never noticed).
            let busyElsewhere = !cameraFresh && state == .speaking && activeID != o.profile.id
            var pi: Double?
            if let v = listenerVelocity, (v.x * v.x + v.z * v.z).squareRoot() >= Engagement.walkingSpeed, let listener {
                // Build 48: intent also needs your head towards it (Fields uses orientation as well as motion; run 12:
                // walking past Alexander while looking elsewhere greeted you).
                let facing = abs(g.azimuth * 180 / .pi) <= Engagement.walkingFacingDegrees
                pi = busyElsewhere || !facing ? 0 : Engagement.potentialInterest(offsetX: Double(o.position.x - listener.x), offsetZ: Double(o.position.z - listener.z),
                                                                     velocityX: v.x, velocityZ: v.z)
            }
            return Engagement.Observation(id: o.profile.id, azimuthDegrees: g.azimuth * 180 / .pi, distance: g.distance, walkingPI: pi)
        }
        if tracker.phase == .tracking {
            let recentSteps = tracker.stepTimes.filter { $0 > elapsed - 2 }.count
            let stepSpeed = Double(recentSteps) * tracker.stride / 2
            // Build 44: with the camera, pace is the measured speed over the last 1.5 s.
            let speed = cameraFresh ? (listenerVelocity.map { ($0.x * $0.x + $0.z * $0.z).squareRoot() } ?? stepSpeed) : stepSpeed
            lastSpeed = speed
            countPositionSource(0.1)
            // Build 83: a move said while still carrying the figurine is placed where you stop.
            if var pending = pendingRelocation {
                if speed < 0.15 { pending.stillSince = pending.stillSince ?? elapsed } else { pending.stillSince = nil }
                pendingRelocation = pending
                if let still = pending.stillSince, elapsed - still >= 0.8 || elapsed - pending.since > 20 {
                    pendingRelocation = nil
                    event(String(format: "you stopped (%.1f s after saying the move): placing %@ here", elapsed - pending.since, pending.id))
                    relocate(pending.id, turnIndex: pending.turn, deferred: true)
                } else if elapsed - pending.since > 20 {
                    pendingRelocation = nil
                    relocate(pending.id, turnIndex: pending.turn, deferred: true)
                }
            }
            // Build 38: while a reply plays and you stand still, how long you face away from the speaker or towards
            // the other figurine (the figurines react to it afterwards).
            let attentionStep = elapsed - lastAttentionTick
            lastAttentionTick = elapsed
            if state == .speaking, let current = speaking, !current.wrapped, speed < 0.35, attentionStep < 0.5,
               let g = geometry(of: current.id) {
                if abs(g.azimuth * 180 / .pi) > Duet.awayDegrees { awaySeconds += attentionStep; awayRun += attentionStep }
                else if abs(g.azimuth * 180 / .pi) < 90 { awayRun = 0 }
                if let other = objects.first(where: { $0.profile.id != current.id }), let og = geometry(of: other.profile.id),
                   abs(og.azimuth * 180 / .pi) <= Duet.towardDegrees { towardOtherSeconds += attentionStep }
            } else if state != .speaking { awayRun = 0 }
            // Build 39: the figurines react mid-reply. Alexander breaks off when the guitar has played for 4 s (or when
            // you turned to the Guitarist), and either figurine calls you back after 3 s with your back to it. Then the
            // reply resumes. In run 6 these came only after the reply, if at all.
            if state == .speaking, let current = speaking, !current.wrapped, !duetActive, objects.count > 1 {
                if underTurn == current.turn, let start = underStartedAt, elapsed - start >= Duet.reactAfterSeconds {
                    underTurn = nil
                    let jealous = towardOtherSeconds >= Duet.turnedTowardSeconds
                    interject(jealous ? pick(Duet.jealousy, key: "jealousy") : pick(Duet.musicReactions, key: "music"),
                              kind: jealous ? String(format: "jealousy mid-reply: you turned to the guitarist (%.1f s)", towardOtherSeconds) : "music reaction mid-reply")
                } else if Duet.callsYouBack, awayRun >= Duet.turnedAwaySeconds, (turnedAwayCount[current.id] ?? 0) < 2, elapsed - lastTurnedAwayAt >= 45,
                          elapsed - (tracker.stepTimes.last ?? -.infinity) >= 3, (geometry(of: current.id)?.distance ?? 99) <= 3,
                          underTurn != current.turn, current.turn < 0 || (turns.indices.contains(current.turn) && turns[current.turn].song == nil) {
                    turnedAwayCount[current.id, default: 0] += 1; lastTurnedAwayAt = elapsed
                    let text = line(Duet.turnedAway(current.id), key: "away." + current.id) ?? "Over here."
                    interject([Duet.Line(speaker: current.id, text: text)], kind: String(format: "turned away from %@ (%.1f s)", current.id, awayRun))
                }
            }
            for change in engagement.update(time: elapsed, observations: observations, speed: speed) {
                switch change {
                case .engaged(let id):
                    let pi = observations.first { $0.id == id }?.walkingPI
                    event(String(format: "engaged: %@ (interest %.2f, pace %.2f m/s%@)", id, engagement.interest[id] ?? 0, speed,
                                 pi.map { String(format: ", walking up: Fields PI %.2f", $0) } ?? ""))
                    // Build 39: run 6 lost Alexander's approach greetings while a figurine was speaking or the barometer
                    // still said upstairs; the approach is kept for 12 s and greeted when the figurines are free.
                    pendingApproach = (id, elapsed, pi != nil)
                case .disengaged(let id):
                    needsReapproach.remove(id)
                    event("disengaged: \(id)")
                }
            }
            let useCamera = cameraFresh && cameraHeightChange != nil
            let otherFloor = useCamera
                ? (onOtherFloor ? abs(cameraHeightChange ?? 0) >= WalkAway.cameraBackOnFloor : WalkAway.otherFloor(cameraHeightChange: cameraHeightChange))
                : (onOtherFloor ? abs(altitudeChange ?? 0) >= WalkAway.backOnFloor : WalkAway.otherFloor(altitudeChange: altitudeChange))
            if otherFloor != onOtherFloor {
                onOtherFloor = otherFloor
                // Build 34: no position reset at the stairs. Replaying test C run 4, every reset to the foot of the
                // stairs made the position worse (2.5–4.2 m off), because the barometer lags 3–5 s and steps up and
                // down the same stairs largely cancel; with 0.60 m steps and no reset it ended 0.8 m off (simulated).
                // A walk that includes the stairs is not used to learn the step length.
                if otherFloor, let anchor = lastAnchor { lastAnchor = (anchor.steps, anchor.position, true) }
                event(String(format: otherFloor ? "changed floor (height %+.1f m, %@); figurines below are out of reach"
                                                : "back on the figurines' floor (height %+.1f m, %@)",
                             (useCamera ? cameraHeightChange : altitudeChange) ?? 0, useCamera ? "camera" : "barometer"))
                if otherFloor, duetActive || audio?.ambientPlaying == true {
                    duetQueue = []; pendingHandOver = nil; audio?.fadeAmbient(to: Duet.silentDB, seconds: 1.5)
                }
                if otherFloor, state == .speaking, let current = speaking, !current.wrapped {
                    wrapUp(current)
                } else if otherFloor, state != .speaking, let partner = partnerID {
                    event("conversation with \(partner) ended: you went to another floor")
                    partnerID = nil
                }
            }
            do {
            // Build 33, arrival: you walked (4+ steps in the last 8 s), then stood still for 1.2 s with your head within
            // 35° of a figurine up to 5 m away (tracked). Position drift reached 2.5 m in test C run 4, so the Fields
            // overlap missed Aris walking up to the Guitarist (tracked 3.7 m and 25° off when Aris stood in front of
            // him); direction survives drift far better than distance. The greeting then pulls the position in.
            if distanceLog.last.map({ elapsed - $0.t >= 0.5 }) ?? true {
                distanceLog.append((elapsed, Dictionary(uniqueKeysWithValues: observations.map { ($0.id, $0.distance) })))
                distanceLog.removeAll { elapsed - $0.t > 8 }
            }
            let lastStep = tracker.stepTimes.last ?? -.infinity
            if elapsed - lastStep < 1.2 { arrivalArmed = tracker.stepTimes.filter { $0 > elapsed - 8 }.count >= 4 }
            if arrivalArmed, elapsed - lastStep >= 1.2, !onOtherFloor, state == .listening, transcript.isEmpty {
                arrivalArmed = false
                let candidates = observations.filter {
                    abs($0.azimuthDegrees) <= Self.arrivalFacingDegrees
                        && $0.distance <= (cameraFresh ? Self.cameraArrivalMaxDistance : Self.arrivalMaxDistance)
                        && (!cameraFresh || closedIn($0.id, by: 1.0, within: 6))
                        && $0.id != partnerID && !needsReapproach.contains($0.id) && $0.id != farCall?.near
                        && elapsed - (lastGreetedAt[$0.id] ?? -.infinity) > 20
                }
                if let arrived = candidates.min(by: { abs($0.azimuthDegrees) < abs($1.azimuthDegrees) }) {
                    event(String(format: "arrived at %@: stopped facing it (%.0f° off the nose, tracked %.1f m)", arrived.id, arrived.azimuthDegrees, arrived.distance))
                    engagement.engage(arrived.id)
                }
            }
            // Stopping at a figurine you are not already talking to starts a conversation with it.
            // Build 39: also an approach made while busy (pendingApproach, within 12 s and 4 m), and walking back up
            // to the figurine you were already talking to after 15 s without talking ("You have returned").
            // Build 68: the far call lasts until you go to the far figurine (nearer it than the near one) or leave the near
            // one's area (over 4 m); a few steps towards the speaker while it answers are not leaving (run 27: 1.5 m
            // ended it, and Alexander greeted Aris as back).
            if let call = farCall, let near = geometry(of: call.near)?.distance, let far = geometry(of: call.speaker)?.distance,
               far < near || near > 4 { farCall = nil }
            if let call = farCall, pendingApproach?.id == call.near { pendingApproach = nil }
            if let p = pendingApproach, elapsed - p.t > 12 { pendingApproach = nil }
            var approachable = engagement.engaged
            // Build 57: only while you still show interest in it (run 18: the Guitarist said goodbye as Aris walked off,
            // then greeted an approach made 9 s earlier, from 3.5 m away with Aris's back to it).
            if let p = pendingApproach, (geometry(of: p.id)?.distance ?? 99) <= 4,
               (engagement.interest[p.id] ?? 0) > Engagement.releaseThreshold { approachable.insert(p.id) }
            if let id = approachable.filter({ candidate in
                    let returning = candidate == partnerID && pendingApproach?.id == candidate && pendingApproach?.walking == true
                        && elapsed - partnerActivity >= 15
                    return (candidate != partnerID || returning) && !needsReapproach.contains(candidate) && candidate != farCall?.near
                })
                .max(by: { (engagement.interest[$0] ?? 0) < (engagement.interest[$1] ?? 0) }),
               !onOtherFloor, state == .listening, transcript.isEmpty, elapsed - (lastGreetedAt[id] ?? -.infinity) > 20 {
                if pendingApproach?.id == id { event("greeting an approach made \(String(format: "%.1f", elapsed - (pendingApproach?.t ?? elapsed))) s ago") }
                pendingApproach = nil
                snapPosition(toward: id, speed: speed)
                reReference(on: id, speed: speed)
                endRecognition()
                state = .greeting
                greet(id)
            }
            if let current = speaking, !current.wrapped, state == .speaking, let g = geometry(of: current.id),
               g.distance.isFinite,
               WalkAway.detected(engagedElsewhere: engagement.engaged.contains { $0 != current.id && !(farCall?.speaker == current.id && farCall?.near == $0) },
                                 altitudeChange: onOtherFloor ? 99 : 0)
                || leavingFor(from: current.id),
               // Build 77: both answering at once is not a conversation with one of them (run 30: walking towards the
               // Guitarist to hear him cut Alexander off with "Another time, my friend.").
               !(turns.indices.contains(current.turn) && turns[current.turn].both == true) {
                wrapUp(current)
            } else if state != .speaking { leavingSince = nil }
            if let partner = partnerID, state == .listening, transcript.isEmpty,
               elapsed - partnerActivity > Self.conversationTimeout {
                event("conversation with \(partner) ended after \(Int(Self.conversationTimeout)) s of silence")
                partnerID = nil
                if engagement.engaged.contains(partner) { needsReapproach.insert(partner) }
            }
            }
            if beats { beatsTick(observations: observations, speed: speed) }
        }
        if let geometry = voiceGeometry, let listener, poses.count < 12_000 {
            poses.append(RenderedPose(bodyHeadingDegrees: bodyHeadingDegrees, t: elapsed, listenerX: Double(listener.x), listenerZ: Double(listener.z),
                                      headHeadingDegrees: Double(headHeading ?? 0) * 180 / .pi,
                                      walkingHeadingDegrees: tracker.walkingHeading * 180 / .pi,
                                      voiceAzimuthDegrees: geometry.azimuth * 180 / .pi, distanceMetres: geometry.distance,
                                      airPodsAgeSeconds: now - lastHeadphoneUptime, speaking: state == .speaking || state == .greeting,
                                      steps: tracker.stepTimes.count, activeObject: activeID,
                                      objects: observations.map { ObjectPose(id: $0.id, azimuthDegrees: $0.azimuthDegrees,
                                                                             distanceMetres: $0.distance, interest: engagement.interest[$0.id] ?? 0) },
                                      altitudeMetres: altitudeChange, positionSource: cameraFresh ? "camera" : "steps"))
        }
        if now - lastHeadphoneUptime > 1.0, state != .pocketing {
            event(String(format: "AirPods motion stale for %.1f s", now - lastHeadphoneUptime))
            lastHeadphoneUptime = now - 0.5 // log at most every 0.5 s while stale
        }
        // Build 67: after an unfinished ending, the rest gets 3 s (run 26: a pause while carrying the Guitarist).
        // Build 77: after a bare name that cut a figurine off, 0.8 s (run 30: "Yes?" came 4.2 s after the name, every time).
        // Build 79: 0.4 s (build 78 check: "Yeah, amigo?" 2.0 s after the name began, about 1.3 s after it ended).
        let pause = carryText != nil && transcript == carryText ? (carryIsNameCut ? 0.4 : 3.0)
            : SpeechText.soundsUnfinished(transcript) ? Self.unfinishedPause : Self.endOfTurnPause
        if state == .listening, !transcript.isEmpty, now - lastSpeechChange >= pause {
            state = .finishing
            finishDeadline = now + 2
            speechInput?.finish()
            event("speech pause detected")
        } else if state == .finishing, let deadline = finishDeadline, now >= deadline {
            finishTurn(trigger: "finalization deadline")
        }
    }

    /// Starts a conversation with a figurine: a varied greeting with your name (the Guitarist strums first).
    private func greet(_ id: String) {
        guard let profile = object(id)?.profile else { return }
        // Build 47: walking back to Alexander mid-story, he greets you; "continue" picks the story up (it no longer
        // restarts by itself).
        let firstMeeting = lastGreetedAt[id] == nil
        let template = lastGreetedAt[id] != nil ? (line(profile.returnGreetings, key: "return." + id) ?? "Hello.")
                                                : profile.greeting(name: handover?.listenerName ?? "", avoiding: lastGreeting[id])
        lastGreeting[id] = template
        lastGreetedAt[id] = elapsed
        partnerID = id
        partnerActivity = elapsed
        event("greeting from \(id); now in conversation with \(id)")
        let intro = profile.canPlayMusic ? GuitarSynth.flourish(sampleRate: audio?.speechFormat.sampleRate ?? 22050) : nil
        var text = ObjectProfile.fill(template, name: handover?.listenerName ?? "")
        if profile.canPlayMusic, !songPlayed, firstMeeting {
            text += " " + Self.songOffer
            pendingOffer = (id, .song, elapsed)
            event("\(id) offers a song (a nod or yes plays it)")
        }
        speak(text, objectID: id, turnIndex: nil, intro: intro)
    }

    /// When a figurine greets you because you stopped at it, you are probably within about 1.5 m of it: if the tracked
    /// position says farther, pull it in to 1.5 m along the same line (build 19; corrects walking drift; logged).
    private func snapPosition(toward id: String, speed: Double) {
        guard !cameraFresh, speed < 0.2, let target = object(id), let listener else { return }
        let offset = SIMD2(Double(listener.x - target.position.x), Double(listener.z - target.position.z))
        let distance = simd_length(offset)
        guard distance > 1.5 else { return }
        let snapped = SIMD2(Double(target.position.x), Double(target.position.z)) + offset / distance * 1.5
        tracker.reposition(x: snapped.x, z: snapped.y)
        noteAnchor(before: SIMD2(Double(listener.x), Double(listener.z)), after: snapped, reason: "stopped at \(id)")
        event(String(format: "position snapped toward %@: %.2f m → 1.50 m", id, distance))
    }

    /// You left mid-answer (out of range, or stopped at the other figurine): stop with a one-line goodbye (build 20 rule).
    private func wrapUp(_ current: (turn: Int, id: String, startDistance: Double, wrapped: Bool)) {
        guard let profile = object(current.id)?.profile else { return }
        speaking = (current.turn, current.id, current.startDistance, true)
        speechID = UUID()
        replyTask?.cancel()
        renderer.cancel()
        audio?.stop()
        asideTask?.cancel(); asideTask = nil; pendingAside = nil; awaitingAside = false
        duetQueue = []; duetActive = false; pendingHandOver = nil; underTurn = nil
        if let resume = pendingResume { interrupted[resume.id] = resume.text; pendingResume = nil }
        audio?.fadeAmbient(to: Duet.silentDB, seconds: 1.5)
        if turns.indices.contains(current.turn) { turns[current.turn].replyEnd = elapsed; turns[current.turn].wrappedUp = true }
        if let reply = replySentences, reply.id == current.id, sentencesDone < reply.sentences.count {
            interrupted[current.id] = reply.sentences[sentencesDone...].joined(separator: " ")
        }
        if storyPart != nil, current.id == Duet.alexander, let rest = interrupted.removeValue(forKey: current.id) {
            storyHeld = rest; storyNext = storyPart ?? storyNext; storyPart = nil
        }
        if partnerID == current.id { partnerID = nil }
        // Build 57: an approach to the figurine you are leaving is forgotten; it greets you again only after a new one.
        if pendingApproach?.id == current.id { pendingApproach = nil }
        if engagement.engaged.contains(current.id) { needsReapproach.insert(current.id) }
        event("left \(current.id) mid-reply (at the other figurine or on another floor); wrapping up")
        speak(line(profile.wrapUps, key: "wrap." + current.id) ?? "Later, then.", objectID: current.id, turnIndex: nil)
    }

    /// When you stop and face a figurine, assume you are looking at it and correct small head-direction drift
    /// (Ear-AR-style re-reference, capped at ±15°; logged).
    private func reReference(on id: String, speed: Double) {
        guard speed < 0.2, let geometry = geometry(of: id) else { return }
        let offset = Float(geometry.azimuth)
        guard abs(offset) <= Self.maxCorrectionOnEngageDegrees * .pi / 180 else {
            event(String(format: "no re-reference on %@: offset %.0f° exceeds the cap", id, Double(offset) * 180 / .pi)); return
        }
        headingCorrection = SpatialMath.wrap(headingCorrection + offset)
        event(String(format: "head direction re-referenced on %@ by %.0f° (total correction %.0f°)", id, Double(offset) * 180 / .pi, Double(headingCorrection) * 180 / .pi))
    }

    // MARK: Listening

    private func startMicrophone() throws {
        microphone = AVAudioEngine()
        let input = microphone.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw failure("The AirPods microphone format is unavailable.") }
        // The microphone stays on for the whole conversation: it keeps the locked app running and the route stable.
        // Audio reaches speech recognition only while listening.
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            _ = self?.speechInputForTap?.append(buffer)
            self?.levelMeter.add(buffer)
        }
        microphoneHasTap = true
        microphone.prepare()
        try microphone.start()
        event("microphone running; sample rate \(format.sampleRate)")
    }

    /// Read from the audio thread.
    nonisolated(unsafe) private var speechInputForTap: LockedSpeechRequest?
    nonisolated let levelMeter = VoiceLevelMeter()

    private func stopMicrophone() {
        microphone.stop()
        if microphoneHasTap { microphone.inputNode.removeTap(onBus: 0); microphoneHasTap = false }
    }

    private func startListening() {
        guard isRunning else { return }
        endRecognition()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            stop("On-device English speech recognition is unavailable"); return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        // Build 41: bias recognition towards the figurines' names (run 7: "hello guitarist" never named him).
        request.contextualStrings = Self.namesForRecognition
        let input = LockedSpeechRequest(request)
        speechInput = input
        speechInputForTap = input
        self.recognizer = recognizer
        transcript = carryText ?? ""
        if carryText != nil { lastSpeechChange = now }
        finishDeadline = nil
        let id = UUID()
        listenID = id
        recognitionWordOffset = 0
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let message = error.map { ($0 as NSError).domain + " " + String(($0 as NSError).code) }
            Task { @MainActor in
                guard let self, self.listenID == id, self.isRunning else { return }
                self.handleRecognition(text: text, isFinal: isFinal, message: message)
            }
        }
        state = .listening
        status = "Listening. Turn to a figurine and talk, or say its name."
        event("listening")
    }

    /// Words at the start of the recognition to drop (build 44): after cutting in by name during a figurine's speech,
    /// the same recognition carries on as your turn, and its first words were the figurine's own voice.
    private var recognitionWordOffset = 0

    /// A recognition result while listening: your words so far, the end of your turn, or a recognition error.
    private func handleRecognition(text raw: String?, isFinal: Bool, message: String?) {
        var text = raw
        if let r = raw, recognitionWordOffset > 0 {
            text = r.split(separator: " ").dropFirst(recognitionWordOffset).joined(separator: " ")
        }
        if let heard = text, !heard.isEmpty, (carryText.map { $0 + " " + heard } ?? heard) != transcript {
            let full = carryText.map { $0 + " " + heard } ?? heard
            if transcript.isEmpty { beginTurn() }
            transcript = String(full.prefix(600))
            lastSpeechChange = now
        }
        if isFinal { finishTurn(trigger: "recognizer finalized") }
        else if let message {
            event("recognition ended: \(message)")
            if transcript.isEmpty { restartListeningSoon() } else { finishTurn(trigger: "recognition error") }
        }
    }

    // MARK: Cutting in (build 39)

    /// Your own voice is far louder at the AirPods microphone than any of the figurine's sound leaking in (run 6:
    /// −29 to −40 dBFS at the loud end); a cut-in word only counts above this.
    static let bargeInLevelDBFS = -42.0
    /// Build 64: a name cutting in counts from −50 dBFS. Test C run 24: "Alexander" said quietly came in twice at −46 and
    /// was ignored; the figurine's own sound heard as a cut-in in runs 14–23 was −54 to −70 (once −45, run 18).
    static let nameCutInLevelDBFS = -75.0
    // Build 68: -75 (was -50). In runs 24-27 every name read as quiet (-46 to -70 dBFS) was Aris's own first try, said
    // again a second or two later and accepted; the microphone level while a figurine speaks is not a reliable test.
    // What keeps the figurine's own voice out is that a name it is saying itself never counts (nameCutIn).
    static let namesForRecognition = ["Alexander", "Guitarist", "guitar", "play", "continue", "wait", "stop"]

    /// While a figurine speaks, recognition runs too, only to catch "wait", "stop", "hold on" or "interrupt" at the
    /// start of what you say (Aris, run 6: "I should be able to say interrupt so I can get some control").
    private func startBargeInWatch() {
        guard isRunning else { return }
        carryText = nil
        endRecognition()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        let input = LockedSpeechRequest(request)
        speechInput = input
        speechInputForTap = input
        self.recognizer = recognizer
        levelMeter.reset()
        let id = UUID()
        listenID = id
        recognitionWordOffset = 0
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isFinal = result?.isFinal == true
            let ended = isFinal || error != nil
            let wordTimes = result?.bestTranscription.segments.map { (word: $0.substring.lowercased().filter(\.isLetter), start: $0.timestamp, length: $0.duration) } ?? []
            let message = error.map { ($0 as NSError).domain + " " + String(($0 as NSError).code) }
            Task { @MainActor in
                guard let self, self.listenID == id, self.isRunning else { return }
                // Build 44: after a cut-in by name, this recognition is your turn.
                if self.state == .listening || self.state == .finishing {
                    self.handleRecognition(text: text, isFinal: isFinal, message: message); return
                }
                guard self.state == .speaking || self.state == .greeting else { return }
                if SpeechText.isBargeIn(text) {
                    let level = self.levelMeter.recentP90() ?? -100
                    if level >= Self.bargeInLevelDBFS { self.bargeIn(level: level); return }
                    self.event(String(format: "cut-in word heard but quiet (%.0f dBFS); ignored as the figurine's own sound", level))
                }
                // Build 44: naming a figurine while one speaks ("Guitarist, I'm here", "Alexander, wait") is heard:
                // the speaker stops and what you are saying becomes your turn. A name the speaker is saying itself
                // does not count (its own voice reaches the AirPods microphone).
                if let named = self.nameCutIn(in: text) {
                    // Build 65: over 2.5 s (was 1.5 s): the name can be reported a second after it was said.
                    // Build 67: while the name itself was said, from the recogniser's word timing (runs 24–26: two
                    // quiet readings, down to -69 dBFS, before a loud one; the level was read after the word). The 4 s
                    // window, loud end, if the timing is missing.
                    let spoken = wordTimes.last(where: { w in self.objects.contains { $0.profile.addressWords.contains(w.word) } && w.length > 0 })
                    let level = spoken.flatMap { self.levelMeter.p90(from: $0.start, to: $0.start + $0.length) }
                        ?? self.levelMeter.recentP90(frames: 190) ?? -100
                    if level >= Self.nameCutInLevelDBFS { self.cutInByName(named.id, heard: text, from: named.wordIndex, level: level); return }
                    self.event(String(format: "a name was heard but quiet (%.0f dBFS; heard \"%@\"); ignored as the figurine's own sound", level, String(text.suffix(60))))
                }
                // Build 46: talking over a figurine (three or more of your own words, loud enough) cuts in too.
                if let from = SpeechText.ownSpeech(heard: text, figurineSaying: self.currentSpokenText) {
                    let level = self.levelMeter.recentP90() ?? -100
                    if level >= Self.bargeInLevelDBFS { self.cutIn(heard: text, from: from, level: level); return }
                }
                if ended {
                    // Recognition ends after a silence; keep watching while the figurine still speaks.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        guard let self, self.listenID == id, self.isRunning, self.state == .speaking || self.state == .greeting else { return }
                        self.startBargeInWatch()
                    }
                }
            }
        }
    }

    /// You cut in: the figurine stops at once, keeps what it had left (say "continue" for it), and listens.
    private func bargeIn(level: Double) {
        let who = activeID
        event(String(format: "cut in: you said a cut-in word (%.0f dBFS); %@ stops and listens", level, who))
        silenceSpeaker()
        partnerID = who; partnerActivity = elapsed
        startListening()
    }

    /// Build 44: a figurine's name in what you say while one speaks, if the speaker is not saying that name itself.
    /// Returns the figurine and the index of the word where your words start (up to two words before the name, for
    /// "hello Guitarist" or "hey there Alexander").
    private func nameCutIn(in text: String) -> (id: String, wordIndex: Int)? {
        let words = text.lowercased().split(separator: " ").map { String($0.filter { $0.isLetter }) }
        let spoken = Set(currentSpokenText.lowercased().split { !$0.isLetter }.map(String.init))
        for (i, word) in words.enumerated() {
            guard let profile = objects.map(\.profile).first(where: { $0.addressWords.contains(word) }) else { continue }
            if spoken.contains(word) { continue }
            let greetingWords: Set<String> = ["hi", "hello", "hey", "hola", "there", "oh", "yo", "excuse", "me"]
            var start = i
            while start > 0, i - start < 2, greetingWords.contains(words[start - 1]) { start -= 1 }
            return (profile.id, start)
        }
        return nil
    }

    /// Build 44: you named a figurine while one was speaking. The speaker stops (keeping what it had left), and the
    /// recognition carries on as your turn, starting at your words; the turn then goes to the one you named.
    private func cutInByName(_ id: String, heard text: String, from wordIndex: Int, level: Double) {
        let who = activeID
        event(String(format: "cut in by name: you named %@ while %@ spoke (%.0f dBFS); %@ stops and you are heard", id, who, level, who))
        silenceSpeaker()
        if partnerID != nil { partnerActivity = elapsed }
        recognitionWordOffset = wordIndex
        turnFromNameCutIn = true
        state = .listening
        status = "Listening."
        let words = text.split(separator: " ").dropFirst(wordIndex).joined(separator: " ")
        beginTurn()
        transcript = String(words.prefix(600))
        lastSpeechChange = now
    }

    /// Build 46: you talked over the speaker. It stops (keeping what it had left) and what you are saying is your turn.
    private func cutIn(heard text: String, from wordIndex: Int, level: Double) {
        let who = activeID
        event(String(format: "cut in: you talked over %@ (%.0f dBFS); %@ stops and you are heard", who, level, who))
        silenceSpeaker()
        partnerID = who; partnerActivity = elapsed
        recognitionWordOffset = wordIndex
        state = .listening
        status = "Listening."
        beginTurn()
        transcript = String(text.split(separator: " ").dropFirst(wordIndex).joined(separator: " ").prefix(600))
        lastSpeechChange = now
    }

    /// Stops whoever is speaking, keeping what it had left to say (story parts are held for later).
    private func silenceSpeaker() {
        let who = activeID
        if let current = speaking, let reply = replySentences, reply.id == current.id, sentencesDone < reply.sentences.count {
            interrupted[current.id] = reply.sentences[sentencesDone...].joined(separator: " ")
        } else if let resume = pendingResume {
            interrupted[resume.id] = resume.text
        }
        if let current = speaking, turns.indices.contains(current.turn) { turns[current.turn].bargedIn = true; turns[current.turn].replyEnd = elapsed }
        speechID = UUID()
        replyTask?.cancel()
        renderer.cancel()
        audio?.stop()
        audio?.fadeAmbient(to: Duet.silentDB, seconds: 0.5)
        asideTask?.cancel(); asideTask = nil; pendingAside = nil; awaitingAside = false
        duetQueue = []; duetActive = false; pendingHandOver = nil; pendingResume = nil; underTurn = nil
        speaking = nil
        if ending { ending = false }
        if storyPart != nil, who == Duet.alexander, let rest = interrupted[who] {
            storyHeld = rest; storyNext = storyPart ?? storyNext; storyPart = nil
            interrupted[who] = nil
            event("story held: you cut in")
        }
        lastVoiceEnd = elapsed
    }

    private func restartListeningSoon() {
        let id = runID
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, self.runID == id, self.isRunning, self.state == .listening else { return }
            self.startListening()
        }
    }

    private func endRecognition() {
        speechInputForTap = nil
        speechInput?.finish(); speechInput = nil
        recognition?.cancel(); recognition = nil
        recognizer = nil
    }

    private func beginTurn() {
        levelMeter.reset()
        interestAtTurnStart = engagement.interest
        if partnerID != nil { partnerActivity = elapsed }
        let azimuth = (voiceGeometry?.azimuth ?? .nan) * 180 / .pi
        let label = azimuth.isNaN ? "unknown" : (abs(azimuth) <= Self.facingThresholdDegrees ? "facing" : "looking away")
        pendingTurn = AddressTurn(speechStart: elapsed, speechEnd: elapsed, words: 0, mentionsName: false,
                                  voiceAzimuthAtSpeechStartDegrees: azimuth, label: label)
        event(String(format: "speech started; voice %.0f° from the nose (%@)", azimuth, label))
        idleGuitarOn = false
        if audio?.ambientPlaying == true { audio?.fadeAmbient(to: Duet.silentDB, seconds: 1); event("guitar fades out: you are speaking") }
        // Build 28: prepare both figurines' model sessions while you are still talking (build 31: both, not just the likely one), to start the reply sooner.
        conversation?.prewarm(objects.map(\.profile))
    }

    private func finishTurn(trigger: String) {
        guard state == .listening || state == .finishing else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        endRecognition()
        lastVoiceEnd = elapsed
        guard !text.isEmpty, var turn = pendingTurn, let conversation else { carryText = nil; startListening(); return }
        let praise = SpeechText.isNameWithPraise(text, profiles: objects.map(\.profile))
        // Build 73: a bare name that cut a figurine off is usually followed by the question (test C run 29: "Alexander" …
        // "where is the Guitarist?" was lost under his "Yes?"). Stopping is the acknowledgement; wait 3 s for the rest.
        let nameCut = turnFromNameCutIn && SpeechText.isNameOnly(text, profiles: objects.map(\.profile))
        if carryText == nil, trigger != "recognition error", SpeechText.soundsUnfinished(text) || praise || nameCut {
            carryText = text; carryIsNameCut = nameCut
            event(nameCut ? "you cut in with the name (\(text)): listening for the rest"
                  : praise ? "a name with praise only (\(text)): listening for the rest"
                         : "your words end unfinished (\(text.split(whereSeparator: \.isWhitespace).last ?? "")): listening for the rest")
            startListening()
            return
        }
        carryText = nil
        pendingTurn = nil
        if let offer = pendingOffer {
            pendingOffer = nil
            if elapsed - offer.at <= Self.offerAnswerSeconds, let yes = SpeechText.yesOrNo(text) {
                answerOffer(offer, yes: yes, text: text, turn: turn, trigger: trigger)
                return
            }
        }
        // Build 65: the name said first wins when both are heard ("Guitarist, what do you think of Alexander?").
        let leadingName = SpeechText.leadingName(text, profiles: objects.map(\.profile))
        let heardName = leadingName ?? SpeechText.namedObject(in: text, profiles: objects.map(\.profile))
        if heardName == nil, SpeechText.isFragment(text, profiles: objects.map(\.profile)) {
            event("speech ended (\(trigger)); \(text.split(whereSeparator: \.isWhitespace).count) word(s), a fragment with no name or question (\"\(text)\"): not answered")
            lastVoiceEnd = elapsed
            startListening()
            return
        }
        let afterCutIn = turnFromNameCutIn; turnFromNameCutIn = false
        if !SpeechText.isRelocation(text), SpeechText.isStopCommand(text, profiles: objects.map(\.profile))
            || afterCutIn && SpeechText.isShortInterruption(text, profiles: objects.map(\.profile)) {
            event("you asked for quiet (\(text.split(whereSeparator: \.isWhitespace).count) words): no answer, listening")
            lastVoiceEnd = elapsed
            startListening()
            return
        }
        askedSinceStory = true
        var choice: (id: String, reason: String)?
        if let partner = partnerID {
            // Build 41: in run 7 Aris stood at the Guitarist and Alexander, still the partner, kept answering. If the
            // partner is far (over 4.5 m tracked) and the other figurine is close (under 2.5 m) or faced, the other answers.
            if let other = objects.first(where: { $0.profile.id != partner }), let pg = geometry(of: partner), let og = geometry(of: other.profile.id),
               pg.distance > 4.5, og.distance < 2.5 || abs(og.azimuth * 180 / .pi) <= 30 {
                choice = (other.profile.id, "nearer than your partner")
            } else {
                choice = (partner, "in conversation")
            }
        }
        else { choice = Engagement.addressee(named: nil, interest: interestAtTurnStart) }
        // Build 52: a name addresses its figurine only if said to it and it is near, faced or nearer than the one you
        // are with (Engagement.nameAddresses); otherwise it is a mention, and the one you are with answers.
        var named: String?
        var relayTo: ObjectProfile?
        farCall = nil
        if let heard = heardName, let heardProfile = object(heard)?.profile {
            let g = geometry(of: heard)
            let passing = SpeechText.namesInPassing(text, profile: heardProfile)
            if Engagement.nameAddresses(named: heard, inPassing: passing, context: choice?.id, distance: g?.distance ?? 0,
                                        azimuthDegrees: (g?.azimuth ?? 0) * 180 / .pi,
                                        contextDistance: choice.flatMap { geometry(of: $0.id)?.distance },
                                        calledFirst: heard == leadingName && !SpeechText.isNameOnly(text, profiles: objects.map(\.profile))) {
                if let near = choice?.id, near != heard, let nearDistance = geometry(of: near)?.distance,
                   (g?.distance ?? 0) > nearDistance, let l = listener {
                    farCall = (heard, near, SIMD2(l.x, l.z))
                    event(String(format: "you called %@ from beside %@ (%.1f m against %.1f m): you stay with %@", heard, near, g?.distance ?? .nan, nearDistance, near))
                }
                named = heard; choice = (heard, "named")
            } else if let context = choice {
                event(String(format: "%@ named %@ (%.1f m, %.0f° off your nose): heard by %@", heard,
                             passing ? "in passing" : "but not near or faced", g?.distance ?? .nan, abs((g?.azimuth ?? .nan) * 180 / .pi), context.id))
                if SpeechText.isNameOnly(text, profiles: objects.map(\.profile)) {
                    event("only the name of \(heard), who is not near or faced: not answered")
                    lastVoiceEnd = elapsed
                    startListening()
                    return
                }
                choice = (context.id, context.reason + "; \(heard) named in passing")
                if SpeechText.asksToSpeakTo(heardProfile, in: text) { relayTo = heardProfile }
            }
        }
        if let choice { partnerID = choice.id; partnerActivity = elapsed; needsReapproach.remove(choice.id) }
        turn = AddressTurn(speechStart: turn.speechStart, speechEnd: elapsed,
                           words: text.split(whereSeparator: \.isWhitespace).count,
                           mentionsName: heardName != nil,
                           voiceAzimuthAtSpeechStartDegrees: turn.voiceAzimuthAtSpeechStartDegrees, label: turn.label,
                           addressee: choice?.id, addresseeReason: choice?.reason ?? "nobody faced or named",
                           interestAtStart: interestAtTurnStart)
        turn.heard = text
        if let level = levelMeter.summary() { turn.speechLevelP90DBFS = level.p90; turn.speechLevelMedianDBFS = level.median }
        if let choice, let g = geometry(of: choice.id), g.distance.isFinite { turn.addresseeDistanceMetres = g.distance }
        event(String(format: "your voice level %.1f dBFS (90th pct) at %.2f m from the addressee",
                     turn.speechLevelP90DBFS ?? .nan, turn.addresseeDistanceMetres ?? .nan))
        event("speech ended (\(trigger)); \(turn.words) words; addressee: \(choice.map { "\($0.id) (\($0.reason))" } ?? "none, staying quiet")")
        turns.append(turn)
        guard let choice, let target = object(choice.id) else { startListening(); return }
        let index = turns.count - 1
        // Build 62: a named figurine is the one moved, even far from its old place (you are carrying it).
        if SpeechText.isRelocation(text) {
            let moved = heardName ?? choice.id
            partnerID = moved; partnerActivity = elapsed
            relocate(moved, turnIndex: index); return
        }
        if relayTo == nil, SpeechText.isFarewell(text) { sayFarewell(choice.id, turnIndex: index); return }
        // Build 74: "Both of you, …": both answer at once, each from his own place.
        if relayTo == nil, !onOtherFloor, SpeechText.addressesBoth(text, profiles: objects.map(\.profile)),
           geometry(of: Duet.alexander) != nil, geometry(of: Duet.guitarist) != nil {   // build 76: no distance limit (run 29 ended 7.5 m from the Guitarist)
            answerBoth(text, turnIndex: index)
            return
        }
        let aboutOther = relayTo == nil ? objects.first(where: { $0.profile.id != choice.id && SpeechText.asksAbout($0.profile, in: text) })?.profile : nil
        if let aboutOther { event("a question about \(aboutOther.id): \(choice.id) answers about him, not about himself") }
        // Build 53: "Where is Alexander?" to the Guitarist: he says where from where you stand now, then Alexander calls
        // out from his place, so you hear it.
        if let other = objects.first(where: { $0.profile.id != choice.id }), !onOtherFloor,
           SpeechText.asksWhereIs(other.profile, in: text), let g = geometry(of: other.profile.id) {
            let headAzimuth = g.azimuth * 180 / .pi
            let body = bodyAzimuth(of: other.profile.id).map { $0 * 180 / .pi }
            let azimuth = body ?? headAzimuth
            let place = Duet.whereIs(azimuthDegrees: azimuth), far = Duet.howFar(metres: g.distance)
            turns[index].scripted = "where is"
            event(String(format: "where is %@: %@ says %@, %@ (%.0f° off your %@; head %.0f°; %.1f m)", other.profile.id, choice.id, place, far,
                         azimuth, body != nil ? "body" : "nose (camera not tracking)", headAzimuth, g.distance))
            let template = line(Duet.whereLines(from: choice.id), key: "where." + choice.id) ?? "He is {where}, {far}."
            let answer = template.replacingOccurrences(of: "{where}", with: place).replacingOccurrences(of: "{far}", with: far)
            overheard("The visitor asked \(target.profile.name) where \(other.profile.name) is. \(LocalConversation.capitalised(target.profile.name)) said: \"\(answer)\"", by: choice.id)
            asideTask?.cancel(); asideTask = nil
            pendingAside = (other.profile.id, line(other.profile.hereLines, key: "here." + other.profile.id) ?? "Here.")
            speak(answer, objectID: choice.id, turnIndex: index)
            return
        }
        if SpeechText.asksIdentity(text) {
            turns[index].scripted = "identity"
            event("identity question: \(choice.id) answers with a scripted line")
            var who = line(target.profile.identityLines, key: "who." + choice.id) ?? ""
            overheard("The visitor asked \(target.profile.name) who they are. \(LocalConversation.capitalised(target.profile.name)) said: \"\(who)\"", by: choice.id)
            if choice.id == Duet.alexander, beats, storyNext == 0, storyHeld == nil, storyPart == nil {
                who += " " + Self.storyOffer
                pendingOffer = (Duet.alexander, .story, elapsed)
                event("alexander offers his story (a nod or yes tells it)")
            }
            speak(who, objectID: choice.id, turnIndex: index)
            return
        }
        // Build 63: a reply cut short after the story was held is the one "continue" means, story or not.
        let replyIsNewer = interrupted[choice.id] != nil && (interruptedAt[choice.id] ?? -.infinity) >= storyHeldAt
        if beats, choice.id == Duet.alexander, SpeechText.wantsToContinue(text), !replyIsNewer,
           storyHeld != nil || (storyNext > 0 && storyNext < SceneBeats.storyParts.count) {
            turns[index].resumed = true
            event("you asked alexander to go on with his story")
            tellStory(lead: line(SceneBeats.afterQuestionLeads, key: "story.after"))
            return
        }
        // Build 44: asking Alexander for a story, or about his horse, gets the Bucephalus story in its short parts.
        if beats, choice.id == Duet.alexander, SpeechText.asksForHorseStory(text), !(replyIsNewer && SpeechText.wantsToContinue(text)),
           storyNext < SceneBeats.storyParts.count {
            event("you asked alexander for his story")
            tellStory(lead: storyHeld != nil || storyNext > 0 ? line(SceneBeats.afterQuestionLeads, key: "story.after") : nil)
            return
        }
        if SpeechText.wantsToContinue(text), let remaining = interrupted.removeValue(forKey: choice.id) {
            turns[index].resumed = true
            event("resuming \(choice.id)'s interrupted reply")
            let lead = target.profile.canPlayMusic ? ["Okay, where was I? Right.", "So, as I was saying."]
                                                   : ["Where was I? Ah, yes.", "As I was saying."]
            speak((line(lead, key: "resume." + choice.id) ?? "") + " " + remaining, objectID: choice.id, turnIndex: index)
            return
        }
        // Build 47: only the name (or a greeting) to a figurine you are already with: a short "Yes?", no model reply.
        if named != nil, SpeechText.isNameOnly(text, profiles: objects.map(\.profile)),
           partnerID == choice.id || lastGreetedAt[choice.id].map({ elapsed - $0 < 180 }) == true {
            turns[index].scripted = "attention"
            anchorAtGreeting(choice.id, turnIndex: index)
            event("you called \(choice.id) by name: a short answer")
            speak(ObjectProfile.fill(line(target.profile.attentionLines, key: "attention." + choice.id) ?? "Yes?", name: handover?.listenerName ?? ""),
                  objectID: choice.id, turnIndex: index)
            return
        }
        if named != nil, SpeechText.isGreeting(text) || SpeechText.isNameOnly(text, profiles: objects.map(\.profile)) {
            if SpeechText.isNameOnly(text, profiles: objects.map(\.profile)) { greetBack(choice.id, turnIndex: index); return }
            // Build 37: "Hello Alexander, what's your name?" re-anchors the position but still gets a real answer.
            anchorAtGreeting(choice.id, turnIndex: index)
            event("greeting with a question: answering the question")
        }
        if let other = objects.first(where: { $0.profile.id != choice.id }), !onOtherFloor,
           let g = geometry(of: other.profile.id), g.distance <= 7,
           (choice.id == Duet.alexander && other.profile.id == Duet.guitarist && Duet.belongsToGuitarist(text))
            || (choice.id == Duet.guitarist && other.profile.id == Duet.alexander && Duet.belongsToAlexander(text)) {
            handOver(from: choice.id, to: other.profile.id, text: text, turn: index)
            return
        }
        if target.profile.canPlayMusic, SpeechText.asksForMusic(text) {
            // Build 28: a song request needs no model (in run 2 "play me something" got no answer at all).
            turns[index].song = "song request"
            songPlayed = true
            event("song request: \(choice.id) plays without a model call")
            overheard("The visitor asked \(target.profile.name) to play. \(LocalConversation.capitalised(target.profile.name)) played a short original flamenco piece on the guitar.", by: choice.id)
            speak(line(target.profile.songIntros, key: "song") ?? "Listen.", objectID: choice.id, turnIndex: index, withSong: true)
            return
        }
        state = .thinking
        status = "\(Self.profileName(choice.id)) is thinking…"
        let id = runID
        replyTask = Task { [weak self] in
            guard let self else { return }
            do {
                var reply = try await conversation.answer(text, as: target.profile, speakTo: relayTo, about: aboutOther)
                guard self.runID == id, self.isRunning else { return }
                let keyword = target.profile.canPlayMusic && SpeechText.asksForMusic(text)
                let song = reply.playSong ? "tool call" : (keyword ? "keyword fallback" : nil)
                self.turns[index].song = song
                // Build 39: run 6, the Guitarist answered in Spanish. Ask once more for English, else a fallback line.
                if SpeechText.looksSpanish(reply.text) {
                    self.turns[index].spanishRetried = true
                    self.event("reply was in Spanish; asking again in English")
                    if let again = try? await conversation.answer(text + " (Please answer in English.)", as: target.profile, allowTools: false),
                       !SpeechText.looksSpanish(again.text) {
                        reply = (again.text, reply.playSong)
                    } else {
                        reply = (self.line(target.profile.fallbackLines, key: "fallback." + choice.id) ?? "Say that again?", reply.playSong)
                    }
                    guard self.runID == id, self.isRunning else { return }
                }
                // Build 37: a question back to the visitor at most about one reply in four.
                var spoken = reply.text
                // Build 48: an answer that opens by introducing the speaker drops that opening (run 12: more than half
                // of the answers began "I am Alexander..." although the persona forbids it).
                let trimmedIntro = SpeechText.droppingSelfIntroduction(spoken, profile: target.profile)
                if trimmedIntro != spoken { spoken = trimmedIntro; self.event("self-introduction dropped from the reply") }
                // Build 44: at most seven sentences, whatever the model wrote (run 9: a 56 s answer).
                // Build 57: four for an answer about the other figurine or a message to him (run 18: 24 s about the Guitarist).
                let cap = aboutOther != nil || relayTo != nil ? 4 : 7
                let parts = SpeechText.sentences(of: spoken)
                if parts.count > cap { spoken = parts.prefix(cap).joined(separator: " "); self.event("reply cut to \(cap) of \(parts.count) sentences") }
                if spoken.trimmingCharacters(in: .whitespaces).hasSuffix("?") {
                    if index - self.lastQuestionBackTurn >= 4 { self.lastQuestionBackTurn = index }
                    else {
                        spoken = SpeechText.droppingClosingQuestion(spoken)
                        if spoken != reply.text { self.turns[index].droppedQuestion = true; self.event("closing question dropped") }
                    }
                }
                self.prepareAside(after: index, partner: target.profile, question: text, answer: spoken)
                self.speak(spoken, objectID: choice.id, turnIndex: index, withSong: song != nil)
                self.maybePlayUnder(replyBy: choice.id, turn: index)
            } catch {
                guard self.runID == id, self.isRunning, !(error is CancellationError) else { return }
                let ns = error as NSError
                self.turns[index].error = "model: \(ns.domain) \(ns.code): \(error.localizedDescription.prefix(120))"
                self.event("reply failed: \(ns.domain) \(ns.code); retrying once without tools")
                // Build 28: one retry in a fresh session without tools, then an in-character line instead of silence.
                // Test C run 2: Apple's on-device model answered "Client rate limit exceeded" (ModelManagerError 1043)
                // while the app ran in the background with the phone locked in the pocket; retrying at once only adds
                // to the limit, so a rate-limit error goes straight to the fallback line (build 29).
                let rateLimited = ns.domain.contains("ModelManager") && ns.code == 1043
                try? await Task.sleep(for: .milliseconds(400))
                guard self.runID == id, self.isRunning else { return }
                if !rateLimited, let retry = try? await conversation.answer(text, as: target.profile, allowTools: false,
                                                                          speakTo: relayTo, about: aboutOther),
                   self.runID == id, self.isRunning {
                    self.turns[index].retried = true
                    self.event("retry succeeded")
                    // Build 57: the retry gets the same trimming as a first answer (run 18: a retried answer about the
                    // Guitarist kept its self-introduction and ran 24 s) and can still get a comeback.
                    var spoken = SpeechText.droppingSelfIntroduction(retry.text, profile: target.profile)
                    let cap = aboutOther != nil || relayTo != nil ? 4 : 7
                    let parts = SpeechText.sentences(of: spoken)
                    if parts.count > cap { spoken = parts.prefix(cap).joined(separator: " "); self.event("reply cut to \(cap) of \(parts.count) sentences") }
                    self.prepareAside(after: index, partner: target.profile, question: text, answer: spoken)
                    self.speak(spoken, objectID: choice.id, turnIndex: index)
                    return
                }
                guard self.runID == id, self.isRunning else { return }
                self.turns[index].retried = true
                self.event("retry failed too; fallback line")
                self.speak(self.line(target.profile.fallbackLines, key: "fallback." + choice.id) ?? "Say that again?", objectID: choice.id, turnIndex: index)
            }
        }
    }

    /// Build 74: both figurines answer one question at the same moment. Both replies are written together; the
    /// Guitarist's is rendered whole and starts 0.3 s after Alexander's first sentence, on the second spatial player at
    /// his place (the same loudness law as the main voice). Each remembers what it said, so later each knows the other's
    /// answer. Listening resumes when both have finished.
    private var pendingBothVoice: (turn: Int, text: String, buffer: AVAudioPCMBuffer)?
    private var bothVoiceEndsAt: Double?
    static let bothStaggerSeconds = 0.3

    private func answerBoth(_ text: String, turnIndex index: Int) {
        guard let conversation, let audio, let alex = object(Duet.alexander), let gtr = object(Duet.guitarist) else { startListening(); return }
        turns[index].both = true
        turns[index].duet = "both answered at once"
        event("a question for both: they answer at once, each from his place")
        state = .thinking
        status = "Both are thinking…"
        let id = runID
        replyTask = Task { [weak self] in
            guard let self else { return }
            let ta = Task { try await conversation.answer(text, as: alex.profile, together: gtr.profile) }
            let tg = Task { try await conversation.answer(text, as: gtr.profile, together: alex.profile) }
            let ra = try? await ta.value, rg = try? await tg.value
            guard self.runID == id, self.isRunning else { return }
            @MainActor func tidy(_ reply: String?, _ who: PocketObject) -> String {
                guard let reply, !SpeechText.looksSpanish(reply) else {
                    self.event("\(who.profile.id)'s answer for both failed; fallback line")
                    return self.line(who.profile.fallbackLines, key: "fallback." + who.profile.id) ?? "Hm."
                }
                var spoken = SpeechText.droppingClosingQuestion(SpeechText.droppingSelfIntroduction(reply, profile: who.profile))
                let parts = SpeechText.sentences(of: spoken)
                if parts.count > 3 { spoken = parts.prefix(3).joined(separator: " ") }
                return spoken
            }
            let alexText = tidy(ra?.text, alex), gtrText = SpeechText.spokenNumerals(tidy(rg?.text, gtr))
            do {
                var chunks: [AVAudioPCMBuffer] = []
                // Build 80: with ElevenLabs, his whole answer in one request (sentence by sentence cost a round trip
                // each, before Alexander could start); on any failure, the sentence-by-sentence path below.
                if CloudVoice.usable, CloudVoice.voiceID(for: Duet.guitarist) != nil,
                   let whole = try? await CloudVoice.render(gtrText, objectID: Duet.guitarist, format: audio.speechFormat) {
                    chunks = [whole]
                    self.voiceEngineUsed = "ElevenLabs (\(CloudVoice.lastNote), one request)"
                }
                for sentence in chunks.isEmpty ? SpeechText.sentences(of: gtrText) : [] {
                    chunks.append(try await self.renderer.render(sentence, voiceID: gtr.voiceID, format: audio.speechFormat,
                                                                 pitch: gtr.profile.voice.pitch, rate: gtr.profile.voice.rate,
                                                                 preferred: self.preferredVoice(sentence, target: gtr, format: audio.speechFormat)))
                }
                let buffer = try SpeechBufferRenderer.combine(chunks, format: audio.speechFormat)
                guard self.runID == id, self.isRunning else { return }
                self.event("the guitarist's answer for both is ready (\(String(format: "%.1f", Double(buffer.frameLength) / buffer.format.sampleRate)) s; engine: \(chunks.count == 1 && self.voiceEngineUsed.hasSuffix("one request)") ? self.voiceEngineUsed : self.renderer.lastEngine == "built-in" ? self.voiceEngineUsed : self.renderer.lastEngine))")
                self.pendingBothVoice = (index, gtrText, buffer)
            } catch {
                guard self.runID == id, self.isRunning else { return }
                self.event("the guitarist's voice for both failed: \((error as NSError).domain) \((error as NSError).code); alexander answers alone")
            }
            self.speak(alexText, objectID: Duet.alexander, turnIndex: index)
        }
    }

    /// Starts the Guitarist's half of an answer for both, once Alexander's voice has started.
    private func startBothVoice(turn: Int?) {
        guard let turn, let pending = pendingBothVoice, pending.turn == turn, let audio else { return }
        pendingBothVoice = nil
        let id = runID
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.bothStaggerSeconds))
            guard let self, self.runID == id, self.isRunning else { return }
            audio.playAmbient(pending.buffer, levelDB: 0, fadeSeconds: 0.1, voice: true)
            self.replyCounter += 1
            let n = self.logLine(Duet.guitarist, kind: "sentence", text: pending.text, buffer: pending.buffer, reply: self.replyCounter, part: 1)
            let seconds = Double(pending.buffer.frameLength) / pending.buffer.format.sampleRate
            self.bothVoiceEndsAt = self.elapsed + seconds
            self.updateGeometry()
            if let g = self.geometry(of: Duet.guitarist) {
                self.event(String(format: "the guitarist answers at the same time from his table (%.0f°, %.1f m)", g.azimuth * 180 / .pi, g.distance))
            }
            try? await Task.sleep(for: .seconds(seconds + 0.1))
            guard self.runID == id else { return }
            self.lineEnded(n)
        }
    }

    /// "Alexander, I'm putting you here": the figurine now stands 0.45 m ahead of you, at the same height relative to
    /// your head as before (build 19). Only as accurate as the tracked position and head direction.
    /// Build 83: run 31, "Alexander, I am moving you here" was said while carrying him and he was placed 2.3 m short,
    /// where Aris was mid-walk. A move said while walking (over 0.35 m/s) waits until you stand still for 0.8 s (at
    /// most 20 s), then puts the figurine 0.45 m ahead of you there.
    private var pendingRelocation: (id: String, turn: Int, since: Double, stillSince: Double?)?
    private var lastSpeed = 0.0

    private func relocate(_ id: String, turnIndex: Int, deferred: Bool = false) {
        if !deferred, lastSpeed > 0.35 {
            pendingRelocation = (id, turnIndex, elapsed, nil)
            endRecognition()
            state = .thinking
            event(String(format: "you said the move while walking (%.2f m/s): %@ is placed where you stop", lastSpeed, id))
            return
        }
        guard let k = objects.firstIndex(where: { $0.profile.id == id }), let listener, let heading = headHeading, let handover else {
            event("asked to move \(id), but the position or head direction is unknown: not moved"); startListening(); return
        }
        let ahead = SpatialMath.forward(heading: heading, pitch: 0)
        let height = objects[k].position.y - handover.listener.y
        let position = SIMD3(listener.x + ahead.x * 0.45, listener.y + height, listener.z + ahead.z * 0.45)
        event(String(format: "relocated %@ from (%.2f, %.2f, %.2f) to (%.2f, %.2f, %.2f)", id,
                     objects[k].position.x, objects[k].position.y, objects[k].position.z, position.x, position.y, position.z))
        objects[k].position = position
        relocations[id] = position
        turns[turnIndex].relocated = id
        let profile = objects[k].profile
        speak(line(profile.relocationLines, key: "move." + id) ?? "Here, then.", objectID: id, turnIndex: turnIndex)
    }

    /// You said goodbye (build 22): the figurine says goodbye back and the conversation ends. It greets you again only
    /// after you have turned or walked away and come back (or you speak to it again).
    private func sayFarewell(_ id: String, turnIndex: Int) {
        guard let profile = object(id)?.profile else { startListening(); return }
        turns[turnIndex].farewell = true
        if beats, objects.count > 1 { beginGoodbye("you said goodbye to \(id)", to: id); return }
        if partnerID == id { partnerID = nil }
        if engagement.engaged.contains(id) { needsReapproach.insert(id) }
        event("you said goodbye to \(id); conversation ended")
        speak(line(profile.farewells, key: "bye." + id) ?? "Goodbye.", objectID: id, turnIndex: turnIndex)
    }

    /// Which engine actually spoke the last part (build 24): ElevenLabs with its round-trip time, or the built-in voice.
    private var voiceEngineUsed = "built-in"

    /// The voice tried before the system voice: ElevenLabs if chosen and a key is saved (falling back to the built-in
    /// voice on any failure), otherwise the built-in voice; nil when the system voice is chosen.
    private func preferredVoice(_ text: String, target: PocketObject, format: AVAudioFormat) -> (() async throws -> AVAudioPCMBuffer)? {
        let id = target.profile.id, style = target.profile.voice
        // Build 81: with ElevenLabs chosen there is no fallback to another voice (Aris: the take goes on the website,
        // so every line must be the designed voice). A slow or failed request is retried; if ElevenLabs refuses or
        // every try fails, the line is not spoken (the renderer passes the error on instead of using the system voice).
        if CloudVoice.engine == "eleven", CloudVoice.hasKey, CloudVoice.voiceID(for: id) != nil {
            return { [weak self] in
                var lastError: Error = NSError(domain: "CloudVoice", code: 0)
                for attempt in 1...4 {
                    do {
                        let buffer = try await CloudVoice.render(text, objectID: id, format: format)
                        self?.voiceEngineUsed = "ElevenLabs (\(CloudVoice.lastNote)\(attempt > 1 ? ", try \(attempt)" : ""))"
                        return buffer
                    } catch {
                        if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                        lastError = error
                        let ns = error as NSError
                        self?.event("ElevenLabs try \(attempt) failed (\(ns.domain) \(ns.code)\(CloudVoice.refusedDetail.isEmpty ? "" : " " + CloudVoice.refusedDetail)) for \(id)")
                        if CloudVoice.refusedStatus != nil { break }          // refused (key, plan, credits): retrying won't help
                        try await Task.sleep(for: .seconds(0.4 * Double(attempt)))
                    }
                }
                self?.voiceEngineUsed = "none (ElevenLabs failed; no fallback)"
                throw SpeechBufferRenderer.NoFallback(underlying: lastError)
            }
        }
        let cloud = CloudVoice.usable && CloudVoice.voiceID(for: id) != nil
        guard cloud || NeuralVoice.enabled else { return nil }
        return { [weak self] in
            if cloud {
                do {
                    let buffer = try await CloudVoice.render(text, objectID: id, format: format)
                    self?.voiceEngineUsed = "ElevenLabs (\(CloudVoice.lastNote))"
                    return buffer
                } catch {
                    if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                    let ns = error as NSError
                    self?.voiceEngineUsed = "built-in (ElevenLabs failed: \(ns.domain) \(ns.code)\(CloudVoice.refusedDetail.isEmpty ? "" : " " + CloudVoice.refusedDetail))"
                    if CloudVoice.refusedStatus != nil { self?.event("ElevenLabs refused (HTTP \(ns.code) \(CloudVoice.refusedDetail)): built-in voice for the rest of this session") }
                }
            } else {
                self?.voiceEngineUsed = "built-in"
            }
            return try await NeuralVoice.shared.render(text, style: style, format: format)
        }
    }

    /// "Hi Guitarist" (build 27): a spoken greeting by name means you have walked up to that figurine and are facing
    /// it, so the tracked position is put 1.2 m in front of it along your head direction (repairs walking drift, which
    /// reached about 5 m in test C run 1 and stopped the Guitarist from greeting), and it greets you back.
    private func greetBack(_ id: String, turnIndex: Int) {
        guard let target = object(id), anchorAtGreeting(id, turnIndex: turnIndex) else { startListening(); return }
        let profile = target.profile
        let template = lastGreetedAt[id] != nil ? (line(profile.returnGreetings, key: "return." + id) ?? "Hello.")
                                                : profile.greeting(name: handover?.listenerName ?? "", avoiding: lastGreeting[id])
        lastGreeting[id] = template
        let intro = profile.canPlayMusic ? GuitarSynth.flourish(sampleRate: audio?.speechFormat.sampleRate ?? 22050) : nil
        speak(ObjectProfile.fill(template, name: handover?.listenerName ?? ""), objectID: id, turnIndex: turnIndex, intro: intro)
    }

    /// Greeting a figurine by name puts you 1.2 m in front of it (build 27); split out of greetBack in build 37.
    @discardableResult
    private func anchorAtGreeting(_ id: String, turnIndex: Int) -> Bool {
        guard let target = object(id), let heading = headHeading else { return false }
        let ahead = SpatialMath.forward(heading: heading, pitch: 0)
        let x = Double(target.position.x - ahead.x * 1.2), z = Double(target.position.z - ahead.z * 1.2)
        let before = listener.map { simd_distance(SIMD2($0.x, $0.z), SIMD2(target.position.x, target.position.z)) } ?? .nan
        let beforeAnchor = listener.map { SIMD2(Double($0.x), Double($0.z)) }
        if cameraFresh {
            event(String(format: "greeted %@ by name; the camera has the position (%.2f m away), no re-anchor", id, before))
        } else {
            tracker.reposition(x: x, z: z)
            if let beforeAnchor { noteAnchor(before: beforeAnchor, after: SIMD2(x, z), reason: "greeted \(id) by name") }
        }
        engagement.engage(id)
        needsReapproach.remove(id)
        if !cameraFresh { event(String(format: "greeted %@ by name: position re-anchored 1.20 m in front of it (tracked distance was %.2f m)", id, before)) }
        turns[turnIndex].reanchored = true
        partnerID = id
        partnerActivity = elapsed
        lastGreetedAt[id] = elapsed
        return true
    }

    /// Starts writing a one-line aside from another figurine while the reply plays (build 19).
    private func prepareAside(after turn: Int, partner: ObjectProfile, question: String, answer: String) {
        pendingAside = nil; awaitingAside = false; asideTask?.cancel(); asideTask = nil
        guard let other = objects.first(where: { $0.profile.id != partner.id }), let conversation,
              let g = geometry(of: other.profile.id) else { return }
        let mentions = SpeechText.mentions(other.profile, in: question)
        // Build 86: "did you hear what Alexander was saying?" asks what he said, not what you think of him, so he gets no
        // comeback (check on build 85: Alexander answered the recall with "Philosophy and poetry, mere whispers compared
        // to the clash of armies", belittling his own teacher). Beats 3 and 11 keep their comebacks.
        if SpeechText.asksWhatWasHeard(question) { event("a question about what \(other.profile.id) said: no comeback from him"); return }
        guard Interjection.shouldInterject(mentionsOther: mentions, turnsSinceLast: turn - lastAsideTurn,
                                           otherDistance: g.distance, roll: Double.random(in: 0..<1)) else { return }
        lastAsideTurn = turn
        let id = runID
        asideTask = Task { [weak self] in
            do {
                let text = try await conversation.aside(from: other.profile, overhearing: partner, question: question, answer: answer)
                guard let self, self.runID == id, self.isRunning else { return }
                self.asideTask = nil
                self.pendingAside = (other.profile.id, text)
                self.event("aside ready from \(other.profile.id)\(mentions ? " (mentioned)" : "")")
                if self.awaitingAside { self.awaitingAside = false; self.playAside(after: turn) }
            } catch {
                guard let self, self.runID == id else { return }
                self.asideTask = nil
                self.event("aside failed: \((error as NSError).code)")
                if self.awaitingAside { self.awaitingAside = false; self.startListening() }
            }
        }
    }

    private func playAside(after turn: Int) {
        guard let aside = pendingAside else { startListening(); return }
        pendingAside = nil
        if turn < turns.count { turns[turn].aside = aside.id }
        state = .speaking
        // Build 27: a beat of silence first, so the cut-in does not run straight on from the reply (test C run 1).
        let id = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self, self.runID == id, self.isRunning else { return }

            // Build 60: no raised voice for call-outs (builds 57–59): Aris wants every voice on the same distance law.
            self.speak(aside.text, objectID: aside.id, turnIndex: nil)
        }
    }

    // MARK: Story beats (build 42)

    /// How long it has been quiet: nobody speaking or about to, and none of your speech in progress (0 if not quiet).
    private var quietSeconds: Double {
        guard state == .listening, transcript.isEmpty, !duetActive, pendingHandOver == nil, !awaitingAside, !ending else { return 0 }
        return max(0.01, elapsed - lastVoiceEnd)
    }

    /// Every 0.1 s: the beats that fire on where you are and what you do (SceneBeats).
    private func beatsTick(observations: [Engagement.Observation], speed: Double) {
        guard isRunning, !onOtherFloor, objects.count > 1, !ending else { return }
        let walking = speed >= 0.35
        // Mid-story: walking clearly to the Guitarist (or out of the room) breaks the story off.
        if let part = storyPart, state == .speaking, let current = speaking, current.id == Duet.alexander, current.turn < 0,
           !current.wrapped, !duetActive {
            if let a = geometry(of: Duet.alexander), let g = geometry(of: Duet.guitarist),
               SceneBeats.walkedAway(alexanderDistance: a.distance, guitaristDistance: g.distance, walking: walking) {
                storyWalkedAway(part: part, distance: a.distance); return
            }
            _ = part  // Build 47: no guitar swell; the story is not interrupted by a script.
        }
        // The Guitarist stops playing when you walk up to him.
        if idleGuitarOn, let g = geometry(of: Duet.guitarist), g.distance <= SceneBeats.guitarStopsWithinMetres {
            stopIdleGuitar("you walked up to the guitarist")
        }
        let quiet = quietSeconds
        guard quiet > 0, let a = geometry(of: Duet.alexander), let g = geometry(of: Duet.guitarist) else { return }
        _ = (quiet, a, g)  // Build 47: no idle guitar, no automatic story parts and no song for lingering.
        // Build 45: no call-backs, invitations, exchanges or automatic goodbye; the figurines only answer you.
    }

    static let storyOffer = "Shall I tell you how I tamed Bucephalus?"
    static let songOffer = "Shall I play something for you?"

    /// Build 82: a yes or no (said, nodded or shaken) to a figurine's offer.
    private func answerOffer(_ offer: (id: String, kind: OfferKind, at: Double), yes: Bool, text: String, turn: AddressTurn, trigger: String) {
        var t = AddressTurn(speechStart: turn.speechStart, speechEnd: elapsed, words: text.split(whereSeparator: \.isWhitespace).count,
                            mentionsName: false, voiceAzimuthAtSpeechStartDegrees: turn.voiceAzimuthAtSpeechStartDegrees, label: turn.label,
                            addressee: offer.id, addresseeReason: "answering his offer", interestAtStart: interestAtTurnStart)
        t.heard = text
        t.scripted = (offer.kind == .story ? "story offer " : "song offer ") + (yes ? "accepted" : "declined")
        turns.append(t)
        let index = turns.count - 1
        partnerID = offer.id; partnerActivity = elapsed
        lastVoiceEnd = elapsed
        event("you \(yes ? "accepted" : "declined") \(offer.id)'s offer (\(trigger))")
        guard let target = object(offer.id) else { startListening(); return }
        if !yes {
            let declines = target.profile.canPlayMusic ? ["Bueno, later then.", "Vale, another time."] : ["As you wish.", "Another time, then."]
            let line = self.line(declines, key: "decline." + offer.id) ?? "Later, then."
            overheard("\(LocalConversation.capitalised(target.profile.name)) offered, and the visitor said no. He said: \"\(line)\"", by: offer.id)
            speak(line, objectID: offer.id, turnIndex: index)
            return
        }
        switch offer.kind {
        case .story:
            tellStory(lead: nil)
        case .song:
            turns[index].song = "song offer"
            songPlayed = true
            overheard("The visitor asked \(target.profile.name) to play. \(LocalConversation.capitalised(target.profile.name)) played a short original flamenco piece on the guitar.", by: offer.id)
            speak(line(target.profile.songIntros, key: "song") ?? "Listen.", objectID: offer.id, turnIndex: index, withSong: true)
        }
    }

    /// The next part of Alexander's story (or what was left of a part cut short), with an optional lead.
    private func tellStory(lead: String?) {
        guard storyNext < SceneBeats.storyParts.count else { return }
        let part = storyNext
        // Build 47: the story is told in one go (run 11: the pauses between parts sounded like the story had stopped).
        let text = storyHeld ?? SceneBeats.storyParts[part...].joined(separator: " ")
        storyHeld = nil
        storyPart = part; storyPartAt = elapsed
        storyLeadSentences = lead.map { SpeechText.sentences(of: $0).count } ?? 0
        storyStartDistance = geometry(of: Duet.alexander)?.distance ?? 0
        partnerID = Duet.alexander; partnerActivity = elapsed
        endRecognition()
        state = .speaking
        event("story part \(part + 1)/\(SceneBeats.storyParts.count)\(lead != nil ? " (with a lead)" : "")")
        overheard("Alexander told the visitor part of the story of his horse Bucephalus: \"\(text)\"", by: Duet.alexander)
        speak((lead.map { $0 + " " } ?? "") + text, objectID: Duet.alexander, turnIndex: nil, story: true)
    }

    private var storyLeadSentences = 0

    /// You walked off mid-part: Alexander breaks off with a line and keeps the rest for when you are back.
    private func storyWalkedAway(part: Int, distance: Double) {
        let rest: String
        if let reply = replySentences, reply.id == Duet.alexander {
            let from = max(sentencesDone, storyLeadSentences)
            rest = from < reply.sentences.count ? reply.sentences[from...].joined(separator: " ") : ""
        } else { rest = "" }
        speechID = UUID(); replyTask?.cancel(); renderer.cancel(); audio?.stop()
        speaking = nil; storyPart = nil
        if rest.isEmpty { storyNext = SceneBeats.storyParts.count; storyHeld = nil } else { storyNext = part; storyHeld = rest }
        event(String(format: "story part %d: you left (%.1f m from alexander, was %.1f m; nearer the guitarist or over 6 m); alexander breaks off",
                     part + 1, distance, storyStartDistance))
        speakBeat(line(SceneBeats.walkAwayLines, key: "story.away") ?? "Very well.", by: Duet.alexander)
    }

    /// A scripted line from one figurine (no model), heard by the other.
    private func speakBeat(_ text: String, by id: String) {
        let filled = ObjectProfile.fill(text, name: handover?.listenerName ?? "")
        endRecognition()
        state = .speaking
        let name = object(id).map { LocalConversation.capitalised($0.profile.name) } ?? id
        overheard("\(name) said: \"\(filled)\"", by: id)
        speak(filled, objectID: id, turnIndex: nil)
    }

    private func playSongBeat() {
        guard let guitar = object(Duet.guitarist) else { return }
        songPlayed = true
        partnerID = Duet.guitarist; partnerActivity = elapsed
        endRecognition()
        state = .speaking
        event("story beats: you lingered with the guitarist; he plays his piece")
        overheard("The Guitarist played a short original flamenco piece on the guitar for the visitor.", by: Duet.guitarist)
        speak(line(SceneBeats.songLeads, key: "song.lead") ?? line(guitar.profile.songIntros, key: "song") ?? "Listen.",
              objectID: Duet.guitarist, turnIndex: nil, withSong: true)
    }

    /// The two figurines say goodbye together; the session ends after the last line.
    /// Build 48: the one you said goodbye to answers first, then the other calls out from where it stands (run 13:
    /// Alexander answered a goodbye said to the Guitarist).
    private func beginGoodbye(_ why: String, to id: String) {
        ending = true
        stopIdleGuitar("the goodbye")
        event("goodbye (\(why))")
        let first = SceneBeats.farewell.first { $0.speaker == id }
        let others = SceneBeats.farewell.filter { $0.speaker != id }
        playDuet((first.map { [$0] } ?? []) + others, kind: "goodbye, \(id) first", turn: nil)
    }

    private func maybeStartIdleGuitar(guitaristDistance: Double) {
        guard let audio, !audio.ambientPlaying, elapsed >= guitarRestUntil,
              guitaristDistance > SceneBeats.guitarStopsWithinMetres + 0.5,
              !(partnerID == Duet.guitarist && elapsed - partnerActivity < 20) else { return }
        guitarRestUntil = elapsed + SceneBeats.idleGuitarSeconds + Double.random(in: SceneBeats.idleGuitarRest)
        startGuitar(levelDB: SceneBeats.idleGuitarDB, duration: SceneBeats.idleGuitarSeconds, fade: 2,
                    note: "the guitarist plays quietly from his table")
    }

    private func stopIdleGuitar(_ why: String) {
        idleGuitarOn = false
        guitarRestUntil = max(guitarRestUntil, elapsed + Double.random(in: SceneBeats.idleGuitarRest))
        guard audio?.ambientPlaying == true else { return }
        audio?.fadeAmbient(to: Duet.silentDB, seconds: 1.5)
        event("guitar stops: \(why)")
    }

    private func startGuitar(levelDB: Float, duration: Double, fade: Float, note: String) {
        guard let audio, object(Duet.guitarist) != nil else { return }
        let rate = audio.speechFormat.sampleRate, seed = UInt64.random(in: 1...1_000_000), id = runID
        idleGuitarOn = true
        Task { [weak self] in
            let samples = await Task.detached { GuitarSynth.noodle(sampleRate: rate, seed: seed, duration: duration) }.value
            guard let self, self.runID == id, self.isRunning, self.idleGuitarOn, let buffer = audio.buffer(from: samples) else { return }
            audio.playAmbient(buffer, levelDB: levelDB, fadeSeconds: fade)
            self.logLine(Duet.guitarist, kind: "guitar", text: note, buffer: buffer, reply: 0, part: 0)
            self.updateGeometry()
            self.event(String(format: "%@ (%.0f dB)", note, levelDB))
        }
    }

    /// Story part 2: the Guitarist's playing swells, and Alexander breaks off mid-sentence a moment later.
    private func guitarSwell() {
        event("story beats: the guitar swells under the story")
        guitarRestUntil = elapsed + 25
        if audio?.ambientPlaying == true { audio?.fadeAmbient(to: SceneBeats.interruptDB, seconds: 2) }
        else { startGuitar(levelDB: SceneBeats.interruptDB, duration: 20, fade: 0.5, note: "the guitarist strikes up from his table") }
        let id = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + SceneBeats.breakOffAfterSwellSeconds) { [weak self] in
            guard let self, self.runID == id, self.isRunning, self.storyPart == SceneBeats.interruptPart, self.state == .speaking,
                  let current = self.speaking, current.turn < 0, !self.duetActive else { return }
            self.interject(SceneBeats.interruption, kind: "the guitar cuts into the story")
        }
    }

    // MARK: Two figurines (build 38)

    /// You are standing between the two figurines (at least 110° apart as heard, both within 5 m, same floor).
    private var betweenNow: Bool {
        guard !onOtherFloor, let a = geometry(of: Duet.alexander), let g = geometry(of: Duet.guitarist) else { return false }
        return Duet.isBetween(azimuthA: a.azimuth * 180 / .pi, distanceA: a.distance, azimuthB: g.azimuth * 180 / .pi, distanceB: g.distance)
    }

    /// A scripted set of lines, avoiding the most recent ones of the same kind.
    private func pick(_ sets: [[Duet.Line]], key: String) -> [Duet.Line] {
        let recent = recentDuetPicks[key, default: []]
        let i = sets.indices.filter { !recent.contains($0) }.randomElement() ?? 0
        recentDuetPicks[key] = Array((recent + [i]).suffix(max(0, min(2, sets.count - 1))))
        return sets[i]
    }

    /// What the two figurines do after a reply, if anything: react to the Guitarist's playing (or to you turning to
    /// him), call you back if you stood with your back to Alexander, or talk across you if you stand between them.
    private func duetFollowUp(after turn: Int, speaker: String) -> (lines: [Duet.Line], kind: String)? {
        guard objects.count > 1, !onOtherFloor else { return nil }
        if underTurn == turn {
            underTurn = nil
            if speaker == Duet.alexander, towardOtherSeconds >= Duet.turnedTowardSeconds {
                lastDuetAt = elapsed
                return (pick(Duet.jealousy, key: "jealousy"), String(format: "jealousy: you turned to the guitarist (%.1f s)", towardOtherSeconds))
            }
            lastDuetAt = elapsed
            return (pick(Duet.musicReactions, key: "music"), "music reaction")
        }
        // Build 45: no unprompted exchanges across you.
        return nil
    }

    /// Build 39: breaks off the reply being spoken, plays the lines, then the speaker picks up where it stopped
    /// (the sentence that was cut is said again) with a short lead such as "As I was saying."
    private func interject(_ lines: [Duet.Line], kind: String) {
        guard let current = speaking, !current.wrapped, let reply = replySentences, reply.id == current.id else { return }
        let rest = sentencesDone < reply.sentences.count ? reply.sentences[sentencesDone...].joined(separator: " ") : ""
        speechID = UUID()
        replyTask?.cancel()
        renderer.cancel()
        audio?.stop()
        if !rest.isEmpty {
            let lead = current.id == Duet.alexander ? (line(Duet.resumeLeads, key: "resume.duet") ?? "As I was saying.") : "Anyway."
            pendingResume = (current.id, lead + " " + rest, current.turn)
        }
        if turns.indices.contains(current.turn) { turns[current.turn].duet = kind }
        speaking = nil
        playDuet(lines, kind: kind, turn: nil)
    }

    private func overheard(_ text: String, by id: String) { conversation?.remember(text, by: id) }

    private func playDuet(_ lines: [Duet.Line], kind: String, turn: Int?) {
        guard !lines.isEmpty else { startListening(); return }
        asideTask?.cancel(); asideTask = nil; pendingAside = nil; awaitingAside = false
        if let turn, turns.indices.contains(turn) { turns[turn].duet = kind }
        event("duet: \(kind); \(lines.map(\.speaker).joined(separator: " → "))")
        duetQueue = lines; duetActive = true
        state = .speaking
        playNextDuetLine()
    }

    /// Plays the next queued line after a short beat, from its speaker's place (the voice moves across you).
    private func playNextDuetLine() {
        guard !duetQueue.isEmpty else { return }
        let next = duetQueue.removeFirst()
        let id = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.runID == id, self.isRunning, self.duetActive else { return }
            guard self.object(next.speaker) != nil else { self.duetQueue = []; self.duetActive = false; self.startListening(); return }
            let intro = next.strum ? GuitarSynth.flourish(sampleRate: self.audio?.speechFormat.sampleRate ?? 22050,
                                                         seed: UInt64.random(in: 1...10_000)) : nil
            // Build 39: the Guitarist stops playing as he answers.
            if next.speaker == Duet.guitarist, self.audio?.ambientPlaying == true {
                self.audio?.fadeAmbient(to: Duet.silentDB, seconds: 2); self.event("guitar fades: the guitarist stops playing")
            }
            let name = self.object(next.speaker).map { LocalConversation.capitalised($0.profile.name) } ?? next.speaker
            self.overheard("\(name) said: \"\(ObjectProfile.fill(next.text, name: self.handover?.listenerName ?? ""))\"", by: next.speaker)
            self.speak(ObjectProfile.fill(next.text, name: self.handover?.listenerName ?? ""), objectID: next.speaker, turnIndex: nil, intro: intro)
        }
    }

    /// A question for one figurine that belongs to the other: it says so and where the other one is (from your head
    /// direction right now), and the other answers from there, so you turn. The answer is prepared meanwhile.
    private func handOver(from: String, to: String, text: String, turn: Int) {
        let song = to == Duet.guitarist && SpeechText.asksForMusic(text)
        let azimuth = (bodyAzimuth(of: to) ?? geometry(of: to)?.azimuth ?? 0) * 180 / .pi
        let place = Duet.whereIs(azimuthDegrees: azimuth)
        turns[turn].duet = "handed over to \(to) (\(place))"
        event(String(format: "hand-over: %@ sends you to %@, %@ (%.0f° off your nose)", from, to, place, azimuth))
        asideTask?.cancel(); asideTask = nil; pendingAside = nil; awaitingAside = false
        pendingHandOver = (to, text, turn, song)
        handOverReply?.cancel(); handOverReply = nil
        if !song, let conversation, let profile = object(to)?.profile {
            handOverReply = Task { try? await conversation.answer(text, as: profile, allowTools: false).text }
        }
        let template = line(Duet.handOverLines(from: from, song: song), key: "hand." + from) ?? "Ask him. He is {where}."
        speak(ObjectProfile.fill(template.replacingOccurrences(of: "{where}", with: place), name: handover?.listenerName ?? ""),
              objectID: from, turnIndex: nil)
    }

    private func takeOver(_ h: (to: String, text: String, turn: Int, song: Bool)) {
        guard let target = object(h.to) else { startListening(); return }
        partnerID = h.to; partnerActivity = elapsed; needsReapproach.remove(h.to)
        engagement.engage(h.to)
        if h.song {
            turns[h.turn].song = "song request (handed over)"
            overheard("\(LocalConversation.capitalised(target.profile.name)) played a short original flamenco piece on the guitar for the visitor.", by: h.to)
            speak(line(target.profile.songIntros, key: "song") ?? "Listen.", objectID: h.to, turnIndex: h.turn, withSong: true)
            return
        }
        state = .thinking
        status = "\(Self.profileName(h.to)) is thinking…"
        let id = runID, task = handOverReply
        handOverReply = nil
        Task { [weak self] in
            let reply = await task?.value
            guard let self, self.runID == id, self.isRunning else { return }
            if reply == nil { self.turns[h.turn].error = "model: hand-over reply failed"; self.event("hand-over reply failed; fallback line") }
            let text = reply.map { SpeechText.droppingClosingQuestion($0) }
                ?? self.line(target.profile.fallbackLines, key: "fallback." + h.to) ?? "Say that again?"
            self.speak(text, objectID: h.to, turnIndex: h.turn)
        }
    }

    /// The Guitarist plays quietly from his table under Alexander's reply (a second sound with its own place).
    private func maybePlayUnder(replyBy speaker: String, turn: Int) {
        guard !beats, speaker == Duet.alexander, object(Duet.guitarist) != nil, let audio, !onOtherFloor,
              let g = geometry(of: Duet.guitarist) else { return }
        let turnsWithAlexander = turns.filter { $0.addressee == Duet.alexander }.count
        let between = betweenNow
        guard Duet.shouldPlayUnder(between: between, turnsWithAlexander: turnsWithAlexander, secondsSinceLast: elapsed - lastUnderAt,
                                   playsSoFar: underPlays, guitaristDistance: g.distance, roll: Double.random(in: 0..<1)) else { return }
        lastUnderAt = elapsed; underPlays += 1; underTurn = turn; underStartedAt = nil
        turns[turn].guitarUnder = true
        let rate = audio.speechFormat.sampleRate, seed = UInt64.random(in: 1...1_000_000), id = runID
        let azimuth = g.azimuth * 180 / .pi, distance = g.distance
        Task { [weak self] in
            let samples = await Task.detached { GuitarSynth.noodle(sampleRate: rate, seed: seed) }.value
            try? await Task.sleep(for: .seconds(Duet.underDelaySeconds))
            guard let self, self.runID == id, self.isRunning, self.underTurn == turn, let buffer = audio.buffer(from: samples) else { return }
            audio.playAmbient(buffer, levelDB: Duet.backgroundDB, fadeSeconds: 1.5)
            self.logLine(Duet.guitarist, kind: "guitar", text: "under alexander's reply", buffer: buffer, reply: 0, part: 0)
            self.underStartedAt = self.elapsed
            self.updateGeometry()
            self.event(String(format: "guitar under alexander's reply: quiet playing from the guitarist's table (%.0f°, %.1f m%@)",
                              azimuth, distance, between ? ", you stand between them" : ""))
        }
    }

    // MARK: Speaking

    /// The reply being spoken, by sentence, and how many sentences have played (build 33, resume after an interruption).
    private var replySentences: (id: String, sentences: [String])?
    private var sentencesDone = 0
    /// What a figurine had left to say when it was cut short (going upstairs, or stopping at the other figurine).
    private var interrupted: [String: String] = [:] {
        didSet { for (id, text) in interrupted where oldValue[id] != text { interruptedAt[id] = elapsed } }
    }
    /// Build 63: when each figurine's reply was last cut short, and when Alexander's story was last held, so that
    /// "continue" resumes whichever was broken off most recently (run 23: the teacher answer, not the horse story).
    private var interruptedAt: [String: Double] = [:]
    private var storyHeldAt = -Double.infinity

    /// What the figurine speaking now is saying (build 44: names it says itself do not count as you naming it).
    private var currentSpokenText = ""

    /// Scripted lines never repeat the last two used for the same purpose (build 31).
    private var recentLines: [String: [String]] = [:]
    private func line(_ options: [String], key: String) -> String? {
        let recent = recentLines[key, default: []]
        let choice = options.filter { !recent.contains($0) }.randomElement() ?? options.randomElement()
        if let choice { recentLines[key] = Array((recent + [choice]).suffix(2)) }
        return choice
    }

    /// Plays a reply from a figurine's position: the first sentence as soon as it is rendered, the rest queued
    /// behind it while it plays, then (for the Guitarist) the synthesized piece.
    private func speak(_ text: String, objectID: String, turnIndex: Int?, intro: [Float]? = nil, withSong: Bool = false, story: Bool = false) {
        guard let audio, let target = object(objectID) else { return }
        let text = SpeechText.spokenNumerals(text)
        currentSpokenText = text
        // Build 42: the Guitarist stops playing whenever he speaks.
        if objectID == Duet.guitarist, audio.ambientPlaying { audio.fadeAmbient(to: Duet.silentDB, seconds: 1.5); idleGuitarOn = false }
        if state != .greeting { state = .speaking }
        activeID = objectID
        startBargeInWatch()
        let id = runID
        let sid = UUID()
        speechID = sid
        pendingParts = 0
        allPartsQueued = false
        let parts = SpeechText.firstSentence(of: text)
        if turnIndex != nil || story { replySentences = (objectID, SpeechText.sentences(of: text)); sentencesDone = 0; awaySeconds = 0; towardOtherSeconds = 0 }
        // Build 42: a story part is tracked like a reply (turn −1), so it can be broken off and resumed.
        if let turnIndex { speaking = (turnIndex, objectID, geometry(of: objectID)?.distance ?? 0, false) }
        else if story { speaking = (-1, objectID, geometry(of: objectID)?.distance ?? 0, false) }
        else if speaking?.wrapped != true { speaking = nil }
        let material = handover?.materialVoices == true ? target.profile.material : nil
        replyCounter += 1
        let reply = replyCounter
        replyTask = Task { [weak self] in
            guard let self else { return }
            do {
                self.updateGeometry()
                if let intro, let flourish = audio.buffer(from: intro) {
                    self.pendingParts += 1
                    let n = self.logLine(objectID, kind: "flourish", text: "", buffer: flourish, reply: reply, part: 0)
                    try audio.play(flourish, completion: { [weak self] in self?.lineEnded(n); self?.partFinished(sid, objectID: objectID, turnIndex: turnIndex) })
                }
                let first = try await self.renderer.render(parts.first, voiceID: target.voiceID, format: audio.speechFormat,
                                                           pitch: target.profile.voice.pitch, rate: target.profile.voice.rate,
                                                           preferred: self.preferredVoice(parts.first, target: target, format: audio.speechFormat))
                guard self.runID == id, self.speechID == sid, self.isRunning else { return }
                if let material { PhoneAudio.colour(first, material: material) }
                self.updateGeometry()
                if let turnIndex, self.turns[turnIndex].replyStart == nil { self.turns[turnIndex].replyStart = self.elapsed }
                self.startBothVoice(turn: turnIndex)
                self.event("voice started (\(objectID)); engine: \(self.renderer.lastEngine == "built-in" ? self.voiceEngineUsed : self.renderer.lastEngine); \(AudioSessionController.shared.routeSummary)")
                if handover?.renderMode == .personal {
                    let check = audio.personalizedHRTFInUse()
                    if check != self.personalizedHRTF { self.event("personalized HRTF in use: \(check)") }
                    self.personalizedHRTF = check
                }
                self.pendingParts += 1
                let firstIndex = self.logLine(objectID, kind: "sentence", text: parts.first, buffer: first, reply: reply, part: 1)
                audio.enqueue(first, completion: { [weak self] in
                    self?.lineEnded(firstIndex)
                    guard let self, self.speechID == sid else { return }
                    self.sentencesDone += 1
                    self.partFinished(sid, objectID: objectID, turnIndex: turnIndex)
                })
                self.status = "\(Self.profileName(objectID)) is speaking."
                // Build 33: the rest goes sentence by sentence, so a reply cut short (stairs) can resume where it stopped.
                var part = 1
                for sentence in SpeechText.sentences(of: parts.rest) {
                    let buffer = try await self.renderer.render(sentence, voiceID: target.voiceID, format: audio.speechFormat,
                                                                pitch: target.profile.voice.pitch, rate: target.profile.voice.rate,
                                                                preferred: self.preferredVoice(sentence, target: target, format: audio.speechFormat))
                    guard self.runID == id, self.speechID == sid, self.isRunning else { return }
                    if let material { PhoneAudio.colour(buffer, material: material) }
                    self.pendingParts += 1
                    part += 1
                    let index = self.logLine(objectID, kind: "sentence", text: sentence, buffer: buffer, reply: reply, part: part)
                    audio.enqueue(buffer, completion: { [weak self] in
                        self?.lineEnded(index)
                        guard let self, self.speechID == sid else { return }
                        self.sentencesDone += 1
                        self.partFinished(sid, objectID: objectID, turnIndex: turnIndex)
                    })
                }
                if withSong, let song = audio.buffer(from: GuitarSynth.render(sampleRate: audio.speechFormat.sampleRate)) {
                    self.pendingParts += 1
                    let n = self.logLine(objectID, kind: "song", text: "", buffer: song, reply: reply, part: part + 1)
                    audio.enqueue(song, completion: { [weak self] in self?.lineEnded(n); self?.partFinished(sid, objectID: objectID, turnIndex: turnIndex) })
                    self.event("song queued (synthesized original piece)")
                }
                self.allPartsQueued = true
                self.partFinished(sid, objectID: objectID, turnIndex: turnIndex, counted: false)
            } catch {
                guard self.runID == id, self.speechID == sid, self.isRunning else { return }
                let ns = error as NSError
                if let turnIndex { self.turns[turnIndex].error = "voice: \(ns.domain) \(ns.code)" }
                self.event("voice failed: \(ns.domain) \(ns.code)")
                self.startListening()
            }
        }
    }

    private func partFinished(_ sid: UUID, objectID: String, turnIndex: Int?, counted: Bool = true) {
        guard speechID == sid, isRunning else { return }
        if counted { pendingParts -= 1 }
        guard allPartsQueued, pendingParts <= 0 else { return }
        speechID = UUID()
        lastVoiceEnd = elapsed
        let wasStory = speaking?.turn == -1 && speaking?.id == objectID
        lastSpokeAt[objectID] = elapsed
        if partnerID == objectID { partnerActivity = elapsed }
        if let turnIndex { turns[turnIndex].replyEnd = elapsed }
        event("voice finished (\(objectID))")
        speaking = nil
        if duetActive {
            if !duetQueue.isEmpty { playNextDuetLine(); return }
            duetActive = false
            if audio?.ambientPlaying == true { audio?.fadeAmbient(to: Duet.silentDB, seconds: 3) }
            if let resume = pendingResume {
                pendingResume = nil
                event("\(resume.id) resumes the interrupted reply")
                speak(resume.text, objectID: resume.id, turnIndex: resume.turn >= 0 ? resume.turn : nil, story: resume.turn < 0)
                return
            }
        }
        if ending { stop("Completed (story beats: goodbye)"); return }
        if wasStory, let part = storyPart {
            storyPart = nil; storyHeld = nil; storyNext = SceneBeats.storyParts.count; askedSinceStory = false
            event("story part \(part + 1)/\(SceneBeats.storyParts.count) told")
        }
        if let handOver = pendingHandOver { pendingHandOver = nil; takeOver(handOver); return }
        if let turnIndex, turns.indices.contains(turnIndex) {
            turns[turnIndex].facedAwaySeconds = (awaySeconds * 10).rounded() / 10
            turns[turnIndex].facedOtherSeconds = (towardOtherSeconds * 10).rounded() / 10
        }
        // Build 74: after an answer for both, listen again once the Guitarist has finished too.
        if let turnIndex, turns.indices.contains(turnIndex), turns[turnIndex].both == true {
            let wait = (bothVoiceEndsAt ?? 0) - elapsed
            bothVoiceEndsAt = nil
            if wait > 0.05 {
                let id = runID
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(wait))
                    guard let self, self.runID == id, self.isRunning, self.speaking == nil else { return }
                    self.startListening()
                }
                return
            }
            startListening(); return
        }
        if let turnIndex, turns.indices.contains(turnIndex), turns[turnIndex].relocated == nil {
            if let follow = duetFollowUp(after: turnIndex, speaker: objectID) { playDuet(follow.lines, kind: follow.kind, turn: turnIndex); return }
            if pendingAside != nil { playAside(after: turnIndex); return }
            if asideTask != nil, turns[turnIndex].aside == nil, lastAsideTurn == turnIndex {
                // The aside is still being written: wait up to 2.5 s for it, otherwise go back to listening.
                awaitingAside = true
                let id = runID
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(2500))
                    guard let self, self.runID == id, self.awaitingAside else { return }
                    self.awaitingAside = false; self.asideTask?.cancel(); self.asideTask = nil
                    self.event("aside too slow; dropped")
                    self.startListening()
                }
                return
            }
        }
        startListening()
    }

    private func event(_ name: String) {
        guard events.count < 1_000 else { return }
        events.append(ProbeEvent(uptime: now, name: name))
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "PocketConversation", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

/// Lets the audio thread append microphone buffers while the main actor ends the request.
final class LockedSpeechRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }

    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let request else { return false }
        request.append(buffer)
        return true
    }

    func finish() {
        lock.lock(); let request = self.request; self.request = nil; lock.unlock()
        request?.endAudio()
    }
}
