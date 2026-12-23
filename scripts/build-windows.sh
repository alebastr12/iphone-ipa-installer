#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ENGINE_VERSION="2.8.1b-webGUI"
ENGINE_ZIP_NAME="ipatool-${ENGINE_VERSION}-windows.zip"
ENGINE_URL="https://github.com/pdx15/ipatool-webGUI/releases/download/${ENGINE_VERSION}/${ENGINE_ZIP_NAME}"
ENGINE_SHA256="a8830219df7f63952d8b1fe51f449a9725ebf3ccf282437eb662cdb390fcc85d"

VERSION="${VERSION:-$(sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' windows/IPAInstaller.App/IPAInstaller.App.csproj | head -1)}"
if [[ -z "$VERSION" ]]; then
  echo "Не удалось определить версию" >&2
  exit 1
fi

CACHE="$ROOT/vendor/cache"
mkdir -p "$CACHE"
ENGINE_ZIP="$CACHE/$ENGINE_ZIP_NAME"
if [[ ! -f "$ENGINE_ZIP" ]]; then
  curl -fL --retry 3 -o "$ENGINE_ZIP" "$ENGINE_URL"
fi

if command -v sha256sum >/dev/null 2>&1; then
  echo "${ENGINE_SHA256}  ${ENGINE_ZIP}" | sha256sum -c -
else
  echo "${ENGINE_SHA256}  ${ENGINE_ZIP}" | shasum -a 256 -c -
fi

echo "== Тесты ядра =="
dotnet test windows/IPAInstaller.Core.Tests/IPAInstaller.Core.Tests.csproj -c Release --nologo

OUT="$ROOT/build-win"
rm -rf "$OUT"
mkdir -p "$OUT/publish" "$OUT/engine"

echo "== Публикация WPF-приложения (win-x64, self-contained) =="
dotnet publish windows/IPAInstaller.App/IPAInstaller.App.csproj \
  -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true \
  -p:IncludeNativeLibrariesForSelfExtract=true \
  -p:EnableCompressionInSingleFile=true \
  -p:DebugType=None -p:DebugSymbols=false \
  -o "$OUT/publish" --nologo

echo "== Распаковка движка =="
rm -rf "$OUT/engine"
mkdir -p "$OUT/engine"
unzip -q -o "$ENGINE_ZIP" -d "$OUT/engine"
INNER="$(find "$OUT/engine" -maxdepth 1 -mindepth 1 -type d | head -1)"
if [[ -z "$INNER" || ! -f "$INNER/ipatool.exe" ]]; then
  echo "В архиве движка нет ipatool.exe" >&2
  exit 1
fi
if [[ ! -f "$INNER/tools/ideviceinstaller.exe" || ! -f "$INNER/tools/netmuxd.exe" ]]; then
  echo "В архиве движка нет tools/ideviceinstaller.exe или tools/netmuxd.exe" >&2
  exit 2
fi

APP="$OUT/IPA Installer"
rm -rf "$APP"
mkdir -p "$APP/Helpers"
cp "$OUT/publish/IPAInstaller.exe" "$APP/IPA Installer.exe"
cp "$INNER/ipatool.exe" "$APP/Helpers/ipatool.exe"
if [[ -f "$INNER/Apps_ID_List.txt" ]]; then
  cp "$INNER/Apps_ID_List.txt" "$APP/Helpers/Apps_ID_List.txt"
fi
cp -R "$INNER/tools" "$APP/Helpers/tools"
cp "$ROOT/Resources/THIRD-PARTY-NOTICES.md" "$APP/THIRD-PARTY-NOTICES.md"
if [[ -d "$ROOT/Resources/Licenses" ]]; then
  cp -R "$ROOT/Resources/Licenses" "$APP/Licenses"
fi

sed "s/@VERSION@/${VERSION}/g" "$ROOT/windows/README-WINDOWS.txt" > "$APP/README-WINDOWS.txt"

# Убираем служебные файлы macOS, чтобы они не попали в архив для Windows
find "$APP" \( -name '._*' -o -name '.DS_Store' \) -delete 2>/dev/null || true

ZIP="$OUT/IPAInstaller-${VERSION}-win-x64.zip"
rm -f "$ZIP" "$ZIP.sha256"
python3 - "$OUT" "$ZIP" <<'PYEOF'
import os, sys, zipfile
out_dir, zip_path = sys.argv[1], sys.argv[2]
root = os.path.join(out_dir, "IPA Installer")
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as zf:
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(filenames):
            if name.startswith("._") or name == ".DS_Store":
                continue
            full = os.path.join(dirpath, name)
            arc = os.path.relpath(full, out_dir).replace(os.sep, "/")
            zf.write(full, arc)
PYEOF
(cd "$OUT" && if command -v sha256sum >/dev/null 2>&1; then sha256sum "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256"; else shasum -a 256 "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256"; fi)
echo "Готово: $ZIP"
