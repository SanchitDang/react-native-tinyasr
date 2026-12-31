#!/usr/bin/env bash
# Builds libtinyasr_jni.so (TinyASR + our JNI layer) for each Android ABI.
# Needs: git, cargo + rustup, and an Android NDK (ANDROID_NDK_HOME, or the newest one in the SDK).
set -euo pipefail
cd "$(dirname "$0")/.."

API=24
OUT=android/src/main/jniLibs

if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
  ANDROID_NDK_HOME=$(ls -d "$SDK"/ndk/* 2>/dev/null | sort -V | tail -1 || true)
fi
BIN=$(ls -d "${ANDROID_NDK_HOME:-/missing}"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1 || true)
[ -n "$BIN" ] || { echo "Android NDK not found. Set ANDROID_NDK_HOME." >&2; exit 1; }

source scripts/tinyasr-source.sh

rustup target add aarch64-linux-android x86_64-linux-android

build() { # <abi> <target triple>
  local abi=$1 target=$2 linker_var
  linker_var="CARGO_TARGET_$(echo "$target" | tr 'a-z-' 'A-Z_')_LINKER"
  env "$linker_var=$BIN/$target$API-clang" cargo build --release --features c-api \
    --target "$target" --manifest-path "$SRC/Cargo.toml" --target-dir ".native/target"
  mkdir -p "$OUT/$abi"
  # 16 KB page alignment is required by Google Play for Android 15+.
  "$BIN/$target$API-clang++" -std=c++17 -O2 -Wall -Wextra -Werror -fPIC -shared -fvisibility=hidden \
    -fno-exceptions -fno-rtti -static-libstdc++ -I"$SRC/include" \
    android/src/main/cpp/tinyasr_jni.cpp ".native/target/$target/release/libtinyasr.a" \
    -Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,-z,max-page-size=16384 -Wl,--no-undefined -s \
    -llog -lm -ldl -o "$OUT/$abi/libtinyasr_jni.so"
}

build arm64-v8a aarch64-linux-android
build x86_64 x86_64-linux-android
ls -lh "$OUT"/*/libtinyasr_jni.so
