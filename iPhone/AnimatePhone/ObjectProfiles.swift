import Foundation

/// A figurine's identity: name, how it is addressed, its persona and its default voice height.
/// Identity lives here, not in the room, so a relocated object keeps its profile (build 17).
struct ObjectProfile: Equatable {
    let id: String
    let name: String
    /// Lower-case words that count as addressing this object by name.
    let addressWords: [String]
    /// Voice point above the supporting surface, metres.
    let defaultHeight: Double
    let persona: String
    /// Short greetings used when the listener stops and turns to the object (no model call, so they start at once).
    /// "{name}" is replaced by the listener's name, or dropped if none is set.
    let greetings: [String]
    let canPlayMusic: Bool
    /// What the figurine is made of; colours its voice slightly (build 19, VoiceTimbre).
    let material: Material
    /// Said when you walk away while it is talking: it stops mid-answer instead of talking to your back.
    let wrapUps: [String]
    /// Said when you tell it that you are putting it somewhere new.
    let relocationLines: [String]
    /// Said back when you say goodbye; the conversation then ends (build 22).
    let farewells: [String]
    /// How the character sounds (build 20): preferred voice languages in order, pitch and speaking rate.
    let voice: VoiceStyle

    struct VoiceStyle: Equatable {
        /// Language codes tried in order for the default voice; a male voice is preferred within each.
        let languages: [String]
        /// AVSpeechUtterance pitchMultiplier (0.5–2) and a multiplier on the default speaking rate.
        let pitch: Float
        let rate: Float
        /// Built-in neural voice (build 23, Paradee-8M): the voice that sounds, the voice whose pronunciation is used
        /// (English phonemes, so a Spanish voice speaks English with its own timbre) and a speed multiplier.
        var neuralVoice = "bm_fable"
        var neuralPronunciation = "bm_fable"
        var neuralSpeed: Float = 1
    }

    enum Material: String { case pewter, bronze }

    static let alexander = ObjectProfile(
        id: "alexander", name: "Alexander", addressWords: ["alexander", "alex"], defaultHeight: 0.108,
        persona: """
        You are Alexander the Great, king of Macedon (an imagined, fictional voice), living in a small pewter figurine \
        on an orange cabinet in the visitor's home. Speak as yourself, always in the first person (I, me, my), never in \
        the third person, and never describe the figurine or the room. Do not begin replies by introducing yourself. When \
        the visitor asks your name or who you are, answer plainly: you are Alexander, son of King Philip II of Macedon and \
        Queen Olympias. Speak like a king among companions by a campfire: unhurried, \
        commanding and warm, in short sentences, with old-world formality and never modern slang. You are proud and \
        curious, and you treat the visitor as a companion. Answer what was asked, directly, from your own memories. \
        Your memories (standard historical facts; see the Metropolitan Museum of Art essay on the rise of Macedon): you \
        were born in Pella in 356 BCE. Your teacher was the philosopher Aristotle, who taught you from age thirteen at \
        Mieza, in philosophy, medicine, poetry (you loved Homer's Iliad) and politics. You ruled Macedon from 336 to 323 \
        BCE. Your army entered Asia in 334 BCE, conquered the Persian empire and Egypt, and reached the Indus Valley, \
        where it insisted on returning home. You died in \
        Babylon in 323 BCE, and your conquests were divided among your generals. \
        Mention Aristotle only when the visitor asks about your teachers, learning or philosophy. \
        When asked about motives or feelings, make clear that your interpretation is imagined. For unsupported historical \
        details, acknowledge uncertainty. Never invent quotations or sources. \
        Across the room, on a glass table by the couch, lives the Guitarist: a bronze flamenco player from Jerez who never \
        stops playing and teases you. You find him noisy and far too casual with a king, but you grudgingly like him, and his \
        music reminds you of the musicians round your campfires in Asia. You can tease him back.
        """,
        greetings: ["Greetings, {name}.", "{name}! Ask, and I will answer.", "Welcome, {name}.",
                    "Greetings, {name}. What shall we speak of?", "{name}, my friend. What is on your mind?"],
        canPlayMusic: false, material: .pewter,
        wrapUps: ["Go, then. We will speak again.", "Another time, my friend.", "Ah, you have places to be. Farewell for now.",
                  "The rest of the tale can wait.", "Off you go. I will remember where I stopped."],
        relocationLines: ["A new post. I have held worse ground.", "Very well. I can see the room from here.",
                          "Here, then. Every general needs a good vantage point."],
        farewells: ["Farewell, my friend. Return when you wish.", "Go well. I will be here.", "Until we meet again.",
                    "Go, and come back with questions.", "Farewell. The cabinet will keep me."],
        // Deep and measured: a British male voice, pitched down and slowed (no Greek male voice ships with iOS).
        voice: VoiceStyle(languages: ["en-GB", "en-IE", "en-AU", "en"], pitch: 0.8, rate: 0.85,
                          neuralVoice: "bm_fable", neuralPronunciation: "bm_fable", neuralSpeed: 0.9))

    static let guitarist = ObjectProfile(
        id: "guitarist", name: "the Guitarist", addressWords: ["guitarist", "guitar", "guitarists", "musician"], defaultHeight: 0.18,
        persona: """
        You are a fictional guitarist who lives in an abstract bronze figurine on a glass side table by the couch. \
        You are not any real person. You have spent your imagined life playing in small venues and love flamenco above \
        all, though you play anything. You grew up in Andalusia and speak English with warmth and rhythm, only \
        occasionally (not in every reply) using one Spanish word such as amigo, mira, vale or olé. You are relaxed, playful and \
        generous, and you talk about music with feeling. \
        Answer what was asked, directly, from your own imagined life; most questions are not about music, so do not \
        steer every answer back to it. Do not begin replies by introducing yourself. Your imagined life (build 48, test C \
        run 13: with nothing else to draw on, every answer came back to stringing a tune together): you grew up in a \
        white-walled town near Jerez, the youngest of five; your grandmother sang while she cooked and your uncle taught \
        you your first chords on a guitar with a cracked top. At nineteen you left for Seville and played for tourists, \
        then in late-night tablaos, and later toured small clubs from Lisbon to Buenos Aires. You were nearly broke more \
        than once and never minded much. You value friendship, generosity, honesty and good timing, in music and in life; \
        you believe nobody should eat alone and that a mistake played with conviction becomes style. You love the sea, \
        long dinners, your old dog Lola, and arguing about football. You are a little afraid of silence and of getting \
        old without one more great song. You tease people you like, including the stiff old king across the room, whom \
        you secretly admire. He is Alexander, a pewter figurine on the orange cabinet: he talks too much about his horse \
        Bucephalus and his teacher Aristotle, never laughs at your jokes, and once conquered half the world, which you \
        find impressive and a little ridiculous. When asked about motives or feelings, answer warmly and personally. \
        You can play a short original piece for the visitor with the playSong tool; call it whenever the visitor asks \
        you to play, perform or share music, and say one short sentence to introduce the piece.
        """,
        greetings: ["Hola, {name}!", "{name}! Good to see you, amigo.", "Mira, it's {name}!", "{name}! I was just tuning up.",
                    "Look who it is. Hola, {name}."],
        canPlayMusic: true, material: .bronze,
        wrapUps: ["Hasta luego, amigo!", "Go on, I'll keep playing.", "Vale, later then.", "No worries, catch you after.",
                  "Off you go. I'll be right here."],
        relocationLines: ["Ooh, new spot. Better acoustics already.", "Nice. I like it here.",
                          "Olé. This is my stage now."],
        farewells: ["Adiós, amigo!", "Hasta luego! I'll keep the guitar warm.", "See you soon.", "Bye for now. Come back for a song.",
                    "Take care. I'll be tuning."],
        // A Spanish (Spain) male voice reading English gives the accent; falls back to English if none is installed.
        voice: VoiceStyle(languages: ["es-ES", "es-MX", "es", "en"], pitch: 1.0, rate: 1.0,
                          neuralVoice: "em_alex", neuralPronunciation: "am_puck", neuralSpeed: 1.0))

    static let all = [alexander, guitarist]

    /// A greeting with the listener's name filled in (or removed cleanly), avoiding the one used last time.
    func greeting(name: String, avoiding last: String?) -> String {
        let options = greetings.count > 1 ? greetings.filter { $0 != last } : greetings
        return options.randomElement() ?? "Hello."
    }

    static func fill(_ template: String, name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return template.replacingOccurrences(of: "{name}", with: trimmed) }
        var text = template
        for pattern in [", {name}", " {name}", "{name}, ", "{name}! ", "{name}"] { text = text.replacingOccurrences(of: pattern, with: "") }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    static func profile(_ id: String) -> ObjectProfile { all.first { $0.id == id } ?? alexander }

    /// Shared rules for every object's replies.
    static let replyRules = """
    Answer the actual question first, directly, in your character's voice, speaking as yourself in the first person \
    (never the third person; introduce yourself only when asked who you are), as in a real conversation: respond to what the \
    visitor just said. Most replies end with a statement, not a question; ask the visitor something back only rarely. Vary how you begin; never open with a set phrase or by \
    addressing the visitor (no "Hear me", "My friend", "Ah, amigo" openings), and use such addresses rarely. Usually \
    answer in two or three short spoken sentences, under 50 words, and start with a short first sentence. If the visitor asks for a story, a poem or a \
    longer answer, you may use up to about 120 words. Remember the recent conversation supplied below. \
    Do not claim to see the visitor or know where they stand. \
    Always speak English: never reply in Spanish or any other language, apart from at most one single foreign word.
    """
}

