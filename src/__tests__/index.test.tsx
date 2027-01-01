import { beforeEach, describe, expect, it, jest } from '@jest/globals';
import NativeTinyasr, { type NativeDownloadProgress } from '../NativeTinyasr';
import {
  deleteModel,
  downloadModel,
  getDownloadSize,
  getSupportedLanguages,
  isModelDownloaded,
  startListening,
  stopListening,
  transcribe,
} from '../index';
import { MODELS, VAD } from '../models';

jest.mock('../NativeTinyasr', () => ({
  __esModule: true,
  default: {
    isDownloaded: jest.fn(),
    download: jest.fn(),
    cancel: jest.fn(),
    onTranscribeProgress: jest.fn(),
    remove: jest.fn(),
    transcribe: jest.fn(),
    unload: jest.fn(),
    startListening: jest.fn(),
    stopListening: jest.fn(),
    onSpeech: jest.fn(),
    onListeningFailed: jest.fn(),
    onDownloadProgress: jest.fn(),
  },
}));

const native = jest.mocked(NativeTinyasr!);

beforeEach(() => {
  jest.resetAllMocks();
});

describe('model list', () => {
  it('lists every language once', () => {
    const languages = getSupportedLanguages();
    expect(new Set(languages).size).toBe(languages.length);
    expect(languages).toEqual(expect.arrayContaining(['en', 'fr', 'hi']));
  });

  it('has a valid checksum for every file', () => {
    for (const file of [VAD, ...MODELS]) {
      expect(file.sha256).toMatch(/^[0-9a-f]{64}$/);
    }
  });
});

describe('downloadModel', () => {
  it('downloads both files and reports combined progress', async () => {
    let listener: (event: NativeDownloadProgress) => void = () => {};
    const remove = jest.fn();
    native.onDownloadProgress.mockImplementation((callback) => {
      listener = callback as typeof listener;
      return { remove };
    });
    native.download.mockImplementation(async (_id, name) => {
      listener({ name: 'another-model', received: 999, total: 999 });
      listener({ name, received: 10, total: 100 });
    });
    const onProgress = jest.fn();
    await downloadModel('en', onProgress);

    const total = getDownloadSize('en');
    expect(native.download.mock.calls.map(([, name]) => name)).toEqual([
      'silero_vad.onnx',
      'en-es-it-pt.tzf',
    ]);
    expect(onProgress.mock.calls.map(([progress]) => progress)).toEqual([
      { received: 10, total },
      { received: VAD.size, total },
      { received: VAD.size + 10, total },
      { received: total, total },
    ]);
    expect(remove).toHaveBeenCalledTimes(2);
  });

  it('stops listening when a download fails', async () => {
    const remove = jest.fn();
    native.onDownloadProgress.mockReturnValue({ remove });
    native.download.mockRejectedValue(new Error('offline'));
    await expect(downloadModel('en', () => {})).rejects.toThrow('offline');
    expect(remove).toHaveBeenCalledTimes(1);
  });
});

describe('isModelDownloaded', () => {
  it('needs the voice detector as well as the model', async () => {
    native.isDownloaded.mockImplementation(async (name) => name !== VAD.name);
    expect(await isModelDownloaded('en')).toBe(false);
    native.isDownloaded.mockResolvedValue(true);
    expect(await isModelDownloaded('en')).toBe(true);
  });
});

describe('deleteModel', () => {
  it('unloads the model but keeps the shared voice detector', async () => {
    await deleteModel('en');
    expect(native.unload).toHaveBeenCalled();
    expect(native.remove.mock.calls.map(([name]) => name)).toEqual([
      'en-es-it-pt.tzf',
    ]);
  });
});

describe('transcribe', () => {
  it('joins words with spaces, except where the model says not to', async () => {
    native.transcribe.mockResolvedValue(
      '[{"text":"Hi","start":0,"end":0.5},{"text":"there","start":0.5,"end":1},{"text":"!","start":1,"end":1,"join":true}]'
    );
    expect(await transcribe('/a.wav', { language: 'EN' })).toEqual({
      text: 'Hi there!',
      words: [
        { text: 'Hi', start: 0, end: 0.5 },
        { text: 'there', start: 0.5, end: 1 },
        { text: '!', start: 1, end: 1 },
      ],
    });
  });

  it('keeps terms apart, so they are not taken for one phrase', async () => {
    native.transcribe.mockResolvedValue('[]');
    await transcribe('/a.wav', { language: 'en' });
    await transcribe('/a.wav', {
      language: 'en',
      terms: ['Jose Ramirez', 'Figma'],
    });
    expect(native.transcribe.mock.calls.map((call) => call[3])).toEqual([
      '',
      'Jose Ramirez . Figma',
    ]);
  });

  it('returns an empty transcript for silence', async () => {
    native.transcribe.mockResolvedValue('[]');
    expect(await transcribe('/a.wav', { language: 'en' })).toEqual({
      text: '',
      words: [],
    });
  });

  it('rejects unsupported languages before calling native code', async () => {
    await expect(transcribe('/a.wav', { language: 'xx' })).rejects.toThrow(
      'unsupported language "xx"'
    );
    expect(native.transcribe).not.toHaveBeenCalled();
  });
});

