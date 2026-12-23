import SwiftUI

@main
struct IPAInstallerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
        .defaultSize(width: 820, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("\(Strings.about) \(Strings.appName)") { model.showAbout = true }
            }
            CommandGroup(after: .appInfo) {
                Button(Strings.checkUpdates) {
                    Task { await model.checkForUpdates(silent: false) }
                }
            }
            CommandMenu("Действия") {
                Button(Strings.find) { model.requestSearchFocus() }
                    .keyboardShortcut("f", modifiers: .command)
                Button(Strings.refresh) {
                    Task {
                        await model.refreshDevices()
                        await model.refreshInstalled()
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button(model.installButtonTitle) { model.installSelected() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canInstallSelected)
            }
        }
    }
}
