#!/usr/bin/env bash
# Builds libtinyasr_jni.so (TinyASR + our JNI layer) for each Android ABI.
# Needs: git, cargo + rustup, and an Android NDK (ANDROID_NDK_HOME, or the newest one in the SDK).
set -euo pipefail
cd "$(dirname "$0")/.."

TINYASR_REPO=https://github.com/dkaraush/tinyasr.git
TINYASR_COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
API=24
SRC=.native/tinyasr
OUT=android/src/main/jniLibs

if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
  ANDROID_NDK_HOME=$(ls -d "$SDK"/ndk/* 2>/dev/null | sort -V | tail -1 || true)
fi
BIN=$(ls -d "${ANDROID_NDK_HOME:-/missing}"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1 || true)
[ -n "$BIN" ] || { echo "Android NDK not found. Set ANDROID_NDK_HOME." >&2; exit 1; }

# Fetch only the sources: the upstream repository also holds more than 1 GB of models.
if [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$TINYASR_COMMIT" ] || [ ! -f "$SRC/Cargo.toml" ]; then
  rm -rf "$SRC" && mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin "$TINYASR_REPO"
  git -C "$SRC" sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /README.md /LICENSE
  git -C "$SRC" fetch -q --depth 1 --filter=blob:none origin "$TINYASR_COMMIT"
  git -C "$SRC" checkout -q FETCH_HEAD
fi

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
