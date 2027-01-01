import {
  TurboModuleRegistry,
  type CodegenTypes,
  type TurboModule,
} from 'react-native';

export type NativeDownloadProgress = {
  name: string;
  received: number;
  total: number;
};

export type NativeTranscribeProgress = {
  id: number;
  /** From 0 to 1. */
  progress: number;
};

export type NativeSpeechEvents = {
  /** A JSON array of TinyASR events. */
  events: string;
};

export type NativeListeningFailure = {
  message: string;
};

export interface Spec extends TurboModule {
  isDownloaded(name: string, sha256: string): Promise<boolean>;
  download(
    id: number,
    name: string,
    url: string,
    sha256: string
  ): Promise<void>;
  remove(name: string, sha256: string): Promise<void>;
  transcribe(
    id: number,
    source: string,
    language: string,
    /** Terms to expect, separated by " . ", or an empty string. */
    terms: string,
    modelName: string,
    modelSha256: string,
    vadName: string,
    vadSha256: string
  ): Promise<string>;
  /** Stops the download or transcription that was started with this id. */
  cancel(id: number): void;
  startListening(
    language: string,
    /** Terms to expect, separated by " . ", or an empty string. */
    terms: string,
    modelName: string,
    modelSha256: string,
    vadName: string,
    vadSha256: string
  ): Promise<void>;
  /** Resolves after the last onSpeech event. */
  stopListening(): Promise<void>;
  unload(): Promise<void>;
  readonly onDownloadProgress: CodegenTypes.EventEmitter<NativeDownloadProgress>;
  readonly onTranscribeProgress: CodegenTypes.EventEmitter<NativeTranscribeProgress>;
  readonly onSpeech: CodegenTypes.EventEmitter<NativeSpeechEvents>;
  readonly onListeningFailed: CodegenTypes.EventEmitter<NativeListeningFailure>;
}

// Null where there is no native module, so importing the package never crashes.
export default TurboModuleRegistry.get<Spec>('Tinyasr');
