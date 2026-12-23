import Foundation

public struct InstallRequest: Equatable, Sendable {
    public let row: AppRow
    public let accountID: String
    public let deviceUDID: String
    public let transport: DeviceTransport

    public init(row: AppRow, accountID: String, deviceUDID: String, transport: DeviceTransport = .usb) {
        self.row = row
        self.accountID = accountID
        self.deviceUDID = deviceUDID
        self.transport = transport
    }
}

public struct LibraryRefreshRequest: Equatable, Sendable {
    public let row: AppRow
    public let accountID: String

    public init(row: AppRow, accountID: String) {
        self.row = row
        self.accountID = accountID
    }
}

public actor InstallCoordinator {
    private let engine: any EngineClientProtocol
    private let device: any DeviceServiceProtocol
    private let library: LibraryStore
    private let pollInterval: Duration
    private let networkRetryDelay: Duration

    public init(engine: any EngineClientProtocol, device: any DeviceServiceProtocol,
                library: LibraryStore, pollInterval: Duration = .milliseconds(500),
                networkRetryDelay: Duration = .seconds(2)) {
        self.engine = engine
        self.device = device
        self.library = library
        self.pollInterval = pollInterval
        self.networkRetryDelay = networkRetryDelay
    }

    public func run(requests: [InstallRequest], onUpdate: @escaping @Sendable (JobUpdate) -> Void) async -> QueueSummary {
        var summary = QueueSummary()
        var cancelledAll = false

        for request in requests {
            let row = request.row
            if cancelledAll || Task.isCancelled {
                cancelledAll = true
                onUpdate(JobUpdate(rowID: row.id, phase: .cancelled))
                summary.cancelled += 1
                continue
            }

            switch row.state {
            case .installed:
                onUpdate(JobUpdate(rowID: row.id, phase: .skipped(reason: "уже установлено")))
                summary.skipped += 1
                continue
            case .newerOnDevice:
                onUpdate(JobUpdate(rowID: row.id, phase: .skipped(reason: "на устройстве более новая версия")))
                summary.skipped += 1
                continue
            case .inLibrary, .notDownloaded, .updateAvailable:
                break
            }

            onUpdate(JobUpdate(rowID: row.id, phase: .queued))
            var entry = row.library
            var downloadJobId: String?

            do {
                if entry == nil {
                    guard let appId = row.appId else {
                        onUpdate(JobUpdate(rowID: row.id, phase: .failed(message: "Нет идентификатора приложения", log: "")))
                        summary.failed += 1
                        continue
                    }
                    onUpdate(JobUpdate(rowID: row.id, phase: .downloading(bytesRead: 0, totalBytes: 0, speed: nil)))
                    // POST /api/download не отменяем вместе с задачей: иначе потеряем jobId,
                    // и движок продолжит качать IPA в фоне. Дожидаемся ответа и, если задача
                    // уже отменена, отменяем полученную задачу движка ниже.
                    let downloadEngine = self.engine
                    let accountID = request.accountID
                    let bundleID = row.bundleID
                    let appName = row.name
                    let outputDirectory = library.downloadsDirectory
                    let jobId = try await Task.detached {
                        try await downloadEngine.startDownload(
                            accountId: accountID, appId: appId, bundleId: bundleID,
                            appName: appName, outputDirectory: outputDirectory)
                    }.value
                    downloadJobId = jobId
                    try Task.checkCancellation()
                    let outputPath = try await waitForDownload(jobId: jobId, rowID: row.id, onUpdate: onUpdate)
                    let tempURL = URL(fileURLWithPath: outputPath)
                    guard FileManager.default.fileExists(atPath: tempURL.path) else {
                        throw EngineError(message: "Скачанный файл не найден")
                    }
                    let metadata = try await IPAMetadataReader.read(ipaURL: tempURL)
                    entry = try await library.adoptDownloadedIPA(
                        tempURL: tempURL, metadata: metadata, appID: appId, accountID: request.accountID)
                    downloadJobId = nil
                }

                guard let entry else {
                    throw EngineError(message: "Нет IPA для установки")
                }

                let ipaURL = library.ipaURL(for: entry)
                let sinfURLs = entry.hasEmbeddedSinf ? [] : library.externalSinfURLs(for: entry)
                let metadataURL = library.externalMetadataURL(for: entry)

                onUpdate(JobUpdate(rowID: row.id, phase: .installing(progress: 0, stage: nil)))
                try await installWithNetworkRetry(
                    device: device, request: request, ipaURL: ipaURL,
                    sinfURLs: sinfURLs, metadataURL: metadataURL, onUpdate: onUpdate)
                onUpdate(JobUpdate(rowID: row.id, phase: .done))
                summary.installed += 1
            } catch is CancellationError {
                if let downloadJobId {
                    await cancelDownloadDetached(downloadJobId)
                    cleanupDownloads()
                }
                onUpdate(JobUpdate(rowID: row.id, phase: .cancelled))
                summary.cancelled += 1
                cancelledAll = true
            } catch let error as DeviceInstallError {
                onUpdate(JobUpdate(rowID: row.id, phase: .failed(message: error.message, log: error.log)))
                summary.failed += 1
            } catch let error as EngineError {
                if let downloadJobId {
                    await cancelDownloadDetached(downloadJobId)
                    cleanupDownloads()
                }
                onUpdate(JobUpdate(rowID: row.id, phase: .failed(
                    message: ErrorText.downloadMessage(for: error.message, appName: row.name), log: error.message)))
                summary.failed += 1
            } catch {
                if let downloadJobId {
                    await cancelDownloadDetached(downloadJobId)
                    cleanupDownloads()
                }
                onUpdate(JobUpdate(rowID: row.id, phase: .failed(
                    message: "Не удалось установить приложение. Подробности — в логе.",
                    log: String(describing: error))))
                summary.failed += 1
            }
        }

        return summary
    }

    /// При установке по Wi-Fi одна повторная попытка, если соединение оборвалось
    /// (Mux/lockdownd): помогает при кратковременном засыпании/переподключении устройства.
    private func installWithNetworkRetry(
        device: any DeviceServiceProtocol, request: InstallRequest, ipaURL: URL,
        sinfURLs: [URL], metadataURL: URL?,
        onUpdate: @escaping @Sendable (JobUpdate) -> Void
    ) async throws {
        let rowID = request.row.id
        var attempt = 0
        while true {
            attempt += 1
            let progressBox = ProgressBox()
            do {
                _ = try await device.install(
                    udid: request.deviceUDID, ipaURL: ipaURL, sinfURLs: sinfURLs,
                    metadataURL: metadataURL, transport: request.transport,
                    onLine: { line in
                        if let update = progressBox.consume(line) {
                            onUpdate(JobUpdate(rowID: rowID, phase: .installing(progress: update.progress, stage: update.stage)))
                        }
                    })
                return
            } catch let error as DeviceInstallError {
                let raw = error.log.isEmpty ? error.message : error.log
                let canRetry = request.transport == .network && attempt == 1 && ErrorText.isConnectionFailure(raw)
                guard canRetry else { throw error }
                onUpdate(JobUpdate(rowID: rowID, phase: .installing(progress: 0, stage: "повтор после обрыва связи")))
                try await Task.sleep(for: networkRetryDelay)
            }
        }
    }

    /// Скачивает последнюю версию приложения из App Store и заменяет ею IPA в библиотеке
    /// (без установки на устройство).
    public func refreshLibrary(_ request: LibraryRefreshRequest,
                               onUpdate: @escaping @Sendable (JobUpdate) -> Void) async -> QueueSummary {
        var summary = QueueSummary()
        let row = request.row
        guard let appId = row.appId else {
            onUpdate(JobUpdate(rowID: row.id, phase: .failed(message: "Нет идентификатора приложения", log: "")))
            summary.failed += 1
            return summary
        }
        var downloadJobId: String?
        onUpdate(JobUpdate(rowID: row.id, phase: .queued))
        do {
            onUpdate(JobUpdate(rowID: row.id, phase: .downloading(bytesRead: 0, totalBytes: 0, speed: nil)))
            let downloadEngine = self.engine
            let accountID = request.accountID
            let bundleID = row.bundleID
            let appName = row.name
            let outputDirectory = library.downloadsDirectory
            let jobId = try await Task.detached {
                try await downloadEngine.startDownload(
                    accountId: accountID, appId: appId, bundleId: bundleID,
                    appName: appName, outputDirectory: outputDirectory)
            }.value
            downloadJobId = jobId
            try Task.checkCancellation()
            let outputPath = try await waitForDownload(jobId: jobId, rowID: row.id, onUpdate: onUpdate)
            let tempURL = URL(fileURLWithPath: outputPath)
            guard FileManager.default.fileExists(atPath: tempURL.path) else {
                throw EngineError(message: "Скачанный файл не найден")
            }
            let metadata = try await IPAMetadataReader.read(ipaURL: tempURL)
            _ = try await library.adoptDownloadedIPA(tempURL: tempURL, metadata: metadata, appID: appId, accountID: accountID)
            onUpdate(JobUpdate(rowID: row.id, phase: .done))
            summary.installed += 1
        } catch is CancellationError {
            if let downloadJobId {
                await cancelDownloadDetached(downloadJobId)
                cleanupDownloads()
            }
            onUpdate(JobUpdate(rowID: row.id, phase: .cancelled))
            summary.cancelled += 1
        } catch let error as EngineError {
            if let downloadJobId {
                await cancelDownloadDetached(downloadJobId)
                cleanupDownloads()
            }
            onUpdate(JobUpdate(rowID: row.id, phase: .failed(
                message: ErrorText.downloadMessage(for: error.message, appName: row.name), log: error.message)))
            summary.failed += 1
        } catch {
            if let downloadJobId {
                await cancelDownloadDetached(downloadJobId)
                cleanupDownloads()
            }
            onUpdate(JobUpdate(rowID: row.id, phase: .failed(
                message: "Не удалось обновить IPA в библиотеке. Подробности — в логе.",
                log: String(describing: error))))
            summary.failed += 1
        }
        return summary
    }

    private func waitForDownload(jobId: String, rowID: String,
                                 onUpdate: @escaping @Sendable (JobUpdate) -> Void) async throws -> String {
        while true {
            try Task.checkCancellation()
            let job = try await engine.downloadStatus(jobId: jobId)
            switch job.status {
            case "completed":
                guard let path = job.outputPath, !path.isEmpty else {
                    throw EngineError(message: "Движок не вернул путь к скачанному файлу")
                }
                return path
            case "error":
                throw EngineError(message: job.error ?? "ошибка скачивания")
            default:
                onUpdate(JobUpdate(rowID: rowID, phase: .downloading(
                    bytesRead: job.bytesRead ?? 0, totalBytes: job.totalBytes ?? 0, speed: job.speed)))
                try await Task.sleep(for: pollInterval)
            }
        }
    }

    private func cancelDownloadDetached(_ jobId: String) async {
        let engine = self.engine
        await Task.detached {
            try? await engine.cancelDownload(jobId: jobId)
        }.value
    }

    /// После отмены или ошибки скачивания убираем частичные файлы из Library/.downloads.
    private func cleanupDownloads() {
        let directory = library.downloadsDirectory
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? FileManager.default.removeItem(at: item)
        }
    }
}

private final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var parser = InstallProgressParser()

    func consume(_ line: String) -> (progress: Double, stage: String)? {
        lock.lock()
        defer { lock.unlock() }
        return parser.consume(line: line)
    }
}
