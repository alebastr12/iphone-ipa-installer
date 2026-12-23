import Testing
@testable import IPAInstaller
import IPAInstallerCore
import Foundation

@MainActor
@Test func passwordIsClearedRightAfterSignInAttempt() async {
    let model = AppModel()
    model.signInEmail = "user@example.com"
    model.signInPassword = "secret"
    await model.beginSignIn()
    #expect(model.signInPassword.isEmpty)
}

@MainActor
@Test func engineCommunicationFailureSwitchesToFailedStateWithRussianMessage() {
    let model = AppModel()
    model.engineState = .ready
    model.noteEngineFailure(EngineError(message: "Connection refused"))
    guard case .failed(let message) = model.engineState else {
        Issue.record("expected failed state")
        return
    }
    #expect(message.contains("Движок не отвечает"))
    #expect(message.contains("Connection refused"))
}

@MainActor
@Test func cancellationDoesNotMarkEngineFailed() {
    let model = AppModel()
    model.engineState = .ready
    model.noteEngineFailure(CancellationError())
    #expect(model.engineState == .ready)
}

@MainActor
@Test func lateJobUpdatesAfterCancelOrFinishAreIgnored() {
    let model = AppModel()
    let rowID = "app:1"
    model.isQueueRunning = true
    model.apply(JobUpdate(rowID: rowID, phase: .installing(progress: 0.5, stage: "InstallingApplication")))
    model.apply(JobUpdate(rowID: rowID, phase: .cancelled))
    model.apply(JobUpdate(rowID: rowID, phase: .installing(progress: 0.9, stage: "InstallingApplication")))
    #expect(model.jobPhases[rowID] == .cancelled)
    model.isQueueRunning = false
    model.apply(JobUpdate(rowID: rowID, phase: .done))
    #expect(model.jobPhases[rowID] == .cancelled)
}

@MainActor
@Test func failureTextAndQueueFailureMessagesIncludeDetails() throws {
    let model = AppModel()
    let purchase = try JSONDecoder().decode(PurchaseItem.self, from: Data(#"{"appId":417281773,"bundleId":"ru.avito.app","name":"Авито","version":"200.5","platforms":["iphone"]}"#.utf8))
    let rows = RowBuilder.build(purchases: [purchase], library: [:], installed: [:], isSignedIn: true)
    model.rows = rows
    model.jobPhases[rows[0].id] = .failed(message: "Не удалось скачать", log: "HTTP 500")
    #expect(model.queueFailureMessages == ["Авито: Не удалось скачать"])
    #expect(Strings.phaseText(.failed(message: "Не удалось скачать", log: "")).contains("Не удалось скачать"))
    #expect(Strings.phaseText(.failed(message: "", log: "")) == "Ошибка")
}

@MainActor
@Test func stateFilterAndMarkNotInstalledSelection() throws {
    let model = AppModel()
    func purchase(_ id: Int64, _ bundle: String, _ name: String, version: String) throws -> PurchaseItem {
        let json = "{\"appId\":\(id),\"bundleId\":\"\(bundle)\",\"name\":\"\(name)\",\"version\":\"\(version)\",\"platforms\":[\"iphone\"]}"
        return try JSONDecoder().decode(PurchaseItem.self, from: Data(json.utf8))
    }
    let notInstalled = try purchase(1, "com.a.app", "A", version: "1.0")
    let upToDate = try purchase(2, "com.b.app", "B", version: "2.0")
    let update = try purchase(3, "com.c.app", "C", version: "3.0")
    let rows = RowBuilder.build(purchases: [notInstalled, upToDate, update], library: [:], installed: ["com.b.app": "2.0", "com.c.app": "1.0"], isSignedIn: true)
    model.rows = rows
    model.stateFilter = .notInstalled
    #expect(model.visibleRows.map(\.name) == ["A"])
    model.stateFilter = .updateAvailable
    #expect(model.visibleRows.map(\.name) == ["C"])
    model.stateFilter = .any
    model.selectedIDs = []
    model.selectVisibleNotInstalled()
    #expect(model.selectedIDs == Set(rows.filter { $0.name == "A" }.map(\.id)))
}

@MainActor
@Test func searchFocusRequestIncrements() {
    let model = AppModel()
    let before = model.searchFocusRequest
    model.requestSearchFocus()
    #expect(model.searchFocusRequest == before + 1)
}

@MainActor
@Test func accountFilterLimitsVisibleRows() throws {
    let model = AppModel()
    let a = try JSONDecoder().decode(PurchaseItem.self, from: Data(#"{"appId":1,"bundleId":"com.a.app","name":"A","version":"1.0","platforms":["iphone"]}"#.utf8))
    let b = try JSONDecoder().decode(PurchaseItem.self, from: Data(#"{"appId":2,"bundleId":"com.b.app","name":"B","version":"1.0","platforms":["iphone"]}"#.utf8))
    let rows = RowBuilder.build(accounts: [
        AccountPurchases(accountID: "a", email: "a@example.com", purchases: [a]),
        AccountPurchases(accountID: "b", email: "b@example.com", purchases: [b]),
    ], library: [:], installed: [:], isSignedIn: true)
    model.rows = rows
    model.accountFilter = "b"
    #expect(model.visibleRows.map(\.name) == ["B"])
    model.accountFilter = nil
    #expect(model.visibleRows.count == 2)
}

@Test func phaseTextShowsDownloadMegabytesAndSpeed() {
    let text = Strings.phaseText(.downloading(bytesRead: 120 * 1024 * 1024, totalBytes: 350 * 1024 * 1024, speed: "2 МБ/с"))
    #expect(text.contains("34%"))
    #expect(text.contains("/"))
    #expect(text.contains("2 МБ/с"))
}

@MainActor
@Test func selectDeviceStoresSelectionForNextLaunch() async {
    let key = AppModel.selectedDeviceDefaultsKey
    UserDefaults.standard.removeObject(forKey: key)
    let model = AppModel()
    let iphone = DeviceInfo(udid: "iphone-1", name: "iPhone", productVersion: "27.2", usb: true, wireless: true)
    let ipad = DeviceInfo(udid: "ipad-1", name: "iPad", productVersion: "27.2", usb: false, wireless: true, network: true)
    model.device = iphone
    await model.selectDevice(ipad)
    #expect(model.device?.udid == "ipad-1")
    #expect(UserDefaults.standard.string(forKey: key) == "ipad-1")
    UserDefaults.standard.removeObject(forKey: key)
}


@MainActor
@Test func deviceLabelAndRowStringsFollowSelectedDevice() {
    let model = AppModel()
    model.device = DeviceInfo(udid: "ipad-1", name: "iPad", productType: "iPad13,4", usb: false, wireless: true, network: true)
    #expect(model.deviceLabel == "iPad")
    #expect(Strings.rowInstalled("1.2", device: model.deviceLabel) == "На iPad 1.2")
    #expect(Strings.rowUpdate(installed: "1.0", target: "2.0", device: model.deviceLabel) == "На iPad 1.0 → 2.0")
    #expect(Strings.filterNotInstalled(device: model.deviceLabel) == "Не установлено на iPad")
    model.device = DeviceInfo(udid: "iphone-1", name: "iPhone 16", productType: "iPhone17,3", usb: true)
    #expect(model.deviceLabel == "iPhone")
    #expect(Strings.rowNewer("3.0", device: model.deviceLabel) == "На iPhone новее (3.0)")
}
