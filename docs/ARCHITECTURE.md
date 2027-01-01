# Architecture

```
App (TypeScript)
  src/index.tsx            public API, picks the model for a language, builds the text
  src/permission.ts        asks for the microphone on Android
  src/models.ts            model list: URLs pinned to a revision, checksums, languages
  src/NativeTinyasr.ts     TurboModule spec (Codegen generates NativeTinyasrSpec from it)
        │
Android (Kotlin)           android/src/main/java/com/tinyasr
  TinyasrModule.kt         threads, promises, errors, progress events
  ModelStore.kt            download → SHA-256 check → unpack → rename
  TinyasrEngine.kt         drives TinyASR on the engine thread
  AudioDecoder.kt          decodes audio (MediaExtractor + MediaCodec) on its own thread
  Microphone.kt            records 16 kHz mono (AudioRecord)
  TinyasrNative.kt         declares the JNI functions
        │ JNI
Native                     android/src/main/cpp/tinyasr_jni.cpp
  mix to mono → resample to 16 kHz → TinyASR C API
        │ statically linked
TinyASR (Rust)             fetched and built by scripts/build-android.sh and scripts/build-ios.sh
        │
iOS (Objective-C++)        ios
  Tinyasr.mm               queues, promises, errors, progress events
  TinyasrModelStore.mm     download → SHA-256 check → unpack → rename
  TinyasrEngine.mm         decodes audio (AVAssetReader), calls the TinyASR C API
  TinyasrMicrophone.mm     permission, recording (AudioQueue), interruptions
  TinyasrCore.xcframework  TinyASR itself, generated
```

## How a file is transcribed

This describes Android. iOS follows the same steps, but the system decodes in the background, mixes and resamples by
itself, so there is no decoder thread or resampler of ours.

1. JavaScript picks the model that contains the language and calls native `transcribe`.
2. The engine thread loads the model, unless it is already loaded.
3. A decoder thread decodes the audio, mixes it to mono and resamples it to 16 kHz. It puts about a second at a time in
   a queue of up to 8 pieces, so long recordings are never held in memory whole.
4. The engine thread takes the pieces from the queue and pushes them into TinyASR.
5. TinyASR returns finished words as JSON. Kotlin joins the arrays, and JavaScript parses them and builds the text.

## How the microphone is transcribed

1. `startListening` gets permission, then calls native `startListening`.
2. The engine thread loads the model, opens a TinyASR streaming session and starts the microphone.
3. It pushes audio into the session and sends the resulting events to JavaScript as `onSpeech`.
4. JavaScript adds `commit` words to the final text, swaps the text on `replace`, and shows `partial` words separately.
5. `stopListening` stops the microphone and finishes the session. The last events arrive before its promise resolves.

Listening keeps the engine thread busy, so `transcribe` is rejected with `E_BUSY` until it stops.

## How work is cancelled

Every download and transcription gets an id in JavaScript. Aborting its signal rejects the promise at once and calls
native `cancel(id)`. The thread doing the work checks for its id between pieces of audio or data, and stops. Work that is
still waiting in the queue is skipped when its turn comes.

## Decisions

**Android listens in TinyASR's low-CPU mode.** On a Micromax E7533 the normal streaming mode needed 106% of real time, so
it would fall further and further behind. Low-CPU mode needed 81%, with an average delay of 0.5 s. iOS uses the normal
mode, which showed no noticeable lag on an iPhone 11. Its load there has not been measured.

**The native library is prebuilt and shipped on npm.** People who install the package need neither Rust nor the NDK.
The compiled libraries are not in git. `yarn build:native` creates them, and `prepack` stops a release that lacks them.

**The JNI layer is linked into the same `.so` as TinyASR.** Only the JNI functions are exported, so the library can't
clash with another copy of TinyASR or the C++ runtime in the app.

**iOS uses Objective-C++, not Swift.** React Native modules are Objective-C++ at the boundary and TinyASR has a C API, so
Swift would add a layer without a benefit.

**On iOS, TinyASR is a dynamic framework.** Rust's static library is about 30 MB per architecture. Linking it into a
framework that exports only `tinyasr_*` keeps about 1 MB.

**Terms are passed as a TinyASR "title".** The C API takes free text, picks the unusual words from it and joins neighbors
into phrases. We put a lone full stop between terms so that separate terms are not joined. On 120 test clips this found
as many names as TinyASR's exact-phrase function, which its C API doesn't offer.

**The strength of terms is TinyASR's default (1.3), and not an option.** On the same clips and 205 clips without
the terms, it raised the names recognized from 33 to 60 with no name inserted wrongly. At 2.5 it found 75, but wrote
"stripe" for "strike".

**Models are downloaded, not bundled.** Each is 30–40 MB compressed and most apps need one or two.

**Models are pinned and verified.** URLs contain an exact Hugging Face revision. The checksum is part of the stored file
name, so an updated model never reuses an old file.

**One thread owns the engine.** TinyASR objects are not thread-safe. The thread is pinned to the phone's fastest cores,
as `tinyasr.h` recommends. Downloads use a different thread, so they don't block transcription.

**Decoding has its own thread.** Android's decoder takes about 2 ms per packet on a slow phone, and compressed audio has
up to 47 packets a second. Decoding on the engine thread made a 44.1 kHz M4A about 50% slower to transcribe than a WAV.
The decoder thread undoes the pinning it inherits, to leave the fast cores to TinyASR.

**One language per transcription.** This is a TinyASR rule, not ours.

**Text crosses JNI as UTF-8 bytes.** `NewStringUTF` expects a different encoding and can break on some characters.

## Updating TinyASR

1. Change `TINYASR_COMMIT` in `scripts/tinyasr-source.sh` and read the upstream changes to `include/tinyasr.h`.
2. If the models changed, update `REVISION`, checksums and sizes in `src/models.ts`. Checksums come from
   `https://huggingface.co/api/models/TelegramMessenger/TinyASR/tree/<revision>/models`.
3. Read each model's languages with `tinyasr_lang()`. Don't guess them from file names.
4. Run `yarn build:native` and test on Android and iOS.
