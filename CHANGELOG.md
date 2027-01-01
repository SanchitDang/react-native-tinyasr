# Changelog

## 0.4.1

- Demo recording in the README. The code is the same as in 0.4.0.

## 0.4.0

- `terms`: names and other words to expect, for `transcribe` and `startListening`.
- `onProgress` for `transcribe`.
- `signal`, to cancel `transcribe` and `downloadModel` with an `AbortController`.
- Reloading the app stops a transcription or download that is still running.

## 0.3.0

- Live microphone transcription with `startListening` and `stopListening`. Tested with real speech on
  a Micromax E7533 and an iPhone 11.

## 0.2.0

- iOS support, with the same API as on Android.
- Compressed audio is transcribed faster: a 44.1 kHz M4A took 25% less time on a Micromax E7533.

## 0.1.0

First release, Android only.

- Transcribe an audio file on the device, with word timestamps.
- Download, verify, check and delete speech models.