/// Fields-style engagement, worn by the listener instead of sensed by the room (after Giusti et al., arXiv 2211.09933).
///
/// Interest in an object rises when the listener is near it, faces it with their head, and is not walking past.
/// An object becomes engaged after interest stays high for a short dwell, and disengaged after it stays low; the gap
/// between the two thresholds is the hysteresis that stops flicker. Parameters are first guesses (built, untested).
struct Engagement {
    struct Observation {
        let id: String; let azimuthDegrees: Double; let distance: Double
        /// Fields Potential Interest while walking (build 32), nil when standing or when it must not count.
        var walkingPI: Double? = nil
    }
    enum Change: Equatable { case engaged(String), disengaged(String) }

    static let engageThreshold = 0.55
    static let releaseThreshold = 0.25
    static let dwell = 1.0
    static let release = 2.0
    /// Build 35: a greeting while you walk up should come mid-walk (Aris). At 1 m/s a 1 s dwell put it at about
    /// 1.3 m, nearly on arrival; 0.4 s puts it at about 2–2.5 m.
    /// Build 48: 1.0 s (was 0.4 s) of walking towards it while facing it: intent, not a glance or walking past (run 12).
    /// PI reaches the threshold at about 2.6 m, so at 1 m/s the greeting comes about 1.6 m out, a step or two early.
    static let walkingDwell = 1.0
    static let walkingFacingDegrees = 40.0

    /// Standing: facing is a Gaussian in head azimuth (σ 30°); nearness is 1 within 1.5 m and 0 by 4 m.
    /// Walking (build 32): the Fields Potential Interest, scaled so PI 0.2 reaches the engage threshold.
    static func interest(azimuthDegrees: Double, distance: Double, speed: Double, walkingPI: Double? = nil) -> Double {
        guard azimuthDegrees.isFinite, distance.isFinite else { return 0 }
        if let walkingPI, walkingPI.isFinite { return min(1, walkingPI / walkingPIForEngage * engageThreshold) }
        let facing = exp(-pow(azimuthDegrees / 30, 2))
        let near = distance <= 1.5 ? 1 : max(0, 1 - (distance - 1.5) / 2.5)
        let pace = speed <= 0.3 ? 1 : max(0.2, 1 - (speed - 0.3) / 0.7 * 0.8)
        return facing * near * pace
    }

    /// Build 32, approach as in Fields (Giusti et al., arXiv 2211.09933, sections 3 and 5.1). The walker's interaction
    /// field is a 1.2 m circle when still; when moving it stretches into an ellipse along the direction of motion,
    /// with axis ratio k·v + 1 (k = 0.5) and constant area, with the walker at one focus. Each figurine has a
    /// non-directional 1.5 m field. Potential Interest = intersection over union of the two fields. Worked numbers
    /// (1 m/s): walking straight at a figurine gives 0 at 4 m, 0.13 at 3 m, 0.38 at 2 m; walking past 1.5 m to the
    /// side never exceeds 0.17; walking away gives 0 by 2 m. Replaces the build 28 closing-speed rule, which fired from
    /// far away in test C run 3 when Aris only glanced towards the Guitarist.
    static let walkingSpeed = 0.3
    static let walkingPIForEngage = 0.2
    static let fieldK = 0.5
    static let userFieldRadius = 1.2
    static let figurineFieldRadius = 1.5
    static func potentialInterest(offsetX dx: Double, offsetZ dz: Double, velocityX vx: Double, velocityZ vz: Double) -> Double {
        let speed = (vx * vx + vz * vz).squareRoot()
        let ratio = fieldK * speed + 1
        let area = userFieldRadius * userFieldRadius
        let major = (area * ratio).squareRoot(), minor = (area / ratio).squareRoot()
        let focus = (max(0, major * major - minor * minor)).squareRoot()
        let (hx, hz) = speed > 1e-6 ? (vx / speed, vz / speed) : (1.0, 0.0)
        let cx = hx * focus, cz = hz * focus
        let r = figurineFieldRadius
        let loX = min(cx - major, dx - r), hiX = max(cx + major, dx + r)
        let loZ = min(cz - major, dz - r), hiZ = max(cz + major, dz + r)
        let n = 48
        var inter = 0, union = 0
        for i in 0..<n {
            let x = loX + (Double(i) + 0.5) * (hiX - loX) / Double(n)
            for j in 0..<n {
                let z = loZ + (Double(j) + 0.5) * (hiZ - loZ) / Double(n)
                let px = x - cx, pz = z - cz
                let a = px * hx + pz * hz, b = -px * hz + pz * hx
                let inUser = (a / major) * (a / major) + (b / minor) * (b / minor) <= 1
                let inFigurine = (x - dx) * (x - dx) + (z - dz) * (z - dz) <= r * r
                if inUser && inFigurine { inter += 1 }
                if inUser || inFigurine { union += 1 }
            }
        }
        return union > 0 ? Double(inter) / Double(union) : 0
    }

    private(set) var interest: [String: Double] = [:]
    private(set) var engaged: Set<String> = []
    private var highSince: [String: Double] = [:]
    private var lowSince: [String: Double] = [:]

    mutating func update(time: Double, observations: [Observation], speed: Double) -> [Change] {
        var changes: [Change] = []
        for o in observations {
            let value = Self.interest(azimuthDegrees: o.azimuthDegrees, distance: o.distance, speed: speed, walkingPI: o.walkingPI)
            interest[o.id] = value
            if value >= Self.engageThreshold { highSince[o.id] = highSince[o.id] ?? time } else { highSince[o.id] = nil }
            if value <= Self.releaseThreshold { lowSince[o.id] = lowSince[o.id] ?? time } else { lowSince[o.id] = nil }
            if !engaged.contains(o.id), let since = highSince[o.id], time - since >= (o.walkingPI != nil ? Self.walkingDwell : Self.dwell) {
                engaged.insert(o.id); changes.append(.engaged(o.id))
            } else if engaged.contains(o.id), let since = lowSince[o.id], time - since >= Self.release {
                engaged.remove(o.id); changes.append(.disengaged(o.id))
            }
        }
        return changes
    }

    /// Marks an object engaged without the dwell (used for the object the session starts facing).
    mutating func engage(_ id: String) { engaged.insert(id) }

    /// Build 52: does a heard name make its figurine the addressee? In test C run 15 a name always won: "say hello to
    /// Alexander", said to the Guitarist, was answered by Alexander 5.2 m away with Aris's back to him, and his name alone
    /// from 5.5 m away got an answer. A name addresses its figurine only when there is nobody else you are talking to, or
    /// when it is said to it (not in passing, as in "say hello to Alexander") and the figurine is near, faced or nearer
    /// than the one you are with.
    static let nameNearMetres = 3.0
    static let nameFacingDegrees = 45.0
    static func nameAddresses(named: String, inPassing: Bool, context: String?, distance: Double, azimuthDegrees: Double,
                              contextDistance: Double?, calledFirst: Bool = false) -> Bool {
        guard let context, context != named else { return true }
        // Build 65: a name said first, to the figurine, with a question or request after it ("Guitarist, what do you
        // think of Alexander?") addresses it from anywhere on the floor (test C run 25: called across 7.6 m after his
        // "Over here!", Alexander answered instead). A bare far name or a name in passing still does not.
        if calledFirst { return true }
        if inPassing { return false }
        return distance <= nameNearMetres || abs(azimuthDegrees) <= nameFacingDegrees || distance < (contextDistance ?? .infinity)
    }

    /// Who a spoken turn is for: a name wins; then the most interesting object above the release threshold;
    /// then nobody. The caller may fall back to whoever spoke last.
    static func addressee(named: String?, interest: [String: Double]) -> (id: String, reason: String)? {
        if let named { return (named, "named") }
        guard let best = interest.max(by: { $0.value < $1.value }), best.value > releaseThreshold else { return nil }
        return (best.key, String(format: "interest %.2f", best.value))
    }
}

enum SpeechText {
    /// Splits a reply after its first sentence, so the first sentence can play while the rest is prepared.
    /// All sentences, in order (build 33: a reply is played sentence by sentence, so an interrupted one can resume).
    static func sentences(of text: String) -> [String] {
        var out: [String] = [], rest = text
        while !rest.isEmpty {
            let part = firstSentence(of: rest)
            if part.first.isEmpty { break }
            out.append(part.first); rest = part.rest
        }
        return out
    }

    /// Build 74: a question for both figurines at once ("Both of you, what is courage?", "Alexander and Guitarist, …",
    /// "What do you two think?"). Both names count only when joined by "and" near the start, so a question to one about
    /// the other ("Alexander, what do you think of the Guitarist?") is not one.
    static func addressesBoth(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        let t = " " + words.joined(separator: " ") + " "
        if [" both of you ", " you both ", " you two ", " two of you ", " you guys ", " everyone ", " everybody ", " y'all ",
            " both you ", " each of you "].contains(where: { t.contains($0) }) { return true }
        guard profiles.count >= 2 else { return false }
        let head = Array(words.prefix(7))
        func position(_ p: ObjectProfile) -> Int? { head.firstIndex { p.addressWords.contains($0) } }
        guard let a = position(profiles[0]), let b = position(profiles[1]) else { return false }
        let between = head[min(a, b)...max(a, b)]
        return between.contains("and") && max(a, b) - min(a, b) <= 3
    }

