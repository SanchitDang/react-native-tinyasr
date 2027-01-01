import NativeTinyasr from './NativeTinyasr';
import { requestMicrophone } from './permission';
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

type RecognitionOptions = {
  /** One of `getSupportedLanguages()`, for example `en` or `hi`. */
  language: string;
  /**
   * Names and other words to listen for, such as people, products and places. They become more likely, not certain.
   * Up to about 30 words are used.
   */
  terms?: string[];
};

export type TranscribeOptions = RecognitionOptions & {
  /** Called with a number from 0 to 1. If the length of the audio is unknown, only 1 is reported, at the end. */
  onProgress?: (progress: number) => void;
  /** Aborting it stops the transcription. The promise is then rejected with an error named `AbortError`. */
  signal?: AbortSignal;
};

export type LiveTranscript = Transcript & {
  /** The words being spoken now. They can still change, and are not part of `text` yet. */
  partial: string;
};

export type ListenOptions = RecognitionOptions & {
  /** Called whenever the text changes. */
  onUpdate: (transcript: LiveTranscript) => void;
  /**
   * Called if listening ends by itself, for example because of a phone call on iOS.
   * `stopListening()` still returns what was heard.
   */
  onError?: (error: Error) => void;
};

type NativeWord = Word & { join?: boolean };

type SpeechEvent =
  | { type: 'commit' | 'replace'; words: NativeWord[] }
  | { type: 'partial'; open: NativeWord[]; tail: NativeWord[] }
  | { type: 'eou' };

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

let lastId = 0;

/** Runs native work that stops when the signal is aborted. Rejects at once, even if the work is still in a queue. */
function abortable<T>(
  signal: AbortSignal | undefined,
  work: (id: number) => Promise<T>
): Promise<T> {
  const id = ++lastId;
  if (signal == null) {
    return work(id);
  }
  return new Promise<T>((resolve, reject) => {
    const rejectAborted = () => {
      const error = new Error('react-native-tinyasr: aborted.');
      error.name = 'AbortError';
      reject(error);
    };
    if (signal.aborted) {
      rejectAborted();
      return;
    }
    const abort = () => {
      native().cancel(id);
      rejectAborted();
    };
    signal.addEventListener('abort', abort);
    work(id)
      .then(resolve, reject)
      .finally(() => signal.removeEventListener('abort', abort));
  });
}

/** Adds words to a text. Languages such as Chinese are written without spaces: their words have `join`. */
function append(text: string, words: NativeWord[]): string {
  return words.reduce(
    (all, word) =>
      all === '' || word.join ? all + word.text : `${all} ${word.text}`,
    text
  );
}

/** TinyASR joins neighboring words into phrases. A lone full stop keeps separate terms apart. */
const joinTerms = (terms: string[]): string => terms.join(' . ');

const toWord = ({ text, start, end }: NativeWord): Word => ({
  text,
  start,
  end,
});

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
 * @param signal Aborting it stops the download. The promise is then rejected with an error named `AbortError`.
 */
export async function downloadModel(
  language: string,
  onProgress?: (progress: DownloadProgress) => void,
  signal?: AbortSignal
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
      await abortable(signal, (id) =>
        native().download(id, file.name, modelUrl(file), file.sha256)
      );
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
  { language, terms = [], onProgress, signal }: TranscribeOptions
): Promise<Transcript> {
  const model = modelFor(language);
  const json = await abortable(signal, async (id) => {
    const subscription =
      onProgress &&
      native().onTranscribeProgress((event) => {
        // 1 is reported below, when the text is ready.
        if (event.id === id && event.progress < 1 && !signal?.aborted) {
          onProgress(event.progress);
        }
      });
    try {
      return await native().transcribe(
        id,
        source,
        language,
        joinTerms(terms),
        model.name,
        model.sha256,
        VAD.name,
        VAD.sha256
      );
    } finally {
      subscription?.remove();
    }
  });
  onProgress?.(1);
  const nativeWords: NativeWord[] = JSON.parse(json);
  return { text: append('', nativeWords), words: nativeWords.map(toWord) };
}

let live: { transcript: Transcript; end: () => void } | undefined;

/**
 * Transcribes the microphone until `stopListening()` is called. Asks for permission to record if needed.
 * Only one session can run at a time.
 */
export async function startListening({
  language,
  terms = [],
  onUpdate,
  onError,
}: ListenOptions): Promise<void> {
  const model = modelFor(language);
  const module = native();
  if (live != null) {
    throw new Error(
      'react-native-tinyasr: already listening. Call stopListening() first.'
    );
  }
  const session = {
    transcript: { text: '', words: [] as Word[] },
    end: () => subscriptions.forEach((s) => s.remove()),
  };
  let partial = '';
  const subscriptions = [
    module.onSpeech(({ events }) => {
      for (const event of JSON.parse(events) as SpeechEvent[]) {
        if (event.type === 'commit') {
          const { text, words } = session.transcript;
          session.transcript = {
            text: append(text, event.words),
            words: [...words, ...event.words.map(toWord)],
          };
          partial = '';
        } else if (event.type === 'replace') {
          session.transcript = {
            text: append('', event.words),
            words: event.words.map(toWord),
          };
        } else if (event.type === 'partial') {
          partial = append('', [...event.open, ...event.tail]);
        }
      }
      onUpdate({ ...session.transcript, partial });
    }),
    module.onListeningFailed(({ message }) => {
      session.end();
      onError?.(new Error(message));
    }),
  ];
  live = session;
  try {
    await requestMicrophone();
    await module.startListening(
      language,
      joinTerms(terms),
      model.name,
      model.sha256,
      VAD.name,
      VAD.sha256
    );
  } catch (error) {
    session.end();
    live = undefined;
    throw error;
  }
}

/** Stops the microphone and returns everything that was said since `startListening()`. */
export async function stopListening(): Promise<Transcript> {
  const session = live;
  if (session == null) {
    throw new Error('react-native-tinyasr: not listening.');
  }
  try {
    await native().stopListening();
  } finally {
    session.end();
    live = undefined;
  }
  return session.transcript;
}

/** Frees the memory held by the loaded model. The next transcription loads it again. */
export async function unload(): Promise<void> {
  await native().unload();
}
