# Roadmap

Tick an item only after checking that it works. Start with the first phase that has open items.

## Phase 1: Android, audio files (0.1.x)

- [x] Library scaffold, TypeScript API, unit tests
- [x] TinyASR built for `arm64-v8a` and `x86_64`
- [x] Model list with pinned URLs, checksums and languages
- [x] Example app downloads a model and transcribes the sample on an emulator
- [x] Transcription works in airplane mode once the model is downloaded
- [x] CI passes on GitHub
- [x] Published on npm
- [x] Installed from npm into a new React Native app (0.89, emulator)
- [x] Installed from npm into an Expo app with `expo prebuild` (SDK 58, emulator)
- [ ] Tested on a real phone, with speed and memory use recorded in the README
- [x] Tested on an emulator with M4A (44.1 kHz stereo), MP3 (48 kHz), OGG Opus (48 kHz stereo) and WAV (8 kHz)
- [ ] Tested with a recording of an hour or more

## Phase 2: Live microphone, Android (0.2.x)

- [ ] `startListening` / `stopListening` with partial and final text events
- [ ] Microphone permission and audio interruptions handled
- [ ] Live transcription example
- [ ] Cancel a running transcription or download
- [ ] Progress for long files
- [ ] Context hints for names and terms (`tinyasr_file_set_context`)
- [ ] Optional paragraphs (`tinypar`)
- [ ] Automatic language detection (`tinylid`)
- [ ] Decide on 32-bit phones (`armeabi-v7a`)

## Phase 3: iPhone (0.3.x)

The scaffold's iOS files were removed so that the package doesn't claim support it lacks. Generate them again with
`create-react-native-library`, or restore them from the first commit.

- [ ] TinyASR built as an XCFramework for devices and simulators
- [ ] Audio decoding and model storage on iOS
- [ ] Same API and same results as on Android
- [ ] Live microphone
- [ ] iOS build in CI

## Phase 4: Stable release (1.0)

- [ ] Demo video in airplane mode in the README
- [ ] Benchmarks on several named phones
- [ ] Automated releases with npm provenance
- [ ] Error codes documented
- [ ] API reviewed after feedback from people using it
- [ ] Article on connecting Rust to React Native

## Ideas, not planned

- Speaker labels. TinyASR doesn't provide them, so they need another model.
- Expo config plugin, if any setup step turns out to need one.
