#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ "${1:-}" == "--rebuild" ]]; then
  bash scripts/build.sh
fi

npm test

VERSION="$(/usr/bin/python3 -c 'import json; print(json.load(open("plugin.json"))["version"])')"
ARCHIVE="$ROOT/dist/ypm-glass-lyrics-$VERSION.zip"
mkdir -p "$ROOT/dist"
rm -f "$ARCHIVE"

zip -r -X "$ARCHIVE" \
  plugin.json index.js lib icon.png runtime docs/icon-512.png README.md LICENSE \
  -x '*.DS_Store' '*/__pycache__/*' >/dev/null

echo "==> packaged $ARCHIVE"
unzip -l "$ARCHIVE" | tail -n 18
