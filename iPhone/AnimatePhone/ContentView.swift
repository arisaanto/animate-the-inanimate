import ARKit
import AVKit
import SwiftUI

@MainActor
struct CameraView: UIViewRepresentable {
    let model: ExperienceModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        model.attach(view)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        return view
    }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject {
        let model: ExperienceModel
        init(model: ExperienceModel) { self.model = model }
        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            model.placeAtTap(gesture.location(in: view))
        }
    }
}

@MainActor
struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// The main screen (build 66): place the two figurines once (the room is remembered), tap Start, clip the phone at
/// the belt, camera out. No figurine is selected to start: the one you face or walk up to greets you.
/// Build 75: two views on the same screen. The researcher view (setup, room scan, voices, export) is unchanged. The
/// participant view is for a first-time visitor: what this is, what to wear, a readiness check, what to try, Start, and a
/// thank-you screen after. Switching between them is a 2-second hold, so a visitor does not wander into the setup.
/// The camera view stays in the same place in both: a new camera view would start a new AR session and lose the room.
@MainActor
struct ContentView: View {
    @StateObject private var model = ExperienceModel()
    @StateObject private var pocket = PocketConversation()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPrivacy = false
    @State private var message: String?
    @State private var voices = LocalConversation.defaultVoices()
    @AppStorage("listenerName") private var listenerName = ""
    @AppStorage("voiceEngine") private var voiceEngine = "eleven"
    @AppStorage("elevenVoice.alexander") private var alexanderVoiceID = ""
    @AppStorage("elevenVoice.guitarist") private var guitaristVoiceID = ""
    @State private var blackScreenDismissed = false
    @State private var keyDraft = ""
    @State private var hasElevenKey = CloudVoice.hasKey
    @State private var roomScanOpen = false
    @AppStorage("participantView") private var participantView = false
    /// The visitor's session has ended: show the thank-you screen until the researcher starts the next visitor.
    @State private var visitorDone = false

