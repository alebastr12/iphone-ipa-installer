import AppKit
import IPAInstallerCore
import SwiftUI

struct AppRowView: View {
    let model: AppModel
    let row: AppRow

    private var isSelected: Bool {
        model.selectedIDs.contains(row.id)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                model.toggleSelection(row)
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(model.isQueueRunning)
            .padding(.top, 2)

            iconView

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(row.name).font(.headline).lineLimit(1)
                    if let version = row.targetVersion ?? row.installedVersion {
                        Text("v\(version)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let size = row.library?.size, size > 0 {
                        Text(Strings.byteText(size)).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                if let bundleID = row.bundleID {
                    HStack(spacing: 6) {
                        Text(bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if model.hasMultipleAccounts, let email = row.accountEmail {
                            Text("· \(email)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                HStack(spacing: 8) {
                    stateChip
                    if row.libraryIsOutdated, let library = row.library, let latest = row.purchase?.version {
                        Text(Strings.libraryOutdatedNote(library.version, latest))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if !row.isInActivePurchases && model.isSignedIn {
                        Text(Strings.orphanNote).font(.caption).foregroundStyle(.secondary)
                    }
                    if row.isHiddenPurchase {
                        let missing = row.bundleID == nil ||
                            (row.purchase?.version?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                        Text(Strings.hiddenStoreNote(missingMetadata: missing))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if let phase = model.jobPhases[row.id] {
                    phaseView(phase)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.toggleSelection(row) }

            Spacer(minLength: 8)

            rowAction
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contextMenu {
            if let bundleID = row.bundleID {
                Button(Strings.contextCopyBundle) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bundleID, forType: .string)
                }
            }
            if row.libraryIsOutdated, let latest = row.purchase?.version {
                Button(Strings.refreshLibraryAction(latest)) {
                    Task { await model.refreshLibraryIPA(for: row) }
                }
                .disabled(!model.canRefreshLibrary(row))
            }
            if row.library != nil {
                Button(Strings.contextRevealInFinder) { model.revealInFinder(row) }
                Divider()
                Button(Strings.contextDeleteFromLibrary, role: .destructive) {
                    model.requestDeleteLibraryIPA(row)
                }
                .disabled(model.isQueueRunning)
            }
        }
    }

    @ViewBuilder
    private var iconView: some View {
        if let url = model.iconURL(for: row), let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(monogramColor)
                Text(monogramLetter)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
        }
    }

    private var monogramLetter: String {
        String(row.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
    }

    private var monogramColor: Color {
        let palette: [Color] = [.blue, .indigo, .teal, .orange, .pink, .purple, .green, .red]
        let seed = (row.bundleID ?? row.name).unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[abs(seed) % palette.count]
    }

    private var stateChip: some View {
        let info = stateInfo
        return Text(info.text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(info.color.opacity(0.15), in: Capsule())
            .foregroundStyle(info.color)
    }

    private var stateInfo: (text: String, color: Color) {
        switch row.state {
        case .installed(let installed, _):
            return (Strings.rowInstalled(installed, device: model.deviceLabel), .green)
        case .updateAvailable(let installed, let target):
            return (Strings.rowUpdate(installed: installed, target: target, device: model.deviceLabel), .orange)
        case .newerOnDevice(let installed, _):
            return (Strings.rowNewer(installed, device: model.deviceLabel), .purple)
        case .inLibrary:
            return (Strings.rowInLibrary, .blue)
        case .notDownloaded:
            return (Strings.rowNotDownloaded, .secondary)
        }
    }

    @ViewBuilder
    private func phaseView(_ phase: JobPhase) -> some View {
        HStack(spacing: 6) {
            switch phase {
            case .downloading, .installing:
                ProgressView().controlSize(.mini)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
            default:
                EmptyView()
            }
            Text(Strings.phaseText(phase))
                .font(.caption)
                .foregroundStyle(phaseColor(phase))
                .lineLimit(2)
        }
    }

    private func phaseColor(_ phase: JobPhase) -> Color {
        switch phase {
        case .failed: return .red
        case .done: return .green
        case .skipped, .cancelled: return .secondary
        default: return .primary
        }
    }

    @ViewBuilder
    private var rowAction: some View {
        if let phase = model.jobPhases[row.id], case .failed(_, let log) = phase, !log.isEmpty {
            Button(Strings.log) { model.showLog(for: row) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else {
            switch row.state {
            case .installed, .newerOnDevice:
                EmptyView()
            case .updateAvailable:
                Button(Strings.update) { model.installSingle(row) }
                    .buttonStyle(.bordered)
                    .disabled(model.isQueueRunning || model.device == nil)
            case .inLibrary, .notDownloaded:
                Button(Strings.install) { model.installSingle(row) }
                    .buttonStyle(.bordered)
                    .disabled(model.isQueueRunning || model.device == nil)
            }
        }
    }
}
