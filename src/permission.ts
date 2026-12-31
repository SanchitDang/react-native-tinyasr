import { PermissionsAndroid, Platform } from 'react-native';

/** On iOS the native module asks for permission itself. */
export async function requestMicrophone(): Promise<void> {
  if (Platform.OS !== 'android') {
    return;
  }
  const result = await PermissionsAndroid.request(
    PermissionsAndroid.PERMISSIONS.RECORD_AUDIO!
  );
  if (result !== PermissionsAndroid.RESULTS.GRANTED) {
    throw new Error(
      'react-native-tinyasr: no permission to use the microphone. If the user was not asked, add android.permission.RECORD_AUDIO to AndroidManifest.xml.'
    );
  }
}