    private var allPlaced: Bool { ObjectProfile.all.allSatisfy { model.placedObjectIDs.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if participantView {
                    participantHeader
                } else {
                    Text("Animate the Inanimate").font(.title2.bold())
                    Text("Set up once, then wear the phone and walk.").foregroundStyle(.secondary)
                }

                ZStack(alignment: .bottom) {
                    CameraView(model: model)
                        .allowsHitTesting(!participantView)
                    Text(participantView ? participantHint : hint)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                }
                .frame(height: participantView ? (roomReady ? 120 : 260) : 380)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel(participantView ? "Rear camera view, used to find the room." : "Rear camera view. Tap a figurine to place its voice.")

                if participantView {
                    participantContent
                } else {
                    researcherContent
                }
            }
            .padding()
        }
        .onAppear {
            if !model.isStarted && ExperienceModel.hasSavedRoom { model.start() }
            if NeuralVoice.enabled { Task { _ = try? await NeuralVoice.shared.prepare() } }
        }
        .sheet(isPresented: $showPrivacy) {
            NavigationStack {
                ScrollView {
                    Text("This prototype uses the rear camera to recognise the room and place the voices, the front camera to estimate head position at the start, and AirPods motion for head direction. The room map (feature points and the figurines' positions, not photos) is saved on this phone so the room can be recognised next time; Forget saved room deletes it.\n\nDuring the conversation the front camera is off and the rear camera keeps tracking the phone's position in the room; nothing is recorded or saved from it. The AirPods microphone stays on until you end the conversation or after 20 minutes. Speech is transcribed on this phone. The diagnostic file, which stays on this phone unless you copy it off, keeps the words recognised for each of your turns, timings, positions and voice levels, not your audio. The app also saves its own audio output (what you hear) on this phone, overwritten each run. Your name is used only in greetings and is never exported.\n\nReplies use Apple’s on-device text model. The figurines’ voices come from ElevenLabs if you choose it and save your own API key (only the figurines’ words are sent to ElevenLabs; your speech, name and position never are). Otherwise they come from a small neural voice model built into the app (Paradee-8M, distilled from Kokoro-82M; Apache-2.0, via FluidAudio) running on this phone, or from an installed Apple voice. The app has no cloud fallback, analytics or account system.\n\nAlexander’s and the Guitarist's personalities and opinions are imagined. A small historical reference set guides Alexander's replies, but generated statements may still contain errors.")
                        .padding()
                }
                .navigationTitle("Privacy")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showPrivacy = false } } }
            }
        }
        .overlay {
            if pocket.isRunning, !blackScreenDismissed {
                PocketBlackScreen { blackScreenDismissed = true }
            }
        }
        .onChange(of: pocket.isRunning) { _, running in if running { blackScreenDismissed = false } }
        .onChange(of: pocket.state) { _, state in
            if state == .idle, model.pocketActive { model.keepRelocations(pocket.relocations); model.endPocketMode() }
            // Build 75: after a visitor's session the export is prepared at once, with a dated copy kept.
            if state == .idle, participantView, pocket.summary != nil { pocket.prepareExport(keepCopy: true); visitorDone = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if model.pocketActive { pocket.sceneChanged(String(describing: phase)); return }
            if phase == .background { model.stopSession() }
            else if phase == .inactive { model.pauseInteraction() }
            else { model.conversation.refreshAvailability() }
        }
    }

    // MARK: Researcher view (unchanged setup and tools, plus the switch to the participant view)

    @ViewBuilder private var researcherContent: some View {
        Text(model.status).font(.callout).accessibilityLabel("Status: \(model.status)")
        if !model.isStarted && !pocket.isRunning {
            Button("Start camera") { model.start() }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }

        if !pocket.isRunning {
            if allPlaced {
                DisclosureGroup("Re-place a figurine") { placementPicker.padding(.top, 8) }
            } else {
                Text("Placing").font(.headline)
                placementPicker
            }
        }

        if !pocket.isRunning && model.isStarted && ExperienceModel.supportsRoomScan {
            DisclosureGroup("Room scan (for the website)", isExpanded: Binding(get: { model.isScanningRoom || roomScanOpen }, set: { roomScanOpen = $0 })) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("After placing the figurines: hold the phone up and walk slowly through every room you will walk in, stairs included. One scan per floor.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(model.roomScanStatus).font(.callout)
                    HStack {
                        if model.isScanningRoom {
                            Spacer()
                            Button(model.canFinishScan ? "Finish scan" : "Scanning…") { model.finishRoomScan() }
                                .buttonStyle(.borderedProminent).disabled(!model.canFinishScan)
                        } else {
                            Button(ExperienceModel.hasRoomScan ? "Scan again (adds a scan)" : "Scan the room") { model.startRoomScan() }
                                .buttonStyle(.bordered).disabled(model.isCalibrating)
                            if ExperienceModel.hasRoomScan {
                                Button("Clear scans", role: .destructive) { model.clearRoomScans() }.buttonStyle(.bordered)
                            }
                        }
                    }
                }.padding(.top, 8)
            }
        }

        if pocket.isRunning {
            Text(pocket.status).font(.callout)
            Button("End conversation") { end("Ended by user") }
                .buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            TextField("Your name, for greetings (stays on this phone)", text: $listenerName).textFieldStyle(.roundedBorder)
            Button(model.isCalibrating ? "Starting…" : "Start conversation") { begin() }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(model.placedObjectIDs.isEmpty || model.isCalibrating || model.isScanningRoom || !model.conversation.modelAvailable)
            Text("Hold the phone up so it sees your face for three seconds, then clip it at your belt, camera out, and keep the screen on. Then walk to where you want to begin; the first figurine greets you when you walk up to it.")
                .font(.footnote).foregroundStyle(.secondary)
            if !model.conversation.modelAvailable { Text(model.conversation.modelStatus).font(.footnote) }
            if let message { Text(message).font(.callout) }
            if let summary = pocket.summary {
                Text(summary).font(.callout)
                Text(pocket.status).font(.footnote).foregroundStyle(.secondary)
                Button(pocket.exportReady ? "Diagnostic export ready" : "Prepare diagnostic export") { pocket.prepareExport() }
                    .buttonStyle(.bordered).disabled(pocket.exportReady)
            }
        }

        DisclosureGroup("Options") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Voices", selection: $voiceEngine) {
                    Text("ElevenLabs").tag("eleven")
                    Text("Built-in").tag("builtin")
                    Text("Apple").tag("system")
                }.pickerStyle(.segmented)
                if voiceEngine == "eleven" {
                    if hasElevenKey {
                        HStack {
                            Label("ElevenLabs key saved on this phone", systemImage: "checkmark.circle")
                            Spacer()
                            Button("Remove", role: .destructive) { Keychain.delete(); hasElevenKey = false }
                        }
                    } else {
                        HStack {
                            SecureField("Paste your ElevenLabs API key", text: $keyDraft)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button("Save") { Keychain.save(keyDraft); keyDraft = ""; hasElevenKey = CloudVoice.hasKey }
                                .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    TextField("Alexander voice ID (blank: George)", text: $alexanderVoiceID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Guitarist voice ID (blank: Antoni)", text: $guitaristVoiceID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("ElevenLabs is online: only the figurines’ words are sent, never yours. The key stays in this phone’s Keychain. Without a key or a connection, the built-in voice speaks instead.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if voiceEngine == "system" {
                    ForEach(ObjectProfile.all, id: \.id) { profile in
                        Picker("Voice for \(profile.name)", selection: Binding(get: { voices[profile.id] ?? "" }, set: { voices[profile.id] = $0 })) {
                            Text("System default").tag("")
                            ForEach(LocalConversation.characterVoices, id: \.identifier) { voice in
                                Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                            }
                        }
                    }
                }
                HStack {
                    Text("Audio output")
                    Spacer()
                    AudioRoutePicker().frame(width: 44, height: 44).accessibilityLabel("Choose headphone output")
                }
                Button("Forget saved room", role: .destructive) { model.forgetRoom() }
            }.font(.callout).padding(.top, 8)
        }.disabled(pocket.isRunning)

        Button("Camera, microphone and conversation privacy") { showPrivacy = true }.font(.footnote)
        if !pocket.isRunning {
            Button("Switch to the participant view") { visitorDone = false; participantView = true }
                .buttonStyle(.bordered).disabled(!allPlaced)
            Text(allPlaced ? "For a first-time participant: plain instructions, a readiness check and a thank-you screen. Each session's export is kept with a dated name. Hold \u{201C}Researcher\u{201D} at the bottom for 2 s to come back."
                           : "Place both figurines first.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Participant view (build 75)

    private var roomReady: Bool { model.isStarted && allPlaced && !model.restoringRoom }

    private var participantHint: String {
        if pocket.isRunning { return "Conversation running" }
        if !model.isStarted { return "Starting the camera…" }
        if model.restoringRoom { return "Finding the room… move the phone slowly" }
        if model.isCalibrating { return "Hold still, looking at the screen…" }
        return allPlaced ? "Room ready" : "Ask the researcher to set up the room"
    }

    private var participantHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Animate the Inanimate").font(.largeTitle.bold())
            Text("Two figurines in this room can hear you and talk back. Their voices come from where they stand, so as you walk and turn, each voice stays with its figurine.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var participantContent: some View {
        if pocket.isRunning {
            Text("The conversation is running. Keep the phone at your belt, camera facing out.").font(.callout)
            Button("End conversation") { end("Ended by participant") }
                .buttonStyle(.borderedProminent).controlSize(.large)
        } else if visitorDone {
            thankYou
        } else {
            meetThem
            readiness
            wearing
            TextField("Your first name, if you'd like to be greeted by it", text: $listenerName).textFieldStyle(.roundedBorder)
            Button(model.isCalibrating ? "Hold still…" : "Start") { begin() }
                .buttonStyle(.borderedProminent).controlSize(.large).frame(maxWidth: .infinity)
                .disabled(!roomReady || model.isCalibrating || !model.conversation.modelAvailable)
            if let message { Text(message).font(.callout) }
            thingsToTry
            Button("What this app records, and privacy") { showPrivacy = true }.font(.footnote)
        }
        researcherSwitch
    }

    private var meetThem: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Who you will meet").font(.headline)
            Label { Text("**Alexander the Great**, the small pewter figure. Ask him about his life, his horse or his teacher.") }
                icon: { Image(systemName: "crown") }
            Label { Text("**The Guitarist**, the bronze figure with a guitar. A flamenco player who will happily play for you.") }
                icon: { Image(systemName: "guitars") }
            Text("Everything they say is made up on the spot by a small model on this phone, so they can be wrong.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Checked once a second: AirPods connected, room recognised, conversation model available.
    private var readiness: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 6) {
                check(AudioSessionController.shared.hasHeadphoneOutput, "AirPods connected", "Put in your AirPods")
                check(roomReady, "Room found", model.restoringRoom ? "Finding the room: move the phone slowly" : "The room isn't set up yet")
                check(model.conversation.modelAvailable, "Ready to talk", "The talking model isn't ready on this phone")
            }.font(.callout)
        }
    }

    private func check(_ ok: Bool, _ yes: String, _ no: String) -> some View {
        Label(ok ? yes : no, systemImage: ok ? "checkmark.circle.fill" : "circle.dotted")
            .foregroundStyle(ok ? Color.green : Color.secondary)
    }

    private var wearing: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How to start").font(.headline)
            step(1, "Put in your AirPods and switch them to Transparency, so you still hear the room.")
            step(2, "Tap Start, then hold the phone in front of your face for three seconds.")
            step(3, "Clip the phone at your belt with the camera facing out. Leave the screen on; it goes black.")
            step(4, "Walk up to either figurine. When you stop in front of it, it greets you.")
        }.font(.callout)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.callout.monospacedDigit().bold()).frame(width: 18)
            Text(text)
        }
    }

    private var thingsToTry: some View {
        DisclosureGroup("Things to try") {
            VStack(alignment: .leading, spacing: 6) {
                Text("• Talk as you would to a person. Pause when you're done, and they answer.")
                Text("• Keep walking or turning while one talks: the voice stays where it stands.")
                Text("• Say a name to talk to the other one: \u{201C}Guitarist, …\u{201D}")
                Text("• Ask them both at once: \u{201C}Both of you, …\u{201D}")
                Text("• Ask one where the other is.")
                Text("• Ask Alexander for his story, or the Guitarist to play.")
                Text("• Say \u{201C}wait\u{201D} to stop one mid-sentence, and \u{201C}continue\u{201D} to pick up again.")
                Text("• If one asks you a yes-or-no question, you can just nod or shake your head.")
                Text("• Say goodbye when you're finished.")
            }.font(.callout).padding(.top, 6)
        }
    }

    private var thankYou: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(listenerName.trimmingCharacters(in: .whitespaces).isEmpty ? "Thank you." : "Thank you, \(listenerName.trimmingCharacters(in: .whitespaces)).")
                .font(.title.bold())
            Text(visitSummary)
            Text("Please hand the phone and AirPods back to the researcher.").foregroundStyle(.secondary)
        }
    }

    private var visitSummary: String {
        let minutes = max(1, Int((Double(pocket.lastSessionSeconds) / 60).rounded()))
        let replies = pocket.lastSessionReplies
        return "You talked with them for about \(minutes) minute\(minutes == 1 ? "" : "s")" + (replies > 0 ? ", and they answered you \(replies) time\(replies == 1 ? "" : "s")." : ".")
    }

    /// Researcher-only actions in the participant view, behind a 2-second hold.
    private var researcherSwitch: some View {
        HStack(spacing: 16) {
            if visitorDone {
                Text("Researcher: hold for the next participant")
                    .onLongPressGesture(minimumDuration: 2) { listenerName = ""; message = nil; visitorDone = false }
            }
            Spacer()
            Text("Researcher")
                .onLongPressGesture(minimumDuration: 2) { participantView = false; visitorDone = false }
        }
        .font(.caption2).foregroundStyle(.tertiary).padding(.top, 24)
        .disabled(pocket.isRunning)
    }

    /// Which figurine the next tap on the camera view places (only for placing, not for starting).
    private var placementPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Place", selection: $model.selectedObjectID) {
                ForEach(ObjectProfile.all, id: \.id) { profile in
                    Text(profile.name.capitalized + (model.placedObjectIDs.contains(profile.id) ? " ✓" : "")).tag(profile.id)
                }
            }.pickerStyle(.segmented)
            Text(model.roomStatus).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var hint: String {
        if pocket.isRunning { return "Rear camera tracking position · conversation running" }
        if !model.isStarted { return "Tap Start camera" }
        if model.restoringRoom { return "Recognising the room… move slowly" }
        if model.isCalibrating { return "Hold still…" }
        if allPlaced { return "Room ready" }
        if model.placedObjectIDs.contains(model.selectedObjectID) { return "Tap \(model.objectName) again to re-place" }
        return "Tap \(model.objectName)'s head"
    }

    private func begin() {
        message = nil
        if !model.placedObjectIDs.contains(model.selectedObjectID), let placed = ObjectProfile.all.first(where: { model.placedObjectIDs.contains($0.id) }) {
            model.selectedObjectID = placed.id
        }
        model.calibrate { startPocket() }
        if !model.isCalibrating { message = model.status }
    }

    private func startPocket() {
        // Build 66: the always-on choices are fixed: recording on, the personal-ear-profile spatial mixer, plain
        // voices (no material colouring), camera tracking.
        guard let handover = model.pocketHandover(voices: voices, record: true, renderMode: .personal,
                                                  materialVoices: false, listenerName: listenerName) else {
            message = "Lost your face or the AirPods motion at the last moment. Hold the phone up and tap Start again."
            return
        }
        message = "Starting…"
        Task {
            let mixers = await PhoneAudio.makeSpatialMixers()
            model.headphoneSink = { [weak pocket] record, yaw in pocket?.receiveHeadphone(record, yaw: yaw) }
            model.cameraSink = { [weak pocket] position, viewing, tracking, normal in
                pocket?.receiveCamera(position: position, viewing: viewing, tracking: tracking, normal: normal)
            }
            model.beginPocketMode(keepCamera: true)
            pocket.start(handover, conversation: model.conversation, mixers: mixers, cameraTracking: true)
            if pocket.isRunning { message = nil } else { model.endPocketMode(); message = pocket.status }
        }
    }

    private func end(_ outcome: String) {
        pocket.stop(outcome)
        model.keepRelocations(pocket.relocations)
        model.endPocketMode()
    }
}

/// A black screen that swallows touches while the phone is in the pocket (build 30). Holding a finger on it for three
/// seconds brings the controls back. Black pixels are off on the OLED screen, so it costs little battery.
struct PocketBlackScreen: View {
    let dismiss: () -> Void
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            Text("Pocket conversation running. Hold for 3 seconds to show the controls.")
                .font(.caption2).foregroundStyle(Color(white: 0.18)).multilineTextAlignment(.center).padding(40)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {}
        .onLongPressGesture(minimumDuration: 3) { dismiss() }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }
}
