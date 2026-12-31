// Stops a release that lacks the compiled libraries.
const fs = require('fs');

const files = [
  'android/src/main/jniLibs/arm64-v8a/libtinyasr_jni.so',
  'android/src/main/jniLibs/x86_64/libtinyasr_jni.so',
  'ios/TinyasrCore.xcframework/Info.plist',
];
const missing = files.filter((file) => !fs.existsSync(file));
if (missing.length > 0) {
  console.error(`Missing ${missing.join(', ')}. Run: yarn build:native`);
  process.exit(1);
}
