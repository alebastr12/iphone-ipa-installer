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