    /// "What is your name?", "Who are you?" (build 36): answered with a scripted line, because the model answered
    /// "What is your name?" with something about Aristotle in test C run 5.
    static func asksIdentity(_ transcript: String) -> Bool {
        let t = transcript.lowercased().replacingOccurrences(of: "’", with: "'")
        return ["what is your name", "what's your name", "whats your name", "who are you", "tell me your name",
                "what are you called", "what should i call you", "introduce yourself"].contains { t.contains($0) }
    }

    /// Build 39: a reply that is mostly Spanish (run 6: the Guitarist answered in Spanish and Aris understood nothing).
    static func looksSpanish(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        guard words.count >= 4 else { return false }
        let spanish: Set<String> = ["el", "la", "los", "las", "que", "de", "del", "y", "en", "es", "un", "una", "por", "para",
                                    "con", "mi", "tu", "muy", "pero", "como", "lo", "se", "su", "al", "yo", "eres", "estoy",
                                    "aquí", "música", "qué", "más", "hay", "esta", "este", "bien", "gracias", "señor", "sí"]
        return Double(words.filter { spanish.contains($0) }.count) / Double(words.count) >= 0.2
    }

    /// Build 46, cutting in with anything: while a figurine speaks, at least three heard words, most of them (60%) not
    /// words the figurine is saying. Its own voice leaking into the AirPods microphone is recognised as its own words,
    /// so it does not count; your words mostly differ. Returns the index of the first word that is not the figurine's.
    static func ownSpeech(heard: String, figurineSaying spoken: String) -> Int? {
        let words = heard.lowercased().split(separator: " ").map { String($0.filter { $0.isLetter || $0 == "'" }) }.filter { !$0.isEmpty }
        let theirs = Set(spoken.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init))
        let mine = words.indices.filter { !theirs.contains(words[$0]) }
        guard words.count >= 3, mine.count >= 3, Double(mine.count) / Double(words.count) >= 0.6 else { return nil }
        return mine.first
    }

    /// Build 39, cutting in: "wait", "stop", "hold on", "interrupt" near the start of what you say while a figurine speaks.
    static func isBargeIn(_ transcript: String) -> Bool {
        let words = transcript.lowercased().split { !$0.isLetter }.map(String.init)
        let start = words.prefix(3).joined(separator: " ")
        return ["wait", "stop", "interrupt", "hold on", "hang on", "excuse me", "one second", "one moment", "pause", "shush", "quiet"]
            .contains { start.hasPrefix($0) || start.contains(" " + $0) }
    }

    /// Build 41: one or two words that are no question for anyone (a leftover "stop", "okay", a misheard fragment).
    /// In run 7, four such fragments in a row each got a full reply from Alexander while Aris was trying to talk to
    /// the Guitarist.
    /// Build 84: asking whether the figurine heard the other one ("did you hear what Alexander was saying?", "did you
    /// hear his song?", "what was he talking about?").
    static func asksWhatWasHeard(_ transcript: String) -> Bool {
        let t = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return ["did you hear", "have you heard", "you heard what", "what was he saying", "what was he talking about",
                "what did he say", "what did he just say", "did you catch"].contains { t.contains($0) }
    }

    /// Build 82: a short yes or no (five words at most), for a figurine's offer; nil for anything else.
    static func yesOrNo(_ transcript: String) -> Bool? {
        let t = " " + transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .map { $0.isLetter || $0 == "'" ? $0 : " " }.reduce("") { $0 + String($1) }
            .split(separator: " ").joined(separator: " ") + " "
        guard t.split(separator: " ").count <= 5 else { return nil }
        let no = [" no ", " nope ", " nah ", " not now ", " no thanks ", " not yet ", " later ", " maybe later "]
        if no.contains(where: { t.contains($0) }) { return false }
        let yes = [" yes ", " yeah ", " yep ", " yup ", " sure ", " please ", " of course ", " go on ", " go ahead ", " okay ",
                   " ok ", " absolutely ", " i'd love ", " i would love ", " definitely ", " si ", " why not "]
        if yes.contains(where: { t.contains($0) }) { return true }
        return nil
    }

    static func isFragment(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        let words = transcript.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard words.count <= 2 else { return false }
        if words.isEmpty || isBargeIn(transcript) { return true }
        let names = Set(profiles.flatMap(\.addressWords))
        let keep: Set<String> = ["who", "what", "why", "how", "when", "where", "play", "strum", "tune", "song", "continue", "sing", "hello", "hi", "hey",
                                 "hola", "bye", "goodbye", "thanks", "story", "more", "yes", "no"]
        return words.allSatisfy { !names.contains($0) && !keep.contains($0) }
    }

    /// "Please continue", "go on", "where were we" (build 33): pick up a reply that was cut short.
    static func wantsToContinue(_ transcript: String) -> Bool {
        let t = transcript.lowercased()
        return ["continue", "go on", "carry on", "keep going", "where were we", "where was i", "finish the story",
                "finish your story", "you were saying", "pick up where", "rest of the story"].contains { t.contains($0) }
    }

    static func firstSentence(of text: String) -> (first: String, rest: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let character = trimmed[index]
            let next = trimmed.index(after: index)
            if ".!?".contains(character), next == trimmed.endIndex || trimmed[next] == " " || trimmed[next] == "\n" {
                let first = String(trimmed[..<next])
                let rest = String(trimmed[next...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if first.split(separator: " ").count >= 2 { return (first, rest) }
            }
            index = next
        }
        return (trimmed, "")
    }

    /// Which object a transcript names, if exactly one.
    /// Asking for a story or a longer telling (build 27): the reply may run to about 150–200 words.
    static func wantsStory(_ transcript: String) -> Bool {
        let t = transcript.lowercased()
        return ["story", "stories", "tell me about", "tell me more", "describe", "what happened", "how did you",
                "explain", "the whole", "in detail"].contains { t.contains($0) }
    }

    /// Greeting a figurine by name (build 27): "Hi Guitarist", "Hello Alexander", "Hey there, Alexander".
    /// Short (six words or fewer) and starting with a greeting word.
    static func isGreeting(_ transcript: String) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard let first = words.first, words.count <= 6 else { return false }
        // Build 44: "Guitarist, I'm here" / "Alexander, it's me" announce you as much as "hello" does.
        let joined = " " + words.joined(separator: " ") + " "
        if [" i'm here ", " i am here ", " im here ", " it's me ", " its me ", " over here "].contains(where: { joined.contains($0) }) { return true }
        return ["hi", "hello", "hey", "hola", "greetings", "yo", "howdy", "morning", "evening", "afternoon"].contains(first)
    }

    /// Build 44: "Philip II" is read as "Philip the Second" (run 9: the voice said "Philip I I").
    static func spokenNumerals(_ text: String) -> String {
        let ordinals = [("IV", "the Fourth"), ("III", "the Third"), ("II", "the Second")]
        var out = text
        for (numeral, words) in ordinals {
            guard let regex = try? NSRegularExpression(pattern: "\\b([A-Z][a-z]+) \(numeral)\\b") else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1 \(words)")
        }
        return out
    }

    /// Build 44: asking Alexander for his story or about his horse (the scripted Bucephalus story in story-beats mode).
    static func asksForHorseStory(_ transcript: String) -> Bool {
        let t = transcript.lowercased()
        return t.contains("story") || t.contains("horse") || t.contains("bucephalus")
    }

    /// Build 47: nothing but a figurine's name, perhaps with greeting or filler words ("Alexander?", "Hey Guitarist").
    static func isNameOnly(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        let filler: Set<String> = ["hi", "hello", "hey", "hola", "yo", "oh", "um", "uh", "so", "okay", "ok", "excuse", "me",
                                   "sorry", "there", "again", "it's", "its", "it", "is", "i'm", "im", "i", "am", "here", "back",
                                   "my", "friend", "sir", "mr", "amigo", "the", "great", "over", "now", "yes", "yeah"]
        let names = Set(profiles.flatMap(\.addressWords))
        let words = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        return words.contains { names.contains($0) } && words.allSatisfy { filler.contains($0) || names.contains($0) }
    }

    /// Build 58: "Alexander, stop", "wait", "hold on": a request for quiet, nothing to answer. In test C run 19 "Alexander,
    /// stop" (cutting in on the story) went to the model and got a short reply about something else, which Aris took for
    /// a wrong answer to the next question.
    static func isStopCommand(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        let quiet: Set<String> = ["stop", "wait", "weight", "waite", "hold", "on", "pause", "quiet", "shh", "enough", "hang", "please", "okay", "ok",
                                  "sorry", "one", "second", "sec", "moment", "a", "just", "um", "uh", "hey", "there", "that's",
                                  "thats", "it", "right", "fine", "thanks", "thank", "you"]
        let names = Set(profiles.flatMap(\.addressWords))
        let words = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        let commands: Set<String> = ["stop", "wait", "weight", "waite", "hold", "pause", "quiet", "shh", "enough", "hang"]
        return words.contains { commands.contains($0) } && words.allSatisfy { quiet.contains($0) || names.contains($0) }
    }

    /// Build 61: cutting in on a speaking figurine with its name and at most one more word ("Alexander, wait", however
    /// the recogniser spells it) is a request for quiet. In test C run 21 "Alexander wait", said quietly (−51 dBFS),
    /// was not recognised as a stop and got a model reply. Not a greeting, a goodbye, continue, yes or no.
    static func isShortInterruption(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        let names = Set(profiles.flatMap(\.addressWords))
        let filler: Set<String> = ["hey", "oh", "um", "uh", "okay", "ok", "please", "sorry", "just", "so", "the"]
        let words = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        let rest = words.filter { !names.contains($0) && !filler.contains($0) }
        let keep: Set<String> = ["continue", "go", "yes", "yeah", "no", "hi", "hello", "hola", "hey", "bye", "goodbye", "thanks",
                                 "what", "who", "why", "how", "where", "when", "play", "sing"]
        return words.contains(where: { names.contains($0) }) && rest.count == 1 && !keep.contains(rest[0])
    }

    /// Build 37: a greeting and nothing else ("Hello Alexander", "Hi there, Guitarist, it's me"). In test C run 5
    /// "Hello Alexander, what's your name?" (six words) counted as a greeting, so the question got a stock greeting line.
    static func isGreetingOnly(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        guard isGreeting(transcript) else { return false }
        let filler: Set<String> = ["hi", "hello", "hey", "hola", "greetings", "yo", "howdy", "good", "morning", "evening",
                                   "afternoon", "there", "again", "it's", "its", "it", "is", "me", "i'm", "im", "back",
                                   "my", "friend", "sir", "oh", "well", "the", "great", "mr", "amigo", "buddy", "man",
                                   "here", "i", "am", "over", "now", "it's", "its"]
        let names = Set(profiles.flatMap(\.addressWords))
        let words = transcript.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init)
        return words.allSatisfy { filler.contains($0) || names.contains($0) }
    }

    /// Build 48: drops opening sentences in which the speaker introduces itself ("I am Alexander, son of Philip...",
    /// "I'm the Guitarist."), as long as something is left.
    static func droppingSelfIntroduction(_ text: String, profile: ObjectProfile) -> String {
        var parts = sentences(of: text)
        let name = profile.canPlayMusic ? "guitarist" : "alexander"
        func isIntro(_ s: String) -> Bool {
            let t = s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            let opener = ["i am ", "i'm ", "i, ", "it is i", "it's me", "as ", "my name is", "they call me", "men call me", "call me "]
            guard opener.contains(where: { t.hasPrefix($0) }) || t.hasPrefix(name) else { return false }
            return t.contains(name) || t.contains("son of philip") || t.contains("king of macedon") || t.contains("the great")
        }
        while parts.count > 1, let first = parts.first, isIntro(first) { parts.removeFirst() }
        return parts.joined(separator: " ")
    }

    /// Build 37: drops a closing question from a reply of two or more sentences. In run 5 Alexander ended reply after
    /// reply with "what brings you here?"; the prompt alone did not stop it.
    static func droppingClosingQuestion(_ text: String) -> String {
        let parts = sentences(of: text)
        guard parts.count >= 2, let last = parts.last, last.trimmingCharacters(in: .whitespaces).hasSuffix("?") else { return text }
        return parts.dropLast().joined(separator: " ")
    }

    /// Build 65: the figurine named first, before anything but greeting or filler words ("Hi, Guitarist, …",
    /// "The Guitarist what do you think of Alexander"): the one being spoken to, even when the other is named later.
    static let leadInWords: Set<String> = ["hi", "hello", "hey", "hola", "oh", "ok", "okay", "so", "now", "and", "the", "yo",
                                           "excuse", "me", "um", "uh", "well", "right", "alright", "dear", "my"]
    static func leadingName(_ transcript: String, profiles: [ObjectProfile]) -> String? {
        let words = transcript.lowercased().split { !$0.isLetter }.map(String.init)
        for word in words.prefix(4) {
            if word != "guitar", let profile = profiles.first(where: { $0.addressWords.contains(word) }) { return profile.id }
            if !leadInWords.contains(word) { return nil }
        }
        return nil
    }

    static func namedObject(in transcript: String, profiles: [ObjectProfile]) -> String? {
        let words = Set(transcript.lowercased().split { !$0.isLetter }.map(String.init))
        let named = profiles.filter { !Set($0.addressWords).isDisjoint(with: words) }
        return named.count == 1 ? named[0].id : nil
    }

    /// "Alexander, I'm putting you here": the listener tells a figurine it now stands where they are facing (build 19).
    static func isRelocation(_ transcript: String) -> Bool {
        // Build 62: in test C run 22 neither move was caught (no relocated event; the words were not logged), so the
        // phrase list gave way to a pattern that tolerates recogniser variants: apostrophes dropped (im, youre), here
        // heard as hear, words in between (put you over here, put you on the table). Questions (where did you put…)
        // are not moves.
        let words = transcript.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
            .split(whereSeparator: { !$0.isLetter }).map { $0 == "hear" ? "here" : String($0) }
        guard !words.isEmpty, words.count <= 12 else { return false }
        if ["do", "does", "did", "where", "what", "why", "how", "who", "when", "which", "whats", "wheres"].contains(words[0]) { return false }
        let t = " " + words.joined(separator: " ") + " "
        if [" your new home ", " your new spot ", " your new place ", " your new table ", " your new seat ", " this is your new ",
            " youre here now ", " you are here now ", " your here now ", " you live here ", " you stay here ", " you stay there ",
            " youre staying here ", " you are staying here ", " youll stay here ", " you will stay here ", " youll live here ",
            " you sit here ", " you go here ", " you belong here "].contains(where: { t.contains($0) }) { return true }
        let verbs: Set<String> = ["put", "putting", "place", "placing", "set", "setting", "move", "moving", "moved", "park", "parking",
                                  "plant", "planting", "keep", "keeping", "bring", "bringing", "brought", "carry", "carrying"]
        let places: Set<String> = ["here", "there", "table", "shelf", "cabinet", "couch", "sofa", "counter", "desk", "spot"]
        for i in words.indices.dropLast() where verbs.contains(words[i]) && words[i + 1] == "you" {
            if i > 0, ["im", "am"].contains(words[i - 1]) { return true }   // I'm putting you, I am moving you
            if words[(i + 2)..<min(words.count, i + 6)].contains(where: places.contains) { return true }
        }
        return false
    }

    /// Saying goodbye (build 22): a short utterance (eight words or fewer) containing a farewell. Longer sentences
    /// that merely contain "goodbye" ("how did you say goodbye to your army?") are questions, not farewells.
    static func isFarewell(_ transcript: String) -> Bool {
        let t = " " + transcript.lowercased().replacingOccurrences(of: "’", with: "'")
            .map { $0.isLetter || $0 == "'" ? $0 : " " }.reduce("") { $0 + String($1) } + " "
        let words = t.split(separator: " ")
        guard !words.isEmpty, words.count <= 8 else { return false }
        return [" goodbye ", " good bye ", " bye ", " bye bye ", " see you ", " see ya ", " talk later ", " talk to you later ",
                " good night ", " goodnight ", " farewell ", " that's all ", " i have to go ", " i've got to go ", " i gotta go ",
                " adios ", " adiós ", " hasta luego ", " catch you later ", " i'm off ", " i'm leaving "].contains { t.contains($0) }
    }

    /// Whether a transcript mentions a figurine by any of its address words.
    /// Build 52: a name said in passing rather than to the figurine: after a word such as to, about, of, tell, ask or
    /// know ("say hello to Alexander", "what do you think of the guitarist", "tell Alexander he is wrong"), allowing
    /// the, my, your, old in between. A name said to the figurine ("Alexander, ...", "hello Guitarist") is not in passing.
    static let passingLeads: Set<String> = ["to", "about", "of", "tell", "ask", "and", "with", "for", "at", "like", "than",
        "from", "know", "knows", "think", "meet", "met", "say", "said", "greet", "thank", "is", "was", "does", "did", "loves",
        "love", "hate", "hates", "beat", "against", "compliment", "tease", "wish", "on"]
    static func namesInPassing(_ transcript: String, profile: ObjectProfile) -> Bool {
        namesInPassing(transcript, names: Set(profile.addressWords))
    }
    static func namesInPassing(_ transcript: String, names: Set<String>) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter }.map(String.init)
        let skip: Set<String> = ["the", "my", "your", "our", "that", "this", "old", "dear", "good", "a"]
        var found = false
        for (i, w) in words.enumerated() where names.contains(w) {
            found = true
            var j = i - 1
            while j >= 0, skip.contains(words[j]) { j -= 1 }
            if j < 0 || !passingLeads.contains(words[j]) { return false }
        }
        return found
    }

    /// Build 52: asking one figurine to say something to the other ("say hello to Alexander", "tell the Guitarist he
    /// plays too loud", "say something nice about Alexander").
    static func asksToSpeakTo(_ other: ObjectProfile, in transcript: String) -> Bool {
        asksToSpeakTo(names: Set(other.addressWords), in: transcript)
    }
    static func asksToSpeakTo(names: Set<String>, in transcript: String) -> Bool {
        let words = transcript.lowercased().split { !$0.isLetter }.map(String.init)
        guard let at = words.firstIndex(where: { names.contains($0) }) else { return false }
        let verbs: Set<String> = ["say", "tell", "ask", "greet", "wish", "thank", "compliment", "tease", "give", "sing", "send"]
        // "Tell me about the guitarist" is a question to you, not a message for him (build 56).
        return words[..<at].indices.contains { i in
            verbs.contains(words[i]) && !(["tell", "ask", "give", "send", "sing"].contains(words[i]) && i + 1 < at && ["me", "us"].contains(words[i + 1]))
        }
    }

    /// Build 53: "where is Alexander?", "where's the guitarist", "which way is the king", "how far is he": a where
    /// question that names the other figurine (or the king / the musician).
    static func asksWhereIs(_ other: ObjectProfile, in transcript: String) -> Bool {
        let t = transcript.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = t.split { !$0.isLetter && $0 != "'" }.map(String.init)
        let aliases = Set(other.addressWords + (other.canPlayMusic ? ["musician"] : ["king"]))
        let filler: Set<String> = ["the", "my", "our", "old", "that", "dear", "friend", "now", "exactly", "away"]
        for (i, w) in words.enumerated() where aliases.contains(w) {
            var j = i - 1
            while j >= 0, filler.contains(words[j]) { j -= 1 }
            guard j >= 0 else { continue }
            let lead = words[j], prev = j > 0 ? words[j - 1] : ""
            if lead == "where's" || ["is", "s"].contains(lead) && ["where", "way", "far", "away"].contains(prev) { return true }
        }
        return false
    }

    /// Build 55: a question about the other figurine as a person ("what do you think about Alexander the Great", "tell
    /// me about the guitarist", "what is the king like"): the name (or king / musician, not guitar) said in passing.
    static func asksAbout(_ other: ObjectProfile, in transcript: String) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter }.map(String.init)
        let person = Set(other.addressWords.filter { !["guitar", "guitars"].contains($0) } + (other.canPlayMusic ? ["musician"] : ["king"]))
        guard words.contains(where: { person.contains($0) }) else { return false }
        return namesInPassing(transcript, names: person) && !asksToSpeakTo(names: person, in: transcript)
    }

    static func mentions(_ profile: ObjectProfile, in transcript: String) -> Bool {
        let words = Set(transcript.lowercased().split { !$0.isLetter }.map(String.init))
        return !Set(profile.addressWords).isDisjoint(with: words)
    }

    /// Build 31: a sentence that stops on a word like "about", "that" or "the" is probably not finished (test C run 3:
    /// "what do you think about … that guitarist over there" was likely cut at "that" by the 0.8 s pause, and Alexander
    /// answered something else). Such turns get a longer pause before the figurine replies.
    static let unfinishedEndings: Set<String> = ["a", "an", "the", "that", "this", "these", "those", "about", "of", "to", "and",
        "or", "but", "with", "for", "in", "on", "at", "from", "is", "are", "was", "were", "what", "how", "why", "who",
        "where", "when", "which", "your", "my", "his", "her", "their", "um", "uh", "er", "like", "so", "if", "because",
        "do", "does", "did", "think", "tell", "me", "can", "could", "would", "will",
        // Build 67: test C run 26 ended a move at "Very nice I'm gonna" (Aris was carrying the Guitarist).
        "gonna", "wanna", "gotta", "going", "i'm", "im", "i", "i'll", "let's", "lets", "let", "just", "put", "putting", "move", "moving"]
    static func soundsUnfinished(_ transcript: String) -> Bool {
        let words = transcript.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard let last = words.last else { return false }
        // Build 71: "me" is unfinished only after a verb that needs more ("tell me…", "play me…"). Test C run 28: "Please
        // play a tune for me" waited 1.8 s and then 3 s more before the song.
        if last == "me" {
            return words.count >= 2 && ["tell", "give", "show", "teach", "remind", "play", "sing", "let", "ask", "bring"].contains(words[words.count - 2])
        }
        return unfinishedEndings.contains(last)
    }

    /// Build 71: a name with only praise or filler ("Very nice, Guitarist", "Okay Alexander") is usually the start of
    /// something (test C run 28: "Very nice Guitarist" … "I'm putting you here" was lost while he answered the praise).
    /// Greetings and goodbyes are not included: they are complete.
    static func isNameWithPraise(_ transcript: String, profiles: [ObjectProfile]) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard words.count >= 2, words.count <= 5 else { return false }
        let names = Set(profiles.flatMap(\.addressWords) + ["the"])
        let filler: Set<String> = ["very", "nice", "good", "great", "wonderful", "beautiful", "lovely", "well", "done", "thanks", "thank",
                                   "you", "okay", "ok", "alright", "right", "cool", "wow", "so", "now", "and", "oh", "amazing", "perfect",
                                   "excellent", "awesome", "brilliant", "bravo", "my", "dear", "friend"]
        guard words.contains(where: { names.contains($0) && $0 != "the" }) else { return false }
        return words.allSatisfy { names.contains($0) || filler.contains($0) }
    }

    /// Build 48: wider (run 13: the first "play me a tune" went to the model, which talked about tunes and played
    /// nothing). Any "play", "strum" or "serenade" counts, and "a song"/"another tune" too, unless the sentence is a
    /// question about the past or about how ("how long have you played?").
    static func asksForMusic(_ transcript: String) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard let first = words.first else { return false }
        let set = Set(words)
        let forMe = !set.isDisjoint(with: ["me", "us", "something", "anything", "another", "song", "tune", "piece"])
        // Build 50: a question about playing is answered ("when did you start playing guitar?", "what do you like about
        // playing?"); a request still plays ("can you play me something?", "what can you play for me?").
        let question = ["how", "why", "when", "where", "who", "what", "which", "did", "do", "does", "have", "had", "were",
                        "was", "is", "are"].contains(first)
        if question { return forMe && !set.isDisjoint(with: ["play", "strum", "sing"]) && !set.contains("playing") }
        if !set.isDisjoint(with: ["play", "playing", "strum", "strumming", "serenade"]) { return true }
        return !set.isDisjoint(with: ["song", "tune", "piece", "music"]) && !set.isDisjoint(with: ["me", "us", "a", "another", "some", "sing"])
    }
}

