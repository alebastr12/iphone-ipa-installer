import AppKit
import SwiftUI

struct AboutView: View {
    let model: AppModel
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(Strings.appName) \(Strings.appVersion)")
                .font(.title2.bold())
            Text(Strings.disclaimer)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(model.diagnosticsText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 170)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            if let status = model.updateStatusText {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(model.updateState.isFailure ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(Strings.licensesNote)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button(copied ? Strings.copied : Strings.copyDiagnostics) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.diagnosticsText, forType: .string)
                    copied = true
                }
                Button(Strings.checkUpdates) {
                    Task { await model.checkForUpdates(silent: false) }
                }
                .disabled(model.isDownloadingUpdate)
                Button(Strings.thirdPartyNotices) {
                    model.openThirdPartyNotices()
                }
                Spacer()
                Button(Strings.close) { model.showAbout = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 640)
    }
}

private extension UpdateState {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
