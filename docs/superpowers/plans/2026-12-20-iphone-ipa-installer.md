# IPA Installer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Нативное Mac-приложение (SwiftUI), которое входит в Apple ID, показывает покупки (включая удалённые из App Store) вместе с локальной библиотекой IPA, скачивает недостающие IPA и пакетно устанавливает выбранные приложения на подключённый iPhone — без iMazing.

**Architecture:** SwiftPM-пакет: библиотека `IPAInstallerCore` (модели, ProcessRunner, чтение IPA, библиотека, импорт iMazing, HTTP-клиент и запуск headless-движка `ipatool-webGUI`, DeviceService, сборка строк списка, очередь установки) + исполняемый таргет `IPAInstaller` (SwiftUI-окно, `AppModel`, `Strings`). Apple-часть делает локальный движок `ipatool-webGUI` (JSON API на 127.0.0.1), установку и список приложений на iPhone — `ideviceinstaller` из бандла. Скрипты `fetch-helpers.sh` / `build-app.sh` собирают самодостаточный `IPA Installer.app`.

**Tech Stack:** Swift 6.4 (Swift 6 language mode), SwiftUI, Foundation, Swift Testing (`swift test`), macOS 14+ deployment target, Xcode 27.3 (macOS 27.3, arm64). Без сторонних Swift-пакетов.

**Spec:** `docs/superpowers/specs/2026-12-20-iphone-ipa-installer-design.md`

## Global Constraints

- Deployment target macOS 14+; только системные фреймворки (SwiftUI, Foundation, Security/Observation при необходимости); сторонние Swift-пакеты запрещены.
- Весь UI и сообщения об ошибках — на русском; строки собраны в `Sources/IPAInstaller/Strings.swift`.
- Песочница (App Sandbox) выключена; приложение распространяется вне Mac App Store.
- Движок: зафиксированный релиз `ipatool-webGUI` `2.8.1b-webGUI`, zip `ipatool-2.8.1b-webGUI-arm64-macOS.zip`, sha256 `b9dde2b3d5833d584dab80cd0f1dc9a2182b02d37a822232a21a94fc478782c2`, URL `https://github.com/pdx15/ipatool-webGUI/releases/download/2.8.1b-webGUI/ipatool-2.8.1b-webGUI-arm64-macOS.zip`. В бандле: `Contents/Helpers/ipatool` и `Contents/Helpers/tools/` (ideviceinstaller, ideviceinfo, idevice_id, idevicepair, netmuxd, dylib). Никакой зависимости от Homebrew/Xcode/iMazing в рантайме.
- Движок запускается только как `ipatool gui --no-browser --host 127.0.0.1 --port <свободный порт>` и убивается при выходе приложения.
- Пароль Apple ID не пишется ни в логи, ни на диск, ни в UserDefaults; тело запроса `POST /api/auth/login` не логируется.
- Библиотека: `~/Library/Application Support/IPA Installer/Library/` с подпапками `Apps/` (`<bundleID>.ipa`), `Sinfs/`, `Metadata/`, `Icons/`, `.downloads/`, `index.json`; `~/Library/Application Support/IPA Installer/meta.json` (`schemaVersion: 1`, `imazingImportDone`). Импорт из iMazing — только чтение исходной папки, один раз.
- Контракты движка (проверены в пробе 2026-12-20):
  - `GET /api/status` → `{authenticated, account, accounts, activeAccountId, version}`; `account` может быть `null`.
  - `POST /api/auth/login` тело `{email, password, authCode?, loginAttemptId?}` → `{success, authCodeRequired?, loginAttemptId?, message?}`. При `authCodeRequired == true` повторить с `{loginAttemptId, authCode}`.
  - `POST /api/auth/revoke?accountId=<id>`.
  - `GET /api/purchases?accountId=<id>&refresh=1` → `{success, count, cached, fetchedAt, items:[{appId, bundleId?, name, version?, purchaseDate?, platforms?, hiddenFromStorefront?}]}`; у скрытых покупок `bundleId` пустой, `version` отсутствует; первый refresh ≈ 80 с, из кэша мгновенно.
  - `POST /api/download` `{accountId, appId, bundleId?, appName, platform:"iphone", outputPath:"<каталог .downloads>"}` → `{success, jobId, queued}`; `GET /api/download/status?jobId=…` → `{id, appName, bundleId, appId, version, progress, bytesRead, totalBytes, speed, status, error?, warning?, outputPath?}` (`status`: queued|purchasing|downloading|patching|completed|error); `POST /api/queue/cancel` `{jobId}`.
  - `GET /api/install/devices` → `{success, devices:[{udid, name, productVersion?, productType?, paired?, usb?, wireless?}]}`.
- Устройство: `ideviceinstaller -u <udid> --json -a CFBundleIdentifier -a CFBundleShortVersionString -a CFBundleDisplayName list --user`; установка `ideviceinstaller -u <udid> install [-s <sinf>] [-m <metadata>] <ipa>`; прогресс — строки `Install: <стадия> (NN%)`, успех — exit 0 / `Install: Complete`.
- Все процессы запускаются без shell (массив аргументов); дочерние процессы завершаются при отмене и при выходе приложения.
- Apple Developer Program есть: `build-app.sh` поддерживает ad-hoc (dev) и Developer ID + hardened runtime + `notarytool` + `stapler` (`SIGN_IDENTITY`, `TEAM_ID`, `NOTARY_PROFILE`); секреты в репозиторий не коммитятся.
- После каждого задания — `swift test` зелёный и отдельный git-коммит. Формат коммитов: `feat: …` / `test: …` / `chore: …`.

## Review Focus

1. **iPhone отключён/заблокирован посреди установки или скачивания** — задание должно завершиться понятной русской ошибкой, очередь продолжить остальные, приложение не зависнуть и не оставить дочерних процессов. Тесты: `InstallErrorMapper`-паттерны и ненулевой exit `ideviceinstaller` (Task 7), отмена `ProcessRunner` (Task 2), отмена очереди (Task 9).
2. **Большой IPA (сотни МБ: Авито 843 МБ, MAX 90 МБ)** — прогресс идёт из `bytesRead/totalBytes` без чтения файла в память, у скачивания нет общего таймаута, лог установки ограничен по размеру. Тесты: прогресс по `bytesRead/totalBytes` (Task 9), ограничение буфера лога (Task 2/7).
3. **Скрытая покупка без `bundleId`/`version`** (СберБанк, MAX и др.) — строка ключуется `appId`, после скачивания IPA даёт `bundleID`/версию, дубль строки не появляется, статус на устройстве подхватывается. Тесты: `RowBuilder` hidden + library (Task 8), сквозной сценарий download → adopt → install (Task 9), отсутствие дубля при слиянии по `appId` (Task 8).
4. **На iPhone версия новее цели** — строка «На iPhone новее», установка пропускается без ошибки. Тесты: `Version.compare` (Task 1), `RowBuilder` (Task 8), пропуск в очереди (Task 9).
5. **Кривые/неполные данные и окружение** — `account: null`, отсутствующие `platforms`, кириллица/пробелы в именах и путях, версии вида `1.0b2`, недоступный/упавший движок, занятый порт → понятная ошибка без зависания. Тесты: декодирование DTO с `null`/кириллицей/`macos` (Task 6), `EngineServer` при отсутствующем бинаре (Task 6), пути с пробелами/кириллицей (Task 4), `Version` c `1.0b2` (Task 1).

---

### Task 1: Каркас SwiftPM, модели и сравнение версий

**Files:**
- Create: `Package.swift`, `.gitignore`
- Create: `Sources/IPAInstallerCore/Models.swift`
- Create: `Sources/IPAInstallerCore/Version.swift`
- Test: `Tests/IPAInstallerTests/VersionTests.swift`

**Interfaces:**
- Consumes: —
- Produces: `EngineAccount`, `PurchaseItem`, `DeviceInfo`, `InstalledApp`, `LibraryEntry`, `RowState`, `AppRow`, `JobPhase`, `JobUpdate`, `QueueSummary`, `Version.compare(_:_:) -> ComparisonResult`.

- [ ] **Step 1: Создать `Package.swift` и `.gitignore`**

`Package.swift`:
```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPAInstaller",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IPAInstallerCore", targets: ["IPAInstallerCore"]),
    ],
    targets: [
        .target(name: "IPAInstallerCore", path: "Sources/IPAInstallerCore"),
        .testTarget(name: "IPAInstallerTests", dependencies: ["IPAInstallerCore"], path: "Tests/IPAInstallerTests"),
    ]
)
```
`.gitignore`: `.build/`, `build/`, `vendor/`, `.DS_Store`, `*.xcuserstate`.

- [ ] **Step 2: Написать падающий тест `VersionTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func versionNumericOrder() {
    #expect(Version.compare("1.2", "1.10") == .orderedAscending)
    #expect(Version.compare("200.5", "191.0") == .orderedDescending)
    #expect(Version.compare("6.13.5", "6.13.5") == .orderedSame)
    #expect(Version.compare("1.0", "1.0.0") == .orderedSame)
}

@Test func versionSuffixesAndZeros() {
    #expect(Version.compare("1.0b2", "1.0b1") == .orderedAscending)
    #expect(Version.compare("01.2", "1.2") == .orderedSame)
    #expect(Version.compare("3.36", "3.100") == .orderedAscending)
}
```

- [ ] **Step 3: Запустить тест — убедиться, что не компилируется/падает**

Run: `swift test --filter VersionTests`
Expected: FAIL — `cannot find 'Version' in scope`.

- [ ] **Step 4: Реализовать `Models.swift` и `Version.swift`**

`Version.swift` — сигнатура `public enum Version { public static func compare(_ a: String, _ b: String) -> ComparisonResult }`. Алгоритм: разбить по `.`; идти по сегментам до max длины; отсутствующий сегмент = `"0"`; если оба сегмента — целые (`Int`), сравнить числа; иначе сравнить строки (`<`/`>`); вернуть первый ненулевой результат или `.orderedSame`.

`Models.swift` — публичные `Codable`, `Equatable`, `Sendable` структуры/энумы (точные поля):
```swift
public struct EngineAccount: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let email: String
    public let name: String?
    public let storefront: String?
    public let dsid: String?
    public let authenticated: Bool
    public let active: Bool?
}
public struct PurchaseItem: Codable, Equatable, Sendable {
    public let appId: Int64
    public let bundleId: String?
    public let name: String
    public let version: String?
    public let purchaseDate: String?
    public let platforms: [String]?
    public let hiddenFromStorefront: Bool?
}
public struct DeviceInfo: Codable, Equatable, Identifiable, Sendable {
    public let udid: String
    public let name: String
    public let productVersion: String?
    public let productType: String?
    public let paired: Bool?
    public let usb: Bool?
    public let wireless: Bool?
    public var id: String { udid }
}
public struct InstalledApp: Equatable, Sendable {
    public let bundleID: String
    public let version: String
    public let displayName: String?
}
public struct LibraryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var appID: Int64?
    public var name: String
    public var version: String
    public var build: String
    public var executable: String
    public var minimumOS: String?
    public var fileName: String        // относительно Library/Apps
    public var size: Int64
    public var mtime: Double
    public var iconFile: String?       // относительно Library/Icons
    public var accountID: String?
    public var dsid: String?
    public var sinfFiles: [String]     // относительно Library/Sinfs, по порядку попыток
    public var metadataFile: String?   // относительно Library/Metadata
    public var hasEmbeddedSinf: Bool
    public var source: String          // "imazing" | "appstore" | "scan"
    public var addedAt: Double
}
public enum RowState: Equatable, Sendable {
    case installed(installed: String, target: String?)
    case updateAvailable(installed: String, target: String)
    case newerOnDevice(installed: String, target: String)
    case inLibrary(version: String)
    case notDownloaded(target: String?)
}
public struct AppRow: Equatable, Identifiable, Sendable {
    public let id: String              // "app:<appId>" либо "lib:<bundleID>"
    public let appId: Int64?
    public var bundleID: String?
    public var name: String
    public var targetVersion: String?
    public var installedVersion: String?
    public var state: RowState
    public var isInActivePurchases: Bool
    public var isHiddenPurchase: Bool
    public var purchase: PurchaseItem?
    public var library: LibraryEntry?
}
public enum JobPhase: Equatable, Sendable {
    case queued
    case downloading(bytesRead: Int64, totalBytes: Int64, speed: String?)
    case installing(progress: Double, stage: String?)
    case done
    case skipped(reason: String)
    case failed(message: String, log: String)
    case cancelled
}
public struct JobUpdate: Equatable, Sendable {
    public let rowID: String
    public let phase: JobPhase
}
public struct QueueSummary: Equatable, Sendable {
    public var installed = 0
    public var skipped = 0
    public var failed = 0
    public var cancelled = 0
}
```
(Добавить публичные memberwise-инициализаторы там, где они нужны тестам/другим таргетам; для `Codable`-структур с `let` — синтезированный `init(from:)`.)

- [ ] **Step 5: Запустить тесты — PASS**

Run: `swift test --filter VersionTests`
Expected: PASS (2 теста).

- [ ] **Step 6: Commit**

```bash
git add Package.swift .gitignore Sources/IPAInstallerCore Tests/IPAInstallerTests
git commit -m "feat: package scaffold, core models, version comparison"
```

---

### Task 2: ProcessRunner

**Files:**
- Create: `Sources/IPAInstallerCore/ProcessRunner.swift`
- Test: `Tests/IPAInstallerTests/ProcessRunnerTests.swift`

