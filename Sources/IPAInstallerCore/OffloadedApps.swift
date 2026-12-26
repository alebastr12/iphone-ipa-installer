import Foundation

public struct OffloadedApp: Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public let version: String?
    public let isPlaceholder: Bool
    public let isDemotedApp: Bool

    public init(bundleID: String, name: String, version: String?, isPlaceholder: Bool, isDemotedApp: Bool) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.isPlaceholder = isPlaceholder
        self.isDemotedApp = isDemotedApp
    }
}

public enum OffloadedAppsError: Error, LocalizedError, Equatable {
    case helperMissing
    case failed(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .helperMissing:
            return "Не найден помощник для запроса снятых приложений (tools/device_placeholders)."
        case .failed(let message):
            return message
        case .invalidResponse:
            return "Не удалось разобрать список снятых приложений."
        }
    }
}

public enum OffloadedAppsParser {
    /// Разбирает XML plist ответа installation_proxy Lookup (ShowPlaceholders=true)
    /// и оставляет только приложения, снятые iOS (IsPlaceholder / IsDemotedApp).
    public static func parse(xmlData: Data) throws -> [OffloadedApp] {
        guard let plist = try? PropertyListSerialization.propertyList(from: xmlData, options: [], format: nil),
              let root = plist as? [String: Any] else {
            throw OffloadedAppsError.invalidResponse
        }
        var result: [String: OffloadedApp] = [:]
        for (key, value) in root {
            guard let info = value as? [String: Any] else { continue }
            let bundleID = nonEmpty(info["CFBundleIdentifier"] as? String) ?? nonEmpty(key)
            guard let bundleID else { continue }
            let isPlaceholder = boolValue(info["IsPlaceholder"])
            let isDemoted = boolValue(info["IsDemotedApp"])
            guard isPlaceholder || isDemoted else { continue }
            let name = nonEmpty(info["CFBundleDisplayName"] as? String)
                ?? nonEmpty(info["CFBundleName"] as? String)
                ?? bundleID
            let version = nonEmpty(info["CFBundleShortVersionString"] as? String)
            if result[bundleID] == nil {
                result[bundleID] = OffloadedApp(bundleID: bundleID, name: name, version: version,
                                                isPlaceholder: isPlaceholder, isDemotedApp: isDemoted)
            }
        }
        return result.values.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.bundleID < $1.bundleID
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            return s.lowercased() == "true" || s == "1"
        }
        return false
    }
}

public enum RecoverySource: Equatable, Sendable {
    case none
    case library
    case purchase
}

public struct RecoveryCandidate: Equatable, Sendable {
    public let app: OffloadedApp
    public let isRemovedFromStore: Bool
    public let source: RecoverySource
    public let libraryEntry: LibraryEntry?
    public let purchase: PurchaseItem?
    public let accountID: String?
    public let accountEmail: String?

    public init(app: OffloadedApp, isRemovedFromStore: Bool, source: RecoverySource,
                libraryEntry: LibraryEntry?, purchase: PurchaseItem?,
                accountID: String?, accountEmail: String?) {
        self.app = app
        self.isRemovedFromStore = isRemovedFromStore
        self.source = source
        self.libraryEntry = libraryEntry
        self.purchase = purchase
        self.accountID = accountID
        self.accountEmail = accountEmail
    }
}

public enum RecoveryPlanner {
    public static func normalizeName(_ name: String?) -> String {
        guard let name else { return "" }
        let replaced = name
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return replaced.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .joined(separator: " ")
    }

