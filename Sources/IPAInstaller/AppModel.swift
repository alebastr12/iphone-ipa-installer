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
    enum EngineState: Equatable {
        case starting
        case ready
        case failed(String)
    }

    var engineState: EngineState = .starting
    var status: EngineStatus?
    var device: DeviceInfo?
    var installedVersions: [String: String] = [:]
    var purchases: [PurchaseItem] = []
    var library: [String: LibraryEntry] = [:]
    var rows: [AppRow] = []
    var selectedIDs: Set<String> = []
    var searchText = ""
    var storeFilter: StoreFilter = .all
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

    let helpersDirectory: URL
    let appSupportDirectory: URL

    @ObservationIgnored private var server: EngineServer?
    @ObservationIgnored private var engine: (any EngineClientProtocol)?
    @ObservationIgnored private var deviceService: (any DeviceServiceProtocol)?
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var queueTask: Task<Void, Never>?
    @ObservationIgnored private var queueRowIDs: [String] = []
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var iconsTask: Task<Void, Never>?
    @ObservationIgnored private var iconAttempted = Set<String>()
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

    var isSignedIn: Bool {
        status?.authenticated == true && status?.activeAccount != nil
    }

    var iconsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Library/Icons", isDirectory: true)
    }

    var visibleRows: [AppRow] {
        var result = rows
        if storeFilter == .removedFromStore {
            result = result.filter(\.isRemovedFromStore)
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

    var diagnosticsText: String {
        Diagnostics.text(
            appVersion: Strings.appVersion,
            engineVersion: status?.version,
            helpersDirectory: helpersDirectory,
            device: device,
            installedCount: device == nil ? nil : installedVersions.count,
            lastErrors: lastErrors)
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
            await refreshAll(initial: true)
            startDevicePolling()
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
        } catch {
            noteEngineFailure(error)
            return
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
        if isSignedIn && purchases.isEmpty {
            await refreshPurchases(refresh: false)
        }
        rebuildRows()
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
        let previousUDID = device?.udid
        let chosen: DeviceInfo?
        if let previousUDID, let same = devices.first(where: { $0.udid == previousUDID }) {
            chosen = same
        } else {
            chosen = devices.first(where: { $0.usb == true }) ?? devices.first
        }
        device = chosen
        if chosen?.udid != previousUDID {
            await refreshInstalled()
            rebuildRows()
        }
    }

    func refreshInstalled() async {
        guard let deviceService, let device else {
            installedVersions = [:]
            rebuildRows()
            return
        }
        do {
            let apps = try await deviceService.installedApps(udid: device.udid)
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
        guard let engine, isSignedIn, let account = status?.activeAccount else {
            purchases = []
            rebuildRows()
            return
        }
        isRefreshingPurchases = true
        defer { isRefreshingPurchases = false }
        do {
            let response = try await engine.purchases(accountId: account.id, refresh: refresh)
            purchases = response.items
            lastPurchasesRefresh = Date(timeIntervalSince1970: response.fetchedAt ?? Date().timeIntervalSince1970)
            if bannerIsError {
                bannerMessage = nil
                bannerIsError = false
            }
        } catch {
            let message = ErrorText.purchasesMessage(for: error.localizedDescription)
            bannerMessage = message
            bannerIsError = true
            recordError(message)
        }
        rebuildRows()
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
        let built = RowBuilder.build(purchases: purchases, library: library, installed: installedVersions, isSignedIn: isSignedIn)
        rows = built
        selectedIDs.formIntersection(Set(built.map(\.id)))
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

    func signOut() async {
        guard let engine, let accountID = status?.activeAccount?.id else { return }
        do {
            try await engine.revoke(accountId: accountID)
            status = try? await engine.status()
            purchases = []
            lastPurchasesRefresh = nil
            rebuildRows()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
            recordError(error.localizedDescription)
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

    private func startQueue(rows selected: [AppRow]) {
        guard !isQueueRunning, let engine, let deviceService, let store, let device, !selected.isEmpty else { return }
        let accountID = status?.activeAccount?.id ?? ""
        var requests: [InstallRequest] = []
        for row in selected {
            if row.library == nil && accountID.isEmpty {
                bannerMessage = Strings.signInRequiredForDownload
                bannerIsError = true
                return
            }
            requests.append(InstallRequest(row: row, accountID: accountID, deviceUDID: device.udid))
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
        if case .failed(let message, _) = update.phase {
            recordError(message)
        }
    }

    private func finishQueue(_ summary: QueueSummary) async {
        isQueueRunning = false
        queueSummary = summary
        queueTask = nil
        if let store {
            library = (try? await store.load()) ?? library
        }
        await refreshInstalled()
        rebuildRows()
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
            }
        }
    }

    // MARK: - Icons

    func iconURL(for row: AppRow) -> URL? {
        _ = iconsRevision
        if let iconFile = row.library?.iconFile {
            let url = iconsDirectory.appendingPathComponent(iconFile)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let bundleID = row.bundleID {
            let url = iconsDirectory.appendingPathComponent("\(bundleID).png")
            if FileManager.default.fileExists(atPath: url.path) { return url }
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
        for row in visibleRows {
            guard !Task.isCancelled else { return }
            guard let bundleID = row.bundleID else { continue }
            if iconURL(for: row) != nil { continue }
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