**Interfaces:**
- Consumes: —
- Produces:
```swift
public struct ProcessLine: Equatable, Sendable {
    public enum Stream: Sendable { case stdout, stderr }
    public let stream: Stream
    public let text: String
}
public struct ProcessResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}
public enum ProcessError: Error, Equatable {
    case launchFailed(String)
    case timedOut(seconds: Double)
}
public protocol ProcessRunning: Sendable {
    func run(executable: URL, arguments: [String], timeout: TimeInterval?,
             onLine: (@Sendable (ProcessLine) -> Void)?) async throws -> ProcessResult
}
public struct ProcessRunner: ProcessRunning {
    public init(maxCapturedBytes: Int = 512 * 1024)
}
```

- [ ] **Step 1: Написать падающие тесты `ProcessRunnerTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func echoSucceeds() async throws {
    let r = try await ProcessRunner().run(executable: URL(fileURLWithPath: "/bin/echo"), arguments: ["hello"], timeout: 5, onLine: nil)
    #expect(r.exitCode == 0)
    #expect(r.stdout.contains("hello"))
}

@Test func exitCodeStderrAndCarriageReturnLines() async throws {
    let lines = LockedLines()
    let r = try await ProcessRunner().run(
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "printf 'a\\rb\\n'; echo err >&2; exit 3"],
        timeout: 5, onLine: { lines.append($0) })
    #expect(r.exitCode == 3)
    #expect(r.stderr.contains("err"))
    let texts = lines.snapshot().map(\.text)
    #expect(texts.contains("a"))
    #expect(texts.contains("b"))
}

@Test func cancellationStopsChild() async throws {
    let start = ContinuousClock.now
    let task = Task {
        try await ProcessRunner().run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: nil, onLine: nil)
    }
    try await Task.sleep(for: .milliseconds(150))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(ContinuousClock.now - start < .seconds(3))
}

@Test func timeoutThrows() async throws {
    await #expect(throws: ProcessError.timedOut(seconds: 0.3)) {
        try await ProcessRunner().run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: 0.3, onLine: nil)
    }
}

@Test func outputIsCapped() async throws {
    let r = try await ProcessRunner(maxCapturedBytes: 100).run(
        executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "head -c 5000 /dev/zero | tr '\\0' x"], timeout: 5, onLine: nil)
    #expect(r.exitCode == 0)
    #expect(r.stdout.count <= 120)
}
```
`LockedLines` — маленький `final class LockedLines: @unchecked Sendable` с `NSLock` и массивом (в этом же файле тестов).

- [ ] **Step 2: Запустить — FAIL (нет `ProcessRunner`)**

Run: `swift test --filter ProcessRunnerTests`

- [ ] **Step 3: Реализовать `ProcessRunner.swift`**

Требования: `Process` + два `Pipe`; читать stdout/stderr асинхронно (например, `FileHandle.readabilityHandler` или фоновые чтения), резать поток на строки по `\n` и `\r`, вызывать `onLine` для непустых строк; копить `stdout`/`stderr` не больше `maxCapturedBytes` каждый (при превышении — обрезать и пометить); по завершении вернуть `ProcessResult`. Таймаут: по истечении `terminate()`, через 2 с `kill(pid, SIGKILL)`, бросить `ProcessError.timedOut(seconds:)`. Отмена задачи (`withTaskCancellationHandler`): `terminate()` → при необходимости `SIGKILL`, бросить `CancellationError`. `launchFailed` — если процесс не стартовал.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter ProcessRunnerTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/ProcessRunner.swift Tests/IPAInstallerTests/ProcessRunnerTests.swift
git commit -m "feat: async ProcessRunner with line streaming, timeout and cancellation"
```

---

### Task 3: Чтение метаданных IPA

**Files:**
- Create: `Sources/IPAInstallerCore/IPAMetadataReader.swift`
- Test: `Tests/IPAInstallerTests/Fixtures.swift`, `Tests/IPAInstallerTests/IPAMetadataReaderTests.swift`

**Interfaces:**
- Consumes: `ProcessRunning`, `ProcessRunner` (Task 2).
- Produces:
```swift
public struct IPAMetadata: Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public let version: String
    public let build: String
    public let executable: String
    public let minimumOS: String?
    public let appID: Int64?
    public let hasEmbeddedSinf: Bool
}
public enum IPAMetadataReader {
    public static func read(ipaURL: URL) async throws -> IPAMetadata
}
```
Плюс тестовый хелпер `makeIPA(...)` в `Fixtures.swift` (создаёт валидный zip через `/usr/bin/zip`). Для бинарных данных из zip `IPAMetadataReader` использует собственный хелпер `runUnzip(_ arguments: [String]) async throws -> Data` (синхронный `Process` c `Pipe`, чтение `FileHandle.readDataToEndOfFile()`): `/usr/bin/unzip -Z1 <ipa>` — список записей (текст), `/usr/bin/unzip -p <ipa> <entry>` — содержимое записи (бинарное).

- [ ] **Step 1: Написать `Fixtures.swift` и падающий тест**

`Fixtures.swift`:
```swift
import Foundation

func runSync(_ exe: String, _ args: [String], cwd: URL? = nil) throws {
    let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
    if let cwd { p.currentDirectoryURL = cwd }
    try p.run(); p.waitUntilExit()
    if p.terminationStatus != 0 { throw NSError(domain: "fixture", code: Int(p.terminationStatus)) }
}

/// Создаёт IPA: Payload/<executable>.app/Info.plist (+SC_Info/<executable>.sinf, iTunesMetadata.plist при заданных параметрах).
func makeIPA(at url: URL, bundleID: String, name: String, version: String, build: String,
             executable: String, minimumOS: String = "14.0", itemID: Int64? = nil,
             embeddedSinf: Data? = nil) throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("ipafixture-\(UUID().uuidString)")
    let app = work.appendingPathComponent("Payload/\(executable).app")
    try fm.createDirectory(at: app, withIntermediateDirectories: true)
    var info: [String: Any] = [
        "CFBundleIdentifier": bundleID, "CFBundleDisplayName": name, "CFBundleName": name,
        "CFBundleShortVersionString": version, "CFBundleVersion": build,
        "CFBundleExecutable": executable, "MinimumOSVersion": minimumOS,
    ]
    if name.isEmpty { info.removeValue(forKey: "CFBundleDisplayName") }
    let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    try infoData.write(to: app.appendingPathComponent("Info.plist"))
    if let embeddedSinf {
        let sc = app.appendingPathComponent("SC_Info"); try fm.createDirectory(at: sc, withIntermediateDirectories: true)
        try embeddedSinf.write(to: sc.appendingPathComponent("\(executable).sinf"))
    }
    if let itemID {
        let meta = try PropertyListSerialization.data(fromPropertyList: ["itemId": itemID, "softwareVersionBundleId": bundleID], format: .binary, options: 0)
        try meta.write(to: work.appendingPathComponent("iTunesMetadata.plist"))
    }
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.removeItem(at: url)
    try runSync("/usr/bin/zip", ["-qry", url.path, "Payload"] + (itemID != nil ? ["iTunesMetadata.plist"] : []), cwd: work)
    try? fm.removeItem(at: work)
}
```

`IPAMetadataReaderTests.swift`:
```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func readsInfoPlistAndITunesMetadata() async throws {
    let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("meta-\(UUID().uuidString).ipa")
    try makeIPA(at: ipa, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248",
                executable: "SBPay", itemID: 1574648369, embeddedSinf: Data("SINF".utf8))
    let m = try await IPAMetadataReader.read(ipaURL: ipa)
    #expect(m.bundleID == "ru.nspk.sbpay")
    #expect(m.name == "СБПэй")
    #expect(m.version == "1.11.8")
    #expect(m.build == "248")
    #expect(m.executable == "SBPay")
    #expect(m.appID == 1574648369)
    #expect(m.hasEmbeddedSinf)
}

@Test func readsImazingStyleIpaWithoutMetadataAndSinf() async throws {
    let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("meta-\(UUID().uuidString).ipa")
    try makeIPA(at: ipa, bundleID: "com.mstrike.tnsenergo.ios", name: "ТНС энерго", version: "3.1.9", build: "136", executable: "TNS")
    let m = try await IPAMetadataReader.read(ipaURL: ipa)
    #expect(m.appID == nil)
    #expect(m.hasEmbeddedSinf == false)
    #expect(m.minimumOS == "14.0")
}
```

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter IPAMetadataReaderTests`

- [ ] **Step 3: Реализовать `IPAMetadataReader.read`**

Найти в zip (см. `runUnzip` в блоке Interfaces) top-level `^Payload/[^/]+\.app/Info\.plist$`; прочитать его `Data` и распарсить `PropertyListSerialization`. `name = CFBundleDisplayName ?? CFBundleName ?? bundleID`; `version = CFBundleShortVersionString ?? "0"`; `build = CFBundleVersion ?? "0"`; `executable = CFBundleExecutable` (обязателен, иначе ошибка `IPAMetadataError.invalidIPA`). `hasEmbeddedSinf`: в списке записей есть `<appDir>/SC_Info/<executable>.sinf`. `appID`: если в списке есть `iTunesMetadata.plist` — прочитать его и взять `itemId` как `Int64`. Ошибки: `public enum IPAMetadataError: Error, Equatable { case notAnIPA, invalidInfoPlist }`.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter IPAMetadataReaderTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/IPAMetadataReader.swift Tests/IPAInstallerTests/Fixtures.swift Tests/IPAInstallerTests/IPAMetadataReaderTests.swift
git commit -m "feat: read IPA metadata (Info.plist, iTunesMetadata, embedded SINF)"
```

---

### Task 4: LibraryStore

**Files:**
- Create: `Sources/IPAInstallerCore/LibraryStore.swift`
- Test: `Tests/IPAInstallerTests/LibraryStoreTests.swift`

**Interfaces:**
- Consumes: `LibraryEntry` (Task 1), `IPAMetadata` (Task 3).
- Produces:
```swift
public actor LibraryStore {
    public nonisolated let root: URL            // .../IPA Installer
    public init(root: URL)
    public nonisolated var libraryDirectory: URL
    public nonisolated var appsDirectory: URL
    public nonisolated var sinfsDirectory: URL
    public nonisolated var metadataDirectory: URL
    public nonisolated var iconsDirectory: URL
    public nonisolated var downloadsDirectory: URL
    public nonisolated func ipaURL(for entry: LibraryEntry) -> URL
    public nonisolated func externalSinfURLs(for entry: LibraryEntry) -> [URL]
    public nonisolated func externalMetadataURL(for entry: LibraryEntry) -> URL?
    public func load() async throws -> [String: LibraryEntry]          // ключ — bundleID; сканирует Apps/
    public func writeSINF(_ data: Data, bundleID: String, dsid: String) throws -> String
    public func writeMetadata(_ data: Data, bundleID: String) throws -> String
    public func setIconData(_ data: Data, bundleID: String) throws -> String
    public func importIPA(source: URL, metadata: IPAMetadata, appID: Int64?, accountID: String?, dsid: String?,
                          sinfFiles: [String], metadataFile: String?, iconData: Data?, sourceKind: String) async throws -> LibraryEntry
    public func adoptDownloadedIPA(tempURL: URL, metadata: IPAMetadata, appID: Int64?, accountID: String?) async throws -> LibraryEntry
}
```
Для тестов пути с пробелами/кириллицей: `root` может быть любым (в тестах — временный каталог с именем `"IPA Installer тест"`).

- [ ] **Step 1: Написать падающие тесты `LibraryStoreTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

private func tempStore() -> LibraryStore {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("IPA Installer тест \(UUID().uuidString)")
    return LibraryStore(root: root)
}

@Test func importIPACopiesFilesWritesSinfMetadataAndReloads() async throws {
    let store = tempStore()
    let src = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString).ipa")
    try makeIPA(at: src, bundleID: "ru.sberbank.onlineiphone", name: "СберБанк", version: "12.15.0", build: "245", executable: "Sber")
    let meta = try await IPAMetadataReader.read(ipaURL: src)
    let sinfName = try await store.writeSINF(Data("sinf-bytes".utf8), bundleID: meta.bundleID, dsid: "433785804")
    let metaName = try await store.writeMetadata(Data("meta-bytes".utf8), bundleID: meta.bundleID)
    let entry = try await store.importIPA(source: src, metadata: meta, appID: 492224193, accountID: nil, dsid: "433785804",
        sinfFiles: [sinfName], metadataFile: metaName, iconData: Data([0x89, 0x50]), sourceKind: "imazing")
    #expect(entry.fileName == "ru.sberbank.onlineiphone.ipa")
    #expect(entry.appID == 492224193)
    #expect(entry.iconFile == "ru.sberbank.onlineiphone.png")
    #expect(FileManager.default.fileExists(atPath: store.ipaURL(for: entry).path))
    #expect(store.externalSinfURLs(for: entry).map(\.lastPathComponent) == ["ru.sberbank.onlineiphone__433785804.sinf"])
    #expect(store.externalMetadataURL(for: entry)?.lastPathComponent == "ru.sberbank.onlineiphone.plist")
    let loaded = try await LibraryStore(root: store.root).load()
    #expect(loaded["ru.sberbank.onlineiphone"]?.appID == 492224193)
    #expect(loaded["ru.sberbank.onlineiphone"]?.sinfFiles == ["ru.sberbank.onlineiphone__433785804.sinf"])
}

