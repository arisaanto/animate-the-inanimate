# Animate the Inanimate

Conversational characters anchored to physical objects. Two figurines in a room each get a voice and a character. You walk up to one, face it and talk, and its voice comes from where it stands, through AirPods with head-tracked spatial audio. Nothing is added to the objects. An iPhone clipped at the belt, camera facing out, tracks where you are, and the AirPods track where your head points.

**Project page, with a replay of the final take:** [arisaanto.github.io/projects/animate-the-inanimate](https://arisaanto.github.io/projects/animate-the-inanimate/)

This is a research prototype, built and tested by one person in one home. The page describes what was measured and what wasn't.

## What's here

| Folder | What it is |
| --- | --- |
| [`iPhone/AnimatePhone`](iPhone/AnimatePhone) | The iPhone app (Swift, SwiftUI, ARKit, AVFAudio, Core Motion, Speech, Foundation Models) |
| [`iPhone/Tests`](iPhone/Tests) | Offline checks for the maths, engagement rules, head gestures, audio rendering and session replays |
| [`iPhone/Tools`](iPhone/Tools) | Python scripts that score sessions, build the website's figures and replay data, and render the room in Blender |
| [`iPhone/PocketProbe`](iPhone/PocketProbe) | The sensor check used early on to test motion and audio routes, compiled into the app |
| [`iPhone/Resources`](iPhone/Resources) | Test audio and the built-in voice models |
| [`Mac`](Mac) | The first prototype, a macOS app that steers one voice with AirPods head rotation |

## How it works

1. **Placing the figurines.** Point the phone at a figurine and tap its head on the screen. The depth sensor gives the point its voice comes from. The phone saves a map of what its camera saw, so later sessions recognise the room and restore both figurines.
2. **Tracking.** With the phone at the belt, ARKit follows your position 60 times a second against that saved map. The AirPods report head direction, nods and shakes.
3. **Who speaks, and when.** Each person and figurine has an interaction field, after Google's *Fields*. Walking up to a figurine while facing it starts a conversation, and walking past while looking elsewhere does not.
4. **Conversation.** Speech is transcribed on the phone. Answers are written by Apple's on-device language model from a short character description and what each figurine has said and overheard. ElevenLabs voices them sentence by sentence, with a built-in neural voice as an offline option.
5. **Sound.** Each voice is rendered at its figurine's position relative to your ears with Apple's spatial audio mixer, and gets quieter with distance.

[`iPhone/README.md`](iPhone/README.md) maps each part to its source file.

## Running it

You need an iPhone with a LiDAR sensor and Apple Intelligence on iOS 26 or later, AirPods with head tracking, and Xcode.

1. Open `iPhone/AnimatePhone.xcodeproj`, choose your own development team under *Signing & Capabilities*, and run the `AnimatePhone` scheme on the phone. Xcode fetches the one package dependency, [FluidAudio](https://github.com/FluidInference/FluidAudio).
2. Choose the voices under *Options*. *Built-in* runs offline with no account. For ElevenLabs, paste your own API key, which is stored in the phone's Keychain, and enter a voice ID for each figurine, since the default voices were designed in my own ElevenLabs account and other accounts can't use them.
3. Place both figurines, tap *Start*, clip the phone at your belt with the camera facing out, and walk up to a figurine.

The two characters, Alexander the Great and a guitarist, are defined in `iPhone/AnimatePhone/ObjectProfiles.swift`.

## Checks

```bash
bash iPhone/verify.sh
```

This runs a plist lint, Swift syntax checks, the offline checks in `iPhone/Tests`, and an unsigned build for a device. No phone is needed. The replays of recorded sessions are skipped here, because those recordings stay private (below).

## Data

The recorded sessions are not in this repository. They contain audio from my home and everything I said during testing. The processed data behind the project page's replay (my path, head direction, each figurine's interest, and the take's audio) is published with the website, in [`assets/data`](https://github.com/arisaanto/arisaanto.github.io/tree/main/assets/data/animate-the-inanimate) and [`assets/audio`](https://github.com/arisaanto/arisaanto.github.io/tree/main/assets/audio/animate-the-inanimate).

When the app runs, *Prepare diagnostic export* writes a session log into the app's container for offline analysis.

## Licence

The code is under the [MIT licence](LICENSE). The built-in voice models are under Apache-2.0 (see [NOTICE.md](NOTICE.md)).
