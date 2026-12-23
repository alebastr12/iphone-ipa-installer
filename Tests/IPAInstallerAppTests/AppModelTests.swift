import Testing
@testable import IPAInstaller
import IPAInstallerCore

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
