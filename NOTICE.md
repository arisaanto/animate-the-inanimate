# Third-party components

## Voice models (`iPhone/Resources/VoiceModels`)

The built-in voice is Paradee-8M v1.3 by Sahil Mahendrakar, a distillation of the Kokoro-82M text-to-speech model, with Kokoro's grapheme-to-phoneme models and lexicons. Both are distributed under the Apache License 2.0 (https://www.apache.org/licenses/LICENSE-2.0). The files are included unmodified.

## FluidAudio

The app runs those models through [FluidAudio](https://github.com/FluidInference/FluidAudio), fetched by Xcode as a Swift package (version 0.18.5) and not included in this repository. See its repository for its licence.
