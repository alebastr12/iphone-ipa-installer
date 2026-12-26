import AppKit
import IPAInstallerCore
import SwiftUI
import UniformTypeIdentifiers

enum MainTab: Hashable {
    case apps
    case recovery
}

struct ContentView: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool
    @State private var isDropTargeted = false
    @State private var isDevicePickerPresented = false
    @State private var selectedTab: MainTab = .recovery

    var body: some View {
        Group {
            switch model.engineState {
            case .starting:
                ProgressView(Strings.startingEngine)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                engineFailureView(message)
            case .ready:
                mainContent
            }
        }
        .frame(minWidth: 760, minHeight: 560)
        .task { await model.start() }
        .onChange(of: model.searchFocusRequest) { _, _ in
            searchFocused = true
        }
        .sheet(isPresented: $model.isSignInPresented) { SignInSheet(model: model) }
        .sheet(item: $model.logSheet) { content in LogSheet(content: content) }
        .sheet(isPresented: $model.showAbout) { AboutView(model: model) }
        .onChange(of: selectedTab) { _, newValue in
            if newValue == .recovery, model.device != nil, !model.isRefreshingOffloaded {
                Task { await model.refreshOffloadedApps() }
            }
        }
    }

    private func engineFailureView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text(Strings.engineFailedTitle).font(.title3.bold())
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Button(Strings.retry) { model.retryStart() }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            header
            Divider()
            banners
            tabPicker
            if selectedTab == .apps {
                searchBar
                Divider()
                listArea
            } else {
                recoveryArea
            }
            Divider()
            footer
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12))
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8]))
                    Label(Strings.dropHint, systemImage: "square.and.arrow.down")
                        .font(.headline)
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                .padding(8)
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
            return true
        }
        .confirmationDialog(
            Strings.deleteConfirmTitle,
            isPresented: Binding(
                get: { model.pendingDeleteRow != nil },
                set: { if !$0 { model.pendingDeleteRow = nil } }),
            titleVisibility: .visible
        ) {
            Button(Strings.deleteConfirmButton, role: .destructive) {
                Task { await model.confirmDeleteLibraryIPA() }
            }
            Button(Strings.cancel, role: .cancel) { model.pendingDeleteRow = nil }
        } message: {
            if let row = model.pendingDeleteRow {
                Text(Strings.deleteConfirmMessage(row.name))
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        let box = DroppedURLBox()
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    box.append(url)
                } else if let url = item as? URL {
                    box.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            let urls = box.snapshot()
            Task { @MainActor in
                await model.importExternalIPAs(urls)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            deviceView
            Spacer()
            accountView
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var deviceView: some View {
        HStack(spacing: 8) {
            if let device = model.device {
                Button {
                    isDevicePickerPresented.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: deviceSymbol(device)).foregroundStyle(.secondary)
                        deviceTitle(device)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(model.isQueueRunning)
                .help(Strings.chooseDevice)
                .popover(isPresented: $isDevicePickerPresented, arrowEdge: .bottom) {
                    devicePicker(current: device)
                }
            } else {
                Image(systemName: "iphone.slash").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Strings.noDevice).font(.headline)
                    Text(Strings.noDeviceHint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Button {
                    Task {
                        await model.refreshDevices()
                        await model.refreshInstalled()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(Strings.refresh)
                .disabled(model.isQueueRunning)
            }
        }
    }

    private func devicePicker(current: DeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.devices) { candidate in
                Button {
                    isDevicePickerPresented = false
                    Task { await model.selectDevice(candidate) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .opacity(candidate.udid == current.udid ? 1 : 0)
                            .frame(width: 14)
                        Text(deviceMenuTitle(candidate))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider()
                .padding(.vertical, 4)
            Button {
                isDevicePickerPresented = false
                Task {
                    await model.refreshDevices()
                    await model.refreshInstalled()
                }
            } label: {
                Label(Strings.refresh, systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
        .frame(minWidth: 240)
    }

    private func deviceSymbol(_ device: DeviceInfo) -> String {
        let haystack = ((device.productType ?? "") + " " + device.name).lowercased()
        return haystack.contains("ipad") ? "ipad" : "iphone"
    }

    private func deviceTitle(_ device: DeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(device.name).font(.headline)
            Text(deviceSubtitle(device)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func deviceMenuTitle(_ device: DeviceInfo) -> String {
        var parts = [device.name]
        if let version = device.productVersion { parts.append("iOS \(version)") }
        parts.append(device.usb == true ? "USB" : "Wi-Fi")
        if let battery = device.batteryPercent { parts.append("\(battery)%") }
        return parts.joined(separator: " · ")
    }

    private func deviceSubtitle(_ device: DeviceInfo) -> String {
        var parts: [String] = []
        if let version = device.productVersion { parts.append("iOS \(version)") }
        if device.usb == true {
            parts.append("USB")
        } else if device.wireless == true {
            parts.append("Wi-Fi")
        }
        if let battery = device.batteryPercent {
            parts.append("\(battery)%")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var accountView: some View {
        if model.isSignedIn {
            Menu {
                ForEach(model.signedInAccounts) { account in
                    Button {
                        guard model.hasMultipleAccounts else { return }
                        model.setAccountFilter(model.accountFilter == account.id ? nil : account.id)
                    } label: {
                        if model.hasMultipleAccounts && model.accountFilter == account.id {
                            Label(account.email, systemImage: "checkmark")
                        } else {
                            Text(account.email)
                        }
                    }
                    .disabled(!model.hasMultipleAccounts)
                }
                Divider()
                Button(Strings.addAccount) { model.presentSignIn() }
                    .disabled(model.isQueueRunning)
                Button(Strings.refreshPurchases) {
                    Task { await model.refreshPurchases(refresh: true) }
                }
                .disabled(model.isRefreshingPurchases || model.isQueueRunning)
                Divider()
                Menu(Strings.signOut) {
                    ForEach(model.signedInAccounts) { account in
                        Button(account.email) {
                            Task { await model.signOut(accountID: account.id) }
                        }
                    }
                }
                .disabled(model.isQueueRunning)
            } label: {
                Label(accountMenuLabel, systemImage: "person.crop.circle")
            }
            .fixedSize()
        } else {
            Button(Strings.signIn) { model.presentSignIn() }
                .buttonStyle(.borderedProminent)
                .disabled(model.isQueueRunning)
        }
    }

    private var accountMenuLabel: String {
        if model.hasMultipleAccounts {
            if let filter = model.accountFilter,
               let account = model.signedInAccounts.first(where: { $0.id == filter }) {
                return account.email
            }
            return "\(model.signedInAccounts.count) аккаунта"
        }
        return model.status?.activeAccount?.email ?? model.signedInAccounts.first?.email ?? Strings.signIn
    }

    private var accountFilterLabel: String {
        if let filter = model.accountFilter,
           let account = model.signedInAccounts.first(where: { $0.id == filter }) {
            return account.email
        }
        return Strings.filterAllAccounts
    }

    @ViewBuilder
    private var banners: some View {
        updateBanner
        if model.isRefreshingPurchases {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(Strings.refreshingPurchases).font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        if !model.isSignedIn && !model.library.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.plus").foregroundStyle(.secondary)
                Text(Strings.signInBanner).font(.callout)
                Spacer()
                Button(Strings.signInShort) { model.presentSignIn() }
                    .disabled(model.isQueueRunning)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.08))
        }
        if let message = model.bannerMessage, !message.isEmpty {
            let color: Color = model.bannerIsError ? .red : .green
            HStack(spacing: 8) {
                Image(systemName: model.bannerIsError ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(color)
                Text(message).font(.callout).textSelection(.enabled)
                Spacer()
                Button {
                    model.bannerMessage = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(color.opacity(0.10))
        }
    }

    @ViewBuilder
    private var updateBanner: some View {
        switch model.updateState {
        case .available(let release):
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
                Text(Strings.updateAvailable(release.version)).font(.callout)
                Spacer()
                if let page = release.pageURL {
                    Button(Strings.updateWhatsNew) { NSWorkspace.shared.open(page) }
                }
                Button(Strings.updateNow) { Task { await model.installUpdate(release) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isQueueRunning || model.isDownloadingUpdate)
                Button {
                    model.updateState = .idle
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.10))
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: min(max(progress, 0), 1)).frame(width: 160)
                Text(Strings.updateDownloading(Int((progress * 100).rounded()))).font(.callout)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        case .checking, .verifying, .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.updateStatusText ?? "").font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        case .upToDate:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle").foregroundStyle(.green)
                Text(model.updateStatusText ?? "").font(.callout)
                Spacer()
                Button {
                    model.updateState = .idle
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.08))
        case .failed(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
                Text(message).font(.callout).textSelection(.enabled)
                Spacer()
                Button {
                    model.updateState = .idle
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.red.opacity(0.10))
        case .idle:
            EmptyView()
        }
    }

    private var tabPicker: some View {
        HStack {
            Picker("", selection: $selectedTab) {
                Text(Strings.tabApps).tag(MainTab.apps)
                Text(recoveryTabLabel).tag(MainTab.recovery)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var recoveryTabLabel: String {
        let count = model.recoveryCandidates.count
        return count > 0 ? "\(Strings.recoveryTab) (\(count))" : Strings.recoveryTab
    }

    private var recoveryArea: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.recoveryTitle).font(.headline)
                    Text(Strings.recoverySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button(Strings.refresh) {
                    Task { await model.refreshOffloadedApps(clearLookupCache: true) }
                }
                .disabled(model.device == nil || model.isQueueRunning || model.isRefreshingOffloaded)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
            HStack(spacing: 8) {
                Button(Strings.selectAll) { model.selectAllRecovery() }
                    .disabled(model.recoveryCandidates.isEmpty || model.isQueueRunning)
                Button(Strings.clearSelection) { model.clearRecoverySelection() }
                    .disabled(model.recoverySelectedIDs.isEmpty || model.isQueueRunning)
                Spacer()
                Button(Strings.recoverSelected(model.recoverySelectedRecoverableCount)) {
                    model.recoverSelectedCandidates()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.recoverySelectedRecoverableCount == 0 || model.isQueueRunning || model.device == nil)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            Divider()
            if model.recoveryCandidates.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "arrow.down.app").font(.largeTitle).foregroundStyle(.secondary)
                    Text(recoveryEmptyTitle).font(.headline).foregroundStyle(.secondary)
                    Text(recoveryEmptySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.recoveryCandidates, id: \.app.bundleID) { candidate in
                            RecoveryRowView(model: model, candidate: candidate)
                            Divider().padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
    }

    private var recoveryEmptyTitle: String {
        if model.device == nil { return Strings.recoveryNoDevice }
        if model.offloadedError != nil { return "Не удалось получить список снятых приложений" }
        return Strings.recoveryEmpty
    }

    private var recoveryEmptySubtitle: String {
        if model.device == nil { return Strings.noDeviceHint }
        if let error = model.offloadedError { return error }
        return Strings.recoveryEmptyHint
    }

    private var removedFilterLabel: String {
        let count = model.rows.filter(\.isHiddenPurchase).count
        return count > 0 ? "\(Strings.filterRemoved) (\(count))" : Strings.filterRemoved
    }

    private var searchBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(Strings.searchPlaceholder, text: $model.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .disabled(model.isQueueRunning)
                Picker("", selection: $model.storeFilter) {
                    Text(Strings.filterAll).tag(StoreFilter.all)
                    Text(removedFilterLabel).tag(StoreFilter.removedFromStore)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.isQueueRunning)
            }
            HStack(spacing: 8) {
                if model.hasMultipleAccounts {
                    Menu {
                        Button {
                            model.setAccountFilter(nil)
                        } label: {
                            if model.accountFilter == nil {
                                Label(Strings.filterAllAccounts, systemImage: "checkmark")
                            } else {
                                Text(Strings.filterAllAccounts)
                            }
                        }
                        ForEach(model.signedInAccounts) { account in
                            Button {
                                model.setAccountFilter(account.id)
                            } label: {
                                if model.accountFilter == account.id {
                                    Label(account.email, systemImage: "checkmark")
                                } else {
                                    Text(account.email)
                                }
                            }
                        }
                    } label: {
                        Label(accountFilterLabel, systemImage: "person.2")
                    }
                    .fixedSize()
                    .disabled(model.isQueueRunning)
                }
                Menu {
                    ForEach(StateFilter.allCases, id: \.self) { filter in
                        Button {
                            model.stateFilter = filter
                        } label: {
                            if model.stateFilter == filter {
                                Label(stateFilterLabel(filter), systemImage: "checkmark")
                            } else {
                                Text(stateFilterLabel(filter))
                            }
                        }
                    }
                } label: {
                    Label(stateFilterLabel(model.stateFilter), systemImage: "line.3.horizontal.decrease.circle")
                }
                .fixedSize()
                .disabled(model.isQueueRunning)
                Spacer()
                Button(Strings.markNotInstalled) { model.selectVisibleNotInstalled() }
                    .disabled(model.isQueueRunning || model.visibleRows.allSatisfy { $0.installedVersion != nil })
                Button(Strings.selectAll) { model.selectAllVisible() }
                    .disabled(model.isQueueRunning || model.visibleRows.isEmpty)
                Button(Strings.clearSelection) { model.clearSelection() }
                    .disabled(model.isQueueRunning || model.selectedIDs.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func stateFilterLabel(_ filter: StateFilter) -> String {
        switch filter {
        case .any: return Strings.filterAnyState
        case .notInstalled: return Strings.filterNotInstalled(device: model.deviceLabel)
        case .updateAvailable: return Strings.filterUpdateAvailable
        case .inLibrary: return Strings.filterInLibrary
        case .notDownloaded: return Strings.filterNotDownloaded
        }
    }

    @ViewBuilder
    private var listArea: some View {
        if model.visibleRows.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.visibleRows) { row in
                        AppRowView(model: model, row: row)
                        Divider().padding(.leading, 68)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            if !model.rows.isEmpty {
                Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
                Text(Strings.nothingFound).foregroundStyle(.secondary)
                if model.storeFilter == .all && model.rows.contains(where: \.isHiddenPurchase) {
                    Text(Strings.hiddenFilterHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
            } else if model.isSignedIn && model.isRefreshingPurchases {
                ProgressView().controlSize(.small)
                Text(Strings.refreshingPurchases).foregroundStyle(.secondary)
            } else if model.isSignedIn {
                Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                Text(Strings.emptyPurchases)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            } else if model.library.isEmpty {
                Image(systemName: "square.and.arrow.down.on.square").font(.largeTitle).foregroundStyle(.secondary)
                Text(Strings.onboardingTitle).font(.title2.bold())
                Text(Strings.onboardingSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                Button(Strings.signIn) { model.presentSignIn() }
                    .buttonStyle(.borderedProminent)
            } else {
                Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                Text(Strings.emptyLibrary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button(Strings.signIn) { model.presentSignIn() }
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private final class DroppedURLBox: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []

        func append(_ url: URL) {
            lock.lock(); urls.append(url); lock.unlock()
        }

        func snapshot() -> [URL] {
            lock.lock(); defer { lock.unlock() }; return urls
        }
    }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 8) {
            if model.isQueueRunning {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.queueProgressText)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(Strings.stop) { model.cancelQueue() }
                }
            } else {
                if let summary = model.queueSummary {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: summary.failed > 0 ? "exclamationmark.triangle" : "checkmark.circle")
                                .foregroundStyle(summary.failed > 0 ? .orange : .green)
                            Text(Strings.summary(summary)).font(.callout)
                            Spacer()
                            if model.canRetryFailed {
                                Button(Strings.retryFailed(model.failedRowIDs.count)) {
                                    model.retryFailed()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button {
                                model.queueSummary = nil
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.borderless)
                        }
                        ForEach(model.queueFailureMessages, id: \.self) { line in
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                                .padding(.leading, 24)
                        }
                    }
                }
                HStack {
                    if let date = model.lastPurchasesRefresh {
                        Text("Список покупок обновлён: \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selectedTab == .apps {
                        Button(model.installButtonTitle) { model.installSelected() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canInstallSelected)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
