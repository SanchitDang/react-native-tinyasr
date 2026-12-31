# react-native-tinyasr

[![npm](https://img.shields.io/npm/v/react-native-tinyasr)](https://www.npmjs.com/package/react-native-tinyasr)
[![CI](https://github.com/SanchitDang/react-native-tinyasr/actions/workflows/ci.yml/badge.svg)](https://github.com/SanchitDang/react-native-tinyasr/actions/workflows/ci.yml)

Offline speech-to-text for React Native. Audio is transcribed on the phone, with word timestamps, using
[TinyASR](https://github.com/dkaraush/tinyasr).

This is an unofficial package. It is not made or endorsed by Telegram or the TinyASR authors.

> **Early release.** Android only, audio files only. iOS and live microphone transcription are on the
> [roadmap](docs/ROADMAP.md).

- **Private:** audio never leaves the device. The network is used only to download a model.
- **Small:** about 1 MB per CPU architecture in your app, plus a 32–42 MB download per language model.
- **Multilingual:** 70+ languages, including English, French, Spanish, Hindi, Arabic and Chinese.

## Requirements

- React Native with the New Architecture
- Android 7.0 (API 24) or later, on a 64-bit device (`arm64-v8a` or `x86_64`)
- With Expo, a [development build](https://docs.expo.dev/develop/development-builds/introduction/). Expo Go can't load
  native code from this package.

## Installation

```sh
npm install react-native-tinyasr
```

Then rebuild the app. You don't need Rust or the Android NDK: the native library is included.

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

`transcribe` takes a file path or a `file://`, `content://` or `android.resource://` URI, in any audio format that
Android can decode, such as WAV, M4A, MP3 and OGG (Opus).

## API

| Function | What it does |
| --- | --- |
| `getSupportedLanguages()` | Lists the language codes you can use |
| `getDownloadSize(language)` | Download size in bytes |
| `isModelDownloaded(language)` | Checks whether the language is ready to use offline |
| `downloadModel(language, onProgress?)` | Downloads the model and verifies its checksum |
| `deleteModel(language)` | Deletes the model. Languages that share it are removed too |
| `transcribe(source, { language })` | Returns `{ text, words }` |
| `unload()` | Frees the memory used by the loaded model |

## Good to know

- You choose one language per transcription. It isn't detected automatically, and speech that mixes languages may be
  transcribed poorly.
- There are no speaker labels.
- Names and numbers are the most likely mistakes. Let people correct the text.
- The last model used stays in memory to make the next transcription faster. Call `unload()` when you're done.
- Tell people when you record them, and follow the recording laws where they live.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [how it works](docs/ARCHITECTURE.md).

## License

MIT. TinyASR and its models are Apache 2.0; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
