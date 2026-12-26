import AppKit
import Foundation
import IPAInstallerCore
import Observation

struct LogSheetContent: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

enum StoreFilter: String, CaseIterable, Hashable {
    case all
    case removedFromStore
}

enum StateFilter: String, CaseIterable, Hashable {
    case any
    case notInstalled
    case updateAvailable
    case inLibrary
    case notDownloaded
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case available(UpdateRelease)
    case downloading(Double)
    case verifying
    case installing
    case failed(String)
}

extension EngineStatus {
    var activeAccount: EngineAccount? {
        if let account { return account }
        if let activeAccountId, let match = accounts.first(where: { $0.id == activeAccountId }) { return match }
        return accounts.first(where: { $0.authenticated })
    }
}

@MainActor
@Observable
final class AppModel {
    static let selectedDeviceDefaultsKey = "selectedDeviceUDID"
    nonisolated static let accountFilterDefaultsKey = "selectedAccountID"

    enum EngineState: Equatable {
        case starting
        case ready
        case failed(String)
    }

    var engineState: EngineState = .starting
    var status: EngineStatus?
    var device: DeviceInfo?
    var devices: [DeviceInfo] = []
    var updateState: UpdateState = .idle
    var deviceToolsVersion: String?
    var installedVersions: [String: String] = [:]
    var purchasesByAccount: [String: [PurchaseItem]] = [:]
    var accountFilter: String?
    var library: [String: LibraryEntry] = [:]
    var rows: [AppRow] = []
    var selectedIDs: Set<String> = []
    var searchText = ""
    var storeFilter: StoreFilter = .all
    var stateFilter: StateFilter = .any
    var searchFocusRequest = 0
    var pendingDeleteRow: AppRow?
    var isRefreshingPurchases = false
    var lastPurchasesRefresh: Date?
    var jobPhases: [String: JobPhase] = [:]
    var queueSummary: QueueSummary?
    var isQueueRunning = false
    var progressTotal = 0
    var progressIndex = 0
    var progressName = ""
    var progressStage = ""
    var isSignInPresented = false
    var signInEmail = ""
    var signInPassword = ""
    var signInCode = ""
    var signInNeedsCode = false
    var signInAttemptID: String?
    var signInError: String?
    var signInInProgress = false
    var bannerMessage: String?
    var bannerIsError = false
    var showAbout = false
    var logSheet: LogSheetContent?
    var lastErrors: [String] = []
    var iconsRevision = 0
    var offloadedApps: [OffloadedApp] = []
    var recoveryCandidates: [RecoveryCandidate] = []
    var recoverySelectedIDs: Set<String> = []
    var offloadedError: String?
    var isRefreshingOffloaded = false

    let helpersDirectory: URL
    let appSupportDirectory: URL

    @ObservationIgnored private var server: EngineServer?
    @ObservationIgnored private var engine: (any EngineClientProtocol)?
    @ObservationIgnored private var deviceService: (any DeviceServiceProtocol)?
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var queueTask: Task<Void, Never>?
    @ObservationIgnored private var queueRowIDs: [String] = []
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var statusRetryTask: Task<Void, Never>?
    @ObservationIgnored private var iconsTask: Task<Void, Never>?
    @ObservationIgnored private var iconAttempted = Set<String>()
    @ObservationIgnored private var storeAvailability: [String: Bool] = [:]
    @ObservationIgnored private var storeLookupAttempted = Set<String>()
    @ObservationIgnored private var offloadedRefreshQueued = false
    @ObservationIgnored private var didStart = false
    @ObservationIgnored private var terminationObserverRegistered = false

    init() {
        helpersDirectory = AppModel.resolveHelpersDirectory()
        appSupportDirectory = AppModel.resolveAppSupportDirectory()
    }

    nonisolated static func resolveHelpersDirectory() -> URL {
        if let env = ProcessInfo.processInfo.environment["IPA_INSTALLER_HELPERS"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
    }

    nonisolated static func resolveAppSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("IPA Installer", isDirectory: true)
    }

    var signedInAccounts: [EngineAccount] {
        guard let status else { return [] }
        let authenticated = status.accounts.filter { $0.authenticated }
        if !authenticated.isEmpty { return authenticated }
        if let account = status.account, account.authenticated { return [account] }
        if let account = status.activeAccount, status.authenticated { return [account] }
        return []
    }

    var hasMultipleAccounts: Bool {
        signedInAccounts.count > 1
    }

    /// «iPhone» или «iPad» для выбранного устройства — для текстов состояния строк.
    var deviceLabel: String {
        guard let device else { return "iPhone" }
        let haystack = ((device.productType ?? "") + " " + device.name).lowercased()
        return haystack.contains("ipad") ? "iPad" : "iPhone"
    }

    var isSignedIn: Bool {
        !signedInAccounts.isEmpty
    }

