#!/usr/bin/env bash
set -euo pipefail

VERSION="2.8.1b-webGUI"
ZIP_NAME="ipatool-${VERSION}-arm64-macOS.zip"
URL="https://github.com/pdx15/ipatool-webGUI/releases/download/${VERSION}/${ZIP_NAME}"
SHA256="b9dde2b3d5833d584dab80cd0f1dc9a2182b02d37a822232a21a94fc478782c2"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$ROOT/vendor/cache"
DEST="$ROOT/vendor/ipatool-webGUI-${VERSION}"
mkdir -p "$CACHE"

if [[ ! -f "$CACHE/$ZIP_NAME" ]]; then
  curl -fL --retry 3 -o "$CACHE/$ZIP_NAME" "$URL"
fi

echo "${SHA256}  ${CACHE}/${ZIP_NAME}" | shasum -a 256 -c -

if [[ ! -x "$DEST/ipatool" || ! -x "$DEST/tools/ideviceinstaller" ]]; then
  rm -rf "$DEST" "$DEST.tmp"
  mkdir -p "$DEST.tmp"
  unzip -q -o "$CACHE/$ZIP_NAME" -d "$DEST.tmp"
  INNER="$(find "$DEST.tmp" -maxdepth 1 -mindepth 1 -type d | head -1)"
  mv "$INNER" "$DEST"
  rm -rf "$DEST.tmp"
fi

[[ -x "$DEST/ipatool" && -x "$DEST/tools/ideviceinstaller" ]] || { echo "helpers incomplete" >&2; exit 1; }
file "$DEST/ipatool" | grep -q "arm64" || { echo "unexpected architecture" >&2; exit 1; }
echo "helpers ready: $DEST"
