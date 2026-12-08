# Mac prototype: Acoustic Test 0.1 (2–3 Nov 2026)

The project's first build, kept for the record. The iPhone app replaced it.

It renders a test clip from a fixed direction with `AVAudioEnvironmentNode`, steered by AirPods head yaw (`CMHeadphoneMotionManager`). Listener and source positions are typed in; it tracks horizontal rotation only, not pitch, position or the figurine.

**Build:** `bash build.sh` (macOS command-line tools; ad-hoc signed). The synthetic clip is shared with the iPhone app (`../iPhone/Resources/speech.aiff`); `Assets/level-match.json` holds the measured ordinary-mode gain.

**Checks:** `"Alexander Acoustic Test.app/Contents/MacOS/AlexanderAudioTest" --self-test` runs the offline channel checks (no audio, no sensors). `--export-comparison EXISTING_DIRECTORY` writes `ordinary.wav`, `source-left.wav` and `source-right.wav`: the same 13.96 s clip as ordinary stereo and with the source 60° left and right, from fixed simulated poses.

**Use:** wear both AirPods, select them as output, and turn off the Mac's own Spatial Audio for this app. Start tracking, set the figurine's horizontal distance and its height relative to your ears, then press Calibrate (or C) and face the figurine for the three-second countdown. If the on-screen arrow turns the wrong way, tick reverse direction and recalibrate. Playback pauses when motion data stops.