@Test func adoptDownloadedIPAMovesFileAndRemovesTemp() async throws {
    let store = tempStore()
    try FileManager.default.createDirectory(at: store.downloadsDirectory, withIntermediateDirectories: true)
    let tmp = store.downloadsDirectory.appendingPathComponent("downloaded.ipa")
    try makeIPA(at: tmp, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248", executable: "SBPay", itemID: 1574648369, embeddedSinf: Data("S".utf8))
    let meta = try await IPAMetadataReader.read(ipaURL: tmp)
    let entry = try await store.adoptDownloadedIPA(tempURL: tmp, metadata: meta, appID: 1574648369, accountID: "acc1")
    #expect(entry.source == "appstore")
    #expect(entry.hasEmbeddedSinf)
    #expect(entry.accountID == "acc1")
    #expect(!FileManager.default.fileExists(atPath: tmp.path))
    #expect(FileManager.default.fileExists(atPath: store.appsDirectory.appendingPathComponent("ru.nspk.sbpay.ipa").path))
}

@Test func rescanFindsOrphanIPAsAndDropsMissing() async throws {
    let store = tempStore()
    try FileManager.default.createDirectory(at: store.appsDirectory, withIntermediateDirectories: true)
    let ipa = store.appsDirectory.appendingPathComponent("com.bscmsc.vsepoluchitsy.ipa")
    try makeIPA(at: ipa, bundleID: "com.bscmsc.vsepoluchitsy", name: "Все просто", version: "17.3.6", build: "6", executable: "Vse")
    let loaded = try await store.load()
    #expect(loaded["com.bscmsc.vsepoluchitsy"]?.source == "scan")
    try FileManager.default.removeItem(at: ipa)
    let after = try await store.load()
    #expect(after["com.bscmsc.vsepoluchitsy"] == nil)
}
```

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter LibraryStoreTests`

- [ ] **Step 3: Реализовать `LibraryStore.swift`**

Поведение: `init(root:)` запоминает пути (создание каталогов — лениво/при записи). `load()`: перечислить `Apps/*.ipa`; прочитать `index.json` (если есть, словарь `[String: LibraryEntry]`); для каждого файла: если запись есть и совпадают `fileName`, `size`, `mtime` — оставить; иначе вызвать `IPAMetadataReader.read` (для `source` сохранить прежний `sourceKind`/`appID`/`accountID`/`dsid`/`sinfFiles`/`metadataFile`, если запись была; по умолчанию `"scan"`), заполнить `fileName = "<bundleID>.ipa"` (если файл назван иначе — переименовать в `<bundleID>.ipa`), `hasEmbeddedSinf` из метаданных; удалить записи без файлов; сохранить `index.json` атомарно. `importIPA`: скопировать `source` в `Apps/<bundleID>.ipa` (если уже есть файл — заменить, предварительно удалив), `iconData` → `Icons/<bundleID>.png` (если задан), запись с `sourceKind`, `size`/`mtime` из файла, сохранить индекс, вернуть запись. `adoptDownloadedIPA`: переместить `tempURL` в `Apps/<bundleID>.ipa` (создать `Apps/`), запись `source="appstore"`, `hasEmbeddedSinf = metadata.hasEmbeddedSinf`, `sinfFiles=[]`, `metadataFile=nil`, `iconData=nil`, сохранить индекс. `writeSINF` → `Sinfs/<bundleID>__<dsid>.sinf` (создать каталог), вернуть относительное имя; `writeMetadata` → `Metadata/<bundleID>.plist`; `setIconData` → `Icons/<bundleID>.png`. `externalSinfURLs` — `sinfFiles.map { sinfsDirectory.appendingPathComponent($0) }`; `externalMetadataURL` — по `metadataFile`.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter LibraryStoreTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/LibraryStore.swift Tests/IPAInstallerTests/LibraryStoreTests.swift
git commit -m "feat: local IPA library store with index, SINF/metadata sidecars and iMazing-compatible paths"
```

---

### Task 5: Импорт из iMazing

**Files:**
- Create: `Sources/IPAInstallerCore/ImazingImporter.swift`
- Test: `Tests/IPAInstallerTests/ImazingImporterTests.swift`

**Interfaces:**
- Consumes: `LibraryStore` (Task 4), `IPAMetadataReader` (Task 3), `IPAMetadata`.
- Produces:
```swift
public struct ImportMeta: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var imazingImportDone: Bool
    public init(schemaVersion: Int = 1, imazingImportDone: Bool = false)
}
public enum ImazingImporter {
    public struct Result: Equatable, Sendable { public let imported: Int; public let failed: Int }
    public static func importIfNeeded(imazingLibrary: URL, store: LibraryStore, metaFile: URL) async -> Result?
}
```

- [ ] **Step 1: Написать падающий тест**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func importsIPAsSinfMetaIconsAndMarksDone() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("imazing-\(UUID().uuidString)")
    let lib = base.appendingPathComponent("iMazing/Library")
    let appsDir = lib.appendingPathComponent("Apps"); let iconsDir = appsDir.appendingPathComponent("Icons")
    try fm.createDirectory(at: iconsDir, withIntermediateDirectories: true)
    let ipaName = "com.mstrike.tnsenergo.ios-136.ipa"
    try makeIPA(at: appsDir.appendingPathComponent(ipaName), bundleID: "com.mstrike.tnsenergo.ios", name: "ТНС энерго", version: "3.1.9", build: "136", executable: "TNS")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: iconsDir.appendingPathComponent("com.mstrike.tnsenergo.ios-136.png"))
    let plist: [String: Any] = [
        "com.mstrike.tnsenergo.ios": [
            "storeID": 1480386948, "bundleName": "ТНС энерго", "bundleShortVersion": "3.1.9",
            "Versions": ["136": ["bundleShortVersion": "3.1.9", "bundleVersion": "136",
                                "SINFs": ["433785804": Data("sinf-136".utf8)],
                                "iTunesMetadata": Data("meta-136".utf8)] as [String: Any]] as [String: Any],
        ] as [String: Any],
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    try plistData.write(to: lib.appendingPathComponent("Apps.plist"))
    let store = LibraryStore(root: base.appendingPathComponent("AppSupport"))
    let metaFile = base.appendingPathComponent("AppSupport/meta.json")
    try fm.createDirectory(at: metaFile.deletingLastPathComponent(), withIntermediateDirectories: true)

    let res = await ImazingImporter.importIfNeeded(imazingLibrary: lib, store: store, metaFile: metaFile)
    #expect(res == .init(imported: 1, failed: 0))
    let entries = try await store.load()
    let e = try #require(entries["com.mstrike.tnsenergo.ios"])
    #expect(e.appID == 1480386948)
    #expect(e.dsid == "433785804")
    #expect(e.source == "imazing")
    #expect(e.sinfFiles == ["com.mstrike.tnsenergo.ios__433785804.sinf"])
    #expect(try Data(contentsOf: store.sinfsDirectory.appendingPathComponent("com.mstrike.tnsenergo.ios__433785804.sinf")) == Data("sinf-136".utf8))
    #expect(try Data(contentsOf: store.metadataDirectory.appendingPathComponent("com.mstrike.tnsenergo.ios.plist")) == Data("meta-136".utf8))
    #expect(FileManager.default.fileExists(atPath: store.iconsDirectory.appendingPathComponent("com.mstrike.tnsenergo.ios.png").path))
    // второй запуск ничего не делает
    let second = await ImazingImporter.importIfNeeded(imazingLibrary: lib, store: store, metaFile: metaFile)
    #expect(second == nil)
}

@Test func missingImazingLibraryReturnsNilWithoutFlag() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("imazing-\(UUID().uuidString)")
    let store = LibraryStore(root: base)
    let metaFile = base.appendingPathComponent("meta.json")
    let res = await ImazingImporter.importIfNeeded(imazingLibrary: base.appendingPathComponent("nope"), store: store, metaFile: metaFile)
    #expect(res == nil)
    #expect(!FileManager.default.fileExists(atPath: metaFile.path))
}
```

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter ImazingImporterTests`

- [ ] **Step 3: Реализовать `ImazingImporter.swift`**

Алгоритм: прочитать `ImportMeta` из `metaFile` (нет файла → значения по умолчанию); если `imazingImportDone` → `nil`. Если нет каталога `imazingLibrary/Apps` → `nil` (флаг не трогать). Иначе: загрузить `Apps.plist` (`PropertyListSerialization`, бинарный) как `[String: [String: Any]]`; список `*.ipa` в `Apps/`; иконки — файлы в `Apps/Icons/`. Для каждого IPA: bundleID и build взять из имени файла, найдя самый длинный ключ из `Apps.plist`, от которого имя начинается с `"<bundleID>-"` (остаток без `.ipa` = build; если не нашли — прочитать `IPAMetadataReader.read` у исходника и взять `bundleID`/`build` оттуда). Метаданные IPA — `IPAMetadataReader.read(ipaURL: исходник)`. Запись из `Apps.plist`: `info["Versions"]?[build]`, иначе версия с совпадающим `bundleShortVersion`, иначе `nil`. `SINFs` — все пары `dsid → Data` по возрастанию ключа: `store.writeSINF(data, bundleID:, dsid:)`; `iTunesMetadata` (Data) → `store.writeMetadata`; `storeID` → `appID`. Иконка: файл `"<bundleID>-<build>.png"` иначе любой `"<bundleID>-*.png"` (по алфавиту последний) → `Data` в `iconData`. Если целевой IPA уже есть в `Apps/` и его `mtime >=` исходного — пропустить файл (не перезаписывать). Иначе `store.importIPA(source:, metadata:, appID:, accountID: nil, dsid: первый dsid, sinfFiles:, metadataFile:, iconData:, sourceKind: "imazing")`. Ошибка на одном файле → `failed += 1`, продолжить. В конце записать `ImportMeta(schemaVersion: 1, imazingImportDone: true)` в `metaFile` (создать каталог) и вернуть `Result`.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter ImazingImporterTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/ImazingImporter.swift Tests/IPAInstallerTests/ImazingImporterTests.swift
git commit -m "feat: one-time iMazing import with SINF/iTunesMetadata extraction"
```

---

### Task 6: Движок — DTO, HTTP-клиент, запуск сервера

**Files:**
- Create: `Sources/IPAInstallerCore/EngineDTO.swift`
- Create: `Sources/IPAInstallerCore/EngineClient.swift`
- Create: `Sources/IPAInstallerCore/EngineServer.swift`
- Test: `Tests/IPAInstallerTests/EngineTests.swift`

**Interfaces:**
- Consumes: `Models.swift` (Task 1), `DeviceInfo`, `PurchaseItem`.
- Produces:
```swift
public struct EngineStatus: Codable, Equatable, Sendable {
    public let authenticated: Bool
    public let account: EngineAccount?
    public let accounts: [EngineAccount]
    public let activeAccountId: String?
    public let version: String?
}
public struct LoginResponse: Codable, Equatable, Sendable {
    public let success: Bool
    public let authCodeRequired: Bool?
    public let loginAttemptId: String?
    public let message: String?
}
public struct PurchasesResponse: Codable, Equatable, Sendable {
    public let success: Bool
    public let count: Int?
    public let cached: Bool?
    public let fetchedAt: TimeInterval?
    public let items: [PurchaseItem]
}
public struct DownloadJobDTO: Decodable, Equatable, Sendable {
    public let id: String
    public let appName: String?
    public let bundleId: String?
    public let appId: Int64?
    public let version: String?
    public let progress: Double?
    public let bytesRead: Int64?
    public let totalBytes: Int64?
    public let speed: String?
    public let status: String
    public let error: String?
    public let warning: String?
    public let outputPath: String?
}
public struct EngineError: Error, Equatable, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}
public protocol EngineClientProtocol: Sendable {
    func status() async throws -> EngineStatus
    func login(email: String, password: String, authCode: String?, loginAttemptId: String?) async throws -> LoginResponse
    func revoke(accountId: String) async throws
    func purchases(accountId: String, refresh: Bool) async throws -> PurchasesResponse
    func startDownload(accountId: String, appId: Int64, bundleId: String?, appName: String, outputDirectory: URL) async throws -> String
    func downloadStatus(jobId: String) async throws -> DownloadJobDTO
    func cancelDownload(jobId: String) async throws
    func devices() async throws -> [DeviceInfo]
}
public struct EngineClient: EngineClientProtocol {
    public init(baseURL: URL, session: URLSession = .shared)
}
public final class EngineServer: @unchecked Sendable {
    public init(helpersDirectory: URL)
    public func start() async throws -> URL   // возвращает baseURL http://127.0.0.1:<port>
    public func stop()
    public static func freePort() throws -> Int
    public static func launchArguments(port: Int) -> [String]
}
```

