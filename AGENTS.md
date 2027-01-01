# Working on react-native-tinyasr

React Native TurboModule that wraps [TinyASR](https://github.com/dkaraush/tinyasr) for offline speech-to-text.
Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it works and [docs/ROADMAP.md](docs/ROADMAP.md) for what is
done and what comes next.

## Commands

```sh
yarn                      # install
yarn build:native         # build TinyASR for Android and iOS; needed once after cloning, and after C++ changes
                          # (one platform: build:native:android or build:native:ios)
yarn typecheck && yarn lint && yarn test
yarn example android      # run the example app
yarn example react-native spm && yarn example ios
```

Android builds need `JAVA_HOME` and `ANDROID_HOME`. On a Mac with Android Studio:

```sh
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
export ANDROID_HOME="$HOME/Library/Android/sdk"
```

## Rules

- `src/NativeTinyasr.ts` is the contract. When it changes, update `TinyasrModule.kt` and `Tinyasr.mm` too.
- After changing that file, run `yarn example react-native spm` before building for iOS. Otherwise Xcode can use old
  bindings, and the build or the first native call fails.
- Call the TinyASR engine only from `engineThread` (Android) or `_engineQueue` (iOS).
- Don't edit `.native/`, `jniLibs/` or `TinyasrCore.xcframework`. They are generated and not in git.
- Don't commit models or audio of real people without permission.
- Unit tests mock the native module. They don't prove that transcription works, so test native changes in the example
  app on a device, emulator or simulator.
- Don't copy code from Telegram's Android app, which has a different license (GPL).
- Tick items in `docs/ROADMAP.md` only after checking that they work.
- Describe performance only with numbers measured on a named device.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org), for example `fix: ...`.
