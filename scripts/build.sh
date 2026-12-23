#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD="$ROOT/build"
CACHE="$BUILD/module-cache"
mkdir -p "$BUILD" "$CACHE" "$ROOT/runtime"

COMMON=(
  -O
  -whole-module-optimization
  -swift-version 5
  -module-cache-path "$CACHE"
  -framework AppKit
  -framework Carbon
  -framework QuartzCore
)

build_slice() {
  local target="$1"
  local arch="$2"
  echo "==> building $arch ($target)"
  CLANG_MODULE_CACHE_PATH="$CACHE" SWIFT_MODULECACHE_PATH="$CACHE" \
    xcrun swiftc "${COMMON[@]}" -target "$target" \
      native/Sources/GlassLyrics.swift -o "$BUILD/glass-lyrics-$arch"
}

build_slice arm64-apple-macos12.0 arm64
build_slice x86_64-apple-macos12.0 x86_64

lipo -create "$BUILD/glass-lyrics-arm64" "$BUILD/glass-lyrics-x86_64" -output "$ROOT/runtime/glass-lyrics"
chmod 755 "$ROOT/runtime/glass-lyrics"
if command -v codesign >/dev/null 2>&1; then
  codesign --force --sign - "$ROOT/runtime/glass-lyrics" >/dev/null
fi

echo "==> built $ROOT/runtime/glass-lyrics"
lipo -archs "$ROOT/runtime/glass-lyrics"
ls -lh "$ROOT/runtime/glass-lyrics"