    public static func nameMatchScore(_ appName: String?, _ purchaseName: String?) -> Int {
        let a = normalizeName(appName)
        let b = normalizeName(purchaseName)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1000 }
        let ta = tokenize(a)
        let tb = tokenize(b)
        guard let firstA = ta.first, let firstB = tb.first else { return 0 }
        if ta.count == 1 && firstB == firstA { return 800 }
        if tb.count == 1 && firstA == firstB { return 800 }
        if ta.allSatisfy({ $0.count >= 3 && tb.contains($0) }) || tb.allSatisfy({ $0.count >= 3 && ta.contains($0) }) {
            return 600
        }
        return 0
    }

    private static func tokenize(_ normalized: String) -> [String] {
        normalized.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// storeAvailable: true — есть в App Store, false — нет, nil — неизвестно.
    public static func classify(app: OffloadedApp, accounts: [AccountPurchases],
                                 library: [String: LibraryEntry], storeAvailable: Bool?) -> RecoveryCandidate {
        var active: PurchaseItem?
        var activeAccountID: String?
        var activeAccountEmail: String?
        var hidden: PurchaseItem?
        var hiddenAccountID: String?
        var hiddenAccountEmail: String?
        var hiddenScore = 0
        let bundleID = app.bundleID

        for account in accounts {
            for purchase in account.purchases {
                guard purchase.appId > 0, purchase.appId < 1_000_000_000_000 else { continue }
                let purchaseBundle = purchase.bundleId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let sameBundle = !purchaseBundle.isEmpty && purchaseBundle.caseInsensitiveCompare(bundleID) == .orderedSame
                if purchase.hiddenFromStorefront != true {
                    if sameBundle && active == nil {
                        active = purchase
                        activeAccountID = account.accountID
                        activeAccountEmail = account.email
                    }
                } else {
                    let score = sameBundle ? 1000 : nameMatchScore(app.name, purchase.name)
                    if score >= 600 && score > hiddenScore {
                        hidden = purchase
                        hiddenAccountID = account.accountID
                        hiddenAccountEmail = account.email
                        hiddenScore = score
                    }
                }
            }
        }

        var libraryEntry = library[bundleID]
        if libraryEntry == nil {
            libraryEntry = library.values.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
        }

        if let active {
            return RecoveryCandidate(app: app, isRemovedFromStore: false,
                                     source: libraryEntry != nil ? .library : .purchase,
                                     libraryEntry: libraryEntry, purchase: active,
                                     accountID: activeAccountID, accountEmail: activeAccountEmail)
        }
        if let hidden {
            return RecoveryCandidate(app: app, isRemovedFromStore: true,
                                     source: libraryEntry != nil ? .library : .purchase,
                                     libraryEntry: libraryEntry, purchase: hidden,
                                     accountID: hiddenAccountID, accountEmail: hiddenAccountEmail)
        }
        if let libraryEntry {
            return RecoveryCandidate(app: app, isRemovedFromStore: storeAvailable != true,
                                     source: .library, libraryEntry: libraryEntry, purchase: nil,
                                     accountID: nil, accountEmail: nil)
        }
        return RecoveryCandidate(app: app, isRemovedFromStore: storeAvailable == false,
                                 source: .none, libraryEntry: nil, purchase: nil,
                                 accountID: nil, accountEmail: nil)
    }

    public static func selectRemoved(apps: [OffloadedApp], accounts: [AccountPurchases],
                                     library: [String: LibraryEntry],
                                     availability: [String: Bool]) -> [RecoveryCandidate] {
        var result: [RecoveryCandidate] = []
        for app in apps {
            let candidate = classify(app: app, accounts: accounts, library: library,
                                     storeAvailable: availability[app.bundleID])
            if candidate.isRemovedFromStore { result.append(candidate) }
        }
        return result
    }

    public static func needsStoreLookup(app: OffloadedApp, accounts: [AccountPurchases],
                                        library: [String: LibraryEntry]) -> Bool {
        guard !app.bundleID.isEmpty else { return false }
        let candidate = classify(app: app, accounts: accounts, library: library, storeAvailable: nil)
        return candidate.source == .none && !candidate.isRemovedFromStore
    }
}

public enum StoreAvailability {
    public static func parseLookupResultCount(_ data: Data) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let count = object["resultCount"] as? NSNumber else { return nil }
        return count.intValue > 0
    }

    public static func check(bundleID: String, country: String, session: URLSession = .shared) async -> Bool? {
        guard !bundleID.isEmpty,
              var components = URLComponents(string: "https://itunes.apple.com/lookup") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        do {
            let (data, _) = try await session.data(for: request)
            return parseLookupResultCount(data)
        } catch {
            return nil
        }
    }
}

public enum OffloadedAppsService {
    public static func list(device: DeviceInfo, helpersDirectory: URL) async throws -> [OffloadedApp] {
        let tools = helpersDirectory.appendingPathComponent("tools", isDirectory: true)
        let helper = tools.appendingPathComponent("device_placeholders")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw OffloadedAppsError.helperMissing
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: tools, includingPropertiesForKeys: nil)) ?? []
        guard let libimobile = files.first(where: { $0.lastPathComponent.hasPrefix("libimobiledevice-1.0") && $0.pathExtension == "dylib" }),
              let libplist = files.first(where: { $0.lastPathComponent.hasPrefix("libplist-2.0") && $0.pathExtension == "dylib" }) else {
            throw OffloadedAppsError.helperMissing
        }
        // Ответ Lookup со всеми атрибутами — несколько мегабайт XML; стандартный
        // лимит ProcessRunner (512 КБ) обрезал бы его и plist не разбирался.
        let runner = ProcessRunner(maxCapturedBytes: 32 * 1024 * 1024)
        let result: ProcessResult
        do {
            result = try await runner.run(
                executable: helper,
                arguments: [device.udid, device.transport == .network ? "1" : "0", libimobile.path, libplist.path],
                timeout: 15,
                onLine: nil)
        } catch {
            throw OffloadedAppsError.failed("Не удалось запустить запрос снятых приложений: \(error.localizedDescription)")
        }
        guard result.exitCode == 0 else {
            let raw = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            var message = raw.isEmpty ? "Не удалось получить список снятых приложений" : raw
            if raw.contains("installation_proxy") || raw.contains("открыть устройство") {
                message += " Разблокируйте iPhone и подключите кабелем или по Wi-Fi, затем нажмите «Обновить»."
            }
            throw OffloadedAppsError.failed(message)
        }
        return try OffloadedAppsParser.parse(xmlData: Data(result.stdout.utf8))
    }
}
