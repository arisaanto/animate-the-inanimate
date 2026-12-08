import AVFoundation
import FoundationModels
import Speech
import SwiftUI

@MainActor
final class LocalConversation: ObservableObject {
    enum Phase: Equatable {
        case idle, authorizing, listening, finishing, thinking, preparingVoice, speaking
    }

    @Published var phase: Phase = .idle
    @Published var draft = ""
    @Published var reply = ""
    @Published var modelStatus = "Checking the on-device model…"
    @Published var modelAvailable = false
    @Published var selectedVoice = ""

    let voices = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.language.hasPrefix("en") }
        .sorted { $0.quality.rawValue > $1.quality.rawValue }

    /// Voices offered for the figurines: English, plus Greek and Spanish voices, which read English text with their
    /// own accent (an experiment for Alexander's Greek-accented voice; quality varies).
    static let characterVoices = AVSpeechSynthesisVoice.speechVoices()
        .filter { ["en", "el", "es"].contains(String($0.language.prefix(2))) }
        .sorted { ($0.language.prefix(2) == "en" ? 0 : 1, -$0.quality.rawValue, $0.name) < ($1.language.prefix(2) == "en" ? 0 : 1, -$1.quality.rawValue, $1.name) }

    /// Default voice per figurine (build 20): the best male voice in the character's first available language
    /// (ObjectProfile.voice.languages), a different voice for each figurine. iOS reports gender for most voices;
    /// a few known male voice names are accepted when it does not.
    static func defaultVoices() -> [String: String] {
        let all = AVSpeechSynthesisVoice.speechVoices().sorted { $0.quality.rawValue > $1.quality.rawValue }
        let maleNames: Set<String> = ["Jorge", "Juan", "Diego", "Carlos", "Daniel", "Arthur", "Oliver", "Aaron", "Fred", "Gordon", "Rishi"]
        func isMale(_ v: AVSpeechSynthesisVoice) -> Bool {
            v.gender == .male || maleNames.contains(v.name.components(separatedBy: " ").first ?? "")
        }
        var result: [String: String] = [:]
        var used: Set<String> = []
        for profile in ObjectProfile.all {
            var choice: AVSpeechSynthesisVoice?
            for language in profile.voice.languages {
                let matching = all.filter { ($0.language == language || $0.language.hasPrefix(language + "-") || language.count == 2 && $0.language.hasPrefix(language))
                                            && isMale($0) && !used.contains($0.identifier) }
                if let first = matching.first { choice = first; break }
            }
            choice = choice ?? all.first { $0.language.hasPrefix("en") && !used.contains($0.identifier) }
            if let choice { result[profile.id] = choice.identifier; used.insert(choice.identifier) }
        }
        return result
    }

    private var objectHistory: [String: [(question: String, answer: String)]] = [:]

    private var history: [(question: String, answer: String)] = []
    private let microphone = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var hasTap = false
    private var captureID = UUID()
    private var captureTimer: Timer?
    private var finishTimer: Timer?
    private var finishContinuation: CheckedContinuation<String, Never>?

    var isBusy: Bool {
        [.authorizing, .finishing, .thinking, .preparingVoice].contains(phase)
    }

    init() {
        selectedVoice = voices.first?.identifier ?? ""
        refreshAvailability()
    }

    func refreshAvailability() {
        switch SystemLanguageModel.default.availability {
        case .available:
            modelAvailable = SystemLanguageModel.default.supportsLocale(Locale(identifier: "en-US"))
            modelStatus = modelAvailable ? "On-device conversation ready" : "This model currently does not support English."
        case .unavailable(.appleIntelligenceNotEnabled):
            modelAvailable = false
            modelStatus = "Enable Apple Intelligence in iPhone Settings to use local conversation."
        case .unavailable(.modelNotReady):
            modelAvailable = false
            modelStatus = "Apple’s on-device model is not ready. Check Apple Intelligence in Settings, then retry."
        case .unavailable(.deviceNotEligible):
            modelAvailable = false
            modelStatus = "This device cannot run Apple’s on-device conversation model."
        case .unavailable:
            modelAvailable = false
            modelStatus = "The on-device model is currently unavailable."
        }
    }

    func startListening() async throws {
        try Task.checkCancellation()
        cancelCapture()
        phase = .authorizing
        let speechAllowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        try Task.checkCancellation()
        guard speechAllowed else { throw failure("Allow speech recognition in Settings, or type a question.") }
        let micAllowed = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard micAllowed else { throw failure("Allow microphone access in Settings, or type a question.") }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw failure("On-device English speech recognition is unavailable. You can type a question.")
        }

        // One audio-session owner: the same AirPods route is kept for the reply and follow-ups.
        try AudioSessionController.shared.activateConversationRoute()
        guard AudioSessionController.shared.usingAirPodsMicrophone else {
            throw failure("Connect AirPods and choose them as the audio route. Speak uses the AirPods microphone.")
        }
        try Task.checkCancellation()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.recognizer = recognizer
        self.request = request
        let id = UUID()
        captureID = id
        draft = ""
        phase = .listening
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self, self.captureID == id else { return }
                if let text { self.draft = String(text.prefix(600)) }
                if ended {
                    self.completeCapture()
                    if error != nil && self.draft.isEmpty {
                        self.modelStatus = "Speech could not be transcribed locally. Try again or type your question."
                    }
                }
            }
        }
        let input = microphone.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            cancelCapture()
            throw failure("The AirPods microphone is unavailable.")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        hasTap = true
        do {
            microphone.prepare()
            try microphone.start()
        } catch {
            cancelCapture()
            throw error
        }
        captureTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.captureID == id else { return }
                self.completeCapture()
                self.modelStatus = "Microphone stopped after 30 seconds. Review the text and tap Send."
            }
        }
    }

    func finishListening() async -> String {
        guard phase == .listening else { return draft }
        phase = .finishing
        stopMicrophone()
        return await withCheckedContinuation { continuation in
            finishContinuation = continuation
            let id = captureID
            finishTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.captureID == id else { return }
                    self.completeCapture()
                }
            }
            request?.endAudio()
        }
    }

    func cancelCapture() {
        captureID = UUID()
        stopMicrophone()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        finishTimer?.invalidate()
        finishTimer = nil
        finishContinuation?.resume(returning: "")
        finishContinuation = nil
    }

    private func completeCapture() {
        let text = draft
        let continuation = finishContinuation
        finishContinuation = nil
        cancelCapture()
        phase = .idle
        draft = text
        continuation?.resume(returning: text)
    }

    private func stopMicrophone() {
        captureTimer?.invalidate()
        captureTimer = nil
        microphone.stop()
        if hasTap { microphone.inputNode.removeTap(onBus: 0); hasTap = false }
    }

    func answer(as objectName: String) async throws -> String {
        try Task.checkCancellation()
        refreshAvailability()
        guard modelAvailable else { throw failure(modelStatus) }
        let question = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        guard !question.isEmpty else { throw failure("Ask a question first.") }
        phase = .thinking
        let name = String(objectName.prefix(60))
        let instructions = """
        You are a clearly fictional conversational interpretation of a figurine named \(name).
        Speak warmly and directly in English, with curiosity and a distinct but restrained personality.
        Reply to the actual question in two or three short spoken sentences, under 60 words.
        Remember the recent conversation supplied below. Acknowledge challenges instead of lecturing.
        Do not claim to see the user, sense their gaze, or know where they stand.
        For Alexander the Great, ground factual claims in these reference facts:
        Alexander ruled Macedon from 336 to 323 BCE. Aristotle tutored him.
        His army entered Asia in 334 BCE. His campaigns conquered the Persian empire and Egypt
        and reached the Indus Valley. His army eventually insisted on returning home.
        He died in Babylon in 323 BCE. His conquests were divided among his generals.
        Source: Metropolitan Museum of Art, The Rise of Macedon and the Conquests of Alexander the Great.
        When asked about motives or feelings, make clear that your interpretation is imagined.
        For unsupported historical details, acknowledge uncertainty. Never invent quotations or sources.
        For other object names, use a fictional persona and avoid unsupported biographical claims.
        """
        let recent = history.suffix(3).map { "Visitor: \($0.question)\nFigurine: \($0.answer)" }.joined(separator: "\n\n")
        let prompt = "Recent conversation:\n\(recent)\n\nVisitor: \(question)\nReply to this visitor."
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.6, maximumResponseTokens: 160))
        try Task.checkCancellation()
        let text = String(response.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(800))
        guard !text.isEmpty else { throw failure("The local model returned an empty reply. Try a shorter question.") }
        reply = text
        history.append((question, text))
        history = Array(history.suffix(3))
        return text
    }

    /// A reply in a figurine's character (build 17). Each figurine keeps its own last three exchanges.
    /// Returns whether the Guitarist's model called the playSong tool.
    func answer(_ question: String, as profile: ObjectProfile, allowTools: Bool = false, speakTo other: ObjectProfile? = nil, about subject: ObjectProfile? = nil, together partner: ObjectProfile? = nil) async throws -> (text: String, playSong: Bool) {
        try Task.checkCancellation()
        refreshAvailability()
        guard modelAvailable else { throw failure(modelStatus) }
        let question = String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        guard !question.isEmpty else { throw failure("Ask a question first.") }
        // Build 28: use the session warmed while the visitor was talking, if it is for this figurine.
        let (session, request): (LanguageModelSession, SongRequest)
        if !allowTools, let ready = warmed.removeValue(forKey: profile.id) {
            (session, request) = ready
        } else {
            let fresh = SongRequest()
            (session, request) = (Self.makeSession(profile, request: fresh, allowTools: allowTools), fresh)
        }
        let recent = (objectHistory[profile.id] ?? []).suffix(3)
            .map { "Visitor: \($0.question)\nYou: \($0.answer)" }.joined(separator: "\n\n")
        let story = SpeechText.wantsStory(question)
        let length = story
            // Build 44: shorter (was eight to twelve sentences). In run 9 a story answer ran 56 s, and nothing else
            // could happen while it played.
            ? "The visitor wants a story: tell it in four to six short spoken sentences (about 80 to 110 words), with a beginning, a turning point and an ending."
            : "Reply to this visitor."
        // Build 31: a small model copies its own openings ("Hear me, my friend" in test C run 3), so it is shown them.
        let openings = (objectHistory[profile.id] ?? []).suffix(3)
            .map { "\"" + $0.answer.split(separator: " ").prefix(4).joined(separator: " ") + "\"" }
        let vary = openings.isEmpty ? "" : "\nYour recent replies began \(openings.joined(separator: ", ")). Begin this one differently."
        // Build 39: what the other figurine just said or played, so "what did you think of that?" has an answer
        // (run 6: Aris turned to Alexander after the Guitarist played and Alexander knew nothing of it).
        let heard = roomLog.filter { $0.by != profile.id }.suffix(3).map(\.text)
        let overheard = heard.isEmpty ? "" : "What you just overheard nearby (you can comment on it if asked):\n" + heard.joined(separator: "\n") + "\n\n"
        // Build 52: "say hello to Alexander": the figurine says it to the other one, who stands across the room and hears it.
        let relay = other.map { "\nThe visitor wants you to say something to \($0.name), who stands across the room and can hear you. "
            + "Say it to \($0.name) directly, addressing him by name, in one or two short sentences, in your own voice. "
            // Build 58: run 19, "say something nice about the guitarist" got a jab (the persona's teasing won).
            + "Do exactly what the visitor asked: if they ask for something nice or kind, be sincerely warm and generous, with no teasing or jab." } ?? ""
        // Build 55: "what do you think about Alexander?" got the Guitarist's own life story first (test C run 17).
        let focus = subject.map { "\nThe visitor is asking about \($0.name), the other figurine across the room, not about you. "
            + "Answer about him: start straight with him and say what you think of him, in two or three short sentences. "
            + "Do not introduce yourself, and do not tell your own life story." } ?? ""
        // Build 74: asked of both figurines at once; each answers for himself, at the same moment as the other.
        let both = partner.map { "\nThe visitor asked you and \($0.name) this together, and you both answer at the same moment, "
            + "each from where you stand. Answer only for yourself, in your own way, in two or three short sentences. "
            + "Do not speak for \($0.name) and do not ask a question back. "
            // Build 77: run 30, "Both of you, what is courage?" got the Guitarist's Jerez childhood again.
            + "Answer the question itself with a thought you have not said before: no life story, and nothing you already said in the recent conversation." } ?? ""
        // Build 84: "did you hear what Alexander was saying?" (demo v7). On the Mac's on-device model, 4 replies in 10 named
        // what he had said (Aristotle); the rest only described hearing his voice. Asked to recall, a figurine names it.
        // Build 85: run 32, with the Guitarist's own talk in the recent conversation, he answered about himself
        // ("I hear about chords and cracked tops"). The last thing overheard is now quoted in the instruction itself.
        let lastHeard = roomLog.last { $0.by != profile.id }?.text
        let recall = lastHeard.map { last in SpeechText.asksWhatWasHeard(question)
            ? "\nThe visitor asks whether you heard the other figurine. Yes, you did. The last thing you overheard was: \(last)\n"
              + "Say in your own words what he was talking about, naming one or two specific things he said, then give your own short reaction. "
              + "Two or three sentences. Do not talk about your own life or music."
            : "" } ?? ""
        let prompt = "\(overheard)Recent conversation:\n\(recent)\n\nVisitor: \(question)\n\(length)\(relay)\(focus)\(both)\(recall)\(vary)"
        let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.7, maximumResponseTokens: story ? 600 : 300))
        try Task.checkCancellation()
        let text = String(response.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(story ? 2000 : 1200))
        guard !text.isEmpty else { throw failure("The local model returned an empty reply.") }
        objectHistory[profile.id, default: []].append((question, text))
        objectHistory[profile.id] = Array(objectHistory[profile.id]!.suffix(3))
        remember("The visitor asked \(profile.name): \"\(question.prefix(200))\" \(Self.capitalised(profile.name)) answered: \"\(text.prefix(300))\"", by: profile.id)
        if request.requested { remember("\(Self.capitalised(profile.name)) then played a short original flamenco piece on the guitar.", by: profile.id) }
        return (text, request.requested)
    }

    /// Build 39: a short shared record of what each figurine said or did, which the other one has overheard.
    private var roomLog: [(by: String, text: String)] = []
    func remember(_ text: String, by id: String) {
        roomLog.append((id, text))
        roomLog = Array(roomLog.suffix(8))
    }
    func forgetRoom() { roomLog = [] }
    static func capitalised(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }

    /// A session prepared (and prewarmed) for the figurine the visitor is probably talking to (build 28).
    /// Build 31: one per figurine, so whoever you turn out to address is ready (the Guitarist was slow in run 3).
    private var warmed: [String: (session: LanguageModelSession, request: SongRequest)] = [:]

    func prewarm(_ profiles: [ObjectProfile]) {
        guard modelAvailable else { return }
        for profile in profiles where warmed[profile.id] == nil {
            let request = SongRequest()
            // Build 51: no song tool in conversation. Song requests are caught by keyword before the model; in test C run
            // 14 a question about Alexander made the model call the tool, and the reply took 7.4 s to start.
            let session = Self.makeSession(profile, request: request, allowTools: false)
            session.prewarm()
            warmed[profile.id] = (session, request)
        }
    }

    private static func makeSession(_ profile: ObjectProfile, request: SongRequest, allowTools: Bool) -> LanguageModelSession {
        let tools: [any Tool] = profile.canPlayMusic && allowTools ? [PlaySongTool(request: request)] : []
        // Without the tool the persona's playSong instruction is dropped, so the model does not try to call it.
        let persona = allowTools ? profile.persona
            : profile.persona.components(separatedBy: "You can play a short original piece").first ?? profile.persona
        return LanguageModelSession(model: SystemLanguageModel.default, tools: tools,
                                    instructions: persona + "\n" + ObjectProfile.replyRules)
    }

    /// A short remark from a figurine that overheard your exchange with another one (build 19).
    func aside(from profile: ObjectProfile, overhearing other: ObjectProfile, question: String, answer: String) async throws -> String {
        try Task.checkCancellation()
        refreshAvailability()
        guard modelAvailable else { throw failure(modelStatus) }
        let instructions = profile.persona + "\n" + """
        The visitor just asked \(other.name), another figurine across the room, about you, and you heard the answer. \
        Answer back to \(other.name) directly, in your own voice, in ONE or two short sentences (at most 25 words): a \
        quick-witted comeback that defends yourself or teases \(other.name) in return, as two old rivals who like each \
        other would. If \(other.name) was kind about you, thank him warmly instead, with at most a gentle joke. Speak to \(other.name), not about them. Do not introduce yourself or repeat what was said. Do not \
        call any tools. Reply with the comeback only.
        """
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        let prompt = "Visitor to \(other.name): \(question.prefix(400))\n\(other.name): \(answer.prefix(600))\nYour remark:"
        let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.8, maximumResponseTokens: 60))
        try Task.checkCancellation()
        var text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        let first = SpeechText.firstSentence(of: text)
        let second = SpeechText.firstSentence(of: first.rest)
        text = second.first.isEmpty ? first.first : first.first + " " + second.first
        guard !text.isEmpty else { throw failure("Empty aside.") }
        return String(text.prefix(200))
    }

    func reset() {
        cancelCapture()
        objectHistory = [:]
        roomLog = []
        history = []
        draft = ""
        reply = ""
        phase = .idle
        refreshAvailability()
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "LocalConversation", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

/// Set by the Guitarist's tool when the model decides to play.
final class SongRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var requested: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set() { lock.lock(); flag = true; lock.unlock() }
}

/// Lets the Guitarist's model decide to play its short original piece (synthesized in the app; see GuitarSynth).
struct PlaySongTool: Tool {
    let request: SongRequest
    let name = "playSong"
    let description = "Plays a short original flamenco-style guitar piece for the visitor, right after you finish speaking."

    @Generable
    struct Arguments {
        @Guide(description: "A few words describing the mood of the piece")
        var mood: String
    }

    func call(arguments: Arguments) async throws -> String {
        request.set()
        return "The piece will start right after your reply. Introduce it in one short sentence; do not describe it at length."
    }
}
