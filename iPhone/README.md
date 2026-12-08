# The iPhone app

One Xcode project, `AnimatePhone.xcodeproj`, scheme `AnimatePhone`. iOS 26 or later, on an iPhone with a LiDAR sensor and Apple Intelligence.

## Source map (`AnimatePhone/`)

| Part | File |
| --- | --- |
| Screens: placing the figurines, starting, options, privacy notes | `ContentView.swift` |
| Camera session, placing a figurine by tapping its head (LiDAR depth under the finger), saving and restoring the room map | `ExperienceModel.swift` |
| The walking conversation: position from the worn camera, head direction from the AirPods, engagement, turns, hand-overs, moving figurines, the session export | `PocketConversation.swift` |
| The two characters and the engagement rules (interaction fields after Google's *Fields*, greeting thresholds) | `ObjectProfiles.swift` |
| Speech recognition on the phone and answers from Apple's on-device language model | `LocalConversation.swift` |
| Nods and head shakes from the AirPods' rotation | `HeadGesture.swift` |
| Spatial rendering, the distance law, recordings of what was played | `PhoneAudio.swift`, `SpatialMixerUnit.swift` |
| ElevenLabs voices, sentence by sentence, with a cache on the phone | `CloudVoice.swift` |
| The built-in neural voice (Paradee-8M through FluidAudio) | `NeuralVoice.swift` |
| System voices rendered into buffers | `SpeechBufferRenderer.swift` |
| The audio session and route | `AudioSessionController.swift` |
| Geometry shared with the checks | `SpatialMath.swift` |
| Step-and-heading tracking from the phone's motion sensors, the earlier pocket version, now only a fallback when the camera loses track | `PocketTracker.swift` |
| A probe of whether the spatial mixer would use a personalised ear profile | `SpatialMixerProbe.swift` |

`PocketProbe/` holds the sensor check from the first weeks (motion rates and audio routes with AirPods). Its sources are compiled into the app as a lab tool.

## Checks

`bash verify.sh` runs everything that needs no phone:

- plist lint and Swift syntax checks;
- `Tests/MathChecks.swift`: geometry and angles;
- `Tests/EngagementChecks.swift`: when a figurine greets you and when it lets you pass;
- `Tests/HeadGestureChecks.swift`: synthetic nods and shakes, head turns and walking sway;
- `Tests/SpatialMixerChecks.swift` and `Tests/DryTrackChecks.swift`: the rendering and the recorded tracks;
- `Tests/SpeechBufferChecks.swift` and `PocketProbe/Tests/MetricsChecks.swift`;
- an unsigned build for a device (`bash verify.sh --simulator` builds for the simulator instead).

`Tests/PocketReplayChecks.swift` and the replay half of the gesture checks run the app's code over recorded sessions in `../Portfolio`, which is not public, so they are skipped here.

## Tools (`Tools/`)

| Script | What it does |
| --- | --- |
| `score_measured_walk.py` | Scores a measured walk offline against marked floor positions |
| `make_figures.py` | The project page's figures from session exports |
| `make_replay_data.py`, `make_room_data.py`, `make_captions.py` | The data, captions and 3D motion behind the page's replay |
| `make_scene.py` | Aligns a take with the room scan using the two figurine positions |
| `blender_room_scene.py`, `blender_room_export.py`, `blender_room_animation.py`, `blender_figurine_spin.py` | The room model and renders, run with Blender (`blender -b -P <script> -- …`) |
| `simulations/` | Offline simulations of re-anchoring and addressing rules from earlier builds |

Each script describes its arguments at the top.

## Privacy

The microphone listens during a conversation, and speech is transcribed on the phone. With ElevenLabs chosen, only the figurines' words are sent, never yours. The ElevenLabs key stays in the phone's Keychain. *Prepare diagnostic export* writes the session log (motion, positions, turns and timings) into the app's own container. Nothing is uploaded.