- [ ] **Step 1: Написать падающие тесты `EngineTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func decodesStatusWithNullAccount() throws {
    let json = #"{"account":null,"accounts":[],"activeAccountId":"","authenticated":false,"os":"darwin","version":"2.8.1b-webGUI"}"#
    let s = try JSONDecoder().decode(EngineStatus.self, from: Data(json.utf8))
    #expect(s.authenticated == false); #expect(s.account == nil); #expect(s.version == "2.8.1b-webGUI")
}

@Test func decodesStatusWithAccount() throws {
    let json = #"{"account":{"id":"a515c63c","email":"user@example.com","name":"Test User","storefront":"143517-2,34","dsid":"433785804","authenticated":true,"active":true},"accounts":[{"id":"a515c63c","email":"user@example.com","name":"Test User","storefront":"143517-2,34","dsid":"433785804","authenticated":true,"active":true}],"activeAccountId":"a515c63c","authenticated":true,"version":"2.8.1b-webGUI"}"#
    let s = try JSONDecoder().decode(EngineStatus.self, from: Data(json.utf8))
    #expect(s.account?.dsid == "433785804"); #expect(s.accounts.count == 1)
}

@Test func decodesHiddenPurchaseWithEmptyBundleId() throws {
    let json = #"{"success":true,"count":2,"cached":true,"fetchedAt":1797791766,"items":[{"appId":492224193,"bundleId":"","name":"СберБанк Онлайн — с Салютом","purchaseDate":"2017-04-16 00:00:00","platforms":["iphone"],"hiddenFromStorefront":true},{"appId":1037126344,"bundleId":"com.apple.configurator.ui","name":"Apple Configurator","version":"2.21","platforms":["macos"]}]}"#
    let r = try JSONDecoder().decode(PurchasesResponse.self, from: Data(json.utf8))
    #expect(r.items.count == 2)
    #expect(r.items[0].bundleId == ""); #expect(r.items[0].version == nil); #expect(r.items[0].hiddenFromStorefront == true)
}

@Test func decodesLogin2FAAndDownloadJob() throws {
    let login = try JSONDecoder().decode(LoginResponse.self, from: Data(#"{"success":false,"authCodeRequired":true,"loginAttemptId":"abc","message":"2FA verification code is required"}"#.utf8))
    #expect(login.authCodeRequired == true); #expect(login.loginAttemptId == "abc")
    let job = try JSONDecoder().decode(DownloadJobDTO.self, from: Data(#"{"id":"job_1","appName":"СБПэй","bundleId":"ru.nspk.sbpay","appId":1574648369,"version":"1.11.8","progress":42.5,"bytesRead":100,"totalBytes":200,"speed":"1.2 MB/s","status":"downloading"}"#.utf8))
    #expect(job.status == "downloading"); #expect(job.bytesRead == 100)
}

@Test func decodesDevices() throws {
    let json = #"{"success":true,"devices":[{"udid":"00000000-0000000000000001","name":"iPhone Test","productType":"iPhone17,3","productVersion":"27.2.1","paired":true,"usb":true,"wireless":true,"batteryPercent":87}]}"#
    struct DevicesEnvelope: Decodable { let success: Bool?; let devices: [DeviceInfo] }
    let d = try JSONDecoder().decode(DevicesEnvelope.self, from: Data(json.utf8))
    #expect(d.devices.first?.name == "iPhone Test")
    #expect(d.devices.first?.productVersion == "27.2.1")
}

@Test func launchArgumentsAndFreePort() throws {
    #expect(EngineServer.launchArguments(port: 54329) == ["gui", "--no-browser", "--host", "127.0.0.1", "--port", "54329"])
    let p = try EngineServer.freePort()
    #expect(p > 1024 && p <= 65535)
}

@Test func startFailsFastWhenEngineBinaryMissing() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let server = EngineServer(helpersDirectory: dir)
    await #expect(throws: EngineError.self) { _ = try await server.start() }
}
```
Примечание: `Session`/`URLSession` в тестах не требуется — сетевые вызовы `EngineClient` проверяются косвенно через DTO-декодирование; реальный движок прогоняется в ручном чек-листе (Task 13).

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter EngineTests`

- [ ] **Step 3: Реализовать `EngineDTO.swift`, `EngineClient.swift`, `EngineServer.swift`**

`EngineClient`: базовый URL `http://127.0.0.1:<port>`; `URLSessionConfiguration.ephemeral` с `timeoutIntervalForRequest = 30` и `timeoutIntervalForResource = 300` (для purchases — отдельный запрос с `URLRequest.timeoutInterval = 180`); JSON через `JSONEncoder/JSONDecoder`. `status` — GET `/api/status`. `login` — POST `/api/auth/login`, тело `{"email":…, "password":…}` + `authCode`/`loginAttemptId` (только непустые; при 2FA-шаге передавать `loginAttemptId` и `authCode`, без email/password). `revoke` — POST `/api/auth/revoke?accountId=<percent-encoded>` (query через `URLComponents`). `purchases` — GET `/api/purchases?accountId=…[&refresh=1]`, декодировать `PurchasesResponse`; если `success == false` или HTTP ≥ 400 — бросить `EngineError(message:)` (взять поле `message` из тела, если есть). `startDownload` — POST `/api/download` JSON `{accountId, appId, bundleId?, appName, platform:"iphone", outputPath}` → декодировать `jobId` (структура `{success, jobId, queued}`; ошибка если `success == false`). `downloadStatus` — GET `/api/download/status?jobId=…`. `cancelDownload` — POST `/api/queue/cancel` `{jobId}`. `devices` — GET `/api/install/devices` → `devices ?? []`. Во всех ошибках тело ответа с `message` → `EngineError.message`; сетевые ошибки → `EngineError(message: error.localizedDescription)`. Никаких тел запросов в логи.

`EngineServer`: `launchArguments(port:)` как в тесте. `freePort()`: `socket(AF_INET, SOCK_STREAM, 0)`, `bind` на `127.0.0.1:0`, `getsockname` → порт, `close`. `start()`: проверить существование `helpersDirectory/ipatool` (иначе `EngineError("Движок не найден: …")`); порт из `freePort()`; `Process` с `executableURL = helpersDirectory/ipatool`, `arguments = launchArguments(port:)`, `currentDirectoryURL = helpersDirectory`, stdout/stderr в `Pipe` (читатели копят хвост до 64 КБ в буфер для диагностики); `try process.run()` (ошибка запуска → `EngineError`); ждать готовности: опрашивать `GET /api/status` (URLSession, timeout 1 с) каждые 150 мс до 10 с; если процесс завершился раньше или таймаут → `terminate()`, бросить `EngineError("Движок не запустился: <хвост вывода>")`; вернуть `URL(string: "http://127.0.0.1:\(port)")!`. `stop()`: `terminate()`, подождать до 2 с, затем `kill(pid, SIGKILL)`; идемпотентно.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter EngineTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/EngineDTO.swift Sources/IPAInstallerCore/EngineClient.swift Sources/IPAInstallerCore/EngineServer.swift Tests/IPAInstallerTests/EngineTests.swift
git commit -m "feat: headless engine server launcher and JSON HTTP client"
```

---

### Task 7: DeviceService — установленные приложения, установка, разбор прогресса и ошибок

**Files:**
- Create: `Sources/IPAInstallerCore/DeviceService.swift`
- Create: `Sources/IPAInstallerCore/ErrorText.swift`
- Test: `Tests/IPAInstallerTests/DeviceServiceTests.swift`

**Interfaces:**
- Consumes: `ProcessRunning`, `ProcessRunner`, `ProcessResult`, `ProcessLine` (Task 2), `InstalledApp` (Task 1).
- Produces:
```swift
public struct InstallProgressParser: Sendable {
    public init()
    public private(set) var sawComplete: Bool
    public mutating func consume(line: String) -> (progress: Double, stage: String)?
}
public struct DeviceInstallError: Error, Equatable, LocalizedError {
    public let message: String
    public let log: String
    public var errorDescription: String? { message }
}
public struct DeviceListError: Error, Equatable, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}
public protocol DeviceServiceProtocol: Sendable {
    func installedApps(udid: String) async throws -> [InstalledApp]
    func install(udid: String, ipaURL: URL, sinfURLs: [URL], metadataURL: URL?,
                 onLine: (@Sendable (String) -> Void)?) async throws -> String   // возвращает лог
}
public struct DeviceService: DeviceServiceProtocol {
    public init(runner: any ProcessRunning, toolsDirectory: URL)
}
public enum ErrorText {
    public static func loginMessage(for raw: String) -> String
    public static func downloadMessage(for raw: String, appName: String) -> String
    public static func installMessage(for raw: String) -> String
    public static func installedListMessage(for raw: String) -> String
}
```

- [ ] **Step 1: Написать падающие тесты `DeviceServiceTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func progressParserReadsPercentAndComplete() {
    var p = InstallProgressParser()
    #expect(p.consume(line: "Copying 'x.ipa' to device... DONE.") == nil)
    #expect(p.consume(line: "Install: InstallingApplication (60%)") == (0.6, "InstallingApplication"))
    #expect(!p.sawComplete)
    #expect(p.consume(line: "Install: Complete") == (1.0, "Complete"))
    #expect(p.sawComplete)
}

@Test func errorMapperRecognisesCommonFailures() {
    #expect(ErrorText.installMessage(for: "No device found with udid 0000").contains("не найден"))
    #expect(ErrorText.installMessage(for: "ERROR: Device is locked. Please unlock").contains("заблокирован"))
    #expect(ErrorText.installMessage(for: "ApplicationVerificationFailed 0xe8008015").contains("Apple ID"))
    #expect(ErrorText.installMessage(for: "not enough disk space").contains("места"))
    #expect(ErrorText.loginMessage(for: "invalid or expired 2FA code").contains("2FA"))
    #expect(ErrorText.loginMessage(for: "invalid credentials").contains("пароль"))
    #expect(ErrorText.downloadMessage(for: "license required", appName: "Авито").contains("Авито"))
}