describe('progress and cancelling', () => {
  const never = () => new Promise<never>(() => {});

  it('reports only the progress of its own transcription', async () => {
    let report: (id: number, progress: number) => void = () => {};
    const remove = jest.fn();
    native.onTranscribeProgress.mockImplementation((callback) => {
      report = (id, progress) => callback({ id, progress });
      return { remove };
    });
    native.transcribe.mockImplementation(async (id) => {
      report(id, 0.5);
      report(id + 1, 0.9);
      report(id, 1);
      return '[]';
    });
    const progress: number[] = [];
    await transcribe('/a.wav', {
      language: 'en',
      onProgress: (value) => progress.push(value),
    });
    expect(progress).toEqual([0.5, 1]);
    expect(remove).toHaveBeenCalledTimes(1);
  });

  it('cancels a transcription at once, even if it has not started', async () => {
    native.transcribe.mockImplementation(never);
    const controller = new AbortController();
    const result = transcribe('/a.wav', {
      language: 'en',
      signal: controller.signal,
    });
    controller.abort();
    await expect(result).rejects.toMatchObject({ name: 'AbortError' });
    const id = native.transcribe.mock.calls[0]?.[0];
    expect(native.cancel.mock.calls).toEqual([[id]]);
  });

  it('cancels a download and does not start the next file', async () => {
    native.download.mockImplementation(never);
    const controller = new AbortController();
    const result = downloadModel('en', undefined, controller.signal);
    controller.abort();
    await expect(result).rejects.toMatchObject({ name: 'AbortError' });
    expect(native.download).toHaveBeenCalledTimes(1);
    expect(native.cancel).toHaveBeenCalledTimes(1);
  });

  it('does nothing if the signal is already aborted', async () => {
    const controller = new AbortController();
    controller.abort();
    await expect(
      transcribe('/a.wav', { language: 'en', signal: controller.signal })
    ).rejects.toMatchObject({ name: 'AbortError' });
    expect(native.transcribe).not.toHaveBeenCalled();
  });

  it('ignores an abort after the work is done', async () => {
    native.transcribe.mockResolvedValue('[]');
    const controller = new AbortController();
    await transcribe('/a.wav', { language: 'en', signal: controller.signal });
    controller.abort();
    expect(native.cancel).not.toHaveBeenCalled();
  });
});

describe('listening', () => {
  const word = (text: string, start: number, extra = {}) => ({
    text,
    start,
    end: start + 0.5,
    ...extra,
  });
  let speak: (...events: object[]) => void;
  let fail: (message: string) => void;
  const remove = jest.fn();

  beforeEach(() => {
    native.onSpeech.mockImplementation((callback) => {
      speak = (...events) => callback({ events: JSON.stringify(events) });
      return { remove };
    });
    native.onListeningFailed.mockImplementation((callback) => {
      fail = (message) => callback({ message });
      return { remove };
    });
  });

  it('separates finished text from words that can still change', async () => {
    const updates: string[] = [];
    await startListening({
      language: 'en',
      onUpdate: ({ text, partial }) => updates.push(`${text}|${partial}`),
    });
    speak({
      type: 'partial',
      open: [word('Hello', 0)],
      tail: [word('wor', 1)],
    });
    speak({ type: 'eou', at: 2, p: 0.9 });
    speak(
      { type: 'commit', words: [word('Hello', 0), word('world.', 1)] },
      { type: 'partial', open: [], tail: [word('How', 3)] }
    );
    speak({
      type: 'commit',
      words: [word('How', 3), word('?', 4, { join: true })],
    });
    expect(updates).toEqual([
      '|Hello wor',
      '|Hello wor',
      'Hello world.|How',
      'Hello world. How?|',
    ]);

    // The last sentence arrives while stopping.
    native.stopListening.mockImplementation(async () => {
      speak({ type: 'commit', words: [word('Bye.', 6)] });
    });
    expect(await stopListening()).toEqual({
      text: 'Hello world. How? Bye.',
      words: [
        word('Hello', 0),
        word('world.', 1),
        word('How', 3),
        word('?', 4),
        word('Bye.', 6),
      ],
    });
    expect(remove).toHaveBeenCalledTimes(2);
  });

  it('allows one session at a time, and a new one after stopping', async () => {
    const options = { language: 'en', terms: ['Figma'], onUpdate: () => {} };
    await startListening(options);
    expect(native.startListening.mock.calls[0]?.[1]).toBe('Figma');
    await expect(startListening(options)).rejects.toThrow('already listening');
    await stopListening();
    await startListening(options);
    await stopListening();
    await expect(stopListening()).rejects.toThrow('not listening');
  });

  it('can start again after a failed start', async () => {
    const options = { language: 'en', onUpdate: () => {} };
    native.startListening.mockRejectedValueOnce(new Error('no microphone'));
    await expect(startListening(options)).rejects.toThrow('no microphone');
    expect(remove).toHaveBeenCalledTimes(2);
    await startListening(options);
    await stopListening();
  });

  it('reports an interruption and keeps the text', async () => {
    const onError = jest.fn();
    await startListening({ language: 'en', onUpdate: () => {}, onError });
    speak({ type: 'commit', words: [word('Hello.', 0)] });
    fail('A call took over the microphone.');
    expect(onError).toHaveBeenCalledWith(
      new Error('A call took over the microphone.')
    );
    expect((await stopListening()).text).toBe('Hello.');
  });
});
