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
