import Foundation

// Checks the build 17 engagement rules, reply splitting, addressing and the synthesized piece (pure logic, on the Mac).
@main
enum EngagementChecks {
    static func main() {
        var failures = 0
        func check(_ ok: Bool, _ message: String) { if !ok { failures += 1 }; print((ok ? "  ok   " : "  FAIL ") + message) }

        // Standing 1.5 m from Alexander and facing him: engaged after the dwell, not before.
        var e = Engagement()
        let facing = [Engagement.Observation(id: "alexander", azimuthDegrees: 5, distance: 1.5),
                      Engagement.Observation(id: "guitarist", azimuthDegrees: 80, distance: 3)]
        var changes: [Engagement.Change] = []
        for k in 0...8 { changes += e.update(time: Double(k) * 0.1, observations: facing, speed: 0) }
        check(changes.isEmpty, "no greeting before the 1 s dwell")
        for k in 9...12 { changes += e.update(time: Double(k) * 0.1, observations: facing, speed: 0) }
        check(changes == [.engaged("alexander")], "facing and still for 1 s engages Alexander only")

        // Walking past at about 1 m/s while looking at the Guitarist: no greeting.
        var w = Engagement()
        var passing: [Engagement.Change] = []
        for k in 0..<30 {
            passing += w.update(time: Double(k) * 0.1,
                                observations: [.init(id: "guitarist", azimuthDegrees: 10, distance: 1.2)], speed: 1.0)
        }
        check(passing.isEmpty, "walking past without stopping does not engage")
        check(Engagement.interest(azimuthDegrees: 90, distance: 1, speed: 0) < 0.05, "looking 90° away gives almost no interest")
        check(Engagement.interest(azimuthDegrees: 0, distance: 5, speed: 0) == 0, "4 m or farther gives no interest")

        // Release only after interest stays low for 2 s (hysteresis).
        var away: [Engagement.Change] = []
        let lookingAway = [Engagement.Observation(id: "alexander", azimuthDegrees: 100, distance: 1.5)]
        for k in 13...30 { away += e.update(time: Double(k) * 0.1, observations: lookingAway, speed: 0) }
        check(away.isEmpty, "a short glance away keeps the engagement")
        for k in 31...36 { away += e.update(time: Double(k) * 0.1, observations: lookingAway, speed: 0) }
        check(away == [.disengaged("alexander")], "2 s looking away releases it")

        // Addressing.
        check(Engagement.addressee(named: "guitarist", interest: ["alexander": 0.9])?.id == "guitarist", "a name wins over facing")
        check(Engagement.addressee(named: nil, interest: ["alexander": 0.8, "guitarist": 0.3])?.id == "alexander", "otherwise the most interesting object")
        check(Engagement.addressee(named: nil, interest: ["alexander": 0.1, "guitarist": 0.2]) == nil, "nobody faced: stay quiet")
        let profiles = ObjectProfile.all
        check(SpeechText.namedObject(in: "Alexander, who taught you?", profiles: profiles) == "alexander", "name found in the question")
        check(SpeechText.namedObject(in: "Hey guitarist, play me something", profiles: profiles) == "guitarist", "the Guitarist's name found")
        check(SpeechText.namedObject(in: "Where did you grow up?", profiles: profiles) == nil, "no name, no addressee by name")
        check(SpeechText.asksForMusic("Can you play me one of your best songs?"), "music request recognised")
        check(!SpeechText.asksForMusic("Where did you play as a child?"), "not every 'play' is a music request")

        // Sentence split for faster replies.
        let split = SpeechText.firstSentence(of: "Aristotle taught me. He shaped how I saw the world. I still argue with him.")
        check(split.first == "Aristotle taught me." && split.rest.hasPrefix("He shaped"), "first sentence split off")
        check(SpeechText.firstSentence(of: "Yes. That was in 334 BCE.").first == "Yes. That was in 334 BCE.", "a one-word first sentence is not split off")
        check(SpeechText.firstSentence(of: "No full stop here").rest.isEmpty, "a single sentence stays whole")

        // Greetings: the name is filled in, or removed cleanly.
        check(ObjectProfile.fill("Hey {name}!", name: "Aris") == "Hey Aris!", "greeting uses the name")
        check(ObjectProfile.fill("Ah, {name}. You have come back.", name: "") == "Ah. You have come back.", "greeting without a name reads cleanly")
        check(ObjectProfile.fill("{name}! Ask me anything.", name: " ") == "Ask me anything.", "leading name removed cleanly")
        let g = ObjectProfile.guitarist
        check((0..<20).allSatisfy { _ in g.greeting(name: "", avoiding: g.greetings[0]) != g.greetings[0] }, "a greeting is not repeated twice in a row")
        let flourish = GuitarSynth.flourish(sampleRate: 22050)
        check(flourish.count < 22050 * 2 && flourish.allSatisfy { $0.isFinite }, "the greeting strum is short and finite")

        // The synthesized piece.
        let piece = GuitarSynth.render(sampleRate: 22050)
        let peak = piece.map { abs($0) }.max() ?? 0
        check(abs(Double(piece.count) / 22050 - 11) < 0.01, "piece lasts 11 s")
        check(piece.allSatisfy { $0.isFinite } && abs(peak - 0.3) < 0.01, String(format: "piece is finite and normalised (peak %.2f, build 41)", peak))
        check(GuitarSynth.render(sampleRate: 22050) == piece, "piece is deterministic")

        // Build 19: interjections, walking away, relocation phrases and material voices.
        check(Interjection.shouldInterject(mentionsOther: true, turnsSinceLast: 0, otherDistance: 3, roll: 0.99), "mentioning the other figurine always brings an aside")
        check(!Interjection.shouldInterject(mentionsOther: true, turnsSinceLast: 5, otherDistance: 7, roll: 0), "no aside from more than 6 m away")
        check(!Interjection.shouldInterject(mentionsOther: false, turnsSinceLast: 3, otherDistance: 2, roll: 0), "no unprompted aside within four turns of the last (build 28)")
        check(!Interjection.shouldInterject(mentionsOther: false, turnsSinceLast: 9, otherDistance: 2, roll: 0), "no unprompted asides at all (build 45)")
        check(ObjectProfile.guitarist.songIntros.count > 0 && ObjectProfile.alexander.songIntros.isEmpty
              && !ObjectProfile.alexander.fallbackLines.isEmpty, "song intros for the Guitarist only; fallback lines for both")
        check(SpeechText.asksForMusic("Guitarist, play me something"), "play me something is a song request")
        check(SpeechText.soundsUnfinished("What do you think about that") && !SpeechText.soundsUnfinished("What do you think about that guitarist over there"),
              "a question cut at \"that\" sounds unfinished; the whole question does not (build 31)")
        check(!ObjectProfile.alexander.persona.contains("hear me") && ObjectProfile.replyRules.contains("Vary how you begin"),
              "no stock opening phrase in Alexander's persona; replies are told to vary their openings")
        // Build 32 approach greeting: Fields Potential Interest while walking at 1 m/s (figurine on the +x axis).
        func walkingInterest(_ dx: Double, _ dz: Double, _ vx: Double) -> Double {
            Engagement.interest(azimuthDegrees: 0, distance: (dx * dx + dz * dz).squareRoot(), speed: 1,
                                walkingPI: Engagement.potentialInterest(offsetX: dx, offsetZ: dz, velocityX: vx, velocityZ: 0))
        }
        check(walkingInterest(4, 0, 1) < Engagement.releaseThreshold, "walking towards a figurine 4 m away is not yet interest (run 3 fired from afar)")
        check(walkingInterest(2, 0, 1) >= Engagement.engageThreshold, "walking straight at a figurine 2 m away is interest")
        check(walkingInterest(1, 1.5, 1) < Engagement.engageThreshold && walkingInterest(0, 1.5, 1) < Engagement.engageThreshold,
              "walking past 1.5 m to the side is not")
        check(walkingInterest(1, 0, -1) < Engagement.engageThreshold, "walking away from it is not")
        check(SpeechText.sentences(of: "I crossed the river. The Persians fled! Then what?") == ["I crossed the river.", "The Persians fled!", "Then what?"],
              "a reply splits into sentences, so an interrupted one can resume (build 33)")
        check(SpeechText.wantsToContinue("Alexander, please continue") && SpeechText.wantsToContinue("go on")
              && !SpeechText.wantsToContinue("tell me about your teacher"), "asking to continue is recognised")
        check(!ObjectProfile.alexander.persona.contains("son of King Philip II of Macedon and Queen Olympias, speaking")
              && ObjectProfile.alexander.persona.contains("first person"), "Alexander speaks as himself without introducing himself")
        check(SpeechText.asksIdentity("Alexander, what is your name?") && SpeechText.asksIdentity("Who are you")
              && !SpeechText.asksIdentity("Who was your teacher?"), "name questions are recognised (build 36)")
        check(ObjectProfile.alexander.identityLines.allSatisfy { $0.contains("Alexander") }, "Alexander says his name when asked")
        let both = [ObjectProfile.alexander, ObjectProfile.guitarist]
        check(SpeechText.isGreetingOnly("Hello Alexander", profiles: both) && SpeechText.isGreetingOnly("Hi there, Guitarist, it's me", profiles: both)
              && !SpeechText.isGreetingOnly("Hello Alexander, what's your name?", profiles: both), "a greeting with a question is not only a greeting (build 37)")
        check(SpeechText.droppingClosingQuestion("Aristotle taught me at Mieza. What brings you here?") == "Aristotle taught me at Mieza."
              && SpeechText.droppingClosingQuestion("What do you think?") == "What do you think?", "closing question dropped (build 37)")
        // Build 38: the two figurines together.
        check(Duet.isBetween(azimuthA: -20, distanceA: 2.2, azimuthB: 160, distanceB: 2.5) && !Duet.isBetween(azimuthA: -20, distanceA: 2, azimuthB: 40, distanceB: 2.4)
              && !Duet.isBetween(azimuthA: -20, distanceA: 2, azimuthB: 160, distanceB: 3)
              && !Duet.isBetween(azimuthA: -20, distanceA: 5, azimuthB: 160, distanceB: 6)
              && !Duet.isBetween(azimuthA: 0, distanceA: 1.26, azimuthB: 175, distanceB: 4.98),
              "between: about equally far (within 30%), within 5 m, 140°+ apart (not run 10: next to Alexander, Guitarist behind)")
        check(SpeechText.isNameOnly("Alexander", profiles: both) && SpeechText.isNameOnly("Hey, Alexander?", profiles: both)
              && SpeechText.isNameOnly("Guitarist, I'm here", profiles: both) && !SpeechText.isNameOnly("Alexander, what is your name", profiles: both)
              && !SpeechText.isNameOnly("hello there", profiles: both),
              "a bare name gets a short answer, a question with a name does not (build 47, run 11)")
        check(both.allSatisfy { !$0.attentionLines.isEmpty && !$0.returnGreetings.isEmpty }
              && both.allSatisfy { p in !p.greetings.contains { $0.contains("returned") || $0.contains("stories") || $0.contains("hear something") } },
              "both figurines answer their name and greet returns; first greetings invite nothing (build 47)")
        check(SpeechText.droppingSelfIntroduction("I am Alexander, son of Philip. Aristotle taught me at Mieza.", profile: .alexander) == "Aristotle taught me at Mieza."
              && SpeechText.droppingSelfIntroduction("I'm the Guitarist, amigo. Flamenco is my heart.", profile: .guitarist) == "Flamenco is my heart."
              && SpeechText.droppingSelfIntroduction("I am Alexander, son of Philip.", profile: .alexander) == "I am Alexander, son of Philip."
              && SpeechText.droppingSelfIntroduction("I am proud of Bucephalus. He was fearless.", profile: .alexander) == "I am proud of Bucephalus. He was fearless.",
              "an answer that opens with a self-introduction drops it; other openings stay (build 48, run 12)")
        check(Engagement.walkingDwell >= 1 && Engagement.walkingFacingDegrees <= 45, "walking up needs a second of approach while facing it (build 48)")
        check(WalkAway.otherFloor(cameraHeightChange: 0.55) && !WalkAway.otherFloor(cameraHeightChange: -0.5)
              && WalkAway.otherFloor(cameraHeightChange: -0.9) && !WalkAway.otherFloor(cameraHeightChange: 0.2),
              "camera floor rule: up 0.5 m or down 0.8 m; sitting down is not another floor (build 48, run 13)")
        check(WalkAway.leaving(closingOnOther: 0.5, movedAwayMetres: 1.2) && !WalkAway.leaving(closingOnOther: 0.1, movedAwayMetres: 2)
              && !WalkAway.leaving(closingOnOther: 0.6, movedAwayMetres: 0.6)
              && !WalkAway.leaving(closingOnOther: 0.5, movedAwayMetres: 1.4, recedingFromSpeaker: -0.3),
              "leaving: closing in on the other figurine and 1 m farther from the speaker (build 49, run 13)")
        check(SpeechText.asksForMusic("play me a tune") && SpeechText.asksForMusic("Guitarist, play") && SpeechText.asksForMusic("strum something")
              && SpeechText.asksForMusic("sing me a song") && !SpeechText.asksForMusic("how long have you played")
              && !SpeechText.asksForMusic("when did you start playing guitar") && !SpeechText.asksForMusic("what do you like about playing guitar")
              && !SpeechText.asksForMusic("what is your favorite thing about guitar") && SpeechText.asksForMusic("can you play me something")
              && SpeechText.asksForMusic("what can you play for me")
              && !SpeechText.asksForMusic("what values do you live by"),
              "song requests: any play or strum, a song or tune for me; not questions about playing (build 48)")
        check(SpeechText.ownSpeech(heard: "his name was Bucephalus", figurineSaying: "His name was Bucephalus, and he was wild.") == nil
              && SpeechText.ownSpeech(heard: "what do you think", figurineSaying: "My father bought the horse for thirteen talents.") == 0
              && SpeechText.ownSpeech(heard: "horse for what do you think", figurineSaying: "My father bought the horse for thirteen talents.") == 2
              && SpeechText.ownSpeech(heard: "okay", figurineSaying: "Listen.") == nil,
              "talking over a figurine: three or more of your own words cut in; its own words leaking in do not (build 46)")
        check(Duet.separationDegrees(170, -170) == 20 && Duet.separationDegrees(-90, 90) == 180, "separation wraps")
        check(Duet.whereIs(azimuthDegrees: 180) == "behind you, at your six o'clock" && Duet.whereIs(azimuthDegrees: -150) == "behind you, at your seven o'clock"
              && Duet.whereIs(azimuthDegrees: -90) == "at your nine o'clock" && Duet.whereIs(azimuthDegrees: 60) == "at your two o'clock"
              && Duet.whereIs(azimuthDegrees: -170) == "behind you, at your six o'clock" && Duet.whereIs(azimuthDegrees: 10) == "straight ahead of you"
              && Duet.whereIs(azimuthDegrees: -20) == "at your eleven o'clock", "where the other figurine is, as a clock direction (build 55)")
        check(!(ObjectProfile.alexander.hereLines + ObjectProfile.guitarist.hereLines).contains { $0.lowercased().contains("music") },
              "the call-out promises no music")
        check(Duet.belongsToGuitarist("Alexander, play me something") && Duet.belongsToGuitarist("what do you know about flamenco guitar")
              && !Duet.belongsToGuitarist("who was your teacher"), "questions for the Guitarist are recognised")
        check(Duet.belongsToAlexander("tell me about the battle of Gaugamela") && !Duet.belongsToAlexander("what do you think of the war")
              && !Duet.belongsToAlexander("play me a song"), "questions for Alexander are recognised, opinions stay")
        check(!Duet.shouldPlayUnder(between: true, turnsWithAlexander: 5, secondsSinceLast: 30, playsSoFar: 0, guitaristDistance: 3, roll: 0)
              && Duet.shouldPlayUnder(between: true, turnsWithAlexander: 0, secondsSinceLast: 90, playsSoFar: 0, guitaristDistance: 3, roll: 0.5)
              && !Duet.shouldPlayUnder(between: false, turnsWithAlexander: 1, secondsSinceLast: 90, playsSoFar: 0, guitaristDistance: 3, roll: 0)
              && !Duet.shouldPlayUnder(between: true, turnsWithAlexander: 3, secondsSinceLast: 90, playsSoFar: 3, guitaristDistance: 3, roll: 0)
              && !Duet.shouldPlayUnder(between: true, turnsWithAlexander: 3, secondsSinceLast: 90, playsSoFar: 0, guitaristDistance: 9, roll: 0),
              "guitar under Alexander: a minute apart, three times at most, not from far away")
        check(Duet.shouldExchange(between: true, secondsSinceLast: 60, exchangesSoFar: 0) && !Duet.shouldExchange(between: false, secondsSinceLast: 60, exchangesSoFar: 0)
              && !Duet.shouldExchange(between: true, secondsSinceLast: 20, exchangesSoFar: 0), "exchanges only between them, 45 s apart")
        let allDuet = (Duet.exchanges + Duet.musicReactions + Duet.jealousy).flatMap { $0 }
        check(allDuet.allSatisfy { [Duet.alexander, Duet.guitarist].contains($0.speaker) }
              && (Duet.exchanges + Duet.musicReactions + Duet.jealousy).allSatisfy { Set($0.map(\.speaker)).count == 2 || $0.count == 1 }
              && ObjectProfile.alexander.id == Duet.alexander && ObjectProfile.guitarist.id == Duet.guitarist,
              "every exchange moves between both figurines")
        check(allDuet.allSatisfy { !$0.text.lowercased().hasPrefix("hear me") && !$0.text.contains("Alexander the Great") }, "duet lines avoid the set openings")
        let noodle = GuitarSynth.noodle(sampleRate: 22050, seed: 3)
        let noodlePeak = noodle.map { abs($0) }.max() ?? 0
        let noodleRMSStart = (noodle[0..<2205].map { Double($0 * $0) }.reduce(0, +) / 2205).squareRoot()
        let noodleRMSMid = (noodle[220500..<265000].map { Double($0 * $0) }.reduce(0, +) / 44500).squareRoot()
        check(noodle.count == 22050 * 24 && noodle.allSatisfy(\.isFinite) && abs(noodlePeak - 0.6) < 0.01 && noodleRMSStart < noodleRMSMid * 0.3
              && GuitarSynth.noodle(sampleRate: 22050, seed: 4) != noodle,
              String(format: "quiet guitar: 24 s, peak 0.6, fades in (RMS %.3f → %.3f), varies by seed", noodleRMSStart, noodleRMSMid))
        // Build 39.
        check(SpeechText.looksSpanish("Mira, amigo, la música de mi tierra es muy bonita y es para ti")
              && !SpeechText.looksSpanish("Mira, amigo. The music of my home is the sound of the sea.")
              && !SpeechText.looksSpanish("Olé! That one always makes me smile."), "Spanish replies are caught, a Spanish word is fine")
        check(SpeechText.isBargeIn("Wait, Alexander") && SpeechText.isBargeIn("hold on a second") && SpeechText.isBargeIn("Alexander stop")
              && SpeechText.isBargeIn("interrupt") && !SpeechText.isBargeIn("I want to wait for the music to stop later")
              && !SpeechText.isBargeIn("Tell me about the battle"), "cut-in words near the start are recognised")
        var scripted: [String] = (Duet.exchanges + Duet.musicReactions + Duet.jealousy).flatMap { $0 }.map(\.text)
        for profile in ObjectProfile.all {
            scripted += profile.greetings; scripted += profile.wrapUps; scripted += profile.farewells
            scripted += profile.fallbackLines; scripted += profile.songIntros; scripted += profile.identityLines
        }
        scripted += Duet.turnedAway(Duet.alexander); scripted += Duet.turnedAway(Duet.guitarist); scripted += Duet.resumeLeads
        check(scripted.allSatisfy { !SpeechText.isBargeIn($0) }, "no scripted line would cut itself off if it leaked into the microphone")
        check(Duet.musicReactions.allSatisfy { $0.first?.speaker == Duet.alexander && $0.last?.speaker == Duet.guitarist }
              && Duet.jealousy.allSatisfy { $0.first?.speaker == Duet.alexander && $0.last?.speaker == Duet.guitarist },
              "Alexander reacts first, the Guitarist answers (and stops playing)")
        check(Duet.backgroundDB <= -15, "the guitar under Alexander is well below his voice (run 6: too loud)")
        // Build 41.
        let profilesBoth = [ObjectProfile.alexander, ObjectProfile.guitarist]
        check(SpeechText.isFragment("stop", profiles: profilesBoth) && SpeechText.isFragment("okay then", profiles: profilesBoth)
              && !SpeechText.isFragment("hello guitarist", profiles: profilesBoth) && !SpeechText.isFragment("play something", profiles: profilesBoth)
              && !SpeechText.isFragment("who are you", profiles: profilesBoth) && !SpeechText.isFragment("tell me about Persia", profiles: profilesBoth),
              "one- or two-word fragments are not answered; names, questions and commands are")
        check(!Duet.exchanges.flatMap { $0 }.contains { $0.strum || $0.text.lowercased().contains("strum") },
              "exchanges never strum or mention strumming when nothing plays (run 7)")
        let song41 = GuitarSynth.render(sampleRate: 22050), flourish41 = GuitarSynth.flourish(sampleRate: 22050)
        check(abs((song41.map { abs($0) }.max() ?? 0) - 0.3) < 0.01 && (flourish41.map { abs($0) }.max() ?? 1) <= 0.26,
              "the song and the greeting strum are quieter (run 7: about 10 dB above the voice)")
        // Build 42: story beats (run 8: the guided timeline missed arrivals and never let the guitar cut in).
        let beatLines = SceneBeats.interruption + SceneBeats.callBack + SceneBeats.farewell
            + (SceneBeats.walkAwayLines + SceneBeats.returnLeads + SceneBeats.afterQuestionLeads + SceneBeats.songLeads).map { Duet.Line(speaker: Duet.alexander, text: $0) }
            + (SceneBeats.invitations + SceneBeats.storyParts).map { Duet.Line(speaker: Duet.guitarist, text: $0) }
        check(beatLines.allSatisfy { !SpeechText.isBargeIn($0.text) && !$0.text.lowercased().contains("strum") },
              "beat lines never cut themselves off or mention strumming")
        check(SceneBeats.storyParts.count == 4 && SceneBeats.storyParts.allSatisfy { $0.split(separator: " ").count <= 40 },
              "the story comes in four short parts (at most 40 words each; run 8's single part was 24 s)")
        check(SceneBeats.interruption.first?.speaker == Duet.alexander && SceneBeats.interruption.last?.speaker == Duet.guitarist,
              "the guitar interruption: Alexander breaks off, the Guitarist answers")
        check(!SceneBeats.walkedAway(alexanderDistance: 3.5, guitaristDistance: 3.8, walking: true)
              && !SceneBeats.walkedAway(alexanderDistance: 4.5, guitaristDistance: 5.5, walking: true)
              && SceneBeats.walkedAway(alexanderDistance: 3.0, guitaristDistance: 2.0, walking: true)
              && !SceneBeats.walkedAway(alexanderDistance: 3.0, guitaristDistance: 2.0, walking: false)
              && SceneBeats.walkedAway(alexanderDistance: 6.5, guitaristDistance: 7.0, walking: true),
              "build 43: wandering keeps the story going; walking clearly to the Guitarist, or over 6 m away, breaks it off")
        check(SceneBeats.storyMayStart(part: 0, distance: 1.4, guitaristDistance: 4.6, isPartner: false, quietSeconds: 6.5)
              && !SceneBeats.storyMayStart(part: 0, distance: 1.4, guitaristDistance: 4.6, isPartner: true, quietSeconds: 3)
              && !SceneBeats.storyMayStart(part: 0, distance: 4.5, guitaristDistance: 5, isPartner: false, quietSeconds: 10)
              && SceneBeats.storyMayStart(part: 2, distance: 4.5, guitaristDistance: 5, isPartner: false, quietSeconds: 3)
              && !SceneBeats.storyMayStart(part: 2, distance: 3, guitaristDistance: 2, isPartner: true, quietSeconds: 3)
              && !SceneBeats.storyMayStart(part: 4, distance: 1, guitaristDistance: 4.6, isPartner: true, quietSeconds: 30),
              "the story starts near Alexander, carries on while you wander (not at the Guitarist), and stops after part 4")
        check(SceneBeats.shouldEnd(storyDone: true, songPlayed: true, elapsed: 120, quietSeconds: 10)
              && !SceneBeats.shouldEnd(storyDone: true, songPlayed: false, elapsed: 120, quietSeconds: 60)
              && SceneBeats.shouldEnd(storyDone: false, songPlayed: false, elapsed: 361, quietSeconds: 5),
              "the goodbye comes after the story and the piece, or after six minutes")
        // Build 44.
        check(SpeechText.spokenNumerals("My father, Philip II, built the army.") == "My father, Philip the Second, built the army."
              && SpeechText.spokenNumerals("Darius III fled.") == "Darius the Third fled." && SpeechText.spokenNumerals("I think so.") == "I think so.",
              "regnal numerals are read as words (run 9: Philip I I)")
        check(SpeechText.isGreeting("Guitarist, I'm here") && SpeechText.isGreetingOnly("Guitarist, I'm here", profiles: profilesBoth)
              && SpeechText.isGreetingOnly("Alexander it's me", profiles: profilesBoth) && !SpeechText.isGreetingOnly("Alexander, I'm here to ask about Persia", profiles: profilesBoth),
              "announcing yourself by name counts as a greeting, for both figurines")
        check(SpeechText.asksForHorseStory("tell me a story") && SpeechText.asksForHorseStory("what about your horse") && !SpeechText.asksForHorseStory("tell me about Persia"),
              "asking for the story or the horse is recognised")
        check(SceneBeats.idleGuitarDB < SceneBeats.interruptDB && SceneBeats.interruptDB < 0 && Duet.backgroundDB <= SceneBeats.idleGuitarDB,
              "the guitar: quiet between conversations, louder only for the interruption, never above a voice")
        check(WalkAway.backOnFloor < WalkAway.floorChange, "leaving and returning to the floor use different heights (hysteresis)")
        check(!WalkAway.detected(engagedElsewhere: false, altitudeChange: 0.3), "walking anywhere on the same floor keeps the conversation")
        check(!WalkAway.detected(engagedElsewhere: false, altitudeChange: nil), "no barometer: never a false goodbye")
        check(WalkAway.detected(engagedElsewhere: false, altitudeChange: 2.6), "going upstairs wraps up")
        check(WalkAway.detected(engagedElsewhere: true, altitudeChange: 0), "stopping at the other figurine wraps up")
        check(SpeechText.isRelocation("Alexander, I’m putting you here") && SpeechText.isRelocation("this is your new home"), "relocation phrases are recognised")
        check(!SpeechText.isRelocation("Where did you put your army?"), "ordinary questions are not relocations")
        // Build 67: test C run 26: "Very nice I'm gonna" (carrying the Guitarist) waits for the rest, and the whole is a move.
        check(SpeechText.soundsUnfinished("Very nice I'm gonna") && SpeechText.soundsUnfinished("Well done, I'm going")
              && SpeechText.isRelocation("Very nice I'm gonna move you here") && !SpeechText.soundsUnfinished("Very nice, well done"),
              "a move broken off at gonna waits for the rest")
        // Build 71: test C run 28: "for me" is a finished request; "tell me" is not. A name with praise only waits for the rest.
        check(!SpeechText.soundsUnfinished("Please play a tune for me") && SpeechText.soundsUnfinished("Alexander tell me")
              && SpeechText.soundsUnfinished("Guitarist play me"), "me is unfinished only after tell, play and the like")
        let pair = [ObjectProfile.alexander, ObjectProfile.guitarist]
        check(SpeechText.isNameWithPraise("Very nice Guitarist", profiles: pair) && SpeechText.isNameWithPraise("Okay Alexander", profiles: pair)
              && SpeechText.isNameWithPraise("Well done the guitarist", profiles: pair)
              && !SpeechText.isNameWithPraise("Hello Guitarist", profiles: pair) && !SpeechText.isNameWithPraise("Goodbye Alexander", profiles: pair)
              && !SpeechText.isNameWithPraise("Guitarist", profiles: pair) && !SpeechText.isNameWithPraise("Very nice", profiles: pair)
              && !SpeechText.isNameWithPraise("Guitarist where is Alexander", profiles: pair),
              "a name with praise only waits for the rest; greetings, goodbyes and questions do not")
        // Build 65: test C run 25: called first, a far figurine is addressed; named later or alone, it is not.
        let duo = [ObjectProfile.alexander, ObjectProfile.guitarist]
        check(SpeechText.leadingName("The Guitarist what do you think of Alexander", profiles: duo) == "guitarist"
              && SpeechText.leadingName("Hi the Guitarist where is Alexander", profiles: duo) == "guitarist"
              && SpeechText.leadingName("What do you think of the Guitarist", profiles: duo) == nil
              && SpeechText.leadingName("Say hello to Alexander", profiles: duo) == nil
              && SpeechText.leadingName("Guitar music is nice", profiles: duo) == nil,
              "the name said first is the one spoken to")
        check(Engagement.nameAddresses(named: "guitarist", inPassing: false, context: "alexander", distance: 7.6, azimuthDegrees: 100, contextDistance: 1.2, calledFirst: true)
              && !Engagement.nameAddresses(named: "guitarist", inPassing: false, context: "alexander", distance: 7.6, azimuthDegrees: 100, contextDistance: 1.2),
              "a name called first addresses a far figurine; otherwise the near one answers")
        // Build 64: test C run 24 ended "Alexander what do you think of the": unfinished, so the app listens for the rest.
        check(SpeechText.soundsUnfinished("Alexander what do you think of the") && !SpeechText.soundsUnfinished("Alexander what do you think of the Guitarist"),
              "a question cut at \"the\" sounds unfinished; with the name it does not")
        // Build 62: test C run 22 missed both moves; recogniser variants and other wordings count too.
        for phrase in ["Im putting you here", "I'll put you over here", "Let me put you on the table", "Guitarist, I'm putting you hear",
                       "You stay here now", "I am moving you", "I'm placing you over there", "Alexander, you're here now", "Here's your new spot"] {
            check(SpeechText.isRelocation(phrase), "a move: \(phrase)")
        }
        for phrase in ["Did I put you here?", "What do you think about the table", "I'm leaving now", "Put on some music",
                       "Where do you live?", "Can you hear me", "I hear you play the guitar", "Tell me about your horse"] {
            check(!SpeechText.isRelocation(phrase), "not a move: \(phrase)")
        }
        check(SpeechText.mentions(.guitarist, in: "what do you think of the guitarist?") && !SpeechText.mentions(.guitarist, in: "tell me about Persia"), "mentions are detected")
        let rate = 22050.0
        let voice = (0..<Int(rate)).map { n -> Float in let t = Double(n) / rate; return Float(0.3 * sin(2 * .pi * 180 * t) + 0.1 * sin(2 * .pi * 2700 * t)) }
        for material in [ObjectProfile.Material.pewter, .bronze] {
            var coloured = voice
            VoiceTimbre.apply(&coloured, sampleRate: rate, material: material)
            let level = VoiceTimbre.rms(coloured) / VoiceTimbre.rms(voice)
            let changed = zip(coloured, voice).map { abs($0 - $1) }.max() ?? 0
            check(abs(level - 1) < 0.01 && changed > 0.01 && coloured.allSatisfy { $0.isFinite && abs($0) <= 0.98 },
                  String(format: "%@ colouring keeps loudness (RMS ×%.3f) and changes the sound", material.rawValue, level))
        }
        check(ObjectProfile.all.allSatisfy { !$0.wrapUps.isEmpty && !$0.relocationLines.isEmpty }, "every figurine has goodbyes and relocation lines")
        check(["Goodbye, Alexander.", "Okay bye!", "See you later, amigo", "Good night", "Alright, I have to go now."].allSatisfy(SpeechText.isFarewell),
              "spoken goodbyes are recognised")
        check(!["How did you say goodbye to your army before you crossed into Asia?", "Tell me about Babylon",
                "Did you ever see your mother again?"].contains(where: SpeechText.isFarewell), "questions that mention goodbye are not farewells")
        check(ObjectProfile.all.allSatisfy { !$0.farewells.isEmpty }, "every figurine can say goodbye back")
        check(["Hi Guitarist", "Hello, Alexander!", "Hey there Guitarist", "Hola guitarist"].allSatisfy(SpeechText.isGreeting),
              "greetings by name are recognised")
        check(!["Alexander, what do you think of the guitarist?", "Tell me about Babylon, Alexander",
                "Hi Alexander, tell me the whole story of the battle of Gaugamela"].contains(where: SpeechText.isGreeting),
              "questions are not greetings")
        check(SpeechText.wantsStory("Alexander, tell me a story") && SpeechText.wantsStory("Tell me about your favourite conquest")
              && !SpeechText.wantsStory("What is your name?"), "story requests are recognised")
        check(WalkAway.otherFloor(altitudeChange: 1.7) && !WalkAway.otherFloor(altitudeChange: 1.2), "a floor change is 1.5 m or more")
        check(ObjectProfile.all.allSatisfy { !$0.voice.languages.isEmpty && (0.5...2).contains($0.voice.pitch) && (0.5...1.5).contains($0.voice.rate) },
              "every figurine has a character voice within iOS limits")
        check(ObjectProfile.alexander.voice.pitch < 1 && ObjectProfile.guitarist.voice.languages.first == "es-ES",
              "Alexander is pitched down; the Guitarist prefers a Spanish (Spain) voice")

        // Build 52: names said in passing, relays, and when a name addresses its figurine (test C run 15).
        let alex = ObjectProfile.alexander, gtr = ObjectProfile.guitarist
        check(["say hello to Alexander", "what do you think of the guitarist", "tell Alexander he is wrong",
               "say something nice about Alexander", "what do you think about my old guitarist friend"].allSatisfy {
                  SpeechText.namesInPassing($0, profile: $0.lowercased().contains("alex") ? alex : gtr) }
              && !["Alexander", "Hello Alexander", "Alexander, tell me about Babylon", "hey guitarist play me something",
                   "what is your horse called Alexander"].contains { SpeechText.namesInPassing($0, profile: $0.lowercased().contains("alex") ? alex : gtr) },
              "a name in passing (say hello to Alexander) differs from a name said to a figurine")
        check(SpeechText.asksToSpeakTo(alex, in: "say hello to Alexander") && SpeechText.asksToSpeakTo(alex, in: "say goodbye to Alexander")
              && SpeechText.asksToSpeakTo(gtr, in: "tell the guitarist he plays too loud")
              && SpeechText.asksToSpeakTo(alex, in: "say something nice about Alexander")
              && !SpeechText.asksToSpeakTo(alex, in: "what do you think of Alexander"), "asking one figurine to speak to the other")
        // Run 15 turn 14: at the Guitarist (1.4 m), "say hello to Alexander" with Alexander 5.2 m away behind you.
        check(!Engagement.nameAddresses(named: "alexander", inPassing: true, context: "guitarist", distance: 5.2, azimuthDegrees: 150, contextDistance: 1.4)
              && !Engagement.nameAddresses(named: "alexander", inPassing: false, context: "guitarist", distance: 5.5, azimuthDegrees: 120, contextDistance: 1.4),
              "run 15: a far, unfaced name goes to the one you are with")
        check(Engagement.nameAddresses(named: "alexander", inPassing: false, context: "guitarist", distance: 5.2, azimuthDegrees: 20, contextDistance: 1.4)
              && Engagement.nameAddresses(named: "alexander", inPassing: false, context: "guitarist", distance: 2.4, azimuthDegrees: 150, contextDistance: 1.4)
              && Engagement.nameAddresses(named: "alexander", inPassing: false, context: "guitarist", distance: 3.5, azimuthDegrees: 150, contextDistance: 4.0)
              && Engagement.nameAddresses(named: "alexander", inPassing: true, context: nil, distance: 5, azimuthDegrees: 150, contextDistance: nil)
              && Engagement.nameAddresses(named: "alexander", inPassing: true, context: "alexander", distance: 1.5, azimuthDegrees: 0, contextDistance: 1.5),
              "a name said to a faced, near or nearer figurine addresses it, as does any name with nobody else to talk to")
        check(!Duet.belongsToGuitarist("what do you think of the guitarist") && !Duet.belongsToGuitarist("say hello to the guitarist")
              && !Duet.belongsToGuitarist("tell me about the guitarist") && Duet.belongsToGuitarist("when did he start playing guitar"),
              "questions about the Guitarist himself stay with Alexander; guitar questions are handed over")
        check(alex.persona.contains("Guitarist") && gtr.persona.contains("Alexander"), "each persona knows the other")
        // Build 55: questions about the other figurine as a person.
        check(SpeechText.asksAbout(gtr, in: "tell me about the guitarist") && !SpeechText.asksToSpeakTo(gtr, in: "tell me about the guitarist")
              && SpeechText.asksToSpeakTo(gtr, in: "tell the guitarist he is loud"), "tell me about the guitarist is a question, not a relay")
        check(SpeechText.asksAbout(alex, in: "What do you think about Alexander the Great?") && SpeechText.asksAbout(gtr, in: "what do you think of the musician")
              && !SpeechText.asksAbout(gtr, in: "do you like the guitar") && !SpeechText.asksAbout(alex, in: "say hello to Alexander")
              && !SpeechText.asksAbout(alex, in: "Alexander, tell me about Babylon"), "about the other as a person, not guitars, relays or names said to him")
        // Build 58: a request for quiet is not a question.
        let both2 = ObjectProfile.all
        check(["Alexander, stop", "stop", "wait", "hold on", "Alexander stop please", "okay wait a second", "hang on guitarist"].allSatisfy { SpeechText.isStopCommand($0, profiles: both2) }
              && !["Alexander, stop telling me about your horse and tell me about the guitarist", "tell me about the guitarist", "Alexander",
                   "why did you stop conquering"].contains { SpeechText.isStopCommand($0, profiles: both2) }, "stop, wait and hold on are requests for quiet")
        // Build 61: a name and one more word, cutting in, is a request for quiet (run 21).
        check(["Alexander weight", "Alexander way", "Alexander, wait.", "alexander whoa", "Hey Alexander, enough"].allSatisfy { SpeechText.isShortInterruption($0, profiles: both2) }
              && !["Alexander continue", "Hello Alexander", "Alexander", "Alexander, tell me about the guitarist", "Alexander why", "alexander yes"].contains { SpeechText.isShortInterruption($0, profiles: both2) },
              "a cut-in of a name and one word means stop; continue, greetings and questions do not")
        // Build 60: leaving needs you about halfway (runs 19 and 20 fired early; runs 14, 15 and 18 fired about halfway).
        check(!WalkAway.leaving(closingOnOther: 0.4, movedAwayMetres: 1.6, recedingFromSpeaker: 0.5, otherMinusSpeakerMetres: 5.3 - 2.8)
              && !WalkAway.leaving(closingOnOther: 0.4, movedAwayMetres: 1.2, recedingFromSpeaker: 0.4, otherMinusSpeakerMetres: 3.4 - 2.5)
              && WalkAway.leaving(closingOnOther: 0.5, movedAwayMetres: 1.5, recedingFromSpeaker: 0.5, otherMinusSpeakerMetres: 3.6 - 3.4)
              && WalkAway.leaving(closingOnOther: 0.5, movedAwayMetres: 1.5, recedingFromSpeaker: 0.5, otherMinusSpeakerMetres: 3.3 - 4.4),
              "leaving fires about halfway to the other figurine, not 2.5 m into the walk")
        // Build 53: "where is he?"
        check(SpeechText.asksWhereIs(alex, in: "Where is Alexander?") && SpeechText.asksWhereIs(alex, in: "where's the king")
              && SpeechText.asksWhereIs(gtr, in: "Alexander, which way is the guitarist?") && SpeechText.asksWhereIs(gtr, in: "how far is the musician")
              && SpeechText.asksWhereIs(alex, in: "how far away is Alexander") && SpeechText.asksWhereIs(gtr, in: "where is my old friend the guitarist")
              && !SpeechText.asksWhereIs(alex, in: "where were you born, Alexander")
              && !SpeechText.asksWhereIs(alex, in: "what do you think of Alexander") && !SpeechText.asksWhereIs(gtr, in: "Alexander, where did you learn guitar"),
              "where questions about the other figurine are recognised")
        check(!SpeechText.asksWhereIs(gtr, in: "what do you think of the guitarist") && !SpeechText.asksWhereIs(alex, in: "Alexander, tell me about Babylon"),
              "other questions are not where questions")
        check(Duet.howFar(metres: 1) == "right next to you" && Duet.howFar(metres: 2.5) == "a few steps away"
              && Duet.howFar(metres: 5.2) == "across the room" && Duet.howFar(metres: 7) == "a good walk away", "distance words")
        check([alex.id, gtr.id].allSatisfy { id in Duet.whereLines(from: id).allSatisfy { $0.contains("{where}") && $0.contains("{far}") } }
              && !alex.hereLines.isEmpty && !gtr.hereLines.isEmpty, "every where line says where and how far; both can call out")

        // Build 74: a question for both at once.
        let toBoth = ["Both of you, what is courage?", "What do you two think of the rain?", "Alexander and Guitarist, what is home?",
                    "Guitarist and Alexander what makes a good friend", "Okay you guys, tell me something true"]
        let one = ["Alexander, what do you think of the Guitarist?", "Guitarist, do you like Alexander?", "Did both armies fight at Gaugamela?",
                   "Tell me about Alexander", "Play me something, guitarist"]
        check(toBoth.allSatisfy { SpeechText.addressesBoth($0, profiles: profiles) }, "questions for both figurines are recognised")
        // Build 84: asked what the other one said.
        check(["Guitarist, did you hear what Alexander was saying?", "Alexander, did you hear his song?", "What was he talking about?"].allSatisfy { SpeechText.asksWhatWasHeard($0) }
              && !SpeechText.asksWhatWasHeard("Guitarist, tell me about yourself"), "asking what the other figurine said is recognised")
        // Build 82: answers to an offer.
        check(["Yes.", "Yeah, go on", "Sure", "Of course!", "Yes please", "Okay", "I'd love that"].allSatisfy { SpeechText.yesOrNo($0) == true }, "a yes accepts an offer")
        check(["No.", "No thanks", "Not now", "Maybe later", "Nope"].allSatisfy { SpeechText.yesOrNo($0) == false }, "a no declines an offer")
        check(["Alexander, where is the Guitarist?", "Tell me about your teacher", "Guitarist, tell me about yourself please, I want to know"].allSatisfy { SpeechText.yesOrNo($0) == nil },
              "other words are neither yes nor no")
        check(one.filter { SpeechText.addressesBoth($0, profiles: profiles) }.count == 0, "questions to one figurine about the other are not")

        if failures == 0 { print("Passed: engagement, addressing, reply splitting, the synthesized piece and the build 19 rules.") }
        else { print("\(failures) engagement check(s) failed."); exit(1) }
    }
}