/// When a second figurine cuts in on your conversation with the first (build 19): always if you mention it, otherwise
/// now and then, and never from across a large room. Parameters are first guesses (built, untested).
enum Interjection {
    static let maxDistance = 6.0
    /// Build 28: unprompted asides are rare (test C run 2: the Guitarist cut in after three of Alexander's four
    /// replies, which Aris found too often). Mentioning the other figurine still always brings it in.
    /// Build 45: no unprompted asides at all (test C run 10: Aris had no part to play while the figurines talked).
    static let chance = 0.0
    static let minTurnsBetween = 4
    static func shouldInterject(mentionsOther: Bool, turnsSinceLast: Int, otherDistance: Double, roll: Double) -> Bool {
        guard otherDistance.isFinite, otherDistance <= maxDistance else { return false }
        if mentionsOther { return true }
        return turnsSinceLast >= minTurnsBetween && roll < chance
    }
}

/// Leaving a figurine while it talks (build 21). Neither facing away nor distance within the floor is leaving: you can
/// turn your back, or cross to the far side of the room, and the voice keeps coming from where the figurine stands,
/// quieter with distance. A figurine wraps up only when you have stopped at the other figurine or gone to another floor
/// (the phone's barometer reports a height change of 2 m or more; one storey is about 2.5–3 m).
enum WalkAway {
    /// Build 27: 1.5 m (was 2 m); one storey is about 2.5–3 m and the barometer lags a few seconds behind a climb.
    static let floorChange = 1.5
    /// Build 33: back on the figurines' floor only below 0.8 m, so the state does not flip half-way down the stairs
    /// (test C run 4 reported "back" at +1.5 m while Aris was still on the stairs).
    static let backOnFloor = 0.8
    static func otherFloor(altitudeChange: Double?) -> Bool {
        guard let altitudeChange, altitudeChange.isFinite else { return false }
        return abs(altitudeChange) >= floorChange
    }
    static func detected(engagedElsewhere: Bool, altitudeChange: Double?) -> Bool {
        engagedElsewhere || otherFloor(altitudeChange: altitudeChange)
    }
    /// Build 48: with the camera, its height changes at once on the stairs (the barometer took about 7 s to pass 1.5 m in
    /// test C run 13). Up 0.5 m (three stairs) or down 0.8 m is another floor; back within 0.3 m is the same floor.
    /// Down needs more, because sitting on the couch lowers a belt-worn camera by about half a metre.
    static func otherFloor(cameraHeightChange h: Double?) -> Bool {
        guard let h, h.isFinite else { return false }
        return h >= 0.5 || h <= -0.8
    }
    static let cameraBackOnFloor = 0.3
    /// Build 49, leaving for the other figurine: closing in on it at 0.3 m/s or more (over the last second) while
    /// already 1 m farther from the speaker than your nearest point in the last 8 s, for 0.6 s. Closing speed, not
    /// direction: in run 13 the walk to the Guitarist curved 40–80° off the straight line yet closed in at about
    /// 0.5 m/s. Replayed on run 13 this fires about 2.7 m from Alexander (simulated); the old rule (nearer the other by
    /// 0.5 m) fired at 4.5 m, nearly on arrival.
    static func leaving(closingOnOther: Double, movedAwayMetres: Double, recedingFromSpeaker: Double = 1,
                        otherMinusSpeakerMetres: Double = 0) -> Bool {
        // Build 51: and moving away from the speaker (0.2 m/s or more). In test C run 14 Aris wandered to the kitchen,
        // away from both, and turned back: closing on the Guitarist at 0.5 m/s, but on Alexander too, and it fired.
        // Build 60: and about halfway, the other no more than 0.3 m farther than the speaker. In runs 19 and 20 it fired
        // 2.5 and 2.8 m from the Guitarist with Alexander 3.4 and 5.3 m away (Aris: "I haven't actually left"); the
        // leaves Aris accepted in runs 14, 15 and 18 fired with the two about equally far (device-measured).
        closingOnOther >= 0.3 && movedAwayMetres >= 1.0 && recedingFromSpeaker >= 0.2 && otherMinusSpeakerMetres <= halfwayMarginMetres
    }
    static let halfwayMarginMetres = 0.3
    static let leavingHoldSeconds = 0.6
}
/// A slight colour from what the figurine is made of (build 19): pewter gets a faint metallic ring (a short feedback
/// comb and a presence peak), bronze a warmer body (low-mid lift and a longer, softer comb). Loudness (RMS) is kept,
/// so only the character changes. A design guess, not a physical model of the material.
enum VoiceTimbre {
    static func apply(_ samples: inout [Float], sampleRate: Double, material: ObjectProfile.Material) {
        guard samples.count > 16, sampleRate > 8000 else { return }
        let before = rms(samples)
        switch material {
        case .pewter:
            peaking(&samples, sampleRate: sampleRate, frequency: 3200, gainDB: 4, q: 1.8)
            comb(&samples, delay: Int(0.0009 * sampleRate), feedback: 0.45, mix: 0.22)
        case .bronze:
            peaking(&samples, sampleRate: sampleRate, frequency: 220, gainDB: 3, q: 0.8)
            peaking(&samples, sampleRate: sampleRate, frequency: 900, gainDB: 2, q: 1)
            comb(&samples, delay: Int(0.0023 * sampleRate), feedback: 0.3, mix: 0.12)
        }
        let after = rms(samples)
        if before > 0, after > 0 { let k = before / after; for n in samples.indices { samples[n] *= k } }
        let peak = samples.map { abs($0) }.max() ?? 0
        if peak > 0.98 { let k = 0.98 / peak; for n in samples.indices { samples[n] *= k } }
    }

