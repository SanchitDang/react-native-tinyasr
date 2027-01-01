import { useEffect, useRef, useState } from 'react';
import {
  Button,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import {
  deleteModel,
  downloadModel,
  isModelDownloaded,
  startListening,
  stopListening,
  transcribe,
  type Transcript,
} from 'react-native-tinyasr';

const LANGUAGE = 'en';
// A public-domain recording bundled in the app: John F. Kennedy, 1961.
const ANDROID_SAMPLE = 'android.resource://tinyasr.example/raw/jfk';

type Props = {
  /** Path of the bundled recording. Set by SceneDelegate.swift on iOS. */
  sample?: string;
};

export default function App({ sample = ANDROID_SAMPLE }: Props) {
  const [ready, setReady] = useState(false);
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState('Checking the model…');
  const [transcript, setTranscript] = useState<Transcript>();
  const [listening, setListening] = useState(false);
  const [partial, setPartial] = useState('');
  const [names, setNames] = useState('');
  const terms = names.split(',').map((name) => name.trim());

  const job = useRef<AbortController>(undefined);
  const [cancellable, setCancellable] = useState(false);

  /** Runs a task that the Cancel button can stop. */
  const runCancellable = (task: (signal: AbortSignal) => Promise<string>) =>
    run(async () => {
      const controller = new AbortController();
      job.current = controller;
      setCancellable(true);
      try {
        return await task(controller.signal);
      } catch (error) {
        if (controller.signal.aborted) {
          return 'Cancelled';
        }
        throw error;
      } finally {
        setCancellable(false);
      }
    });

  const run = async (task: () => Promise<string>) => {
    setBusy(true);
    try {
      setStatus(await task());
    } catch (error) {
      setStatus(`Error: ${error instanceof Error ? error.message : error}`);
    } finally {
      setBusy(false);
    }
  };

  useEffect(() => {
    run(async () => {
      const downloaded = await isModelDownloaded(LANGUAGE);
      setReady(downloaded);
      return downloaded ? 'Model ready' : 'Model not downloaded';
    });
  }, []);

  const download = () =>
    runCancellable(async (signal) => {
      await downloadModel(
        LANGUAGE,
        ({ received, total }) =>
          setStatus(`Downloading ${Math.round((100 * received) / total)}%`),
        signal
      );
      setReady(true);
      return 'Model ready';
    });

  const start = () =>
    runCancellable(async (signal) => {
      setStatus('Transcribing…');
      const began = Date.now();
      const onProgress = (progress: number) =>
        setStatus(`Transcribing ${Math.round(100 * progress)}%`);
      setTranscript(
        await transcribe(sample, {
          language: LANGUAGE,
          terms,
          onProgress,
          signal,
        })
      );
      return `Done in ${Date.now() - began} ms`;
    });

  const listen = () =>
    run(async () => {
      setTranscript(undefined);
      await startListening({
        language: LANGUAGE,
        terms,
        onUpdate: (update) => {
          setTranscript(update);
          setPartial(update.partial);
        },
        onError: (error) => setStatus(`Interrupted: ${error.message}`),
      });
      setListening(true);
      return 'Listening. Say something…';
    });

  const stop = () =>
    run(async () => {
      setStatus('Finishing…');
      try {
        setTranscript(await stopListening());
      } finally {
        setListening(false);
        setPartial('');
      }
      return 'Stopped';
    });

  const remove = () =>
    run(async () => {
      await deleteModel(LANGUAGE);
      setReady(false);
      setTranscript(undefined);
      return 'Model deleted';
    });

  return (
    <ScrollView style={styles.screen} contentContainerStyle={styles.container}>
      <Text style={styles.title}>react-native-tinyasr</Text>
      <Text>{status}</Text>
      <Button
        title="Download model"
        onPress={download}
        disabled={busy || ready}
      />
      <TextInput
        style={styles.input}
        placeholder="Names and terms to expect, with commas"
        placeholderTextColor="gray"
        value={names}
        onChangeText={setNames}
        autoCorrect={false}
      />
      <Button
        title="Transcribe sample"
        onPress={start}
        disabled={busy || !ready || listening}
      />
      <Button
        title="Cancel"
        onPress={() => job.current?.abort()}
        disabled={!cancellable}
      />
      <Button
        title={listening ? 'Stop listening' : 'Start listening'}
        onPress={listening ? stop : listen}
        disabled={busy || !ready}
      />
      <Button
        title="Delete model"
        onPress={remove}
        disabled={busy || !ready || listening}
      />
      {transcript && (
        <View style={styles.result}>
          <Text style={styles.text}>
            {transcript.text} <Text style={styles.partial}>{partial}</Text>
          </Text>
          {transcript.words.map((word, index) => (
            <Text key={index}>
              {word.start.toFixed(2)}–{word.end.toFixed(2)} {word.text}
            </Text>
          ))}
        </View>
      )}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  screen: { backgroundColor: 'white' },
  container: { padding: 24, paddingTop: 72, gap: 12 },
  title: { fontSize: 22, fontWeight: '600' },
  input: { borderWidth: 1, borderColor: 'gray', padding: 8, color: 'black' },
  result: { gap: 4 },
  text: { fontSize: 18, marginBottom: 12 },
  partial: { color: 'gray' },
});