    var iconsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Library/Icons", isDirectory: true)
    }

    var visibleRows: [AppRow] {
        var result = rows
        if let accountFilter {
            result = result.filter { $0.accountID == accountFilter }
        }
        switch storeFilter {
        case .all:
            // По умолчанию не показываем покупки, скрытые из витрины App Store:
            // у большинства из них нет bundle ID/версии, и они засоряют список.
            result = result.filter { $0.purchase?.hiddenFromStorefront != true }
        case .removedFromStore:
            result = result.filter(\.isRemovedFromStore)
        }
        switch stateFilter {
        case .any:
            break
        case .notInstalled:
            result = result.filter { $0.installedVersion == nil }
        case .updateAvailable:
            result = result.filter { row in
                if case .updateAvailable = row.state { return true }
                return false
            }
        case .inLibrary:
            result = result.filter { row in
                if case .inLibrary = row.state { return true }
                return false
            }
        case .notDownloaded:
            result = result.filter { row in
                if case .notDownloaded = row.state { return true }
                return false
            }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return result }
        return result.filter { row in
            row.name.localizedCaseInsensitiveContains(query)
                || (row.bundleID?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var canInstallSelected: Bool {
        !selectedIDs.isEmpty && device != nil && !isQueueRunning
    }

    var installButtonTitle: String {
        Strings.installSelected(selectedIDs.count)
    }

    var queueProgressText: String {
        let stage = progressStage.isEmpty ? "" : " — \(progressStage)"
        return "Идёт установка: \(progressIndex) из \(progressTotal) · \(progressName)\(stage)"
    }

    var queueFailureMessages: [String] {
        rows.compactMap { row in
            guard case .failed(let message, _)? = jobPhases[row.id] else { return nil }
            return "\(row.name): \(message)"
        }
    }

    var isDownloadingUpdate: Bool {
        switch updateState {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    var updateStatusText: String? {
        switch updateState {
        case .idle:
            return nil
        case .checking:
            return Strings.updateChecking
        case .upToDate:
            return Strings.updateUpToDate(Strings.appVersion)
        case .available(let release):
            return Strings.updateAvailable(release.version)
        case .downloading(let progress):
            return Strings.updateDownloading(Int((progress * 100).rounded()))
        case .verifying:
            return Strings.updateVerifying
        case .installing:
            return Strings.updateInstalling
        case .failed(let message):
            return message
        }
    }

    var diagnosticsText: String {
        let unicornRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/ipatool/unicorn", isDirectory: true)
        return Diagnostics.text(
            appVersion: Strings.appVersion,
            engineVersion: status?.version,
            helpersDirectory: helpersDirectory,
            device: device,
            installedCount: device == nil ? nil : installedVersions.count,
            lastErrors: lastErrors,
            deviceToolsVersion: deviceToolsVersion,
            unicornCache: Diagnostics.unicornCacheSummary(root: unicornRoot),
            accountsCount: signedInAccounts.count)
    }

    private var metaFileURL: URL {
        appSupportDirectory.appendingPathComponent("meta.json")
    }

    // MARK: - Lifecycle

    func start() async {
        if didStart { return }
        didStart = true
        server?.stop()
        engineState = .starting

        let store = LibraryStore(root: appSupportDirectory)
        self.store = store
        await store.cleanDownloads()
        deviceService = DeviceService(runner: ProcessRunner(), toolsDirectory: helpersDirectory.appendingPathComponent("tools", isDirectory: true))

        do {
            let server = EngineServer(helpersDirectory: helpersDirectory)
            self.server = server
            let baseURL = try await server.start()
            engine = EngineClient(baseURL: baseURL)
            engineState = .ready
            registerTerminationObserver()
            Notifier.requestAuthorizationIfNeeded()
            await loadDeviceToolsVersion()
            await refreshAll(initial: true)
            startDevicePolling()
            Task { [weak self] in
                await self?.checkForUpdates(silent: true)
            }
        } catch {
            engineState = .failed(error.localizedDescription)
            didStart = false
        }
    }

    func retryStart() {
        didStart = false
        Task { await start() }
    }

    func shutdown() {
        queueTask?.cancel()
        pollingTask?.cancel()
        iconsTask?.cancel()
        server?.stop()
        server = nil
    }

    private func registerTerminationObserver() {
        guard !terminationObserverRegistered else { return }
        terminationObserverRegistered = true
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shutdown()
            }
        }
    }

    // MARK: - Refresh

    func refreshAll(initial: Bool) async {
        guard let engine, let store else { return }
        do {
            status = try await engine.status()
        } catch is CancellationError {
            return
        } catch {
            // Сервер движка уже отвечает (проверено по `/`), а `/api/status` может
            // подвиснуть на чтении Keychain/обновлении токена. Не валим экран движка:
            // покажем баннер и повторим запрос статуса в фоне.
            let message = "Не удалось получить данные аккаунта: \(error.localizedDescription)"
            bannerMessage = message
            bannerIsError = true
            recordError(message)
        }
        library = (try? await store.load()) ?? [:]

        if initial,
           let result = await ImazingImporter.importIfNeeded(
               imazingLibrary: ImazingImporter.defaultImazingLibrary, store: store, metaFile: metaFileURL) {
            if result.failed == 0 {
                if result.imported > 0 {
                    bannerMessage = Strings.importedFromImazing(result.imported)
                    bannerIsError = false
                }
            } else if result.imported > 0 {
                bannerMessage = Strings.importedPartial(result.imported, failed: result.failed)
                bannerIsError = true
                recordError(bannerMessage ?? "")
            } else {
                bannerMessage = Strings.importFailed(result.failed)
                bannerIsError = true
                recordError(bannerMessage ?? "")
            }
            if result.imported > 0 {
                library = (try? await store.load()) ?? [:]
            }
        }

        await refreshDevices()
        await refreshInstalled()
        if isSignedIn {
            await refreshPurchases(refresh: false)
        }
        rebuildRows()
        scheduleOffloadedRefresh()
    }

    func refreshDevices() async {
        guard let engine else { return }
        let devices: [DeviceInfo]
        do {
            devices = try await engine.devices()
        } catch {
            noteEngineFailure(error)
            return
        }
        self.devices = devices
        let previousUDID = device?.udid
        let previousTransport = device?.transport
        let savedUDID = UserDefaults.standard.string(forKey: Self.selectedDeviceDefaultsKey)
        let chosen: DeviceInfo?
        if let previousUDID, let same = devices.first(where: { $0.udid == previousUDID }) {
            chosen = same
        } else if let savedUDID, let saved = devices.first(where: { $0.udid == savedUDID }) {
            chosen = saved
        } else {
            chosen = devices.first(where: { $0.usb == true }) ?? devices.first
        }
        device = chosen
        if let chosen {
            UserDefaults.standard.set(chosen.udid, forKey: Self.selectedDeviceDefaultsKey)
        }
        if chosen?.udid != previousUDID || chosen?.transport != previousTransport {
            await refreshInstalled()
            rebuildRows()
            scheduleOffloadedRefresh()
        }
    }

    func setAccountFilter(_ id: String?) {
        accountFilter = id
        Self.persistAccountFilter(id)
    }

    private nonisolated static func persistAccountFilter(_ id: String?) {
        if let id {
            UserDefaults.standard.set(id, forKey: accountFilterDefaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: accountFilterDefaultsKey)
        }
    }

    func selectDevice(_ info: DeviceInfo) async {
        guard !isQueueRunning, device?.udid != info.udid else { return }
        device = info
        UserDefaults.standard.set(info.udid, forKey: Self.selectedDeviceDefaultsKey)
        await refreshInstalled()
        rebuildRows()
        scheduleOffloadedRefresh()
    }

    private func loadDeviceToolsVersion() async {
        let tool = helpersDirectory.appendingPathComponent("tools/ideviceinstaller")
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { return }
        guard let result = try? await ProcessRunner().run(executable: tool, arguments: ["--version"], timeout: 5, onLine: nil),
              result.exitCode == 0 else { return }
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = text.split(whereSeparator: \.isNewline).first {
            deviceToolsVersion = String(first)
        }
    }

    func refreshInstalled() async {
        guard let deviceService, let device else {
            installedVersions = [:]
            rebuildRows()
            return
        }
        do {
            let apps = try await deviceService.installedApps(udid: device.udid, transport: device.transport)
            var map: [String: String] = [:]
            for app in apps where map[app.bundleID] == nil {
                map[app.bundleID] = app.version
            }
            installedVersions = map
        } catch {
            recordError(error.localizedDescription)
        }
        rebuildRows()
    }

    func refreshPurchases(refresh: Bool) async {
        guard let engine else {
            purchasesByAccount = [:]
            rebuildRows()
            return
        }
        let accounts = signedInAccounts
        guard !accounts.isEmpty else {
            purchasesByAccount = [:]
            rebuildRows()
            return
        }
        isRefreshingPurchases = true
        defer { isRefreshingPurchases = false }
        var newMap: [String: [PurchaseItem]] = [:]
        var firstError: String?
        var latestFetched: Date?
        for account in accounts {
            do {
                let response = try await engine.purchases(accountId: account.id, refresh: refresh)
                newMap[account.id] = response.items
                if let fetchedAt = response.fetchedAt {
                    let date = Date(timeIntervalSince1970: fetchedAt)
                    latestFetched = max(latestFetched ?? date, date)
                }
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
                if let existing = purchasesByAccount[account.id] {
                    newMap[account.id] = existing
                }
            }
        }
        purchasesByAccount = newMap
        if let fetched = latestFetched {
            lastPurchasesRefresh = fetched
        }
        if let firstError {
            let message = ErrorText.purchasesMessage(for: firstError)
            bannerMessage = message
            bannerIsError = true
            recordError(message)
        } else if bannerIsError {
            bannerMessage = nil
            bannerIsError = false
        }
        rebuildRows()
        // Покупки могли загрузиться уже после первого запроса списка снятых приложений —
        // пересчитываем сопоставление с актуальной историей покупок.
        scheduleOffloadedRefresh()
    }

    /// Реакция на потерю связи с движком в рантайме: показываем экран ошибки с кнопкой
    /// «Повторить» (перезапуск движка), а не маскируем под «iPhone не подключён».
    func noteEngineFailure(_ error: Error) {
        if error is CancellationError { return }
        guard case .ready = engineState else { return }
        let details = error.localizedDescription
        engineState = .failed(details.isEmpty ? Strings.engineNotResponding : "\(Strings.engineNotResponding)\n\(details)")
    }

    func rebuildRows() {
        let accounts = signedInAccounts.map { account in
            AccountPurchases(accountID: account.id, email: account.email,
                             purchases: purchasesByAccount[account.id] ?? [])
        }
        let built = RowBuilder.build(accounts: accounts, library: library, installed: installedVersions, isSignedIn: isSignedIn)
        rows = built
        selectedIDs.formIntersection(Set(built.map(\.id)))
        if hasMultipleAccounts {
            if let filter = accountFilter, !signedInAccounts.contains(where: { $0.id == filter }) {
                setAccountFilter(nil)
            }
            if accountFilter == nil, let saved = UserDefaults.standard.string(forKey: Self.accountFilterDefaultsKey) {
                if signedInAccounts.contains(where: { $0.id == saved }) {
                    accountFilter = saved
                } else {
                    Self.persistAccountFilter(nil)
                }
            }
        } else {
            if accountFilter != nil { accountFilter = nil }
            if UserDefaults.standard.string(forKey: Self.accountFilterDefaultsKey) != nil {
                Self.persistAccountFilter(nil)
            }
        }
        scheduleIconFetchIfNeeded()
    }

    func recordError(_ message: String) {
        guard !message.isEmpty, !lastErrors.contains(message) else { return }
        lastErrors.append(message)
        if lastErrors.count > 20 {
            lastErrors.removeFirst(lastErrors.count - 20)
        }
    }

    // MARK: - Selection

    func toggleSelection(_ row: AppRow) {
        guard !isQueueRunning else { return }
        if selectedIDs.contains(row.id) {
            selectedIDs.remove(row.id)
        } else {
            selectedIDs.insert(row.id)
        }
    }

    func selectAllVisible() {
        guard !isQueueRunning else { return }
        selectedIDs.formUnion(visibleRows.map(\.id))
    }

    func clearSelection() {
        guard !isQueueRunning else { return }
        selectedIDs.subtract(visibleRows.map(\.id))
    }

    /// Отмечает все видимые приложения, которых нет на подключённом iPhone.
    func selectVisibleNotInstalled() {
        guard !isQueueRunning else { return }
        selectedIDs.formUnion(visibleRows.filter { $0.installedVersion == nil }.map(\.id))
    }

    func requestSearchFocus() {
        searchFocusRequest &+= 1
    }

    // MARK: - External IPA & library management

    func importExternalIPAs(_ urls: [URL]) async {
        guard let store else { return }
        let ipaURLs = urls.filter { $0.pathExtension.lowercased() == "ipa" }
        guard !ipaURLs.isEmpty else { return }
        var imported = 0
        var failed = 0
        for url in ipaURLs {
            do {
                let metadata = try await IPAMetadataReader.read(ipaURL: url)
                let iconData = await IconLoader.iconData(forBundleID: metadata.bundleID)
                _ = try await store.importIPA(source: url, metadata: metadata, appID: metadata.appID, accountID: nil,
                                              dsid: nil, sinfFiles: [], metadataFile: nil, iconData: iconData,
                                              sourceKind: "drop")
                imported += 1
            } catch {
                failed += 1
                recordError("Не удалось добавить \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        library = (try? await store.load()) ?? library
        rebuildRows()
        if failed == 0 {
            bannerMessage = Strings.importedDropped(imported)
            bannerIsError = false
        } else if imported > 0 {
            bannerMessage = Strings.importedDroppedPartial(imported, failed: failed)
            bannerIsError = true
        } else {
            bannerMessage = Strings.importedDroppedFailed(failed)
            bannerIsError = true
        }
    }

    func revealInFinder(_ row: AppRow) {
        guard let store, let entry = row.library else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.ipaURL(for: entry)])
    }

    func requestDeleteLibraryIPA(_ row: AppRow) {
        guard !isQueueRunning, row.library != nil else { return }
        pendingDeleteRow = row
    }

    func confirmDeleteLibraryIPA() async {
        guard let store, let row = pendingDeleteRow, let entry = row.library else {
            pendingDeleteRow = nil
            return
        }
        pendingDeleteRow = nil
        do {
            try await store.removeEntry(bundleID: entry.bundleID)
            library = (try? await store.load()) ?? library
            rebuildRows()
            bannerMessage = Strings.deletedFromLibrary(row.name)
            bannerIsError = false
        } catch {
            bannerMessage = "Не удалось удалить IPA: \(error.localizedDescription)"
            bannerIsError = true
        }
    }

    // MARK: - Sign in

    func presentSignIn() {
        signInEmail = ""
        signInPassword = ""
        signInCode = ""
        signInError = nil
        signInNeedsCode = false
        signInAttemptID = nil
        signInInProgress = false
        isSignInPresented = true
    }

    func dismissSignIn() {
        isSignInPresented = false
        signInPassword = ""
        signInCode = ""
        signInError = nil
        signInNeedsCode = false
        signInAttemptID = nil
    }

    func beginSignIn() async {
        guard !signInInProgress else { return }
        let email = signInEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = signInPassword
        // Пароль живёт в модели только до попытки входа (требование спецификации).
        signInPassword = ""
        guard let engine else {
            signInError = Strings.signInEngineNotReady
            return
        }
        guard !email.isEmpty, !password.isEmpty else {
            signInError = Strings.signInEmptyFields
            return
        }
        signInInProgress = true
        signInError = nil
        defer { signInInProgress = false }
        do {
            let response = try await engine.login(email: email, password: password, authCode: nil, loginAttemptId: nil)
            await handleLoginResponse(response)
        } catch {
            signInError = ErrorText.loginMessage(for: error.localizedDescription)
        }
    }

    func submitSignInCode() async {
        guard let engine, !signInInProgress else { return }
        let code = signInCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            signInError = Strings.signInCodeEmpty
            return
        }
        signInInProgress = true
        signInError = nil
        defer { signInInProgress = false }
        do {
            let response = try await engine.login(email: "", password: "", authCode: code, loginAttemptId: signInAttemptID)
            await handleLoginResponse(response)
        } catch {
            signInError = ErrorText.loginMessage(for: error.localizedDescription)
        }
    }

    private func handleLoginResponse(_ response: LoginResponse) async {
        if response.success {
            signInPassword = ""
            signInCode = ""
            isSignInPresented = false
            signInNeedsCode = false
            signInAttemptID = nil
            signInError = nil
            if let engine { status = try? await engine.status() }
            await refreshPurchases(refresh: false)
            return
        }
        if response.authCodeRequired == true {
            signInNeedsCode = true
            signInAttemptID = response.loginAttemptId
            signInCode = ""
            signInError = nil
            return
        }
        signInError = ErrorText.loginMessage(for: response.message ?? "")
    }

    func signOut(accountID: String) async {
        guard let engine else { return }
        do {
            try await engine.revoke(accountId: accountID)
            status = try? await engine.status()
            purchasesByAccount.removeValue(forKey: accountID)
            if accountFilter == accountID { setAccountFilter(nil) }
            if signedInAccounts.isEmpty {
                lastPurchasesRefresh = nil
            }
            rebuildRows()
        } catch {
            let message = ErrorText.logoutMessage(for: error.localizedDescription)
            bannerMessage = message
            bannerIsError = true
            recordError(message)
        }
    }

    // MARK: - Updates

    func checkForUpdates(silent: Bool) async {
        if isDownloadingUpdate { return }
        if !silent { updateState = .checking }
        do {
            var request = URLRequest(url: UpdateService.latestReleaseURL())
            request.timeoutInterval = 15
            request.setValue("IPAInstaller/\(Strings.appVersion)", forHTTPHeaderField: "User-Agent")
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw UpdateError.invalidResponse
            }
            guard http.statusCode == 200, let finalURL = http.url else {
                throw UpdateError.httpStatus(http.statusCode)
            }
            let release = try UpdateService.parseLatestRelease(finalURL: finalURL)
            if UpdateService.isNewer(release.version, than: Strings.appVersion) {
                updateState = .available(release)
            } else if silent {
                updateState = .idle
            } else {
                updateState = .upToDate
            }
        } catch {
            if silent {
                updateState = .idle
            } else {
                updateState = .failed("Не удалось проверить обновления: \(error.localizedDescription)")
            }
        }
    }

    func installUpdate(_ release: UpdateRelease) async {
        guard !isQueueRunning else {
            bannerMessage = Strings.updateBusyWithQueue
            bannerIsError = true
            return
        }
        let destination = Bundle.main.bundleURL.standardizedFileURL
        guard UpdateService.isInstallableBundlePath(destination) else {
            updateState = .failed(UpdateError.unsafeInstallLocation.errorDescription ?? "")
            return
        }
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAInstallerUpdate-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            let archiveURL = workDir.appendingPathComponent("update.zip")
            updateState = .downloading(0)
            let downloader = UpdateDownloader(destination: archiveURL) { [weak self] progress in
                let modelRef = self
                Task { @MainActor in
                    modelRef?.applyUpdateProgress(progress)
                }
            }
            _ = try await downloader.download(from: release.archiveURL)

            updateState = .verifying
            guard let checksumURL = release.checksumURL else { throw UpdateError.checksumUnavailable }
            var checksumRequest = URLRequest(url: checksumURL)
            checksumRequest.timeoutInterval = 15
            let (checksumData, _) = try await URLSession.shared.data(for: checksumRequest)
            guard let expected = UpdateService.parseChecksum(String(decoding: checksumData, as: UTF8.self)) else {
                throw UpdateError.checksumUnavailable
            }
            let zipURL = archiveURL
            let actual = try await Task.detached { try UpdateService.sha256Hex(of: zipURL) }.value
            guard actual.lowercased() == expected.lowercased() else { throw UpdateError.checksumMismatch }

            let extractDir = workDir.appendingPathComponent("extract", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let ditto = try await ProcessRunner().run(
                executable: URL(fileURLWithPath: "/usr/bin/ditto"),
                arguments: ["-x", "-k", archiveURL.path, extractDir.path], timeout: 120, onLine: nil)
            guard ditto.exitCode == 0 else { throw UpdateError.invalidResponse }
            let newApp = extractDir.appendingPathComponent("IPA Installer.app")
            guard FileManager.default.fileExists(atPath: newApp.path) else { throw UpdateError.invalidResponse }

            let verify = try await ProcessRunner().run(
                executable: URL(fileURLWithPath: "/usr/bin/codesign"),
                arguments: ["--verify", "--deep", "--strict", newApp.path], timeout: 60, onLine: nil)
            guard verify.exitCode == 0 else {
                throw UpdateError.invalidSignature("codesign --verify завершился с ошибкой")
            }
            let signature = try await ProcessRunner().run(
                executable: URL(fileURLWithPath: "/usr/bin/codesign"),
                arguments: ["-dv", "--verbose=4", newApp.path], timeout: 30, onLine: nil)
            let signatureText = signature.stdout + "\n" + signature.stderr
            guard signatureText.contains("TeamIdentifier=\(UpdateService.expectedTeamID)"),
                  signatureText.contains("Authority=Developer ID Application") else {
                throw UpdateError.invalidSignature("неожиданный сертификат подписи")
            }

            updateState = .installing
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = ["-c", UpdateService.updateHelperScript(), "ipa-installer-updater",
                                String(ProcessInfo.processInfo.processIdentifier), destination.path, newApp.path]
            helper.standardInput = FileHandle.nullDevice
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            try helper.run()
            NSApplication.shared.terminate(nil)
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            updateState = .failed("Не удалось установить обновление: \(error.localizedDescription)")
        }
    }

    private func applyUpdateProgress(_ progress: Double) {
        guard case .downloading = updateState else { return }
        updateState = .downloading(min(max(progress, 0), 1))
    }

    func openThirdPartyNotices() {
        if let url = Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "md") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Queue

    func installSelected() {
        guard !isQueueRunning else { return }
        let selected = rows.filter { selectedIDs.contains($0.id) }
        startQueue(rows: selected)
    }

    func installSingle(_ row: AppRow) {
        guard !isQueueRunning, device != nil else { return }
        startQueue(rows: [row])
    }

    var failedRowIDs: [String] {
        rows.compactMap { row in
            if case .failed? = jobPhases[row.id] { return row.id }
            return nil
        }
    }

    var canRetryFailed: Bool {
        !isQueueRunning && device != nil && !failedRowIDs.isEmpty
    }

    func retryFailed() {
        guard canRetryFailed else { return }
        let ids = Set(failedRowIDs)
        let failedRows = rows.filter { ids.contains($0.id) }
        guard !failedRows.isEmpty else { return }
        startQueue(rows: failedRows)
    }

    private func startQueue(rows selected: [AppRow]) {
        guard !isQueueRunning, let engine, let deviceService, let store, let device, !selected.isEmpty else { return }
        let activeAccountID = status?.activeAccount?.id ?? ""
        var requests: [InstallRequest] = []
        for row in selected {
            let accountID = row.accountID ?? activeAccountID
            if row.library == nil && accountID.isEmpty {
                bannerMessage = Strings.signInRequiredForDownload
                bannerIsError = true
                return
            }
            requests.append(InstallRequest(row: row, accountID: accountID, deviceUDID: device.udid, transport: device.transport))
        }

        isQueueRunning = true
        queueSummary = nil
        jobPhases = [:]
        bannerMessage = nil
        bannerIsError = false
        queueRowIDs = selected.map(\.id)
        progressTotal = requests.count
        progressIndex = 0
        progressName = selected.first?.name ?? ""
        progressStage = ""
        selectedIDs = []

        let coordinator = InstallCoordinator(engine: engine, device: deviceService, library: store)
        queueTask = Task { [weak self] in
            let modelRef = self
            let summary = await coordinator.run(requests: requests) { update in
                Task { @MainActor in
                    modelRef?.apply(update)
                }
            }
            await modelRef?.finishQueue(summary)
        }
    }

    func cancelQueue() {
        queueTask?.cancel()
    }

    func apply(_ update: JobUpdate) {
        // Поздние колбэки отменённой/завершённой задачи не должны перетирать итоговый
        // статус строки и события уже завершившейся очереди.
        guard isQueueRunning else { return }
        if let existing = jobPhases[update.rowID] {
            switch existing {
            case .cancelled, .done, .failed:
                return
            default:
                break
            }
        }
        jobPhases[update.rowID] = update.phase
        if let position = queueRowIDs.firstIndex(of: update.rowID) {
            progressIndex = position + 1
            if let row = rows.first(where: { $0.id == update.rowID }) {
                progressName = row.name
            }
        }
        progressStage = Strings.stageShort(update.phase)
        NSApplication.shared.dockTile.badgeLabel = "\(progressIndex)/\(progressTotal)"
        if case .failed(let message, _) = update.phase {
            recordError(message)
        }
    }

    private func finishQueue(_ summary: QueueSummary) async {
        isQueueRunning = false
        queueSummary = summary
        queueTask = nil
        NSApplication.shared.dockTile.badgeLabel = nil
        if summary.installed > 0 || summary.failed > 0 {
            Notifier.notifyQueueFinished(summary)
        }
        if let store {
            library = (try? await store.load()) ?? library
        }
        await refreshInstalled()
        rebuildRows()
        scheduleOffloadedRefresh()
    }

    // MARK: - Library refresh (download latest App Store version into library)

    func canRefreshLibrary(_ row: AppRow) -> Bool {
        guard !isQueueRunning, row.libraryIsOutdated else { return false }
        let accountID = row.accountID ?? status?.activeAccount?.id ?? ""
        return !accountID.isEmpty
    }

    func refreshLibraryIPA(for row: AppRow) async {
        guard !isQueueRunning, let engine, let deviceService, let store,
              row.libraryIsOutdated, let accountID = row.accountID ?? status?.activeAccount?.id,
              !accountID.isEmpty else { return }
        isQueueRunning = true
        queueSummary = nil
        jobPhases = [:]
        bannerMessage = nil
        bannerIsError = false
        queueRowIDs = [row.id]
        progressTotal = 1
        progressIndex = 1
        progressName = row.name
        progressStage = ""
        let coordinator = InstallCoordinator(engine: engine, device: deviceService, library: store)
        queueTask = Task { [weak self] in
            let modelRef = self
            let summary = await coordinator.refreshLibrary(.init(row: row, accountID: accountID)) { update in
                Task { @MainActor in
                    modelRef?.apply(update)
                }
            }
            await modelRef?.finishLibraryRefresh(summary, row: row)
        }
    }

    private func finishLibraryRefresh(_ summary: QueueSummary, row: AppRow) async {
        isQueueRunning = false
        queueTask = nil
        queueRowIDs = []
        NSApplication.shared.dockTile.badgeLabel = nil
        if let store {
            library = (try? await store.load()) ?? library
        }
        rebuildRows()
        if summary.installed > 0 {
            let version = row.bundleID.flatMap { library[$0]?.version } ?? ""
            bannerMessage = Strings.libraryRefreshed(row.name, version: version)
            bannerIsError = false
        } else if summary.cancelled > 0 {
            bannerMessage = Strings.libraryRefreshCancelled
            bannerIsError = false
        }
    }

    func showLog(for row: AppRow) {
        guard case .failed(_, let log)? = jobPhases[row.id], !log.isEmpty else { return }
        logSheet = LogSheetContent(title: Strings.logTitlePrefix + row.name, text: log)
    }

    // MARK: - Device polling

    private func startDevicePolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { return }
                await self.refreshDevices()
                self.scheduleStatusRetryIfNeeded()
            }
        }
    }

    /// Если при старте `/api/status` не ответил вовремя, повторяем запрос в фоне,
    /// не блокируя опрос устройств.
    private func scheduleStatusRetryIfNeeded() {
        guard status == nil, statusRetryTask == nil, let engine else { return }
        statusRetryTask = Task { [weak self] in
            guard let self else { return }
            let fresh = try? await engine.status()
            self.statusRetryTask = nil
            guard let fresh else { return }
            self.status = fresh
            if self.isSignedIn {
                await self.refreshPurchases(refresh: false)
            } else {
                self.rebuildRows()
            }
            if self.bannerIsError, self.bannerMessage?.hasPrefix("Не удалось получить данные аккаунта") == true {
                self.bannerMessage = nil
                self.bannerIsError = false
            }
        }
    }

    // MARK: - Recovery of offloaded apps

    private func scheduleOffloadedRefresh() {
        Task { [weak self] in
            await self?.refreshOffloadedApps()
        }
    }

    func refreshOffloadedApps(clearLookupCache: Bool = false) async {
        if clearLookupCache { storeLookupAttempted.removeAll() }
        guard let device else {
            offloadedApps = []
            recoveryCandidates = []
            offloadedError = nil
            return
        }
        if isRefreshingOffloaded {
            offloadedRefreshQueued = true
            return
        }
        isRefreshingOffloaded = true
        defer {
            isRefreshingOffloaded = false
            if offloadedRefreshQueued {
                offloadedRefreshQueued = false
                scheduleOffloadedRefresh()
            }
        }
        do {
            let apps = try await OffloadedAppsService.list(device: device, helpersDirectory: helpersDirectory)
            guard self.device?.udid == device.udid else { return }
            offloadedApps = apps
            offloadedError = nil
            await rebuildRecoveryCandidates()
        } catch {
            guard self.device?.udid == device.udid else { return }
            offloadedApps = []
            recoveryCandidates = []
            offloadedError = error.localizedDescription
            recordError(error.localizedDescription)
        }
    }

    private func rebuildRecoveryCandidates() async {
        let accounts = signedInAccounts.map { account in
            AccountPurchases(accountID: account.id, email: account.email,
                             purchases: purchasesByAccount[account.id] ?? [])
        }
        let region = Locale.current.region?.identifier.lowercased() ?? "us"
        var pending: [String] = []
        for app in offloadedApps {
            guard RecoveryPlanner.needsStoreLookup(app: app, accounts: accounts, library: library) else { continue }
            if storeLookupAttempted.contains(app.bundleID) || storeAvailability[app.bundleID] != nil { continue }
            if !pending.contains(app.bundleID) { pending.append(app.bundleID) }
        }
        for bundleID in pending {
            let available = await StoreAvailability.check(bundleID: bundleID, country: region)
            storeLookupAttempted.insert(bundleID)
            if let available { storeAvailability[bundleID] = available }
            if Task.isCancelled { return }
        }
        recoveryCandidates = RecoveryPlanner.selectRemoved(apps: offloadedApps, accounts: accounts,
                                                           library: library, availability: storeAvailability)
        recoverySelectedIDs.formIntersection(Set(recoveryCandidates.map(\.app.bundleID)))
        scheduleIconFetchIfNeeded()
    }

    func isRecoverySelected(_ candidate: RecoveryCandidate) -> Bool {
        recoverySelectedIDs.contains(candidate.app.bundleID)
    }

    var recoverySelectedRecoverableCount: Int {
        recoveryCandidates.filter { recoverySelectedIDs.contains($0.app.bundleID) && $0.source != .none }.count
    }

    func toggleRecoverySelection(_ candidate: RecoveryCandidate) {
        guard !isQueueRunning, candidate.source != .none else { return }
        if recoverySelectedIDs.contains(candidate.app.bundleID) {
            recoverySelectedIDs.remove(candidate.app.bundleID)
        } else {
            recoverySelectedIDs.insert(candidate.app.bundleID)
        }
    }

    func selectAllRecovery() {
        guard !isQueueRunning else { return }
        recoverySelectedIDs = Set(recoveryCandidates.filter { $0.source != .none }.map(\.app.bundleID))
    }

    func clearRecoverySelection() {
        guard !isQueueRunning else { return }
        recoverySelectedIDs.removeAll()
    }

    func recoverCandidate(_ candidate: RecoveryCandidate) {
        guard !isQueueRunning, device != nil else { return }
        guard let row = recoveryRow(for: candidate) else { return }
        startQueue(rows: [row])
    }

    /// Импортирует выбранный пользователем IPA в библиотеку (только если bundle ID
    /// совпадает со снятым приложением) и запускает восстановление.
    func importRecoveryIPA(candidate: RecoveryCandidate, from url: URL) async -> String? {
        guard let store else { return "Хранилище библиотеки ещё не готово." }
        do {
            let metadata = try await IPAMetadataReader.read(ipaURL: url)
            guard metadata.bundleID.caseInsensitiveCompare(candidate.app.bundleID) == .orderedSame else {
                return "Выбранный IPA относится к другому приложению (\(metadata.bundleID)), а для «\(candidate.app.name)» нужен \(candidate.app.bundleID)."
            }
            _ = try await store.importIPA(source: url, metadata: metadata,
                                          appID: metadata.appID ?? candidate.purchase?.appId,
                                          accountID: candidate.accountID, dsid: nil, sinfFiles: [],
                                          metadataFile: nil, iconData: nil, sourceKind: "external")
            library = (try? await store.load()) ?? library
            rebuildRows()
            await rebuildRecoveryCandidates()
            if let updated = recoveryCandidates.first(where: {
                $0.app.bundleID.caseInsensitiveCompare(candidate.app.bundleID) == .orderedSame
            }), let row = recoveryRow(for: updated), !isQueueRunning, device != nil {
                startQueue(rows: [row])
            } else {
                bannerMessage = "IPA «\(candidate.app.name)» добавлен в библиотеку."
                bannerIsError = false
            }
            return nil
        } catch {
            return "Не удалось добавить IPA в библиотеку: \(error.localizedDescription)"
        }
    }

    func recoverSelectedCandidates() {
        guard !isQueueRunning, device != nil else { return }
        let rows = recoveryCandidates
            .filter { recoverySelectedIDs.contains($0.app.bundleID) && $0.source != .none }
            .compactMap { recoveryRow(for: $0) }
        guard !rows.isEmpty else { return }
        startQueue(rows: rows)
    }

    private func recoveryRow(for candidate: RecoveryCandidate) -> AppRow? {
        if candidate.source == .library, let entry = candidate.libraryEntry {
            return AppRow(id: "recover:\(entry.bundleID)",
                          appId: entry.appID ?? candidate.purchase?.appId,
                          bundleID: entry.bundleID,
                          name: candidate.app.name.isEmpty ? entry.name : candidate.app.name,
                          targetVersion: entry.version,
                          installedVersion: nil,
                          state: .inLibrary(version: entry.version),
                          isInActivePurchases: false,
                          isHiddenPurchase: false,
                          purchase: nil,
                          library: entry,
                          accountID: candidate.accountID,
                          accountEmail: candidate.accountEmail)
        }
        if candidate.source == .purchase, let purchase = candidate.purchase {
            let accountID = candidate.accountID ?? status?.activeAccount?.id ?? ""
            guard !accountID.isEmpty else {
                bannerMessage = Strings.signInRequiredForDownload
                bannerIsError = true
                return nil
            }
            let bundleID = (purchase.bundleId?.isEmpty == false) ? purchase.bundleId : candidate.app.bundleID
            return AppRow(id: "app:\(accountID):\(purchase.appId)",
                          appId: purchase.appId,
                          bundleID: bundleID,
                          name: candidate.app.name,
                          targetVersion: nil,
                          installedVersion: nil,
                          state: .notDownloaded(target: nil),
                          isInActivePurchases: true,
                          isHiddenPurchase: true,
                          purchase: purchase,
                          library: nil,
                          accountID: accountID,
                          accountEmail: candidate.accountEmail)
        }
        return nil
    }

    func iconURL(forBundleID bundleID: String) -> URL? {
        _ = iconsRevision
        let url = iconsDirectory.appendingPathComponent("\(bundleID).png")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Icons

    func iconURL(for row: AppRow) -> URL? {
        _ = iconsRevision
        if let iconFile = row.library?.iconFile {
            let url = iconsDirectory.appendingPathComponent(iconFile)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let bundleID = row.bundleID {
            return iconURL(forBundleID: bundleID)
        }
        return nil
    }

    private func scheduleIconFetchIfNeeded() {
        guard iconsTask == nil else { return }
        iconsTask = Task { [weak self] in
            await self?.fetchMissingIcons()
            self?.iconsTask = nil
        }
    }

    private func fetchMissingIcons() async {
        let bundleIDs = visibleRows.compactMap(\.bundleID) + recoveryCandidates.map(\.app.bundleID)
        for bundleID in bundleIDs {
            guard !Task.isCancelled else { return }
            if iconURL(forBundleID: bundleID) != nil { continue }
            if iconAttempted.contains(bundleID) { continue }
            iconAttempted.insert(bundleID)
            guard let data = await IconLoader.iconData(forBundleID: bundleID),
                  let store, let name = try? await store.setIconData(data, bundleID: bundleID) else { continue }
            if var entry = library[bundleID] {
                entry.iconFile = name
                library[bundleID] = entry
            }
            iconsRevision += 1
        }
    }
}
