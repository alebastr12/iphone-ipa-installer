#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="2.8.1b-webGUI"
HELPERS="$ROOT/vendor/ipatool-webGUI-${VERSION}"
if [[ ! -x "$HELPERS/ipatool" || ! -x "$HELPERS/tools/ideviceinstaller" ]]; then
  "$ROOT/scripts/fetch-helpers.sh"
fi

if [[ -n "${SIGN_IDENTITY:-}" && -n "${TEAM_ID:-}" ]]; then
  if ! security find-identity -v -p codesigning | grep -F "$SIGN_IDENTITY" | grep -q "($TEAM_ID)"; then
    echo "SIGN_IDENTITY не соответствует TEAM_ID ($TEAM_ID): сертификат не найден в связке ключей" >&2
    exit 1
  fi
fi

swift build -c release --product IPAInstaller
BIN_DIR="$(swift build -c release --product IPAInstaller --show-bin-path)"

APP="$ROOT/build/IPA Installer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"

cp "$BIN_DIR/IPAInstaller" "$APP/Contents/MacOS/IPA Installer"
chmod +x "$APP/Contents/MacOS/IPA Installer"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [[ -f "$ROOT/Resources/THIRD-PARTY-NOTICES.md" ]]; then
  cp "$ROOT/Resources/THIRD-PARTY-NOTICES.md" "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"
fi
if [[ -d "$ROOT/Resources/Licenses" ]]; then
  cp -R "$ROOT/Resources/Licenses" "$APP/Contents/Resources/Licenses"
fi

cp "$HELPERS/ipatool" "$APP/Contents/Helpers/ipatool"
cp -R "$HELPERS/tools" "$APP/Contents/Helpers/tools"
# текстовые лицензии не должны лежать среди кода (codesign считает их неподписанными объектами)
find "$APP/Contents/Helpers/tools" -type f ! -name "*.dylib" ! -name "idevice*" ! -name "netmuxd" -delete
chmod +x "$APP/Contents/Helpers/ipatool"
find "$APP/Contents/Helpers/tools" -type f \( -name "idevice*" -o -name "netmuxd" \) -exec chmod +x {} +

# Помощник для запроса снятых iOS приложений (installation_proxy Lookup с ShowPlaceholders).
TOOLS_DIR="$APP/Contents/Helpers/tools"
if command -v clang >/dev/null 2>&1; then
  CLANG_BIN="$(command -v clang)"
else
  CLANG_BIN="$(xcrun --find clang)"
fi
"$CLANG_BIN" -O2 -mmacosx-version-min=14.0 -o "$TOOLS_DIR/device_placeholders" "$ROOT/scripts/device_placeholders.c"
chmod +x "$TOOLS_DIR/device_placeholders"

SIGN_ARGS=(--force --sign -)
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  SIGN_ARGS=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
fi

if compgen -G "$APP/Contents/Helpers/tools/*.dylib" > /dev/null; then
  for f in "$APP"/Contents/Helpers/tools/*.dylib; do
    codesign "${SIGN_ARGS[@]}" "$f"
  done
fi
for f in "$APP"/Contents/Helpers/tools/idevice* "$APP"/Contents/Helpers/tools/netmuxd "$APP"/Contents/Helpers/tools/device_placeholders; do
  if [[ -f "$f" ]]; then
    codesign "${SIGN_ARGS[@]}" "$f"
  fi
done
# ipatool подгружает libunicorn из ~/Library/Caches/ipatool (подписана ad-hoc),
# поэтому hardened runtime требует отключить library validation; JIT-память нужна Unicorn.
IPATOOL_ENTITLEMENTS="$ROOT/Resources/ipatool.entitlements"
if [[ -f "$IPATOOL_ENTITLEMENTS" ]]; then
  codesign "${SIGN_ARGS[@]}" --entitlements "$IPATOOL_ENTITLEMENTS" "$APP/Contents/Helpers/ipatool"
else
  codesign "${SIGN_ARGS[@]}" "$APP/Contents/Helpers/ipatool"
fi
codesign "${SIGN_ARGS[@]}" "$APP"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  ZIP="$ROOT/build/IPAInstaller.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
echo "$APP"
