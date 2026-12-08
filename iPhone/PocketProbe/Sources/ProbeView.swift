import SwiftUI

@MainActor
struct ProbeView: View {
    @ObservedObject var model: PocketProbeModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Can the phone and AirPods keep sensing while your phone is pocketed?")
                    Text("This test measures sensor continuity. It does not estimate your position or anchor Alexander yet.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Test setup") {
                    Picker("Test", selection: $model.mode) {
                        ForEach(PocketProbeModel.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Phone pocket", selection: $model.pocket) {
                        Text("Right").tag("right")
                        Text("Left").tag("left")
                    }
                    if model.mode == .airPodsStereo {
                        Toggle("Request high-quality Bluetooth", isOn: $model.requestHighQualityBluetooth)
                        Text("Wear both AirPods and stay seated. Start, lock the screen, then pocket the phone. Listen for two short tones and note where each one comes from. The test ends after 10 seconds.")
                            .font(.footnote)
                        Text("The AirPods microphone stays active during both tones. The app checks input level and output channels.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if model.mode == .airPodsSpeech {
                        Text("Wear both AirPods and stay seated. Start, lock the screen, and ask a short question. Pause and listen to the words the phone heard.")
                            .font(.footnote)
                        Text("Recognition runs on your phone. The transcript stays on this screen and is left out of the diagnostic export.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if model.mode == .measuredWalk {
                        Text("Mark A and B 1.5 m apart. When facing B from A, mark C 1 m to the right of B.")
                            .font(.footnote)
                        Text("Wear both AirPods. Start on A facing B, lock the screen, and pocket the phone. Follow the prompts and stand still on each mark until the next prompt.")
                            .font(.footnote)
                    } else {
                        Text(model.mode == .playback
                             ? "Wear your AirPods. Start, lock the screen, then pocket the phone. Take a short walk, turn, sit and stand. The test ends after 60 seconds."
                             : "Wear your AirPods. Start, lock the screen, then pocket the phone. Stay seated and turn your head a few times. The test ends after 60 seconds.")
                            .font(.footnote)
                    }
                    if model.mode == .microphoneThenPlayback || model.mode == .phoneMicrophoneThenPlayback {
                        Text("Speak normally for the first 20 seconds. The app then stops capture and plays a clip. It measures your input level without saving your voice.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.mode == .phoneMicrophoneThenPlayback {
                        Text("The pocketed iPhone supplies microphone input. Your AirPods play the clip in stereo.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.disabled(model.isRunning || model.isPreparing)

                Section {
                    Button(model.isRunning || model.isPreparing ? "Stop test" : (model.mode == .airPodsSpeech ? "Start speech check" : "Start \(model.mode.duration)-second test")) {
                        if model.isRunning || model.isPreparing { model.stop("Stopped by you") }
                        else { model.start() }
                    }.buttonStyle(.borderedProminent)
                    Text(model.status)
                    if model.isRunning { Text("\(Int(model.elapsed)) seconds elapsed").monospacedDigit() }
                    Text("Output: \(model.outputRoute)").font(.footnote)
                    Text("Input: \(model.inputRoute)").font(.footnote)
                    if !model.speechTranscript.isEmpty {
                        Text(model.speechTranscript).textSelection(.enabled)
                    }
                }
                Section("Motion samples") {
                    Text(model.phoneSummary)
                    Text(model.headphoneSummary)
                    Text(model.microphoneSummary)
                    Text("Zero samples, long gaps or missing tail coverage are failures to investigate, even if audio continues.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let report = model.report {
                    Section("Results") {
                        Text(report).textSelection(.enabled)
                        Button("Prepare diagnostic export") { model.prepareExport() }
                        if let url = model.exportURL {
                            ShareLink("Share diagnostic JSON…", item: url)
                        }
                        Button("Clear results", role: .destructive) { model.clear() }
                    }
                }
                Section("What stays on your phone") {
                    Text("Start explicitly collects phone/AirPods motion and timing in memory. Microphone mode processes audio level in memory; voice audio is never stored. No camera, location service, account or network connection is used. Motion is written to a temporary JSON file only when you prepare an export; sharing is your choice. Clear results removes that temporary file and the in-memory samples.")
                        .font(.footnote)
                    Text("Locking the screen is intentional in this test. Background audio is enabled for actual clip playback or microphone input. A suspended app cannot promise to stop at an exact wall-clock second; it stops at the deadline as soon as execution resumes.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Pocket Sensor Check")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.stop("Closed pocket check")
                        dismiss()
                    }
                }
            }
            .onDisappear { model.stop("Closed pocket check") }
            .onChange(of: scenePhase) { _, phase in model.sceneChanged(String(describing: phase)) }
        }
    }
}
