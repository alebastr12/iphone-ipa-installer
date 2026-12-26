import AppKit
import IPAInstallerCore
import SwiftUI
import UniformTypeIdentifiers

struct RecoveryRowView: View {
    let model: AppModel
    let candidate: RecoveryCandidate

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if candidate.source != .none {
                Button {
                    model.toggleRecoverySelection(candidate)
                } label: {
                    Image(systemName: model.isRecoverySelected(candidate) ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(model.isRecoverySelected(candidate) ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(model.isQueueRunning)
                .padding(.top, 2)
            } else {
                Color.clear.frame(width: 18, height: 18)
            }

            iconView

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(displayName).font(.headline).lineLimit(1)
                    if let version = candidate.app.version, !version.isEmpty {
                        Text("v\(version)").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("версия неизвестна").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Text(candidate.app.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 8) {
                    Text(Strings.recoveryRemovedChip)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                        .foregroundStyle(.orange)
                    Text(Strings.recoverySourceText(candidate.source))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            Button(Strings.recoveryAction(candidate.source)) {
                if candidate.source == .none {
                    pickIpa()
                } else {
                    model.recoverCandidate(candidate)
                }
            }
            .buttonStyle(.bordered)
            .disabled(model.isQueueRunning || (candidate.source != .none && model.device == nil))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu {
            Button(Strings.contextCopyBundle) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(candidate.app.bundleID, forType: .string)
            }
        }
    }

    private var displayName: String {
        candidate.app.name.isEmpty ? candidate.app.bundleID : candidate.app.name
    }

    private func pickIpa() {
        let panel = NSOpenPanel()
        panel.title = "\(Strings.recoveryPickIpaTitle) для «\(displayName)»"
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                if let error = await model.importRecoveryIPA(candidate: candidate, from: url) {
                    model.bannerMessage = error
                    model.bannerIsError = true
                    model.recordError(error)
                }
            }
        }
    }

    @ViewBuilder
    private var iconView: some View {
        if let url = model.iconURL(forBundleID: candidate.app.bundleID), let image = NSImage(contentsOf: url) {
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
        String(displayName.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
    }

    private var monogramColor: Color {
        let palette: [Color] = [.blue, .indigo, .teal, .orange, .pink, .purple, .green, .red]
        let seed = candidate.app.bundleID.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[abs(seed) % palette.count]
    }
}
