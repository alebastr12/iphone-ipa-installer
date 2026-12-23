# Сторонние компоненты (Third-Party Notices)

IPA Installer — неофициальное приложение, не связанное с Apple Inc. Оно использует
открытые компоненты, перечисленные ниже. Для компонентов под GPL/LGPL исходный код
соответствующих версий доступен в upstream-репозиториях; скрипты сборки и патчинга
бандла — в репозитории приложения (`scripts/fetch-helpers.sh`, `scripts/build-app.sh`).

## Движок и библиотека IPA

- **ipatool-webGUI** (`ipatool` 2.8.1b-webGUI, включая `ipatool` upstream by majd) —
  лицензия MIT. Исходники: https://github.com/pdx15/ipatool-webGUI (тег
  `2.8.1b-webGUI`), https://github.com/majd/ipatool. Бинарь распространяется в составе
  `Contents/Helpers/ipatool` без изменений.

## Установка на устройство (Contents/Helpers/tools)

- **ideviceinstaller** — лицензия GPL-2.0-or-later. Исходники:
  https://github.com/libimobiledevice/ideviceinstaller. Текст лицензии:
  `Licenses/ideviceinstaller-GPL-2.0.txt`.
- **libimobiledevice** — лицензия LGPL-2.1-or-later. Исходники:
  https://github.com/libimobiledevice/libimobiledevice. Текст:
  `Licenses/libimobiledevice-LGPL-2.1.txt`.
- **libplist** — лицензия LGPL-2.1-or-later. Исходники:
  https://github.com/libimobiledevice/libplist. Текст: `Licenses/libplist-LGPL-2.1.txt`.
- **libusbmuxd** — лицензия LGPL-2.1-or-later. Исходники:
  https://github.com/libimobiledevice/libusbmuxd. Текст:
  `Licenses/libusbmuxd-LGPL-2.1.txt`.
- **libimobiledevice-glue** — лицензия LGPL-2.1-or-later. Исходники:
  https://github.com/libimobiledevice/libimobiledevice-glue. Текст:
  `Licenses/libimobiledevice-glue-LGPL-2.1.txt`.
- **libzip** — лицензия BSD-3-Clause. Исходники: https://libzip.org. Текст:
  `Licenses/libzip-BSD-3.txt`.
- **OpenSSL** (libssl/libcrypto) — лицензия Apache-2.0. Исходники:
  https://www.openssl.org. Текст: `Licenses/openssl-Apache-2.0.txt`.
- **XZ Utils / liblzma** — лицензия 0BSD. Исходники: https://tukaani.org/xz.
  Текст: `Licenses/xz-0BSD.txt`.
- **Zstandard (libzstd)** — лицензия BSD-3-Clause (двойное лицензирование BSD/GPLv2).
  Исходники: https://github.com/facebook/zstd. Тексты: `Licenses/zstd-LICENSE.txt`,
  `Licenses/zstd-COPYING.txt`.
- **netmuxd** — лицензия указана в `Licenses/netmuxd-LICENSE.txt`. Исходники:
  https://github.com/jkcoxson/netmuxd.

Бинарные файлы `tools/` для macOS взяты из официального релиза `ipatool-webGUI` 2.8.1b-webGUI
(архив `ipatool-2.8.1b-webGUI-arm64-macOS.zip`) и подписываются при сборке без
изменения кода. Для Windows используются `ipatool.exe` и `tools/` из архива
`ipatool-2.8.1b-webGUI-windows.zip` того же релиза (сборка libimobiledevice для Windows —
L1ghtmann/libimobiledevice, netmuxd — jkcoxson/netmuxd v0.4.4; текст лицензии netmuxd
лежит рядом с `netmuxd.exe`). Для выполнения требований LGPL/GPL соответствующий исходный
код доступен по ссылкам выше и может быть пересобран из этих репозиториев; письменное
предложение исходников — репозиторий приложения.