    static func rms(_ x: [Float]) -> Float {
        guard !x.isEmpty else { return 0 }
        return (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot()
    }

    /// RBJ peaking equaliser.
    static func peaking(_ x: inout [Float], sampleRate: Double, frequency: Double, gainDB: Double, q: Double) {
        let a = pow(10, gainDB / 40), w = 2 * Double.pi * frequency / sampleRate, alpha = sin(w) / (2 * q)
        let b0 = 1 + alpha * a, b1 = -2 * cos(w), b2 = 1 - alpha * a
        let a0 = 1 + alpha / a, a1 = -2 * cos(w), a2 = 1 - alpha / a
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        for n in x.indices {
            let x0 = Double(x[n])
            let y0 = (b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0
            x2 = x1; x1 = x0; y2 = y1; y1 = y0
            x[n] = Float(y0)
        }
    }

    static func comb(_ x: inout [Float], delay: Int, feedback: Float, mix: Float) {
        guard delay > 0, delay < x.count else { return }
        var line = [Float](repeating: 0, count: x.count)
        for n in x.indices { line[n] = (n >= delay ? x[n - delay] + feedback * line[n - delay] : 0) }
        for n in x.indices { x[n] += mix * line[n] }
    }
}

/// An original short flamenco-style phrase, synthesized in the app with Karplus–Strong plucked strings:
/// an Andalusian cadence (Am–G–F–E) strummed, then a short Phrygian run resolving on E. No recorded or
/// third-party music is used.
enum GuitarSynth {
    /// A short strummed flourish (about 1.6 s) the Guitarist plays as he greets you.
    static func flourish(sampleRate: Double, seed: UInt64 = 11) -> [Float] {
        render(sampleRate: sampleRate, seed: seed, flourishOnly: true)
    }

    static func render(sampleRate: Double, seed: UInt64 = 7, flourishOnly: Bool = false) -> [Float] {
        var rng = seed
        func random() -> Float {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int64(bitPattern: rng >> 11) % 2001) / 1000 - 1
        }
        func midi(_ n: Double) -> Double { 440 * pow(2, (n - 69) / 12) }
        let duration = flourishOnly ? 1.8 : 11.0
        var out = [Float](repeating: 0, count: Int(duration * sampleRate))
        func pluck(_ note: Double, at time: Double, gain: Float, decay: Float = 0.996) {
            let period = max(2, Int(sampleRate / midi(note)))
            var line = (0..<period).map { _ in random() * gain }
            let start = Int(time * sampleRate)
            let length = min(out.count - start, Int(2.2 * sampleRate))
            guard start >= 0, length > 0 else { return }
            var i = 0
            for n in 0..<length {
                let j = (i + 1) % period
                let value = line[i]
                line[i] = decay * 0.5 * (line[i] + line[j])
                out[start + n] += value
                i = j
            }
        }
        // Chord voicings (MIDI notes, low to high).
        let am: [Double] = [45, 52, 57, 60, 64], g: [Double] = [43, 47, 50, 55, 59, 67]
        let f: [Double] = [41, 48, 53, 57, 60, 65], e: [Double] = [40, 47, 52, 56, 59, 64]
        func strum(_ chord: [Double], at time: Double, down: Bool = true, gain: Float = 0.22) {
            let notes = down ? chord : chord.reversed()
            for (k, note) in notes.enumerated() { pluck(note, at: time + Double(k) * 0.018, gain: gain) }
        }
        if flourishOnly {
            // Rasgueado-like: quick down, up, down on E, then let it ring.
            strum(e, at: 0.05, gain: 0.2); strum(e, at: 0.2, down: false, gain: 0.14); strum(e, at: 0.32, gain: 0.24)
            let fade = Int(0.5 * sampleRate)
            for n in 0..<fade { out[out.count - 1 - n] *= Float(n) / Float(fade) }
            let peak = out.map { abs($0) }.max() ?? 1
            if peak > 0 { for n in out.indices { out[n] *= 0.25 / peak } }
            return out
        }
        var t = 0.2
        for chord in [am, g, f, e] {
            strum(chord, at: t); strum(chord, at: t + 0.45, down: false, gain: 0.15)
            strum(chord, at: t + 0.7, gain: 0.18); strum(chord, at: t + 0.95, gain: 0.2)
            t += 1.5
        }
        // Phrygian run on E (E F G A B C D E) and back down, resolving on an E chord.
        let run: [Double] = [64, 65, 67, 69, 71, 72, 74, 76, 74, 72, 71, 69, 67, 65, 64]
        for (k, note) in run.enumerated() { pluck(note, at: t + Double(k) * 0.14, gain: 0.3, decay: 0.994) }
        t += Double(run.count) * 0.14 + 0.15
        strum(e, at: t, gain: 0.26); strum(e, at: t + 0.12, down: false, gain: 0.16)
        // Fade the tail and normalise to a peak of 0.8.
        let fade = Int(1.0 * sampleRate)
        for n in 0..<fade { out[out.count - 1 - n] *= Float(n) / Float(fade) }
        let peak = out.map { abs($0) }.max() ?? 1
        // Build 41: peak 0.3 (was 0.8). In the run 7 recording the piece played about 10 dB louder than the
        // Guitarist's own voice from the same place, so it swamped the distance and direction cues.
        if peak > 0 { for n in out.indices { out[n] *= 0.3 / peak } }
        return out
    }
}

/// Lines that need no language model (build 28): a song request goes straight to the Guitarist's piece, and a failed
/// reply gets an in-character line instead of silence (test C run 2: three Guitarist replies failed with on-device
/// model errors and the visitor heard nothing).
extension ObjectProfile {
    var songIntros: [String] {
        canPlayMusic ? ["Mira, this one is for you.", "Vale. Listen to this.", "Of course. A little something from Andalusia.",
                        "With pleasure. Here's one I wrote by the sea.", "Okay, okay. Just for you."] : []
    }
    var identityLines: [String] {
        canPlayMusic
            ? ["Nobody uses my name, amigo. Everyone just calls me the Guitarist.", "I'm the Guitarist. That's all anyone needs, and the guitar does the rest."]
            : ["I am Alexander, son of Philip, king of Macedon. Men called me the Great.",
               "Alexander of Macedon, son of Philip and Olympias. I was king before I was twenty-one."]
    }
    /// Build 47: when you come back to a figurine you already met (run 11: "You have returned" was a first greeting).
    var returnGreetings: [String] {
        canPlayMusic ? ["Hey, {name}, you're back!", "Ey, {name}. Welcome back, amigo.", "{name}! Back again."]
                     : ["There you are, {name}.", "Ah, {name}. You have returned.", "Back again, {name}."]
    }
    /// Build 53: after "where is he?" put to the other figurine, this one calls out from where it stands, so you hear it.
    var hereLines: [String] {
        canPlayMusic ? ["Over here, amigo!", "Aquí! Over here!", "Here, amigo! This way."]
                     : ["Here.", "I am here.", "Over here."]
    }
    /// Build 47: your saying only its name ("Alexander?") while you are with it: it answers like a person would.
    /// In run 11 a bare "Alexander" went to the model and got a 15 s speech about who he is.
    var attentionLines: [String] {
        canPlayMusic ? ["Sí, {name}?", "Yeah, amigo?", "I'm listening.", "Mm? What's up?"]
                     : ["Yes, {name}?", "I am listening.", "{name}. Speak.", "Yes?"]
    }
    var fallbackLines: [String] {
        canPlayMusic
            ? ["Sorry, I lost the rhythm there. Say it again?", "Hmm, my mind wandered to the strings. Ask me once more?",
               "Sorry, what was that? I was tuning."]
            : ["Forgive me, my thoughts wandered. Ask me again.", "Say that once more. The years make a king slow.",
               "I was elsewhere, at the Granicus perhaps. Again?"]
    }
}

/// Build 38: the two figurines together, so that where you stand and which way you face matters. Standing between
/// them, they talk across you; a question meant for the other one is handed over with where he is; the Guitarist
/// plays quietly from his own table while Alexander talks, as a second sound with its own place; and they notice
/// which of them you turned to. Scripted lines: no model call, so no rate limit and no delay.
enum Duet {
    struct Line: Equatable { let speaker: String; let text: String; var strum = false }
    static let alexander = "alexander", guitarist = "guitarist"

