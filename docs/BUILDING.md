# Сборка и выпуск релиза

## Обычная сборка (для себя)

```bash
./scripts/fetch-helpers.sh   # скачивает зафиксированный релиз ipatool-webGUI 2.8.1b, проверяет sha256
./scripts/build-app.sh       # build/IPA Installer.app с ad-hoc подписью
open "build/IPA Installer.app"
```

Без `SIGN_IDENTITY` скрипт подписывает бандл ad-hoc — этого достаточно для запуска на своём
Mac (при первом запуске может понадобиться ПКМ → «Открыть»).

## Релизная сборка (Developer ID + нотаризация)

Нужен платный аккаунт Apple Developer Program, сертификат **Developer ID Application** в
связке ключей и профиль `notarytool`:

```bash
# один раз: сохранить учётные данные для нотаризации (пароль — app-specific password)
xcrun notarytool store-credentials "ipa-notary" \
  --apple-id "ваш@email" \
  --team-id "TEAMID" \
  --password "xxxx-xxxx-xxxx-xxxx"

SIGN_IDENTITY="Developer ID Application: Ваше Имя (TEAMID)" \
TEAM_ID="TEAMID" \
NOTARY_PROFILE="ipa-notary" \
./scripts/build-app.sh
```

Что делает скрипт:

1. Собирает release-бинарник SwiftPM и раскладывает `IPA Installer.app` с движком и
   `tools/` внутри `Contents/Helpers`.
2. Подписывает `Developer ID Application` с hardened runtime (`--options runtime
   --timestamp`) все dylib, helper'ы и сам `.app`. Если задан `TEAM_ID`, предварительно
   проверяет, что `SIGN_IDENTITY` ему соответствует. `ipatool` подписывается с
   entitlements из `Resources/ipatool.entitlements` (`disable-library-validation`,
   `allow-jit`, `allow-unsigned-executable-memory`): движок подгружает ad-hoc
   подписанную `libunicorn` из `~/Library/Caches/ipatool` и использует JIT-память.
3. Отправляет zip на нотаризацию (`xcrun notarytool submit --wait`), пришивает ticket
   (`xcrun stapler staple`), пересоздаёт zip и проверяет подпись
   (`codesign --verify --deep --strict`).

Проверка результата:

```bash
spctl -a -vvv -t exec "build/IPA Installer.app"   # accepted, source=Notarized Developer ID
xcrun stapler validate "build/IPA Installer.app"  # validate action worked
```

## Как устроен выпуск версии

1. Обновить версию в `Resources/Info.plist` (`CFBundleShortVersionString`,
   `CFBundleVersion`) и упоминания в `README.md`.
2. Собрать и проверить приложение, прогнать `swift test`.
3. Собрать релизной командой выше.
4. Запустить `shasum -a 256 build/IPAInstaller-<версия>-arm64.zip` и приложить архив с
   `.sha256` к GitHub Release (`gh release create v<версия> ... --target main --latest`).
   Для самообновления имя архива должно быть `IPAInstaller-<версия>-arm64.zip`, рядом —
   `<архив>.sha256`; приложение проверяет его SHA-256 и подпись Developer ID (Team ID
   `YB4B8ZSCP5`) перед заменой `.app`.
