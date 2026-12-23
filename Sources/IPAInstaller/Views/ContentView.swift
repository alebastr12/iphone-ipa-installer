import AppKit
import IPAInstallerCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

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
        .sheet(isPresented: $model.isSignInPresented) { SignInSheet(model: model) }
        .sheet(item: $model.logSheet) { content in LogSheet(content: content) }
        .sheet(isPresented: $model.showAbout) { AboutView(model: model) }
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
            searchBar
            Divider()
            listArea
            Divider()
            footer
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
                Image(systemName: "iphone").foregroundStyle(.secondary)
                if model.devices.count > 1 {
                    Menu {
                        ForEach(model.devices) { candidate in
                            Button {
                                Task { await model.selectDevice(candidate) }
                            } label: {
                                if candidate.udid == device.udid {
                                    Label(deviceMenuTitle(candidate), systemImage: "checkmark")
                                } else {
                                    Text(deviceMenuTitle(candidate))
                                }
                            }
                        }
                    } label: {
                        deviceTitle(device)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(model.isQueueRunning)
                } else {
                    deviceTitle(device)
                }
            } else {
                Image(systemName: "iphone.slash").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Strings.noDevice).font(.headline)
                    Text(Strings.noDeviceHint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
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
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var accountView: some View {
        if model.isSignedIn, let account = model.status?.activeAccount {
            Menu {
                Button(Strings.refreshPurchases) {
                    Task { await model.refreshPurchases(refresh: true) }
                }
                .disabled(model.isRefreshingPurchases || model.isQueueRunning)
                Divider()
                Button(Strings.signOut) {
                    Task { await model.signOut() }
                }
                .disabled(model.isQueueRunning)
            } label: {
                Label(account.email, systemImage: "person.crop.circle")
            }
            .fixedSize()
        } else {
            Button(Strings.signIn) { model.presentSignIn() }
                .buttonStyle(.borderedProminent)
                .disabled(model.isQueueRunning)
        }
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

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(Strings.searchPlaceholder, text: $model.searchText)
                .textFieldStyle(.plain)
                .disabled(model.isQueueRunning)
            Picker("", selection: $model.storeFilter) {
                Text(Strings.filterAll).tag(StoreFilter.all)
                Text(Strings.filterRemoved).tag(StoreFilter.removedFromStore)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.isQueueRunning)
            Button(Strings.selectAll) { model.selectAllVisible() }
                .disabled(model.isQueueRunning || model.visibleRows.isEmpty)
            Button(Strings.clearSelection) { model.clearSelection() }
                .disabled(model.isQueueRunning || model.selectedIDs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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
                    Button(model.installButtonTitle) { model.installSelected() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canInstallSelected)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