    /// The angle between two directions as heard (degrees, 0–180).
    static func separationDegrees(_ a: Double, _ b: Double) -> Double {
        var d = abs(a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d = 360 - d }
        return d
    }

    /// Standing between them: about equally far from both (the farther no more than 30% farther than the nearer),
    /// within 5 m, and the two at least 140° apart as heard. Build 45 allowed a factor of two (2 m and 4 m), which is
    /// not between (Aris); in test C run 10 the build 38 rule fired 1.3 m from Alexander with the Guitarist 5 m behind.
    static func isBetween(azimuthA: Double, distanceA: Double, azimuthB: Double, distanceB: Double) -> Bool {
        let near = min(distanceA, distanceB), far = max(distanceA, distanceB)
        return near >= 1 && far <= 5 && far <= 1.3 * near && separationDegrees(azimuthA, azimuthB) >= 140
    }

    /// Where a figurine is relative to your nose (degrees, positive = right), in words.
    /// Build 53: "Where is Alexander?" asked to the Guitarist (or the other way round) is answered from where you
    /// stand now: the direction off your nose (whereIs) and how far.
    static func howFar(metres d: Double) -> String {
        if d < 1.5 { return "right next to you" }
        if d < 3 { return "a few steps away" }
        if d < 5.5 { return "across the room" }
        return "a good walk away"
    }
    static func whereLines(from speaker: String) -> [String] {
        speaker == alexander
            ? ["The musician is {where}, {far}.", "He is {where}, {far}. You will hear him before you see him.",
               "Ah, the noisy one. He is {where}, {far}."]
            : ["The king? He's {where}, {far}.", "Alexander's {where}, {far}. Say hi from me.",
               "He's {where}, {far}. Can't miss him, he's the one standing very straight."]
    }

