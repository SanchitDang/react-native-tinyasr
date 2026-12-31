import NativeTinyasr from './NativeTinyasr';
import { MODELS, VAD, modelUrl, type SpeechModel } from './models';

export type Word = {
  text: string;
  /** Seconds from the start of the audio. */
  start: number;
  /** Seconds from the start of the audio. */
  end: number;
};

export type Transcript = {
  text: string;
  words: Word[];
};

export type DownloadProgress = {
  /** Bytes received so far. */
  received: number;
  /** Bytes in total. */
  total: number;
};

export type TranscribeOptions = {
  /** One of `getSupportedLanguages()`, for example `en` or `hi`. */
  language: string;
};

type NativeWord = Word & { join?: boolean };

function native() {
  if (NativeTinyasr == null) {
    throw new Error(
      "react-native-tinyasr: the native module was not found. Rebuild the app after installing the package (Expo Go can't be used). Only Android and iOS are supported."
    );
  }
  return NativeTinyasr;
}

function modelFor(language: string): SpeechModel {
  const wanted = language.toLowerCase();
  const model = MODELS.find((m) =>
    m.languages.some((l) => l.toLowerCase() === wanted)
  );
  if (model == null) {
    throw new Error(
      `react-native-tinyasr: unsupported language "${language}". See getSupportedLanguages().`
    );
  }
  return model;
}

/** Language codes that can be passed to the other functions. */
export function getSupportedLanguages(): string[] {
  return MODELS.flatMap((m) => m.languages).sort();
}

/** Download size in bytes of everything the language needs. */
export function getDownloadSize(language: string): number {
  return modelFor(language).size + VAD.size;
}

export async function isModelDownloaded(language: string): Promise<boolean> {
  const model = modelFor(language);
  const found = await Promise.all(
    [model, VAD].map((f) => native().isDownloaded(f.name, f.sha256))
  );
  return found.every(Boolean);
}

/**
 * Downloads and verifies the model for a language. Resolves at once if it is already there.
 * Some languages share a model, so downloading one can make others available.
 */
export async function downloadModel(
  language: string,
  onProgress?: (progress: DownloadProgress) => void
): Promise<void> {
  const files = [VAD, modelFor(language)];
  const total = getDownloadSize(language);
  let finished = 0;
  for (const file of files) {
    const before = finished;
    const subscription =
      onProgress &&
      native().onDownloadProgress((event) => {
        if (event.name === file.name) {
          onProgress({ received: before + event.received, total });
        }
      });
    try {
      await native().download(file.name, modelUrl(file), file.sha256);
    } finally {
      subscription?.remove();
    }
    finished += file.size;
    onProgress?.({ received: finished, total });
  }
}

/** Deletes the model for a language, and with it any language that shares the model. */
export async function deleteModel(language: string): Promise<void> {
  const model = modelFor(language);
  await native().unload();
  await native().remove(model.name, model.sha256);
}

/**
 * Transcribes an audio file on the device.
 * @param source A path or a `file://` URI. On Android also a `content://` or `android.resource://` URI.
 * The audio can be in any format the system can decode.
 */
export async function transcribe(
  source: string,
  { language }: TranscribeOptions
): Promise<Transcript> {
  const model = modelFor(language);
  const json = await native().transcribe(
    source,
    language,
    model.name,
    model.sha256,
    VAD.name,
    VAD.sha256
  );
  const nativeWords: NativeWord[] = JSON.parse(json);
  let text = '';
  for (const word of nativeWords) {
    text += text === '' || word.join ? word.text : ` ${word.text}`;
  }
  return {
    text,
    words: nativeWords.map(({ text: t, start, end }) => ({
      text: t,
      start,
      end,
    })),
  };
}

/** Frees the memory held by the loaded model. The next transcription loads it again. */
export async function unload(): Promise<void> {
  await native().unload();
}
