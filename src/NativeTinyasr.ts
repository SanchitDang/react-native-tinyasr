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

export interface Spec extends TurboModule {
  isDownloaded(name: string, sha256: string): Promise<boolean>;
  download(name: string, url: string, sha256: string): Promise<void>;
  remove(name: string, sha256: string): Promise<void>;
  transcribe(
    source: string,
    language: string,
    modelName: string,
    modelSha256: string,
    vadName: string,
    vadSha256: string
  ): Promise<string>;
  unload(): Promise<void>;
  readonly onDownloadProgress: CodegenTypes.EventEmitter<NativeDownloadProgress>;
}

// Null on platforms without a native implementation yet, so importing the package never crashes.
export default TurboModuleRegistry.get<Spec>('Tinyasr');