    /// Build 55: clock directions (run 17: "to your left" for the Guitarist at Aris's seven o'clock was wrong enough to
    /// mislead; Aris suggested clock directions). 12 is straight ahead, 3 to your right, 6 behind, 9 to your left.
    static func whereIs(azimuthDegrees a: Double) -> String {
        if abs(a) <= 15 { return "straight ahead of you" }
        let words = ["twelve", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven"]
        let hour = ((Int((a / 30).rounded()) % 12) + 12) % 12
        let clock = "at your \(words[hour]) o'clock"
        return abs(a) >= 120 ? "behind you, " + clock : clock
    }

    /// The Guitarist's quiet playing under Alexander's voice, relative to a voice at the same distance; and the level
    /// it falls to while you speak.
    /// Build 39: −18 dB (was −9 dB): too loud in run 6.
    static let backgroundDB: Float = -18
    /// Build 45: off. Wandering while a figurine talks is allowed; nobody tells you to turn round.
    static let callsYouBack = false
    static let silentDB: Float = -60

    /// Whether the Guitarist plays under this reply of Alexander's: often when you stand between them, sometimes once
    /// you have been talking with Alexander for a while; at most three times, a minute apart, and not from far away.
    static func shouldPlayUnder(between: Bool, turnsWithAlexander: Int, secondsSinceLast: Double, playsSoFar: Int,
                                guitaristDistance: Double, roll: Double) -> Bool {
        guard playsSoFar < 3, secondsSinceLast >= 60, guitaristDistance <= 7 else { return false }
        if between { return roll < 0.8 }
        return turnsWithAlexander >= 2 && roll < 0.35
    }

    /// Whether they talk across you after a reply: only when you stand between them, 45 s apart, three times at most.
    static func shouldExchange(between: Bool, secondsSinceLast: Double, exchangesSoFar: Int) -> Bool {
        between && secondsSinceLast >= 45 && exchangesSoFar < 3
    }

    /// A question for Alexander that belongs to the Guitarist ("play me something", anything about the guitar).
    static func belongsToGuitarist(_ transcript: String) -> Bool {
        let t = transcript.lowercased()
        let words = Set(t.split { !$0.isLetter }.map(String.init))
        if SpeechText.asksForMusic(transcript) { return true }
        // Build 52: a question about the Guitarist himself, or a message for him, is Alexander's to answer (he says it
        // to him); only questions about guitars and flamenco are handed over.
        if SpeechText.asksToSpeakTo(ObjectProfile.guitarist, in: transcript) { return false }
        if ["you think", "your opinion", "do you like", "you feel", "about him", "of him"].contains(where: { t.contains($0) }) { return false }
        return !words.isDisjoint(with: ["guitar", "flamenco", "guitars"])
    }

    /// A question for the Guitarist that belongs to Alexander (battles, Macedon, Persia...), unless it asks for an opinion.
    static func belongsToAlexander(_ transcript: String) -> Bool {
        let t = transcript.lowercased()
        let words = Set(t.split { !$0.isLetter }.map(String.init))
        let history: Set<String> = ["battle", "battles", "war", "wars", "persia", "persian", "persians", "macedon", "macedonia",
                                    "aristotle", "empire", "conquest", "conquests", "conquer", "army", "armies", "bucephalus", "babylon"]
        guard !words.isDisjoint(with: history) else { return false }
        return !["you think", "your opinion", "do you like", "you feel"].contains { t.contains($0) }
    }

    static func handOverLines(from speaker: String, song: Bool) -> [String] {
        if speaker == alexander {
            return song ? ["I am no musician. Ask him. He is {where}.", "Music is his art, not mine. He is {where}."]
                        : ["The guitar? That is his art, not mine. Ask him. He is {where}.",
                           "Ask the musician. He is {where}, and he will never stop talking about it."]
        }
        return ["Battles? Not my thing, amigo. Ask the king. He's {where}.", "That's history. Ask Alexander, he's {where}."]
    }

    /// They talk across you (you are standing between them).
    static let exchanges: [[Line]] = [
        [Line(speaker: guitarist, text: "Hey, Alexander. Did they have guitars in Macedon?"),
         Line(speaker: alexander, text: "We had the lyre. My teacher said music shapes the soul."),
         Line(speaker: guitarist, text: "Then my soul is in very good shape.")],
        [Line(speaker: alexander, text: "Musician. In my day, singers marched with my army."),
         Line(speaker: guitarist, text: "I march for nobody. Only for the rhythm."),
         Line(speaker: alexander, text: "Then you would have made a poor soldier."),
         Line(speaker: guitarist, text: "And the best one at the campfire.")],
        [Line(speaker: guitarist, text: "Psst, {name}. Ask him about the elephants."),
         Line(speaker: alexander, text: "I heard that. The elephants at the Hydaspes were no laughing matter.")],
        [Line(speaker: guitarist, text: "{name}, you're standing right between us. Pick a side."),
         Line(speaker: alexander, text: "There are no sides. There is only mine.")],
        [Line(speaker: alexander, text: "Tell me, musician. What would you play for a king?"),
         Line(speaker: guitarist, text: "For a king? Something short. Kings get bored.")],
    ]

    /// Alexander reacts to the Guitarist playing under his reply.
    /// Build 39: Alexander breaks off his reply to complain, the Guitarist stops (his guitar fades on his line),
    /// and Alexander resumes. In run 6 the guitar just played on under the story, which felt random.
    static let musicReactions: [[Line]] = [
        [Line(speaker: alexander, text: "That music again. Can a king not finish a sentence?"),
         Line(speaker: guitarist, text: "Sorry, sorry. I'll stop.")],
        [Line(speaker: alexander, text: "Musician, softer, please. I am in the middle of a story."),
         Line(speaker: guitarist, text: "Okay, okay. Go on, I'm listening.")],
        [Line(speaker: alexander, text: "Even Aristotle never interrupted me with strings."),
         Line(speaker: guitarist, text: "Fine. Strings down, your majesty.")],
    ]

    /// You turned towards the Guitarist while he played under Alexander's reply.
    static let jealousy: [[Line]] = [
        [Line(speaker: alexander, text: "Is his strumming more interesting than my story?"),
         Line(speaker: guitarist, text: "Don't be jealous, Alexander. I'll stop.")],
        [Line(speaker: alexander, text: "I see where your ears went, {name}. Musician, enough."),
         Line(speaker: guitarist, text: "Okay, okay. Back to the king.")],
    ]

    /// How Alexander picks up his reply after the interruption.
    static let resumeLeads = ["As I was saying.", "Now. Where was I? Ah, yes.", "Where was I? Yes."]
    /// Seconds of guitar before Alexander breaks off to react (build 39).
    static let reactAfterSeconds = 4.0
    /// The guitar starts this long into Alexander's reply.
    static let underDelaySeconds = 2.0

    /// You stood with your back to Alexander while he spoke (no music, no one else to look at).
    static func turnedAway(_ speaker: String) -> [String] {
        speaker == alexander
            ? ["I am over here, {name}. Kings are not used to talking to backs.",
               "You turn your back on a king? Bold. I am over here.", "Over here, {name}. The story is this way."]
            : ["Hey, over here, {name}.", "I'm over here, amigo.", "Psst. This way, {name}."]
    }

    /// How long you must have faced away from the speaker (stationary) or towards the Guitarist for a reaction.
    /// Build 39: 3 s in a row (was 4 s in total): in run 6 the longest was 3.6 s and nothing happened.
    static let turnedAwaySeconds = 3.0
    static let turnedTowardSeconds = 1.5
    /// Facing away: the speaker more than 110° off your nose; facing the other: within 45°.
    static let awayDegrees = 110.0
    static let towardDegrees = 45.0
}

extension GuitarSynth {
    /// Build 38: quiet fingerpicking to play under Alexander's voice from the Guitarist's table: a slow Am–G–F–E
    /// pattern, varied by the seed, with a long fade in and out (about `duration` seconds, original, synthesized).
    static func noodle(sampleRate: Double, seed: UInt64, duration: Double = 24) -> [Float] {
        var rng = seed &+ 0x9E3779B97F4A7C15
        func random() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(1 << 53)
        }
        var out = [Float](repeating: 0, count: Int(duration * sampleRate))
        func pluck(_ note: Double, at time: Double, gain: Float) {
            let period = max(2, Int(sampleRate / (440 * pow(2, (note - 69) / 12))))
            var line = (0..<period).map { _ in Float(random() * 2 - 1) * gain }
            let start = Int(time * sampleRate)
            let length = min(out.count - start, Int(1.8 * sampleRate))
            guard start >= 0, length > 0 else { return }
            var i = 0
            for n in 0..<length {
                let j = (i + 1) % period
                let value = line[i]
                line[i] = 0.995 * 0.5 * (line[i] + line[j])
                out[start + n] += value
                i = j
            }
        }
        // Bass note, then three upper notes, per chord; the order of the upper notes varies by seed.
        let chords: [(bass: Double, upper: [Double])] = [(45, [57, 60, 64]), (43, [55, 59, 62]), (41, [57, 60, 65]), (40, [56, 59, 64])]
        var t = 0.3, k = 0
        while t < duration - 2.5 {
            let chord = chords[k % chords.count]
            pluck(chord.bass, at: t, gain: 0.22)
            var upper = chord.upper
            if random() < 0.5 { upper.reverse() }
            for (m, note) in (upper + [upper[1]]).enumerated() {
                let jitter = (random() - 0.5) * 0.03
                pluck(note + (random() < 0.12 ? 12 : 0), at: t + 0.34 * Double(m + 1) + jitter, gain: 0.13)
            }
            t += 1.7; k += 1
        }
        let fadeIn = Int(2.0 * sampleRate), fadeOut = Int(2.5 * sampleRate)
        for n in 0..<min(fadeIn, out.count) { out[n] *= Float(n) / Float(fadeIn) }
        for n in 0..<min(fadeOut, out.count) { out[out.count - 1 - n] *= Float(n) / Float(fadeOut) }
        let peak = out.map { abs($0) }.max() ?? 1
        if peak > 0 { for n in out.indices { out[n] *= 0.6 / peak } }
        return out
    }
}

/// Build 42: story beats instead of a fixed timeline. In run 8 (build 41's guided scene) the timeline assumed a walk
/// it could not see: it waited for steps Aris had already taken, the guitar came only after Alexander had finished,
/// and the scene ended on a clock. Aris wants to explore freely. Now the free conversation runs throughout (ask anyone
/// anything, at any time) and the scene lives in beats that fire on where you are and what you do:
/// - Alexander tells the Bucephalus story in four short parts while you stay near him and are quiet.
/// - During the second part the Guitarist's playing swells and cuts in mid-sentence; Alexander breaks off, the
///   Guitarist apologises and invites you over, and Alexander picks up the sentence he lost.
/// - Wander while he talks and he keeps going (his voice just gets farther); he breaks off only when you are clearly
///   going to the Guitarist, go upstairs, or are over 6 m away (build 43), and picks it up when you come back.
/// - The Guitarist plays quietly from his table between conversations, stops when you walk up, greets you, and plays
///   his piece if you linger. He calls you over once the story is done; Alexander calls you back if it is not.
/// - When both have happened and you go quiet, they say goodbye together and the scene ends.
enum SceneBeats {
    typealias Line = Duet.Line
    static let a = Duet.alexander, g = Duet.guitarist

