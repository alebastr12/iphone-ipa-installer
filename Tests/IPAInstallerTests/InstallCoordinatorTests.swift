import Foundation
import Testing
@testable import IPAInstallerCore

final class UpdateCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [JobUpdate] = []
    func append(_ u: JobUpdate) { lock.lock(); items.append(u); lock.unlock() }
    func snapshot() -> [JobUpdate] { lock.lock(); defer { lock.unlock() }; return items }
}

actor FakeEngine: EngineClientProtocol {
    struct Started: Equatable, Sendable { let appId: Int64; let bundleId: String?; let dir: URL }
    var started: [Started] = []
    var cancelled: [String] = []
    private var script: [DownloadJobDTO] = []
    private var makeIPA: (@Sendable (URL) throws -> URL)?
    private var nextError: String?
    private var hang = false
    private var slowStart = false
    private var makePartial = false

    func configureNextDownload(_ make: @escaping @Sendable (URL) throws -> URL) { makeIPA = make; nextError = nil; hang = false; slowStart = false }
    func configureErrorDownload(_ error: String) { makeIPA = nil; nextError = error; hang = false; slowStart = false }
    func configureHangingDownload() { makeIPA = nil; nextError = nil; hang = true; slowStart = false }
    func configureSlowStart(createPartial: Bool) { makeIPA = nil; nextError = nil; hang = false; slowStart = true; makePartial = createPartial }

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
        if slowStart {
            if makePartial {
                try Data("partial".utf8).write(to: outputDirectory.appendingPathComponent("partial.ipa.tmp"))
            }
            try await Task.sleep(for: .milliseconds(200))
            script = [job("downloading", progress: 10, bytesRead: 10, totalBytes: 100)]
            return jobId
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
    struct Call: Equatable, Sendable { let udid: String; let ipaURL: URL; let sinfURLs: [URL]; let metadataURL: URL?; let transport: DeviceTransport }
    var installed: [Call] = []
    var errorToThrow: DeviceInstallError?
    var errorsToThrowInOrder: [DeviceInstallError] = []
    var linesToEmit: [String] = []
    private var hangInstall = false
    func setLines(_ lines: [String]) { linesToEmit = lines }
    func setError(_ error: DeviceInstallError?) { errorToThrow = error }
    func queueErrors(_ errors: [DeviceInstallError]) { errorsToThrowInOrder = errors }
    func configureHangingInstall() { hangInstall = true }

    func installedApps(udid: String, transport: DeviceTransport) async throws -> [InstalledApp] { [] }
    func install(udid: String, ipaURL: URL, sinfURLs: [URL], metadataURL: URL?, transport: DeviceTransport, onLine: (@Sendable (String) -> Void)?) async throws -> String {
        installed.append(Call(udid: udid, ipaURL: ipaURL, sinfURLs: sinfURLs, metadataURL: metadataURL, transport: transport))
        if hangInstall { try await Task.sleep(for: .seconds(5)) }
        if !errorsToThrowInOrder.isEmpty { throw errorsToThrowInOrder.removeFirst() }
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
    let failed = updates.snapshot().first { update in
        guard update.rowID == "app:1" else { return false }
        if case .failed = update.phase { return true }
        return false
    }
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
    #expect(updates.snapshot().contains { $0.phase == .skipped(reason: "на устройстве более новая версия") })
}


@Test func cancellationDuringStartDownloadCancelsReturnedJobAndCleansPartialFile() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let engine = FakeEngine(); await engine.configureSlowStart(createPartial: true)
    let row = AppRow(id: "app:5", appId: 5, bundleID: nil, name: "Приложение", targetVersion: nil, installedVersion: nil,
                     state: .notDownloaded(target: nil), isInActivePurchases: true, isHiddenPurchase: true, purchase: nil, library: nil)
    let device = FakeDevice()
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let task = Task { await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1")], onUpdate: { updates.append($0) }) }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    let summary = await task.value
    #expect(summary.cancelled == 1)
    #expect(await engine.cancelled == ["job_1"])
    let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: store.downloadsDirectory.path)) ?? []
    #expect(leftovers.isEmpty)
    #expect(updates.snapshot().last?.phase == .cancelled)
}


