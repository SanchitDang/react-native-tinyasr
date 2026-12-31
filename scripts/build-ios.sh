#!/usr/bin/env bash
# Builds ios/TinyasrCore.xcframework (TinyASR for iPhones and simulators).
# Needs: a Mac with Xcode, git, and cargo + rustup.
set -euo pipefail
cd "$(dirname "$0")/.."

export IPHONEOS_DEPLOYMENT_TARGET=15.1
OUT=ios/TinyasrCore.xcframework
WORK=.native/ios

source scripts/tinyasr-source.sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios

# Rust's static library is about 30 MB. Linking it into a dynamic framework keeps only what the C API uses.
link() { # <rust target> <clang target> <sdk>
  cargo build --release --features c-api --target "$1" --manifest-path "$SRC/Cargo.toml" --target-dir .native/target
  mkdir -p "$WORK"
  xcrun --sdk "$3" clang -target "$2" -dynamiclib -Wl,-dead_strip -Wl,-exported_symbol,'_tinyasr_*' \
    -Wl,-force_load,".native/target/$1/release/libtinyasr.a" \
    -install_name @rpath/TinyasrCore.framework/TinyasrCore -o "$WORK/$1.dylib"
  xcrun strip -S -x "$WORK/$1.dylib"
}

framework() { # <folder> <platform name> <dylib>...
  local dir=$WORK/$1/TinyasrCore.framework platform=$2
  shift 2
  mkdir -p "$dir/Headers" "$dir/Modules"
  xcrun lipo -create "$@" -output "$dir/TinyasrCore"
  cp "$SRC/include/tinyasr.h" "$dir/Headers/"
  printf 'framework module TinyasrCore {\n  header "tinyasr.h"\n  export *\n}\n' > "$dir/Modules/module.modulemap"
  cat > "$dir/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>TinyasrCore</string>
  <key>CFBundleIdentifier</key><string>com.tinyasr.TinyasrCore</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>TinyasrCore</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
  <key>MinimumOSVersion</key><string>$IPHONEOS_DEPLOYMENT_TARGET</string>
</dict>
</plist>
PLIST
  xcrun codesign --force --sign - "$dir"
}

link aarch64-apple-ios arm64-apple-ios$IPHONEOS_DEPLOYMENT_TARGET iphoneos
link aarch64-apple-ios-sim arm64-apple-ios$IPHONEOS_DEPLOYMENT_TARGET-simulator iphonesimulator
link x86_64-apple-ios x86_64-apple-ios$IPHONEOS_DEPLOYMENT_TARGET-simulator iphonesimulator

framework device iPhoneOS "$WORK/aarch64-apple-ios.dylib"
framework simulator iPhoneSimulator "$WORK/aarch64-apple-ios-sim.dylib" "$WORK/x86_64-apple-ios.dylib"

rm -rf "$OUT"
xcodebuild -create-xcframework \
  -framework "$WORK/device/TinyasrCore.framework" \
  -framework "$WORK/simulator/TinyasrCore.framework" \
  -output "$OUT"
du -sh "$OUT"/*/TinyasrCore.framework
