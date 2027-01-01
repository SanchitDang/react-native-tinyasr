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
- [x] Tested on a real phone (Micromax E7533, Android 11), with speed and memory use recorded in the README
- [x] Tested on an emulator with M4A (44.1 kHz stereo), MP3 (48 kHz), OGG Opus (48 kHz stereo) and WAV (8 kHz)
- [x] Tested with an hour-long recording on the same phone

## Phase 2: iPhone, audio files (0.2.x)

- [x] TinyASR built as an XCFramework for devices and simulators
- [x] Audio decoding and model storage on iOS
- [x] Same API and same results as on Android, checked on a simulator with WAV, M4A, MP3 and OGG Opus
- [x] Installed with CocoaPods into a new React Native app (0.89, simulator)
- [x] Example app builds for real iPhones
- [x] iOS build passes in CI
- [x] Published on npm
- [x] Installed from npm into an Expo app on iOS with `expo prebuild` (SDK 58, simulator and iPhone 11)
- [x] Tested on a real iPhone (iPhone 11), with speed and memory use recorded in the README

## Phase 3: Live microphone, Android and iOS (0.3.x)

- [x] `startListening` / `stopListening` with partial and final text events
- [x] Live transcription example
- [x] Real speech transcribed on an Android phone (Micromax E7533)
- [x] Clear error when microphone permission is refused on Android
- [x] Real speech transcribed on an iPhone (iPhone 11)
- [ ] Interruptions, such as a phone call, checked on both platforms
- [x] Cancel a running transcription or download, checked on an iPhone 11 and a Micromax E7533
- [x] Progress for long files, checked with a 10-minute WAV and M4A on the same two phones
- [x] Names and terms to expect (`terms`), checked with a recording on an iPhone 11 and a Micromax E7533
- [ ] `terms` checked with live speech on a phone
- [ ] Optional paragraphs (`tinypar`)
- [ ] Automatic language detection (`tinylid`)
- [ ] Decide on 32-bit phones (`armeabi-v7a`)

## Phase 4: Stable release (1.0)

- [x] Demo video in airplane mode in the README
- [ ] Benchmarks on several named phones
- [ ] Automated releases with npm provenance
- [ ] Error codes documented
- [ ] API reviewed after feedback from people using it
- [ ] Article on connecting Rust to React Native

## Ideas, not planned

- Speaker labels. TinyASR doesn't provide them, so they need another model.
- Expo config plugin, if any setup step turns out to need one.
