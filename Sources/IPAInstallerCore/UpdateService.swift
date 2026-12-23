import CryptoKit
import Foundation

public enum UpdateError: Error, Equatable, LocalizedError, Sendable {
    case invalidResponse
    case noCompatibleAsset
    case checksumUnavailable
    case checksumMismatch
    case invalidSignature(String)
    case unsafeInstallLocation
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Не удалось получить данные о релизе."
        case .httpStatus(let code):
            return "GitHub ответил HTTP \(code). Попробуйте позже."
        case .noCompatibleAsset:
            return "В последнем релизе нет сборки для macOS (arm64)."
        case .checksumUnavailable:
            return "Не удалось получить контрольную сумму обновления."
        case .checksumMismatch:
            return "Контрольная сумма обновления не совпадает — установка отменена."
        case .invalidSignature(let details):
            return "Подпись обновления не прошла проверку: \(details)"
        case .unsafeInstallLocation:
            return "Приложение запущено из временной папки или папка недоступна для записи — переместите его в «Программы» и повторите."
        }
    }
}

public struct UpdateRelease: Equatable, Sendable {
    public let version: String
    public let tagName: String
    public let name: String?
    public let notes: String?
    public let pageURL: URL?
    public let archiveURL: URL
    public let checksumURL: URL?
    public let archiveSize: Int64?

    public init(version: String, tagName: String, name: String?, notes: String?, pageURL: URL?,
                archiveURL: URL, checksumURL: URL?, archiveSize: Int64?) {
        self.version = version
        self.tagName = tagName
        self.name = name
        self.notes = notes
        self.pageURL = pageURL
        self.archiveURL = archiveURL
        self.checksumURL = checksumURL
        self.archiveSize = archiveSize
    }
}

public enum UpdateService {
    public static let repository = "alebastr12/iphone-ipa-installer"
    public static let expectedTeamID = "YB4B8ZSCP5"

    /// HTML-адрес последнего релиза: GitHub отвечает редиректом 302 на `/releases/tag/<tag>`
    /// без лимитов REST API (анонимный api.github.com часто упирается в 403 rate limit).
    public static func latestReleaseURL(repository: String = UpdateService.repository) -> URL {
        URL(string: "https://github.com/\(repository)/releases/latest")!
    }

    /// Разбирает последний релиз из конечного URL после редиректа `/releases/latest`
    /// (например, `https://github.com/<owner>/<repo>/releases/tag/v0.2.1`).
    public static func parseLatestRelease(finalURL: URL, repository: String = UpdateService.repository) throws -> UpdateRelease {
        let components = finalURL.pathComponents
        guard let tagIndex = components.firstIndex(of: "tag"), tagIndex + 1 < components.count else {
            throw UpdateError.invalidResponse
        }
        let tagName = components[tagIndex + 1]
        let version = tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
        guard !version.isEmpty else { throw UpdateError.invalidResponse }
        guard let archiveURL = URL(string: "https://github.com/\(repository)/releases/download/\(tagName)/IPAInstaller-\(version)-arm64.zip"),
              let checksumURL = URL(string: archiveURL.absoluteString + ".sha256") else {
            throw UpdateError.invalidResponse
        }
        return UpdateRelease(
            version: version,
            tagName: tagName,
            name: "IPA Installer \(version)",
            notes: nil,
            pageURL: finalURL,
            archiveURL: archiveURL,
            checksumURL: checksumURL,
            archiveSize: nil)
    }

    public static func parseLatestRelease(data: Data) throws -> UpdateRelease {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64?
        }
        struct Release: Decodable {
            let tag_name: String
            let name: String?
            let body: String?
            let html_url: String?
            let assets: [Asset]
            let draft: Bool?
            let prerelease: Bool?
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else {
            throw UpdateError.invalidResponse
        }
        if release.draft == true || release.prerelease == true {
            throw UpdateError.invalidResponse
        }
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard !version.isEmpty else { throw UpdateError.invalidResponse }

        guard let archive = release.assets.first(where: {
            $0.name.hasPrefix("IPAInstaller-") && $0.name.hasSuffix("-arm64.zip")
        }), let archiveURL = URL(string: archive.browser_download_url) else {
            throw UpdateError.noCompatibleAsset
        }
        let checksumAsset = release.assets.first { $0.name == archive.name + ".sha256" }
        return UpdateRelease(
            version: version,
            tagName: release.tag_name,
            name: release.name,
            notes: release.body,
            pageURL: release.html_url.flatMap(URL.init(string:)),
            archiveURL: archiveURL,
            checksumURL: checksumAsset.flatMap { URL(string: $0.browser_download_url) },
            archiveSize: archive.size)
    }

    public static func isNewer(_ latest: String, than current: String) -> Bool {
        let lhs = latest.hasPrefix("v") ? String(latest.dropFirst()) : latest
        let rhs = current.hasPrefix("v") ? String(current.dropFirst()) : current
        return Version.compare(lhs, rhs) == .orderedDescending
    }

    public static func parseChecksum(_ text: String) -> String? {
        guard let token = text.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let digest = String(token).lowercased()
        guard digest.count == 64, digest.allSatisfy({ $0.isHexDigit }) else { return nil }
        return digest
    }

    public static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func isInstallableBundlePath(_ url: URL) -> Bool {
        let standard = url.standardizedFileURL
        guard standard.pathExtension.lowercased() == "app" else { return false }
        if standard.path.contains("/AppTranslocation/") { return false }
        let parent = standard.deletingLastPathComponent().path
        return FileManager.default.isWritableFile(atPath: parent)
    }

    /// Скрипт-помощник: ждёт выхода текущего процесса, заменяет старый .app новым и открывает его.
    /// Аргументы: $1 — pid, $2 — путь установленного .app, $3 — путь нового .app.
    public static func updateHelperScript() -> String {
        """
        pid="$1"; dest="$2"; src="$3"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        rm -rf "$dest"
        mv "$src" "$dest"
        xattr -dr com.apple.quarantine "$dest" 2>/dev/null || true
        open "$dest"
        """
    }
}

/// Скачивает архив обновления с отчётом о прогрессе (0...1) через URLSessionDownloadDelegate.
public final class UpdateDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: (@Sendable (Double) -> Void)?
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var failure: Error?
    private var downloadedURL: URL?

    public init(destination: URL, onProgress: (@Sendable (Double) -> Void)? = nil) {
        self.destination = destination
        self.onProgress = onProgress
    }

    public func download(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            self.continuation = continuation
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 600
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = session
            var request = URLRequest(url: url)
            request.timeoutInterval = 60
            session.downloadTask(with: request).resume()
        }
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                           totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        onProgress?(progress)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            failure = UpdateError.invalidResponse
            return
        }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
            downloadedURL = destination
        } catch {
            failure = error
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        self.session = nil
        guard let continuation else { return }
        self.continuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else if let failure {
            continuation.resume(throwing: failure)
        } else if let downloadedURL {
            continuation.resume(returning: downloadedURL)
        } else {
            continuation.resume(throwing: UpdateError.invalidResponse)
        }
    }
}