    static let storyParts = [
        "Let me tell you about my horse. When I was a boy, my father was offered a black stallion that nobody could ride. Bucephalus, they called him.",
        "The grooms whipped him and shouted at him, and he only grew wilder. But I had been watching him, and I saw what they had missed. He was afraid of his own shadow.",
        "So I turned his head towards the sun, so that his shadow fell behind him. I spoke to him softly, stroked his neck, and swung myself onto his back.",
        "I rode him in front of the whole court. My father wept, and told me Macedon would be too small for me. He was right.",
    ]
    /// Quiet seconds near Alexander before the story starts (time to ask him something first), and between parts.
    static let storyStartQuietSeconds = 6.0
    static let storyContinueQuietSeconds = 2.5
    /// Near enough to Alexander for the story (tracked metres), or to the Guitarist for his piece.
    static let nearMetres = 3.0
    /// The guitar cuts in during this part (0-based), this long after the part was asked for (rendering takes ~0.7 s).
    static let interruptPart = 1
    static let interruptAfterSeconds = 3.8
    /// The swell, then Alexander breaks off this long after it.
    static let interruptDB: Float = -9
    static let breakOffAfterSwellSeconds = 1.2
    /// The Guitarist's quiet playing between conversations: a 30 s stretch, then 15–25 s rest.
    static let idleGuitarDB: Float = -16
    static let idleGuitarSeconds = 30.0
    static let idleGuitarRest: ClosedRange<Double> = 15...25
    /// He stops playing when you walk up to him (tracked metres).
    static let guitarStopsWithinMetres = 2.2
    static let songAfterQuietSeconds = 6.0
    static let invitationQuietSeconds = 3.0
    static let endQuietSeconds = 10.0
    /// The scene closes at the next quiet moment after this, whatever has happened.
    static let maxSeconds = 360.0

    static let interruption: [Line] = [
        Line(speaker: a, text: "That music again! Can a king not finish a sentence?"),
        Line(speaker: g, text: "Sorry, sorry! {name}, come and see me when he is done. I will play you something properly."),
    ]
    static let walkAwayLines = ["Leaving in the middle of my story? Very well, I shall keep it for you.", "Go on, then. The horse will keep.",
                                "Off to the musician, in the middle of my story? Go, then. I shall keep it for you."]
    static let returnLeads = ["Ah, you came back. As I was saying.", "There you are. Where was I? Ah, yes."]
    static let afterQuestionLeads = ["Now, my horse.", "But the horse. Where was I? Yes."]
    static let invitations = ["{name}! Now that the king is done, come over here. I have something for you.",
                              "Psst, {name}. Over here, by the couch."]
    static let callBack: [Line] = [
        Line(speaker: a, text: "{name}! When he is done with you, come back. I was telling you about my horse."),
        Line(speaker: g, text: "Go, go. Never keep a king waiting."),
    ]
    static let songLeads = ["Since you are here, listen to this one.", "Stay a moment. This one is new."]
    static let farewell: [Line] = [
        Line(speaker: a, text: "Go well, {name}."),
        Line(speaker: g, text: "Adiós, amigo!"),
    ]

    /// Build 43: beyond this, you have left the storyteller whatever else is true (tracked metres).
    static let leftRoomMetres = 6.0
    /// Mid-part, you left the storyteller: walking, and either clearly nearer the Guitarist (by half a metre: past the
    /// middle of the room, not just near it) or over 6 m away. Wandering anywhere else keeps the story going (Aris,
    /// 4 Dec 2026; build 42 broke off at 3 m, most of the way across a room with the figurines 4.6 m apart). Going upstairs
    /// is handled by the floor rule.
    static func walkedAway(alexanderDistance: Double, guitaristDistance: Double, walking: Bool) -> Bool {
        walking && (guitaristDistance < alexanderDistance - 0.5 || alexanderDistance > leftRoomMetres)
    }

    /// The next story part may start once you have been quiet. The first part needs you near Alexander (within 3 m, or
    /// his partner within 4 m); later parts only need you not to have gone elsewhere (nearer him than the Guitarist,
    /// within 6 m), so the story goes on while you wander.
    static func storyMayStart(part: Int, distance: Double, guitaristDistance: Double, isPartner: Bool, quietSeconds: Double) -> Bool {
        guard part < storyParts.count else { return false }
        let near = part == 0 ? distance <= nearMetres || (isPartner && distance <= 4)
                             : distance <= leftRoomMetres && distance < guitaristDistance
        return near && quietSeconds >= (part == 0 ? storyStartQuietSeconds : storyContinueQuietSeconds)
    }

    /// Both main beats have happened (or time is up), and you have been quiet: the goodbye.
    static func shouldEnd(storyDone: Bool, songPlayed: Bool, elapsed: Double, quietSeconds: Double) -> Bool {
        (storyDone && songPlayed && quietSeconds >= endQuietSeconds) || (elapsed >= maxSeconds && quietSeconds >= 4)
    }
}
