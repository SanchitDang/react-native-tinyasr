# Architecture

```
App (TypeScript)
  src/index.tsx            public API, picks the model for a language, builds the text
  src/models.ts            model list: URLs pinned to a revision, checksums, languages
  src/NativeTinyasr.ts     TurboModule spec (Codegen generates NativeTinyasrSpec from it)
        │
Android (Kotlin)           android/src/main/java/com/tinyasr
  TinyasrModule.kt         threads, promises, errors, progress events
  ModelStore.kt            download → SHA-256 check → unpack → rename
  TinyasrEngine.kt         decodes audio (MediaExtractor + MediaCodec), drives TinyASR
        │ JNI
Native                     android/src/main/cpp/tinyasr_jni.cpp
  mix to mono → resample to 16 kHz → TinyASR C API
        │ statically linked
TinyASR (Rust)             fetched and built by scripts/build-android.sh
```

## How a file is transcribed

1. JavaScript picks the model that contains the language and calls native `transcribe`.
2. The engine thread loads the model, unless it is already loaded.
3. Audio is decoded piece by piece, so long recordings are never held in memory whole.
4. Each piece is mixed to mono, resampled to 16 kHz and pushed into TinyASR.
5. TinyASR returns finished words as JSON. Kotlin joins the arrays, and JavaScript parses them and builds the text.

## Decisions

**The native library is prebuilt and shipped on npm.** People who install the package need neither Rust nor the NDK.
The `.so` files are not in git. `yarn build:native` creates them, and `prepack` stops a release that lacks them.

**The JNI layer is linked into the same `.so` as TinyASR.** Only the JNI functions are exported, so the library can't
clash with another copy of TinyASR or the C++ runtime in the app.

**Models are downloaded, not bundled.** Each is 30–40 MB compressed and most apps need one or two.

**Models are pinned and verified.** URLs contain an exact Hugging Face revision. The checksum is part of the stored file
name, so an updated model never reuses an old file.

**One thread owns the engine.** TinyASR objects are not thread-safe. The thread is pinned to the phone's fastest cores,
as `tinyasr.h` recommends. Downloads use a different thread, so they don't block transcription.

**One language per transcription.** This is a TinyASR rule, not ours.

**Text crosses JNI as UTF-8 bytes.** `NewStringUTF` expects a different encoding and can break on some characters.

## Updating TinyASR

1. Change `TINYASR_COMMIT` in `scripts/build-android.sh` and read the upstream changes to `include/tinyasr.h`.
2. If the models changed, update `REVISION`, checksums and sizes in `src/models.ts`. Checksums come from
   `https://huggingface.co/api/models/TelegramMessenger/TinyASR/tree/<revision>/models`.
3. Read each model's languages with `tinyasr_lang()`. Don't guess them from file names.
4. Run `yarn build:native` and test on a device.
