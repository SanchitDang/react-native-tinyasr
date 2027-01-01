# react-native-tinyasr

[![npm](https://img.shields.io/npm/v/react-native-tinyasr)](https://www.npmjs.com/package/react-native-tinyasr)
[![CI](https://github.com/SanchitDang/react-native-tinyasr/actions/workflows/ci.yml/badge.svg)](https://github.com/SanchitDang/react-native-tinyasr/actions/workflows/ci.yml)

Offline speech-to-text for React Native. Audio files and live speech are transcribed on the phone, with word timestamps, using
[TinyASR](https://github.com/dkaraush/tinyasr).

<a href="https://github.com/SanchitDang/react-native-tinyasr/blob/main/docs/media/offline-demo.mp4"><img src="https://raw.githubusercontent.com/SanchitDang/react-native-tinyasr/main/docs/media/offline-demo.gif" width="300" alt="The example app on a phone in airplane mode. Text appears while a voice speaks."></a>

Live transcription on a Micromax E7533, a budget Android phone, in airplane mode with Wi-Fi off. The speaker is a computer
voice played aloud next to the phone. [Watch it with sound](https://github.com/SanchitDang/react-native-tinyasr/blob/main/docs/media/offline-demo.mp4).

This is an unofficial package. It is not made or endorsed by Telegram or the TinyASR authors.

> **Early release.** So far it has been tested on two phones, a Micromax E7533 and an iPhone 11. See the
> [roadmap](docs/ROADMAP.md) for what comes next.

- **Private:** audio never leaves the device. The network is used only to download a model.
- **Small:** about 1 MB per CPU architecture in your app, plus a 32–42 MB download per language model.
- **Multilingual:** 70+ languages, including English, French, Spanish, Hindi, Arabic and Chinese.

## Requirements

- React Native with the New Architecture
- Android 7.0 (API 24) or later, on a 64-bit device (`arm64-v8a` or `x86_64`)
- iOS 15.1 or later
- With Expo, a [development build](https://docs.expo.dev/develop/development-builds/introduction/). Expo Go can't load
  native code from this package.

## Installation

```sh
npm install react-native-tinyasr
```

For iOS, also run `pod install` in the `ios` folder (not needed with Expo or Swift Package Manager).

Then rebuild the app. You don't need Rust or the Android NDK: the native libraries are included.

## Usage

```ts
import {
  downloadModel,
  isModelDownloaded,
  transcribe,
} from 'react-native-tinyasr';

if (!(await isModelDownloaded('en'))) {
  await downloadModel('en', ({ received, total }) => {
    console.log(`${Math.round((100 * received) / total)}%`);
  });
}

const { text, words } = await transcribe('file:///path/to/audio.m4a', {
  language: 'en',
});
// words: [{ text: 'And', start: 0.44, end: 0.48 }, ...]  (times in seconds)
```

`transcribe` takes a file path or a `file://` URI. On Android it also takes `content://` and `android.resource://` URIs.
The audio can be in any format the system can decode, such as WAV, M4A and MP3.

### Progress and cancelling

```ts
const controller = new AbortController();

const { text } = await transcribe(uri, {
  language: 'en',
  onProgress: (progress) => console.log(`${Math.round(100 * progress)}%`),
  signal: controller.signal,
});

// From a Cancel button:
controller.abort();
```

After `abort()`, the promise is rejected with an error whose `name` is `AbortError`, and the phone stops working on it.
Downloads can be cancelled too: `downloadModel('en', onProgress, controller.signal)`. A cancelled download starts again
from the beginning.

### Names and terms

Unusual names are often misspelled. List the ones you expect, and TinyASR will favor them:

```ts
await transcribe(uri, {
  language: 'en',
  terms: ['Schaefer', 'Mississauga', 'PostgreSQL'],
});
```

`startListening` takes `terms` too. There, they correct a sentence when it is finished, not while it is being spoken.

In a test with 24 difficult names, each spoken by 5 computer voices, terms raised the number recognized from 33 to 60 of
120. They make a name more likely, not certain, and some have no effect:

- Terms beyond about 30 words in total. The most unusual ones are kept.
- Words of one or two letters, and words with a dot or more than two digits, such as `Node.js`.
- Single words the model already treats as common.

### Live microphone

```ts
import { startListening, stopListening } from 'react-native-tinyasr';

await startListening({
  language: 'en',
  onUpdate: ({ text, partial }) => {
    // text is final. partial is what is being said now, and can still change.
    console.log(text, partial);
  },
  onError: (error) => console.warn(error.message),
});

// Later:
const { text, words } = await stopListening();
```

`startListening` asks for permission to use the microphone. Declare it in your app first:

- **Android:** in `AndroidManifest.xml`, add `<uses-permission android:name="android.permission.RECORD_AUDIO" />`
- **iOS:** in `Info.plist`, add `NSMicrophoneUsageDescription` with the reason you need the microphone
- **Expo:** in `app.json`, then run `npx expo prebuild`:

```json
{
  "expo": {
    "android": { "permissions": ["android.permission.RECORD_AUDIO"] },
    "ios": {
      "infoPlist": {
        "NSMicrophoneUsageDescription": "Turns your speech into text."
      }
    }
  }
}
```

Keep the app open while listening. Recording in the background isn't supported.

## API

| Function | What it does |
| --- | --- |
| `getSupportedLanguages()` | Lists the language codes you can use |
| `getDownloadSize(language)` | Download size in bytes |
| `isModelDownloaded(language)` | Checks whether the language is ready to use offline |
| `downloadModel(language, onProgress?, signal?)` | Downloads the model and verifies its checksum |
| `deleteModel(language)` | Deletes the model. Languages that share it are removed too |
| `transcribe(source, { language, terms?, onProgress?, signal? })` | Returns `{ text, words }` |
| `startListening({ language, terms?, onUpdate, onError? })` | Transcribes the microphone until you stop it. One session at a time |
| `stopListening()` | Stops the microphone and returns `{ text, words }` for the whole session |
| `unload()` | Frees the memory used by the loaded model |

## Performance

Time to transcribe with the English model, on an iPhone 11 and on a Micromax E7533, a budget phone with Android 11 and
4 GB of RAM:

| Audio | iPhone 11 | Micromax E7533 |
| --- | --- | --- |
| 11 seconds, WAV, first time (the model loads) | 0.6 s | 3.7 s |
| 11 seconds, WAV | 0.24 s | 2.6 s |
| 1 minute, M4A | 1.3 s | 17 s |
| 1 hour, M4A | 84 s | 14.5 min |

While transcribing, the whole example app used up to 55 MB of memory on the iPhone and about 150 MB on the Micromax,
however long the recording. The two systems count memory differently, so don't compare these directly.

Live text ran 0.5 s behind the speech on average and 2.5 s at most on the Micromax. This was measured by feeding a
recording to the engine at normal speed. With real speech, there was no noticeable lag on either phone.

## Good to know

- You choose one language per transcription. It isn't detected automatically, and speech that mixes languages may be
  transcribed poorly.
- While listening, `transcribe` is rejected. Stop listening first.
- There are no speaker labels.
- Names and numbers are the most likely mistakes. List the ones you expect in `terms`, and let people correct the text.
- The last model used stays in memory to make the next transcription faster. Call `unload()` when you're done.
- Tell people when you record them, and follow the recording laws where they live.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [how it works](docs/ARCHITECTURE.md).

## License

MIT. TinyASR and its models are Apache 2.0; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
