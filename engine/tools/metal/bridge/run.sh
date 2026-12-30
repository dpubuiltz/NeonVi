#!/bin/bash
# Builds silvex-metal-host (x86_64 Mac dylib), the bridge test (PE) and its
# kernels, and runs the test under WinMac's Wine with the dylib injected.
set -eu
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$ROOT"
export PATH="$HOME/.cargo/bin:$PATH"
OUT=${BRIDGE_OUT:-$ROOT/target/metal-bridge}; mkdir -p "$OUT"
cargo build -q --release -p silvex-metal-host --target x86_64-apple-darwin
cargo build -q --release -p silvex-metal-proto --example bridge_smoke --target x86_64-pc-windows-gnullvm
DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer} xcrun -sdk macosx metal -O2 -o "$OUT/bridge.metallib" crates/silvex-metal-proto/tests/metal/bridge.metal
TD=$(cargo metadata --format-version 1 --no-deps | /usr/bin/plutil -extract target_directory raw -o - -)
HOST="$TD/x86_64-apple-darwin/release/libsilvex_metal_host.dylib"
EXE="$TD/x86_64-pc-windows-gnullvm/release/examples/bridge_smoke.exe"
WINE=${WINE:-$ROOT/target/wine-cx/bin/wine}
export WINEPREFIX=${WINEPREFIX:-$ROOT/target/wineprefix-play}
export WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=;winedbg.exe=d"
export SVX_METAL_BOX="$OUT/box.txt"; rm -f "$OUT"/box.*
/usr/bin/caffeinate -dim /usr/bin/env DYLD_INSERT_LIBRARIES="$HOST" "$WINE" "$EXE" "Z:${OUT//\//\\}\\bridge.metallib"
