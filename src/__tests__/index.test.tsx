import { beforeEach, describe, expect, it, jest } from '@jest/globals';
import NativeTinyasr, { type NativeDownloadProgress } from '../NativeTinyasr';
import {
  deleteModel,
  downloadModel,
  getDownloadSize,
  getSupportedLanguages,
  isModelDownloaded,
  transcribe,
} from '../index';
import { MODELS, VAD } from '../models';

jest.mock('../NativeTinyasr', () => ({
  __esModule: true,
  default: {
    isDownloaded: jest.fn(),
    download: jest.fn(),
    remove: jest.fn(),
    transcribe: jest.fn(),
    unload: jest.fn(),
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
    native.download.mockImplementation(async (name) => {
      listener({ name: 'another-model', received: 999, total: 999 });
      listener({ name, received: 10, total: 100 });
    });
    const onProgress = jest.fn();
    await downloadModel('en', onProgress);

    const total = getDownloadSize('en');
    expect(native.download.mock.calls.map(([name]) => name)).toEqual([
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