@Test func installedAppsParsesJson() async throws {
    let runner = StubRunner(results: [.init(exitCode: 0, stdout: #"[{"CFBundleDisplayName":"СБПэй","CFBundleIdentifier":"ru.nspk.sbpay","CFBundleShortVersionString":"1.11.8"}]"#, stderr: "")])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    let apps = try await svc.installedApps(udid: "U1")
    #expect(apps == [InstalledApp(bundleID: "ru.nspk.sbpay", version: "1.11.8", displayName: "СБПэй")])
    let call = try #require(await runner.lastCall())
    #expect(call.arguments.prefix(2) == ["-u", "U1"])
    #expect(call.arguments.contains("--json"))
    #expect(call.arguments.filter { $0 == "-a" }.count == 3)
    #expect(call.arguments.suffix(2) == ["list", "--user"])
}

@Test func installTriesNextSinfWhenFirstFails() async throws {
    let runner = StubRunner(results: [
        .init(exitCode: 1, stdout: "", stderr: "ApplicationVerificationFailed"),
        .init(exitCode: 0, stdout: "Install: Complete", stderr: ""),
    ])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    let sinfs = [URL(fileURLWithPath: "/s/a.sinf"), URL(fileURLWithPath: "/s/b.sinf")]
    let log = try await svc.install(udid: "U1", ipaURL: URL(fileURLWithPath: "/x.ipa"), sinfURLs: sinfs, metadataURL: URL(fileURLWithPath: "/m.plist"), onLine: nil)
    #expect(log.contains("Install: Complete"))
    let calls = await runner.calls
    #expect(calls.count == 2)
    #expect(calls[0].arguments.contains("/s/a.sinf"))
    #expect(calls[1].arguments.contains("/s/b.sinf"))
    #expect(calls[1].arguments.contains("-m"))
}

@Test func installReportsMappedErrorWithLog() async throws {
    let runner = StubRunner(results: [.init(exitCode: 1, stdout: "Install: CreatingStagingDirectory (5%)", stderr: "Device is locked")])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    do {
        _ = try await svc.install(udid: "U1", ipaURL: URL(fileURLWithPath: "/x.ipa"), sinfURLs: [], metadataURL: nil, onLine: nil)
        Issue.record("expected DeviceInstallError")
    } catch let e as DeviceInstallError {
        #expect(e.message.contains("заблокирован"))
        #expect(e.log.contains("CreatingStagingDirectory"))
    }
}
```
`StubRunner` — актор-заглушка `ProcessRunning` в этом же тестовом файле: выдаёт заранее заданные `ProcessResult` по очереди, записывает вызовы (exe, args), поддерживает `onLine` (вызывает построчно из `stdout`/`stderr`).

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter DeviceServiceTests`

- [ ] **Step 3: Реализовать `DeviceService.swift` и `ErrorText.swift`**

`InstallProgressParser`: regex `^Install:\s*(.+?)\s*\((\d+)%\)` → `(Double(pct)/100, stage)`; строка `Install: Complete` → `(1.0, "Complete")`, ставит `sawComplete = true`.

`DeviceService.installedApps`: exe `toolsDirectory/ideviceinstaller`, args `["-u", udid, "--json", "-a", "CFBundleIdentifier", "-a", "CFBundleShortVersionString", "-a", "CFBundleDisplayName", "list", "--user"]`, timeout 30; exit != 0 → `DeviceListError(message: ErrorText.installedListMessage(for: stderr or stdout))`; декодировать `[[String: String]]` (или структуру с опциональными полями; записи без bundleID/версии пропускать).

`DeviceService.install`: для каждого `sinf` из `sinfURLs` (или один раз с `nil`, если пусто): args `["-u", udid, "install"]` + (`["-s", sinf.path]` если есть) + (`["-m", metadata.path]` если есть и это первая/единственная попытка — передавать при каждой попытке) + `[ipaURL.path]`; `runner.run(executable: toolsDirectory/ideviceinstaller, arguments:, timeout: nil, onLine:)`; в `onLine` пробрасывать текст строки в `onLine` вызывающего; после завершения: если exit 0 → вернуть объединённый лог (`stdout + stderr`, обрезанный до 64 КБ). Если exit != 0 и остались ещё sinf — следующая попытка; иначе бросить `DeviceInstallError(message: ErrorText.installMessage(for: объединённый лог), log: объединённый лог)`. `CancellationError` пробрасывать.

`ErrorText`: `installMessage` — lowercased contains: "no device"/"not found"/"device not found" → «iPhone не найден. Подключите кабель, разблокируйте устройство и нажмите «Доверять».»; "locked"/"passcode"/"password required" → «iPhone заблокирован — разблокируйте его и повторите установку.»; "verification"/"verify"/"sinf"/"ApplicationVerificationFailed"/"0xe8008015"/"signature" → «Не удалось установить: возможно, iPhone вошёл в другой Apple ID или IPA повреждён. Проверьте, что на iPhone выполнен вход под тем же Apple ID, и повторите.»; "space"/"storage" → «На iPhone недостаточно свободного места.»; "trust"/"pair"/"denied" → «iPhone не доверяет этому Mac: разблокируйте его и нажмите «Доверять».»; иначе → «Не удалось установить приложение. Подробности — в логе.». `installedListMessage`: содержит "no device"/"not found" → «iPhone не найден…», "locked" → «iPhone заблокирован…», иначе «Не удалось получить список приложений на iPhone.». `loginMessage`: contains "2fa"/"auth code"/"verification code" → «Неверный или просроченный код 2FA. Попробуйте ещё раз.»; "expired" → «Время входа истекло — начните вход заново.»; "credential"/"password"/"incorrect" → «Неверный Apple ID или пароль.»; иначе «Не удалось войти: <raw>». `downloadMessage(for:appName:)`: «не удалось скачать «<appName>»: <raw>» (для "license required" → «Приложение «<appName>» не числится в покупках этого Apple ID.»).

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter DeviceServiceTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/DeviceService.swift Sources/IPAInstallerCore/ErrorText.swift Tests/IPAInstallerTests/DeviceServiceTests.swift
git commit -m "feat: device app listing, IPA install with progress parsing, Russian error mapping"
```

---

### Task 8: Сборка строк списка (слияние покупок, библиотеки и устройства)

**Files:**
- Create: `Sources/IPAInstallerCore/RowBuilder.swift`
- Test: `Tests/IPAInstallerTests/RowBuilderTests.swift`

**Interfaces:**
- Consumes: `PurchaseItem`, `LibraryEntry`, `AppRow`, `RowState`, `Version.compare` (Task 1).
- Produces:
```swift
public enum RowBuilder {
    public static func build(purchases: [PurchaseItem], library: [String: LibraryEntry],
                             installed: [String: String], isSignedIn: Bool) -> [AppRow]
}
```
Правила: учитывать покупки с `platforms == nil/[]` или содержащими "iphone"/"ipad"; `bundleId`/`version` пустые строки → `nil`. Сопоставление покупки с записью библиотеки: `entry.appID == purchase.appId`, иначе непустой `bundleID` совпадает с `entry.bundleID`. `bundleID` строки = `purchase.bundleId ?? entry?.bundleID`; цель = `entry?.version ?? purchase.version`; установленная версия = `installed[bundleID]`. Неиспользованные записи библиотеки дают строки `lib:<bundleID>` (`purchase == nil`, `appID = entry.appID`, `isInActivePurchases = false`). `isHiddenPurchase = purchase?.hiddenFromStorefront == true`. `id` = `"app:\(appId)"` для покупки, `"lib:\(bundleID)"` для библиотечной строки. Состояние:
- установлено: цель есть и `installed < target` → `.updateAvailable`; `installed == target` → `.installed`; `installed > target` → `.newerOnDevice`; цели нет → `.installed(installed:, target: nil)`;
- не установлено: есть запись библиотеки → `.inLibrary(version: entry.version)`; иначе `.notDownloaded(target: target)`.
Сортировка: `name.localizedCaseInsensitiveCompare` (при равенстве — по `id`).

- [ ] **Step 1: Написать падающие тесты `RowBuilderTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

private func lib(_ bid: String, name: String? = nil, appID: Int64?, version: String) -> LibraryEntry {
    LibraryEntry(bundleID: bid, appID: appID, name: name ?? bid, version: version, build: "1", executable: "X",
                 minimumOS: nil, fileName: "\(bid).ipa", size: 1, mtime: 1, iconFile: nil, accountID: nil,
                 dsid: nil, sinfFiles: [], metadataFile: nil, hasEmbeddedSinf: false, source: "imazing", addedAt: 1)
}

@Test func hiddenPurchaseWithoutLibraryIsNotDownloaded() {
    let p = PurchaseItem(appId: 492224193, bundleId: "", name: "СберБанк Онлайн", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let rows = RowBuilder.build(purchases: [p], library: [:], installed: [:], isSignedIn: true)
    #expect(rows.count == 1)
    #expect(rows[0].id == "app:492224193"); #expect(rows[0].bundleID == nil)
    #expect(rows[0].state == .notDownloaded(target: nil)); #expect(rows[0].isHiddenPurchase)
    #expect(rows[0].isInActivePurchases)
}

@Test func hiddenPurchaseMergesWithLibraryByAppId() {
    let p = PurchaseItem(appId: 492224193, bundleId: "", name: "СберБанк Онлайн", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let e = lib("ru.sberbank.onlineiphone", appID: 492224193, version: "12.15.0")
    let rows = RowBuilder.build(purchases: [p], library: [e.bundleID: e], installed: ["ru.sberbank.onlineiphone": "12.15.0"], isSignedIn: true)
    #expect(rows.count == 1)
    #expect(rows[0].id == "app:492224193"); #expect(rows[0].bundleID == "ru.sberbank.onlineiphone")
    #expect(rows[0].state == .installed(installed: "12.15.0", target: "12.15.0"))
    #expect(rows[0].library?.bundleID == "ru.sberbank.onlineiphone")
}

@Test func libraryOnlyOrphanAndSignedOutRows() {
    let orphan = lib("com.bscmsc.vsepoluchitsy", name: "Все просто", appID: 1673509494, version: "17.3.6")
    let p = PurchaseItem(appId: 417281773, bundleId: "ru.avito.app", name: "Авито", version: "200.5", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let rows = RowBuilder.build(purchases: [p], library: [orphan.bundleID: orphan], installed: ["com.bscmsc.vsepoluchitsy": "17.3.0", "ru.avito.app": "191.0"], isSignedIn: true)
    #expect(rows.map(\.id) == ["app:417281773", "lib:com.bscmsc.vsepoluchitsy"])
    #expect(rows[0].state == .updateAvailable(installed: "191.0", target: "200.5"))
    #expect(rows[1].state == .updateAvailable(installed: "17.3.0", target: "17.3.6"))
    #expect(rows[1].name == "Все просто")
    #expect(!rows[1].isInActivePurchases)
    let signedOut = RowBuilder.build(purchases: [p], library: [orphan.bundleID: orphan], installed: [:], isSignedIn: false)
    #expect(signedOut.map(\.id) == ["lib:com.bscmsc.vsepoluchitsy"])
    #expect(signedOut[0].state == .inLibrary(version: "17.3.6"))
}

@Test func newerOnDeviceAndFilteringAndSorting() {
    let a = PurchaseItem(appId: 1, bundleId: "ru.avito.app", name: "Авито", version: "200.5", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let b = PurchaseItem(appId: 2, bundleId: "com.x.app", name: "Бета", version: "2.0", purchaseDate: nil, platforms: ["iphone", "ipad"], hiddenFromStorefront: nil)
    let mac = PurchaseItem(appId: 3, bundleId: "com.apple.configurator.ui", name: "Apple Configurator", version: "2.21", purchaseDate: nil, platforms: ["macos"], hiddenFromStorefront: nil)
    let rows = RowBuilder.build(purchases: [b, mac, a], library: [:], installed: ["ru.avito.app": "201.0"], isSignedIn: true)
    #expect(rows.map(\.name) == ["Авито", "Бета"])
    #expect(rows[0].state == .newerOnDevice(installed: "201.0", target: "200.5"))
    #expect(rows[1].state == .notDownloaded(target: "2.0"))
}
```

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter RowBuilderTests`

- [ ] **Step 3: Реализовать `RowBuilder.swift`** по правилам выше.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter RowBuilderTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/RowBuilder.swift Tests/IPAInstallerTests/RowBuilderTests.swift
git commit -m "feat: merge purchases, library and device apps into installable rows"
```

---

### Task 9: Очередь установки (InstallCoordinator)

**Files:**
- Create: `Sources/IPAInstallerCore/InstallCoordinator.swift`
- Test: `Tests/IPAInstallerTests/InstallCoordinatorTests.swift`

**Interfaces:**
- Consumes: `EngineClientProtocol`, `EngineError`, `DownloadJobDTO` (Task 6); `DeviceServiceProtocol`, `DeviceInstallError` (Task 7); `LibraryStore` (Task 4); `IPAMetadataReader` (Task 3); `AppRow`, `RowState`, `JobPhase`, `JobUpdate`, `QueueSummary` (Task 1); `ErrorText` (Task 7).
- Produces:
```swift
public struct InstallRequest: Equatable, Sendable {
    public let row: AppRow
    public let accountID: String
    public let deviceUDID: String
    public init(row: AppRow, accountID: String, deviceUDID: String)
}
public actor InstallCoordinator {
    public init(engine: any EngineClientProtocol, device: any DeviceServiceProtocol,
                library: LibraryStore, pollInterval: Duration = .milliseconds(500))
    public func run(requests: [InstallRequest], onUpdate: @escaping @Sendable (JobUpdate) -> Void) async -> QueueSummary
}
```

- [ ] **Step 1: Написать падающие тесты `InstallCoordinatorTests.swift`**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

actor UpdateCollector {
    private var items: [JobUpdate] = []
    func append(_ u: JobUpdate) { items.append(u) }
    func snapshot() -> [JobUpdate] { items }
}

actor FakeEngine: EngineClientProtocol {
    struct Started: Equatable, Sendable { let appId: Int64; let bundleId: String?; let dir: URL }
    var started: [Started] = []
    var cancelled: [String] = []
    private var script: [DownloadJobDTO] = []
    private var makeIPA: (@Sendable (URL) throws -> URL)?
    private var nextError: String?
    private var hang = false

    func configureNextDownload(_ make: @escaping @Sendable (URL) throws -> URL) { makeIPA = make; nextError = nil; hang = false }
    func configureErrorDownload(_ error: String) { makeIPA = nil; nextError = error; hang = false }
    func configureHangingDownload() { makeIPA = nil; nextError = nil; hang = true }

    func status() async throws -> EngineStatus { throw EngineError(message: "unused") }
    func login(email: String, password: String, authCode: String?, loginAttemptId: String?) async throws -> LoginResponse { throw EngineError(message: "unused") }
    func revoke(accountId: String) async throws {}
    func purchases(accountId: String, refresh: Bool) async throws -> PurchasesResponse { throw EngineError(message: "unused") }
    func devices() async throws -> [DeviceInfo] { [] }

    func startDownload(accountId: String, appId: Int64, bundleId: String?, appName: String, outputDirectory: URL) async throws -> String {
        started.append(Started(appId: appId, bundleId: bundleId, dir: outputDirectory))
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let jobId = "job_\(started.count)"
        func job(_ status: String, progress: Double, bytesRead: Int64, totalBytes: Int64, error: String? = nil, outputPath: String? = nil) -> DownloadJobDTO {
            DownloadJobDTO(id: jobId, appName: appName, bundleId: bundleId, appId: appId, version: nil,
                           progress: progress, bytesRead: bytesRead, totalBytes: totalBytes, speed: nil,
                           status: status, error: error, warning: nil, outputPath: outputPath)
        }
        if let make = makeIPA {
            let url = try make(outputDirectory)
            makeIPA = nil
            script = [job("downloading", progress: 50, bytesRead: 50, totalBytes: 100), job("completed", progress: 100, bytesRead: 100, totalBytes: 100, outputPath: url.path)]
        } else if let err = nextError {
            script = [job("error", progress: 0, bytesRead: 0, totalBytes: 0, error: err)]
        } else if hang {
            script = [job("downloading", progress: 10, bytesRead: 10, totalBytes: 100)]
        }
        return jobId
    }

    func downloadStatus(jobId: String) async throws -> DownloadJobDTO {
        if hang, let first = script.first { return first }
        if script.count > 1 { return script.removeFirst() }
        return script.first ?? DownloadJobDTO(id: jobId, appName: nil, bundleId: nil, appId: nil, version: nil, progress: 0,
                                              bytesRead: 0, totalBytes: 0, speed: nil, status: "error", error: "no script", warning: nil, outputPath: nil)
    }
    func cancelDownload(jobId: String) async throws { cancelled.append(jobId) }
}

actor FakeDevice: DeviceServiceProtocol {
    struct Call: Equatable, Sendable { let udid: String; let ipaURL: URL; let sinfURLs: [URL]; let metadataURL: URL? }
    var installed: [Call] = []
    var errorToThrow: DeviceInstallError?
    var linesToEmit: [String] = []
    func setLines(_ lines: [String]) { linesToEmit = lines }
    func setError(_ error: DeviceInstallError?) { errorToThrow = error }

    func installedApps(udid: String) async throws -> [InstalledApp] { [] }
    func install(udid: String, ipaURL: URL, sinfURLs: [URL], metadataURL: URL?, onLine: (@Sendable (String) -> Void)?) async throws -> String {
        installed.append(Call(udid: udid, ipaURL: ipaURL, sinfURLs: sinfURLs, metadataURL: metadataURL))
        for line in linesToEmit { onLine?(line) }
        if let errorToThrow { throw errorToThrow }
        return "Install: Complete"
    }
}

@Test func installsFromLibraryAndSkipsInstalled() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let src = root.appendingPathComponent("src.ipa")
    try makeIPA(at: src, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248", executable: "SBPay")
    let meta = try await IPAMetadataReader.read(ipaURL: src)
    let entry = try await store.importIPA(source: src, metadata: meta, appID: 1574648369, accountID: nil, dsid: nil, sinfFiles: [], metadataFile: nil, iconData: nil, sourceKind: "imazing")
    let row = AppRow(id: "app:1574648369", appId: 1574648369, bundleID: "ru.nspk.sbpay", name: "СБПэй", targetVersion: "1.11.8", installedVersion: nil,
                     state: .inLibrary(version: "1.11.8"), isInActivePurchases: true, isHiddenPurchase: false, purchase: nil, library: entry)
    let skippedRow = AppRow(id: "app:2", appId: 2, bundleID: "com.x.app", name: "X", targetVersion: "1.0", installedVersion: "1.0",
                            state: .installed(installed: "1.0", target: "1.0"), isInActivePurchases: true, isHiddenPurchase: false, purchase: nil, library: nil)
    let engine = FakeEngine(); let device = FakeDevice()
    let coord = InstallCoordinator(engine: engine, device: device, library: store)
    let updates = UpdateCollector()
    let summary = await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1"), .init(row: skippedRow, accountID: "acc", deviceUDID: "U1")],
                                  onUpdate: { updates.append($0) })
    #expect(summary == QueueSummary(installed: 1, skipped: 1, failed: 0, cancelled: 0))
    let calls = await device.installed
    #expect(calls.count == 1); #expect(calls[0].ipaURL.lastPathComponent == "ru.nspk.sbpay.ipa")
    #expect(updates.snapshot().contains { $0.rowID == "app:1574648369" && $0.phase == .done })
    #expect(updates.snapshot().contains { $0.rowID == "app:2" && $0.phase == .skipped(reason: "уже установлено") })
}

@Test func downloadsMissingHiddenAppThenAdoptsAndInstalls() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let engine = FakeEngine()
    let hidden = PurchaseItem(appId: 492224193, bundleId: "", name: "СберБанк Онлайн", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    await engine.configureNextDownload { dir in
        let ipa = dir.appendingPathComponent("СберБанк_12.15.0.ipa")
        try makeIPA(at: ipa, bundleID: "ru.sberbank.onlineiphone", name: "СберБанк", version: "12.15.0", build: "245", executable: "Sber", embeddedSinf: Data("S".utf8))
        return ipa
    }
    let row = AppRow(id: "app:492224193", appId: 492224193, bundleID: nil, name: "СберБанк Онлайн", targetVersion: nil, installedVersion: nil,
                     state: .notDownloaded(target: nil), isInActivePurchases: true, isHiddenPurchase: true, purchase: hidden, library: nil)
    let device = FakeDevice()
    await device.setLines(["Install: InstallingApplication (60%)", "Install: Complete"])
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let summary = await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1")], onUpdate: { updates.append($0) })
    #expect(summary.installed == 1)
    #expect(await engine.started.count == 1)
    #expect(await engine.started.first?.appId == 492224193)
    let calls = await device.installed
    #expect(calls.count == 1); #expect(calls[0].ipaURL.lastPathComponent == "ru.sberbank.onlineiphone.ipa")
    let entries = try await store.load()
    #expect(entries["ru.sberbank.onlineiphone"]?.appID == 492224193)
    #expect(updates.snapshot().contains { $0.phase == .installing(progress: 0.6, stage: "InstallingApplication") })
    #expect(updates.snapshot().contains { $0.phase == .done })
}

@Test func downloadFailureDoesNotStopQueue() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let src = root.appendingPathComponent("src.ipa")
    try makeIPA(at: src, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248", executable: "SBPay")
    let meta = try await IPAMetadataReader.read(ipaURL: src)
    let entry = try await store.importIPA(source: src, metadata: meta, appID: 1574648369, accountID: nil, dsid: nil, sinfFiles: [], metadataFile: nil, iconData: nil, sourceKind: "imazing")
    let failing = AppRow(id: "app:1", appId: 1, bundleID: nil, name: "СберБанк Онлайн", targetVersion: nil, installedVersion: nil,
                         state: .notDownloaded(target: nil), isInActivePurchases: true, isHiddenPurchase: true, purchase: nil, library: nil)
    let ok = AppRow(id: "app:1574648369", appId: 1574648369, bundleID: "ru.nspk.sbpay", name: "СБПэй", targetVersion: "1.11.8", installedVersion: nil,
                    state: .inLibrary(version: "1.11.8"), isInActivePurchases: true, isHiddenPurchase: false, purchase: nil, library: entry)
    let engine = FakeEngine(); await engine.configureErrorDownload("HTTP 500")
    let device = FakeDevice()
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let summary = await coord.run(requests: [.init(row: failing, accountID: "acc", deviceUDID: "U1"), .init(row: ok, accountID: "acc", deviceUDID: "U1")], onUpdate: { updates.append($0) })
    #expect(summary == QueueSummary(installed: 1, skipped: 0, failed: 1, cancelled: 0))
    #expect(await device.installed.count == 1)
    let failed = updates.snapshot().first { $0.rowID == "app:1" && { if case .failed = $0.phase { return true }; return false }() }
    if case .failed(let message, let log)? = failed?.phase {
        #expect(message == ErrorText.downloadMessage(for: "HTTP 500", appName: "СберБанк Онлайн"))
        #expect(log == "HTTP 500")
    } else { Issue.record("expected failed update") }
}

@Test func cancellationDuringDownloadCancelsJobAndMarksCancelled() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let engine = FakeEngine(); await engine.configureHangingDownload()
    let row = AppRow(id: "app:492224193", appId: 492224193, bundleID: nil, name: "СберБанк Онлайн", targetVersion: nil, installedVersion: nil,
                     state: .notDownloaded(target: nil), isInActivePurchases: true, isHiddenPurchase: true, purchase: nil, library: nil)
    let device = FakeDevice()
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(500))
    let updates = UpdateCollector()
    let task = Task { await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1")], onUpdate: { updates.append($0) }) }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let summary = await task.value
    #expect(summary.cancelled == 1)
    #expect(await engine.cancelled == ["job_1"])
    #expect(await device.installed.isEmpty)
    #expect(updates.snapshot().last?.phase == .cancelled)
}

@Test func newerOnDeviceIsSkipped() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let row = AppRow(id: "app:9", appId: 9, bundleID: "ru.avito.app", name: "Авито", targetVersion: "200.5", installedVersion: "201.0",
                     state: .newerOnDevice(installed: "201.0", target: "200.5"), isInActivePurchases: true, isHiddenPurchase: false, purchase: nil, library: nil)
    let engine = FakeEngine(); let device = FakeDevice()
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let summary = await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1")], onUpdate: { updates.append($0) })
    #expect(summary == QueueSummary(installed: 0, skipped: 1, failed: 0, cancelled: 0))
    #expect(await engine.started.isEmpty); #expect(await device.installed.isEmpty)
    #expect(updates.snapshot().contains { $0.phase == .skipped(reason: "на iPhone более новая версия") })
}
```
(В `FakeDevice` добавить `func setLines(_ lines: [String]) { linesToEmit = lines }`.)

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter InstallCoordinatorTests`

- [ ] **Step 3: Реализовать `InstallCoordinator.swift`**

`run(requests:onUpdate:)`: для каждого запроса:
1. Если `Task.isCancelled` → `onUpdate(.cancelled)`, `summary.cancelled += 1`, продолжить (остальные тоже cancelled).
2. По `row.state`: `.installed` → `onUpdate(rowID, .skipped(reason: "уже установлено"))`, `skipped += 1`, continue; `.newerOnDevice` → `.skipped(reason: "на iPhone более новая версия")`, `skipped += 1`, continue.
3. `onUpdate(rowID, .queued)`.
4. `var entry = row.library`. Если `nil`: нужен `row.appId` (иначе `.failed(message: "Нет идентификатора приложения", log: "")`, `failed += 1`, continue). `onUpdate(.downloading(bytesRead: 0, totalBytes: 0, speed: nil))`; `jobId = try await engine.startDownload(accountId: accountID, appId: appId, bundleId: row.bundleID, appName: row.name, outputDirectory: library.downloadsDirectory)`; цикл опроса: `try Task.checkCancellation()`; `job = try await engine.downloadStatus(jobId:)`; если `status == "completed"` → выйти с `job.outputPath`; если `"error"` → бросить `EngineError(message: job.error ?? "download failed")`; иначе `onUpdate(.downloading(bytesRead: job.bytesRead ?? 0, totalBytes: job.totalBytes ?? 0, speed: job.speed))`, `try await Task.sleep(for: pollInterval)`. После цикла: `guard let path = outputPath, fileExists` иначе ошибка; `meta = try await IPAMetadataReader.read(ipaURL: URL(fileURLWithPath: path))`; `entry = try await library.adoptDownloadedIPA(tempURL: URL(fileURLWithPath: path), metadata: meta, appID: appId, accountID: accountID)`.
   При `CancellationError` во время скачивания: `try? await engine.cancelDownload(jobId: jobId)`, `onUpdate(.cancelled)`, `cancelled += 1`, continue (не запускать остальные? — по спецификации текущий и оставшиеся «Отменено», поэтому после отмены все последующие помечаются cancelled без работы).
   При ошибке скачивания: `onUpdate(.failed(message: ErrorText.downloadMessage(for: raw, appName: row.name), log: raw))`, `failed += 1`, continue.
5. Установка: `ipaURL = library.ipaURL(for: entry)`; `sinfURLs = entry.hasEmbeddedSinf ? [] : library.externalSinfURLs(for: entry)`; `metadataURL = library.externalMetadataURL(for: entry)`; `onUpdate(.installing(progress: 0, stage: nil))`; `var parser = InstallProgressParser()`; `let log = try await device.install(udid: deviceUDID, ipaURL: ipaURL, sinfURLs: sinfURLs, metadataURL: metadataURL, onLine: { line in if let (p, stage) = parser.consume(line: line) { onUpdate(.installing(progress: p, stage: stage)) } })`; успех → `.done`, `installed += 1`. `CancellationError` → `.cancelled`, `cancelled += 1`. `DeviceInstallError` → `.failed(message: e.message, log: e.log)`, `failed += 1`. Прочие ошибки → `.failed(message: "Не удалось установить приложение. Подробности — в логе.", log: String(describing: error))`, `failed += 1`. После отмены (`Task.isCancelled`) — все оставшиеся помечать `.cancelled` без запуска.
6. Вернуть `QueueSummary`.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter InstallCoordinatorTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/InstallCoordinator.swift Tests/IPAInstallerTests/InstallCoordinatorTests.swift
git commit -m "feat: sequential install queue with download, adopt, skip and cancel"
```

---

### Task 10: Иконки и диагностика

**Files:**
- Create: `Sources/IPAInstallerCore/IconLoader.swift`
- Create: `Sources/IPAInstallerCore/Diagnostics.swift`
- Test: `Tests/IPAInstallerTests/IconAndDiagnosticsTests.swift`

**Interfaces:**
- Consumes: `DeviceInfo` (Task 1).
- Produces:
```swift
public enum IconLoader {
    public static func artworkURL(fromLookupJSON data: Data) -> URL?
    public static func iconData(forBundleID bundleID: String, session: URLSession = .shared) async -> Data?
}
public enum Diagnostics {
    public static func text(appVersion: String, engineVersion: String?, helpersDirectory: URL,
                            device: DeviceInfo?, installedCount: Int?, lastErrors: [String]) -> String
}
```

- [ ] **Step 1: Написать падающие тесты**

```swift
import Foundation
import Testing
@testable import IPAInstallerCore

@Test func artworkURLPicksBestAvailable() {
    let a = #"{"resultCount":1,"results":[{"artworkUrl100":"https://x/100.png","artworkUrl512":"https://x/512.png"}]}"#
    #expect(IconLoader.artworkURL(fromLookupJSON: Data(a.utf8))?.absoluteString == "https://x/512.png")
    let b = #"{"resultCount":1,"results":[{"artworkUrl100":"https://x/100.png"}]}"#
    #expect(IconLoader.artworkURL(fromLookupJSON: Data(b.utf8))?.absoluteString == "https://x/100.png")
    #expect(IconLoader.artworkURL(fromLookupJSON: Data(#"{"resultCount":0,"results":[]}"#.utf8)) == nil)
}

@Test func diagnosticsHasNoSecretsAndListsFacts() {
    let device = DeviceInfo(udid: "U1", name: "iPhone Test", productVersion: "27.2.1", productType: nil, paired: true, usb: true, wireless: false)
    let text = Diagnostics.text(appVersion: "0.1.0", engineVersion: "2.8.1b-webGUI",
                                helpersDirectory: URL(fileURLWithPath: "/Applications/IPA Installer.app/Contents/Helpers"),
                                device: device, installedCount: 159, lastErrors: ["Ошибка установки: iPhone заблокирован"])
    #expect(text.contains("0.1.0")); #expect(text.contains("2.8.1b-webGUI")); #expect(text.contains("iPhone Test")); #expect(text.contains("159"))
    #expect(!text.lowercased().contains("password"))
}
```

- [ ] **Step 2: Запустить — FAIL**

Run: `swift test --filter IconAndDiagnosticsTests`

- [ ] **Step 3: Реализовать**

`IconLoader.artworkURL`: JSON `{results:[{artworkUrl512?, artworkUrl100?}]}` → первый результат, `artworkUrl512` иначе `artworkUrl100`, `URL(string:)`. `iconData`: GET `https://itunes.apple.com/lookup?bundleId=<encoded>&country=us` (timeout 10 с), если пусто — повторить с `country=ru`; скачать картинку (timeout 15 с); вернуть `Data` или `nil` (никогда не бросать). `Diagnostics.text`: многострочный русский текст: «IPA Installer <appVersion>», «Движок: <engineVersion ?? "—">», «Helpers: <path>», «Устройство: <name> (<productVersion>)» или «не подключено», «Приложений на iPhone: <N>», «Последние ошибки:» + строки (не более 10). Пароли/токены сюда не попадают.

- [ ] **Step 4: Запустить тесты — PASS**

Run: `swift test --filter IconAndDiagnosticsTests`

- [ ] **Step 5: Commit**

```bash
git add Sources/IPAInstallerCore/IconLoader.swift Sources/IPAInstallerCore/Diagnostics.swift Tests/IPAInstallerTests/IconAndDiagnosticsTests.swift
git commit -m "feat: artwork lookup helper and diagnostics text"
```

---

### Task 11: SwiftUI-приложение (AppModel, Strings, Views)

**Files:**
- Modify: `Package.swift` (добавить executable-таргет `IPAInstaller` и продукт)
- Create: `Sources/IPAInstaller/Strings.swift`
- Create: `Sources/IPAInstaller/AppModel.swift`
- Create: `Sources/IPAInstaller/IPAInstallerApp.swift`
- Create: `Sources/IPAInstaller/Views/ContentView.swift`
- Create: `Sources/IPAInstaller/Views/AppRowView.swift`
- Create: `Sources/IPAInstaller/Views/SignInSheet.swift`
- Create: `Sources/IPAInstaller/Views/AboutView.swift`
- Create: `Sources/IPAInstaller/Views/LogSheet.swift`

**Interfaces:**
- Consumes: всё из `IPAInstallerCore` (Tasks 1–10).
- Produces: приложение `IPAInstaller` (SwiftUI), собираемое `swift build`.

- [ ] **Step 1: Обновить `Package.swift`**

Добавить продукт `.executable(name: "IPAInstaller", targets: ["IPAInstaller"])` и таргет:
```swift
.executableTarget(name: "IPAInstaller", dependencies: ["IPAInstallerCore"], path: "Sources/IPAInstaller"),
```

- [ ] **Step 2: `Strings.swift`** — все русские строки константами (пример обязательных):
  - Кнопки/заголовки: `"Установить выбранные (\(count))"`, `"Остановить"`, `"Войти в Apple ID"`, `"Войти"`, `"Подтвердить"`, `"Отмена"`, `"Обновить список покупок"`, `"Обновить"`, `"Выйти"`, `"Выбрать все"`, `"Снять выбор"`, `"О программе"`.
  - Заглушки/подсказки: `"iPhone не подключён. Подключите кабелем, разблокируйте и нажмите «Доверять»."`, `"Войдите в Apple ID, чтобы увидеть все покупки и скачивать приложения."`, `"Пока нет приложений. Войдите в Apple ID — появятся ваши покупки."`, `"Ничего не найдено."`, `"Импортировано \(n) приложений из iMazing."`.
  - Состояния строки: `"На iPhone \(v)"`, `"На iPhone \(inst) → \(target)"`, `"На iPhone новее (\(v))"`, `"В библиотеке"`, `"Не скачано"`, `"Нет в покупках этого Apple ID"`.
  - Статусы задач: `"В очереди"`, `"Скачивание… \(pct)%"`, `"Установка… \(pct)%"`, `"Готово"`, `"Пропущено: \(reason)"`, `"Ошибка"`, `"Отменено"`, `"Лог"`.
  - Шапка: `"iPhone не подключён"`, `"iOS \(v) · USB"`, `"Обновляю список покупок…"`, `"Идёт установка: \(i) из \(n) · \(name) — \(stage)"`, сводка `"Готово: установлено \(a), пропущено \(s), ошибок \(f)"`.
  - Вход: `"Apple ID (email)"`, `"Пароль"`, `"Код 2FA (6 цифр)"`, `"Код из приложения/СМС"`, `"Не удалось войти: \(msg)"`.

- [ ] **Step 3: `AppModel.swift`** (`@MainActor @Observable final class AppModel`)

  Состояние: `engineState` (`starting`/`ready`/`failed(String)`), `status: EngineStatus?`, `device: DeviceInfo?`, `installedVersions: [String: String]`, `purchases: [PurchaseItem]`, `library: [String: LibraryEntry]`, `rows: [AppRow]`, `selectedIDs: Set<String>`, `searchText: String`, `isRefreshingPurchases: Bool`, `lastPurchasesRefresh: Date?`, `jobPhases: [String: JobPhase]`, `queueSummary: QueueSummary?`, `isQueueRunning: Bool`, `isSignInPresented: Bool`, `signInEmail/signInPassword/signInCode`, `signInNeedsCode: Bool`, `signInAttemptID: String?`, `signInError: String?`, `signInInProgress: Bool`, `bannerMessage: String?`, `bannerIsError: Bool`, `showAbout: Bool`, `logSheet: LogSheetContent?`, `iconFetchInFlight: Set<String>`, `lastErrors: [String]`.
  Вспомогательный тип: `struct LogSheetContent: Identifiable { let id = UUID(); let title: String; let text: String }`.

  Методы:
  - `func start() async`: `EngineServer(helpersDirectory:)` (helpers — `Bundle.main.bundleURL/Contents/Helpers`; если нет — `ProcessInfo.processInfo.environment["IPA_INSTALLER_HELPERS"]`), `start()` → `EngineClient(baseURL:)`, `DeviceService(runner: ProcessRunner(), toolsDirectory: helpers/tools)`, `LibraryStore(root: ~/Library/Application Support/IPA Installer)`; затем `refreshAll(initial: true)`; при ошибке движка — `engineState = .failed(message)`. `lastErrors` пополнять при ошибках (не более 20).
  - `func refreshAll(initial: Bool) async`: `status = try? await engine.status()`; `library = (try? await store.load()) ?? [:]`; при `initial` — `ImazingImporter.importIfNeeded(imazingLibrary: ImazingImporter.defaultImazingLibrary, store: store, metaFile: metaURL)` (если `imported > 0` → `bannerMessage = "Импортировано N приложений из iMazing."`); `refreshDevices()`; `refreshInstalled()`; `refreshPurchases(refresh: false)` если `status?.authenticated == true` и ещё не загружали; `rebuildRows()`.
  - `func refreshDevices() async`: `devices = (try? await engine.devices()) ?? []`; выбрать устройство: сохранить текущий UDID, если есть; иначе первый `.usb == true`, иначе первый; при смене UDID — `refreshInstalled()` и `rebuildRows()`.
  - `func refreshInstalled() async`: если устройства нет — `installedVersions = [:]`; иначе `try? await device.installedApps(udid:)` → словарь `bundleID → version`; при ошибке — оставить прежние/пустые и записать в `lastErrors`; `rebuildRows()`.
  - `func refreshPurchases(refresh: Bool) async`: guard `account = status?.activeAccount`, иначе `purchases = []`; `isRefreshingPurchases = true`; `try await engine.purchases(accountId: account.id, refresh: refresh)` → `purchases = resp.items`, `lastPurchasesRefresh = Date(timeIntervalSince1970: resp.fetchedAt ?? now)`; ошибка → баннер/`lastErrors`; `isRefreshingPurchases = false`; `rebuildRows()`.
  - `func rebuildRows()`: `rows = RowBuilder.build(purchases: status?.authenticated == true ? purchases : [], library: library, installed: installedVersions, isSignedIn: status?.authenticated == true)`; удалить из `selectedIDs` id, которых нет в `rows`.
  - `var visibleRows: [AppRow]`: фильтр по `searchText` (имя или bundleID, case-insensitive), если пусто — все.
  - Вход: `func beginSignIn(email:password:) async` → `engine.login(email:password:authCode:nil,loginAttemptId:nil)`; если `authCodeRequired == true` → `signInNeedsCode = true`, `signInAttemptID = resp.loginAttemptId`; если `success == true` → закрыть лист, `status = try? await engine.status()`, `refreshPurchases(refresh: false)`, `bannerMessage = nil`; иначе `signInError = ErrorText.loginMessage(for: resp.message ?? "")`. `func submitSignInCode(_ code: String) async` → `engine.login(email:"", password:"", authCode: code, loginAttemptId: signInAttemptID)`; обработать так же; при ошибке кода — `signInError = ErrorText.loginMessage(for:)`. `func signOut() async` → `engine.revoke(accountId:)`, затем `status = try? await engine.status()`, `purchases = []`, `rebuildRows()`. Пароли очищать после попытки/закрытия листа.
  - Выбор: `func toggleSelection(_ row: AppRow)`, `func selectAllVisible()`, `func clearSelection()`; во время очереди выбор заблокирован.
  - Очередь: `func installSelected()`, `func installSingle(_ row: AppRow)` — guard есть устройство и не идёт очередь; `requests = ...` (для `installSelected` — выбранные строки в порядке `rows`; для `installSingle` — одна строка); `accountID = status?.activeAccount?.id ?? ""`; `isQueueRunning = true; jobPhases = [:]; queueSummary = nil; let coordinator = InstallCoordinator(engine: engine, device: device, library: store)`; `queueTask = Task { let summary = await coordinator.run(requests: requests) { update in Task { @MainActor in model.apply(update) } }; await MainActor.run { finishQueue(summary) } }`. `apply(update)` обновляет `jobPhases[update.rowID]` и `lastErrors` при `.failed`. `finishQueue`: `isQueueRunning = false`, `queueSummary = summary`, `refreshInstalled()`, `rebuildRows()`, перечитать `library = try? await store.load()` (чтобы новые IPA появились в строках; строки пересобираются, id сохраняются). `func cancelQueue()` вызывает `queueTask?.cancel()`.
  - Таймер устройств: `startDevicePolling()` — `Task` с циклом `try await Task.sleep(for: .seconds(3))`, `await refreshDevices()` (только если не идёт очередь? можно всегда; обновлять installed только при смене UDID или после установки).
  - Иконки: для видимых строк без `library?.iconFile` и без файла в `Icons/<bundleID>.png` и с известным `bundleID` — `IconLoader.iconData(forBundleID:)`, сохранить через `store.setIconData`, обновить `library`; не чаще 1 запроса за раз; ошибки игнорировать. Если `iconFile == nil` — UI показывает монограмму (первая буква `name`, цвет из стабильного хеша).
  - `func shutdown()`: `queueTask?.cancel()`, `server.stop()`.

- [ ] **Step 4: `IPAInstallerApp.swift`** — `@main struct IPAInstallerApp: App` с `@State private var model = AppModel()`, `WindowGroup { ContentView(model: model) }` (`.defaultSize(width: 760, height: 640)`, `.windowResizability(.contentMinSize)`), `.commands { CommandGroup(replacing: .appInfo) { Button("О программе") { model.showAbout = true } } }`; `init`/`.task { await model.start() }`; подписка на `NSApplication.willTerminateNotification` → `model.shutdownSync()` (вызвать `server.stop()` синхронно; сделать `AppModel.shutdown()` вызываемым из обработчика). Таймер устройств запускать в `.task`.

- [ ] **Step 5: Views**

  `ContentView`: вертикальный стек: шапка (`HStack`: устройство — `Menu`/лейбл + статус USB + кнопка обновления; справа — меню аккаунта: email или кнопка «Войти в Apple ID…», пункты «Обновить список покупок», «Выйти»); поиск (`TextField` с `magnifyingglass`) + кнопки «Выбрать все»/«Снять»; баннеры (`bannerMessage`, «Обновляю список покупок…», `importMessage`); `List(visibleRows)` с `AppRowView` (или `ScrollView`+`LazyVStack`); пустые состояния (нет аккаунта и библиотека пуста → онбординг с кнопкой входа; нет строк → «Пока нет приложений…»/«Ничего не найдено»); футер: если `isQueueRunning` — строка прогресса «Идёт установка: i из n · name — stage» + «Остановить»; иначе — `queueSummary` баннер (если был) и кнопка «Установить выбранные (N)» (disabled при N == 0, нет устройства, нет входа? — нет: библиотечные строки можно ставить без входа; условие — выбраны строки, есть устройство, не идёт очередь). `.sheet(isPresented: $model.isSignInPresented)` → `SignInSheet`; `.sheet(item: $model.logSheet)` → `LogSheet`; `.sheet(isPresented: $model.showAbout)` → `AboutView`.

  `AppRowView`: чекбокс (`Toggle`/`Button` с `checkmark.square`/`square`), иконка 40×40 (из `Icons/<iconFile>` или монограмма), имя (bold) + bundleID (caption, если есть), версия цели, чип состояния (цвет: зелёный/оранжевый/серый/красный), пометка «Нет в покупках этого Apple ID» при `!isInActivePurchases && isSignedIn`, live-статус из `jobPhases[row.id]` (текст + `ProgressView`), кнопка строки «Установить»/«Обновить» (запускает `installSingle(row)`), у `.failed` — кнопка «Лог». Во время очереди контролы disabled.

  `SignInSheet`: шаг 1 — `TextField("Apple ID (email)")`, `SecureField("Пароль")`, кнопка «Войти» (disabled при пустых полях или `signInInProgress`), ошибка красным; шаг 2 (`signInNeedsCode`) — `TextField("Код 2FA (6 цифр)")`, кнопка «Подтвердить». Закрытие очищает поля и ошибку.

  `AboutView`: версия приложения, версия движка, helpers path, кнопка «Скопировать диагностику» (`NSPasteboard.general.clearContents(); setString(Diagnostics.text(...))`), текст дисклеймера («Неофициальное приложение, не связано с Apple. Используйте только для приложений, купленных вашим Apple ID.»), список лицензий (кратко + ссылка на `THIRD-PARTY-NOTICES.md` в бандле).

  `LogSheet`: `ScrollView` с моноширинным текстом лога, кнопка «Закрыть».

- [ ] **Step 6: Сборка — PASS**

Run: `swift build`
Expected: `Build complete!` без ошибок и предупреждений о concurrency-ошибках.

- [ ] **Step 7: Commit**

```bash
git add Package.swift Sources/IPAInstaller
git commit -m "feat: SwiftUI app — single-window installer UI, sign-in sheet, queue footer, about/log"
```

---

### Task 12: Упаковка `.app`, helpers, иконка, подпись

**Files:**
- Create: `scripts/fetch-helpers.sh`
- Create: `scripts/build-app.sh`
- Create: `scripts/make-icon.swift`
- Create: `Resources/Info.plist`
- Create: `Resources/THIRD-PARTY-NOTICES.md`
- Create: `Resources/Licenses/` (тексты лицензий/уведомления)
- Create (генерируется): `Resources/AppIcon.icns`

**Interfaces:**
- Consumes: собранный `swift build -c release` бинарник `IPAInstaller`, релиз движка (Task 6 константы).
- Produces: `build/IPA Installer.app` с `Contents/MacOS/IPA Installer`, `Contents/Info.plist`, `Contents/Resources/{AppIcon.icns,THIRD-PARTY-NOTICES.md,Licenses/}`, `Contents/Helpers/{ipatool,tools/...}`.

- [ ] **Step 1: `scripts/fetch-helpers.sh`**

```bash
#!/usr/bin/env bash
set -euo pipefail
VERSION="2.8.1b-webGUI"
ZIP_NAME="ipatool-${VERSION}-arm64-macOS.zip"
URL="https://github.com/pdx15/ipatool-webGUI/releases/download/${VERSION}/${ZIP_NAME}"
SHA256="b9dde2b3d5833d584dab80cd0f1dc9a2182b02d37a822232a21a94fc478782c2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$ROOT/vendor/cache"; DEST="$ROOT/vendor/ipatool-webGUI-${VERSION}"
mkdir -p "$CACHE"
if [[ ! -f "$CACHE/$ZIP_NAME" ]]; then curl -fL --retry 3 -o "$CACHE/$ZIP_NAME" "$URL"; fi
echo "${SHA256}  ${CACHE}/${ZIP_NAME}" | shasum -a 256 -c -
if [[ ! -x "$DEST/ipatool" || ! -x "$DEST/tools/ideviceinstaller" ]]; then
  rm -rf "$DEST" "$DEST.tmp"; mkdir -p "$DEST.tmp"
  unzip -q -o "$CACHE/$ZIP_NAME" -d "$DEST.tmp"
  INNER="$(find "$DEST.tmp" -maxdepth 1 -mindepth 1 -type d | head -1)"
  mv "$INNER" "$DEST"; rm -rf "$DEST.tmp"
fi
[[ -x "$DEST/ipatool" && -x "$DEST/tools/ideviceinstaller" ]] || { echo "helpers incomplete" >&2; exit 1; }
file "$DEST/ipatool" | grep -q "arm64" || { echo "unexpected arch" >&2; exit 1; }
echo "helpers ready: $DEST"
```

- [ ] **Step 2: `Resources/Info.plist`**

Ключи: `CFBundleName=IPA Installer`, `CFBundleDisplayName=IPA Installer`, `CFBundleExecutable=IPA Installer`, `CFBundleIdentifier=com.alebastr.ipa-installer`, `CFBundlePackageType=APPL`, `CFBundleShortVersionString=0.1.0`, `CFBundleVersion=1`, `LSMinimumSystemVersion=14.0`, `LSApplicationCategoryType=public.app-category.utilities`, `NSHighResolutionCapable=true`, `CFBundleIconFile=AppIcon`, `NSPrincipalClass=NSApplication`, `NSAppTransportSecurity` → `NSAllowsLocalNetworking=true`, `NSHumanReadableCopyright=Неофициальное приложение; не связано с Apple.`

- [ ] **Step 3: Иконка** — `scripts/make-icon.swift` (AppKit: нарисовать 1024×1024 PNG — скруглённый квадрат с градиентом и стрелкой вниз/символом телефона; сохранить `Resources/icon-1024.png`), затем `iconutil`:
```bash
swift scripts/make-icon.swift   # создаёт Resources/icon-1024.png
# собрать Resources/AppIcon.iconset (16..512 @1x/@2x через sips) и:
iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
```
Закоммитить `Resources/AppIcon.icns` (исходный скрипт и png можно тоже).

- [ ] **Step 4: `scripts/build-app.sh`**

Логика (bash, `set -euo pipefail`): `ROOT`; проверить `vendor/ipatool-webGUI-2.8.1b-webGUI/ipatool`, иначе вызвать `fetch-helpers.sh`; `swift build -c release --product IPAInstaller`; `BIN_DIR="$(swift build -c release --show-bin-path)"`; `APP="$ROOT/build/IPA Installer.app"`; пересоздать структуру `Contents/{MacOS,Resources,Helpers}`; скопировать `"$BIN_DIR/IPAInstaller"` → `Contents/MacOS/IPA Installer`; `Resources/Info.plist` → `Contents/Info.plist`; иконку/уведомления/лицензии → `Contents/Resources/`; `vendor/.../ipatool` → `Contents/Helpers/ipatool`; `vendor/.../tools` → `Contents/Helpers/tools` (сохраняя права `+x`). Подпись: если `SIGN_IDENTITY` пуст → ad-hoc: `codesign --force --sign -` для каждого helper/dylib в `Contents/Helpers` (сначала `tools/*.dylib`, затем исполняемые файлы, затем `ipatool`), затем для всего `.app` (`codesign --force --sign - "$APP"`). Если `SIGN_IDENTITY` задан → `codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY"` для тех же файлов и `.app`. Если задан `NOTARY_PROFILE` → `ditto -c -k --keepParent "$APP" build/IPAInstaller.zip`; `xcrun notarytool submit build/IPAInstaller.zip --keychain-profile "$NOTARY_PROFILE" --wait`; `xcrun stapler staple "$APP"`; пересобрать zip. В конце: `codesign --verify --deep --strict --verbose=2 "$APP"` и `echo "$APP"`.

- [ ] **Step 5: Проверка сборки**

Run:
```bash
chmod +x scripts/fetch-helpers.sh scripts/build-app.sh
./scripts/fetch-helpers.sh
./scripts/build-app.sh
codesign --verify --deep --strict --verbose=2 "build/IPA Installer.app"
ls "build/IPA Installer.app/Contents/Helpers" "build/IPA Installer.app/Contents/Helpers/tools" | head
```
Expected: скрипт завершается успешно, `codesign --verify` — `valid on disk` / `satisfies its Designated Requirement`; в Helpers есть `ipatool` и `tools/ideviceinstaller`.

- [ ] **Step 6: Commit**

```bash
git add scripts Resources Package.swift
git commit -m "chore: bundle pinned engine, tools, Info.plist and build-app script with signing modes"
```

---

### Task 13: README, уведомления о лицензиях, финальная приёмка

**Files:**
- Create: `README.md`
- Create: `THIRD-PARTY-NOTICES.md` (и копия в `Resources/THIRD-PARTY-NOTICES.md` — или один файл в `Resources/`, README ссылается)
- Modify: `Resources/THIRD-PARTY-NOTICES.md` (финальный список компонентов/ссылок)

**Interfaces:**
- Consumes: всё.
- Produces: документация и пройденный ручной чек-лист.

- [ ] **Step 1: `README.md` (по-русски)**

Разделы: что это; требования (macOS 14+, iPhone по USB с «Доверять», Apple ID с покупками); сборка (`./scripts/fetch-helpers.sh && ./scripts/build-app.sh`, запуск `open "build/IPA Installer.app"`); как пользоваться (вход → список → галочки → «Установить выбранные»; импорт из iMazing при первом запуске; библиотека офлайн); ограничения и риски (приватный API Apple, только купленные приложения, iPhone должен быть в том же Apple ID, без Mac App Store, неофициальное приложение); лицензии; подпись/нотаризация для распространения (`SIGN_IDENTITY`, `TEAM_ID`, `NOTARY_PROFILE`); дисклеймер.

- [ ] **Step 2: `Resources/THIRD-PARTY-NOTICES.md`**

Список: `ipatool` / `ipatool-webGUI` 2.8.1b-webGUI (MIT, ссылка на репозиторий и upstream), `ideviceinstaller` 1.2.0 (GPL-2.0-or-later), `libimobiledevice`, `libplist`, `libusbmuxd`, `libimobiledevice-glue` (LGPL-2.1), `libzip` (BSD-3), OpenSSL (Apache-2.0), liblzma (0BSD/public domain), zstd (BSD-3), `netmuxd` (лицензия из `tools/netmuxd.LICENSE.txt` релиза — скопировать в `Resources/Licenses/`). Для GPL/LGPL — ссылки на исходники зафиксированных версий и указание, что скрипты сборки/патчинга доступны в репозитории (written offer). Тексты лицензий — в `Resources/Licenses/`.

- [ ] **Step 3: Ручная приёмка на реальном iPhone**

Запустить `open "build/IPA Installer.app"` и пройти:
1. Чистый профиль (без `~/.ipatool-webgui` и без `~/Library/Application Support/IPA Installer`): приложение стартует, движок поднимается, онбординг с «Войти в Apple ID».
2. Вход: неверный пароль → русская ошибка; верный пароль + 2FA (неверный код → ошибка, верный → вход), список покупок загружается (индикатор «Обновляю список покупок…»).
3. В списке видны удалённые приложения (СберБанк и др.) и позиции «Не скачано»/«В библиотеке»/«На iPhone».
4. Импорт iMazing на копии библиотеки (или реальной: 22 IPA): баннер «Импортировано N приложений из iMazing», строки «В библиотеке», «Все просто» — с пометкой «Нет в покупках этого Apple ID».
5. Установка: отметить 2–3 приложения (одно — из библиотеки, одно — скачать) → «Установить выбранные»; прогресс скачивания/установки, «Готово», приложения появились на iPhone; повторная установка того же — «Пропущено: уже установлено».
6. Отмена во время скачивания и во время установки: статус «Отменено», нет зависших процессов (`pgrep -fl ipatool|ideviceinstaller` пусто после отмены/выхода).
7. Отключить кабель во время установки → понятная ошибка, очередь продолжает/завершается, приложение не висит.
8. Выход из аккаунта: список показывает только библиотеку + баннер «Войдите в Apple ID…»; установка из библиотеки работает без входа.
9. Перезапуск приложения: сессия сохранена; «О программе» показывает версии, диагностика копируется; в логах/`Application Support`/`UserDefaults` нет пароля.
10. `open "build/IPA Installer.app"` при урезанном PATH (`env -i /usr/bin/open ...` или запуск из Finder) — работает (helpers из бандла).
11. Проверить запуск установленных приложений на iPhone (не просит пароль Apple ID).
Найденные дефекты чинить отдельными коммитами и повторять затронутые пункты.

- [ ] **Step 4: Финальный прогон тестов и сборки**

Run: `swift test && ./scripts/build-app.sh`
Expected: все тесты PASS, сборка и `codesign --verify --deep --strict` успешны.

- [ ] **Step 5: Commit**

```bash
git add README.md Resources/THIRD-PARTY-NOTICES.md Resources/Licenses docs
git commit -m "docs: README, third-party notices, final acceptance pass"
```

---

## Self-Review (выполнено при составлении плана)

- **Покрытие спецификации:** цели G1–G7 (UI/вход/список/библиотека/очередь/бандл/ошибки) — Tasks 1–13; импорт iMazing и внешние SINF/metadata — Tasks 4–5, 7, 9; скрытые покупки и слияние по `appId` — Tasks 6, 8, 9; офлайн/без входа — Task 11 (`rebuildRows`, `refreshPurchases`); задел на мультиаккаунт/Wi-Fi — `accountID` в `InstallRequest`, `DeviceInfo.usb/wireless/transport`-поля, движок уже мультиаккаунтный, UI-меню аккаунта расширяемо; подпись/нотаризация — Task 12; лицензии/README/приёмка — Task 13. Строковый каталог (String Catalog) заменён на `Strings.swift` из-за особенностей SwiftPM-бандла ресурсов — зафиксировано как осознанное упрощение v1.
- **Консистентность имён:** `LibraryEntry` (bundleID/appID/accountID/dsid/sinfFiles/metadataFile/hasEmbeddedSinf/source), `EngineClientProtocol` (status/login/revoke/purchases/startDownload/downloadStatus/cancelDownload/devices), `DeviceServiceProtocol` (installedApps/install), `InstallCoordinator.run(requests:onUpdate:)`, `AppRow.id` = `app:<appId>`/`lib:<bundleID>` — совпадают во всех задачах.
- **Review Focus:** каждый из 5 пунктов привязан к тестам в Tasks 1, 2, 4, 6, 7, 8, 9.
- **Пропорция:** тела функций не приводятся, кроме алгоритмов, которые тесты не определяют (сравнение версий, `run` координатора, правила слияния).