@Test func cancellationDuringInstallMarksCancelled() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let src = root.appendingPathComponent("src.ipa")
    try makeIPA(at: src, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248", executable: "SBPay")
    let meta = try await IPAMetadataReader.read(ipaURL: src)
    let entry = try await store.importIPA(source: src, metadata: meta, appID: 1574648369, accountID: nil, dsid: nil, sinfFiles: [], metadataFile: nil, iconData: nil, sourceKind: "imazing")
    let row = AppRow(id: "app:1574648369", appId: 1574648369, bundleID: "ru.nspk.sbpay", name: "СБПэй", targetVersion: "1.11.8", installedVersion: nil,
                     state: .inLibrary(version: "1.11.8"), isInActivePurchases: true, isHiddenPurchase: false, purchase: nil, library: entry)
    let engine = FakeEngine(); let device = FakeDevice(); await device.configureHangingInstall()
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let task = Task { await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1")], onUpdate: { updates.append($0) }) }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let summary = await task.value
    #expect(summary.cancelled == 1)
    #expect(summary.failed == 0)
    #expect(updates.snapshot().last?.phase == .cancelled)
}


@Test func refreshLibraryDownloadsAndAdoptsWithoutInstalling() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let src = root.appendingPathComponent("old.ipa")
    try makeIPA(at: src, bundleID: "ru.avito.app", name: "Авито", version: "191.0", build: "191", executable: "Avito")
    let oldMeta = try await IPAMetadataReader.read(ipaURL: src)
    let entry = try await store.importIPA(source: src, metadata: oldMeta, appID: 417281773, accountID: nil, dsid: nil, sinfFiles: [], metadataFile: nil, iconData: nil, sourceKind: "imazing")
    let purchase = try JSONDecoder().decode(PurchaseItem.self, from: Data(#"{"appId":417281773,"bundleId":"ru.avito.app","name":"Авито","version":"200.5","platforms":["iphone"]}"#.utf8))
    let row = AppRow(id: "app:acc:417281773", appId: 417281773, bundleID: "ru.avito.app", name: "Авито", targetVersion: "191.0", installedVersion: nil,
                     state: .inLibrary(version: "191.0"), isInActivePurchases: true, isHiddenPurchase: false, purchase: purchase, library: entry)
    let engine = FakeEngine()
    await engine.configureNextDownload { dir in
        let ipa = dir.appendingPathComponent("Avito_200.5.ipa")
        try makeIPA(at: ipa, bundleID: "ru.avito.app", name: "Авито", version: "200.5", build: "2005", executable: "Avito")
        return ipa
    }
    let device = FakeDevice()
    let coord = InstallCoordinator(engine: engine, device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let summary = await coord.refreshLibrary(.init(row: row, accountID: "acc"), onUpdate: { updates.append($0) })
    #expect(summary == QueueSummary(installed: 1, skipped: 0, failed: 0, cancelled: 0))
    #expect(await device.installed.isEmpty)
    let entries = try await store.load()
    #expect(entries["ru.avito.app"]?.version == "200.5")
    #expect(updates.snapshot().last?.phase == .done)
}


private func makeInstalledRow(bundleID: String, name: String, version: String, store: LibraryStore, root: URL) async throws -> AppRow {
    let src = root.appendingPathComponent("src-\(UUID().uuidString).ipa")
    try makeIPA(at: src, bundleID: bundleID, name: name, version: version, build: "1", executable: "App")
    let meta = try await IPAMetadataReader.read(ipaURL: src)
    let entry = try await store.importIPA(source: src, metadata: meta, appID: 1574648369, accountID: nil, dsid: nil, sinfFiles: [], metadataFile: nil, iconData: nil, sourceKind: "imazing")
    return AppRow(id: "app:1574648369", appId: 1574648369, bundleID: bundleID, name: name, targetVersion: version, installedVersion: nil,
                  state: .inLibrary(version: version), isInActivePurchases: true, isHiddenPurchase: false, purchase: nil, library: entry)
}

@Test func networkInstallRetriesOnceAfterConnectionFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let row = try await makeInstalledRow(bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", store: store, root: root)
    let device = FakeDevice()
    await device.queueErrors([DeviceInstallError(message: "conn", log: "Could not connect to lockdownd: Mux error (-8)")])
    let coord = InstallCoordinator(engine: FakeEngine(), device: device, library: store, pollInterval: .milliseconds(10))
    let updates = UpdateCollector()
    let summary = await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1", transport: .network)],
                                  onUpdate: { updates.append($0) })
    #expect(summary == QueueSummary(installed: 1, skipped: 0, failed: 0, cancelled: 0))
    #expect(await device.installed.count == 2)
    #expect(updates.snapshot().contains { $0.phase == .installing(progress: 0, stage: "повтор после обрыва связи") })
    #expect(updates.snapshot().last?.phase == .done)
}

@Test func usbInstallDoesNotRetryConnectionFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let row = try await makeInstalledRow(bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", store: store, root: root)
    let device = FakeDevice()
    await device.queueErrors([DeviceInstallError(message: "conn", log: "Could not connect to lockdownd: Mux error (-8)")])
    let coord = InstallCoordinator(engine: FakeEngine(), device: device, library: store, pollInterval: .milliseconds(10))
    let summary = await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1", transport: .usb)], onUpdate: { _ in })
    #expect(summary == QueueSummary(installed: 0, skipped: 0, failed: 1, cancelled: 0))
    #expect(await device.installed.count == 1)
}

@Test func networkInstallDoesNotRetryNonConnectionFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    let store = LibraryStore(root: root)
    let row = try await makeInstalledRow(bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", store: store, root: root)
    let device = FakeDevice()
    await device.queueErrors([DeviceInstallError(message: "locked", log: "device locked")])
    let coord = InstallCoordinator(engine: FakeEngine(), device: device, library: store, pollInterval: .milliseconds(10))
    let summary = await coord.run(requests: [.init(row: row, accountID: "acc", deviceUDID: "U1", transport: .network)], onUpdate: { _ in })
    #expect(summary == QueueSummary(installed: 0, skipped: 0, failed: 1, cancelled: 0))
    #expect(await device.installed.count == 1)
}
