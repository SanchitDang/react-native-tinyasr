# Sourced by the build scripts. Fetches the TinyASR sources at a fixed commit into $SRC.
TINYASR_REPO=https://github.com/dkaraush/tinyasr.git
TINYASR_COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
SRC=.native/tinyasr

# Fetch only the sources: the upstream repository also holds more than 1 GB of models.
if [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$TINYASR_COMMIT" ] || [ ! -f "$SRC/Cargo.toml" ]; then
  rm -rf "$SRC" && mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin "$TINYASR_REPO"
  git -C "$SRC" sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /README.md /LICENSE
  git -C "$SRC" fetch -q --depth 1 --filter=blob:none origin "$TINYASR_COMMIT"
  git -C "$SRC" checkout -q FETCH_HEAD
fi
