#!/usr/bin/env bash
# Build Sources/*.swift into bin/eidos-ping-app via swiftc.
# Idempotent: skips if the binary is newer than every source file.

set -euo pipefail

REPO_ROOT="$(dirname "$(dirname "$(realpath "$0")")")"
SRC_DIR="$REPO_ROOT/Sources"
BIN_DIR="$REPO_ROOT/bin"
BIN="$BIN_DIR/eidos-ping-app"

if [ ! -d "$SRC_DIR" ]; then
    echo "build: $SRC_DIR not found" >&2
    exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
    echo "build: swiftc not found — install Xcode Command Line Tools (xcode-select --install)" >&2
    exit 1
fi

mkdir -p "$BIN_DIR"

needs_rebuild=0
if [ ! -x "$BIN" ]; then
    needs_rebuild=1
else
    for src in "$SRC_DIR"/*.swift; do
        if [ "$src" -nt "$BIN" ]; then
            needs_rebuild=1
            break
        fi
    done
fi

if [ "$needs_rebuild" -eq 0 ]; then
    echo "build: up to date ($BIN)"
    exit 0
fi

echo "build: compiling..."
swiftc -O "$SRC_DIR"/*.swift -o "$BIN"
# Ad-hoc codesign so macOS gives the binary a stable identity across rebuilds.
# Without this, Accessibility / Screen Recording permissions are invalidated
# every rebuild because the kernel sees a "new" identity.
codesign --force --sign - "$BIN" 2>/dev/null || true
echo "build: built $BIN"
