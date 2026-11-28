#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_root="$PWD/.build"
reference="$PWD/../openflix"
revision=bd3a403ecfce06dfbe64a110fa158916b283096a

mkdir -p "$build_root"
if [[ -x "$build_root/rust/cargo/bin/cargo" ]]; then
    export RUSTUP_HOME="$build_root/rust/rustup"
    export CARGO_HOME="$build_root/rust/cargo"
    export PATH="$build_root/rust/cargo/bin:$PATH"
else
    export CARGO_HOME="$build_root/cargo-cache"
fi
node -v
cargo -V
snapshot="$(mktemp -d "$build_root/openflix.XXXXXX")"
git -C "$reference" archive "$revision" | tar -x -C "$snapshot"
cd "$snapshot"
export CARGO_TARGET_DIR="$snapshot/src-tauri/target"

npm ci --include=dev --ignore-scripts --no-audit --no-fund --cache "$build_root/npm-cache"
node scripts/vendor-hls.mjs
npm test > .poc-unit-tests.log 2>&1 || { tail -45 .poc-unit-tests.log; exit 1; }
tail -9 .poc-unit-tests.log
npm run tauri:dist
cargo build --release --locked --manifest-path src-tauri/Cargo.toml
SKIP_DIST=1 CARGO_NET_OFFLINE=true npm run tauri:app
git -C "$reference" show "$revision:src-tauri/Cargo.lock" | cmp - src-tauri/Cargo.lock
codesign --verify --deep --strict target-app/OpenFlix.app
printf '%s\n' "$snapshot" > "$build_root/openflix-snapshot"
