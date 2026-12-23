import Foundation
import Testing
@testable import IPAInstallerCore

actor StubRunner: ProcessRunning {
    private var results: [ProcessResult]
    private(set) var calls: [(executable: URL, arguments: [String])] = []

    init(results: [ProcessResult]) {
        self.results = results
    }

    func lastCall() -> (executable: URL, arguments: [String])? {
        calls.last
    }

    func run(executable: URL, arguments: [String], timeout: TimeInterval?,
             onLine: (@Sendable (ProcessLine) -> Void)?) async throws -> ProcessResult {
        calls.append((executable, arguments))
        let result: ProcessResult
        if results.isEmpty {
            result = ProcessResult(exitCode: 1, stdout: "", stderr: "no stub result")
        } else {
            result = results.removeFirst()
        }
        if let onLine {
            for line in result.stdout.split(whereSeparator: \.isNewline) {
                onLine(ProcessLine(stream: .stdout, text: String(line)))
            }
            for line in result.stderr.split(whereSeparator: \.isNewline) {
                onLine(ProcessLine(stream: .stderr, text: String(line)))
            }
        }
        return result
    }
}

@Test func progressParserReadsPercentAndComplete() {
    var p = InstallProgressParser()
    #expect(p.consume(line: "Copying 'x.ipa' to device... DONE.") == nil)
    let update = p.consume(line: "Install: InstallingApplication (60%)")
    #expect(update?.progress == 0.6)
    #expect(update?.stage == "InstallingApplication")
    #expect(!p.sawComplete)
    let complete = p.consume(line: "Install: Complete")
    #expect(complete?.progress == 1.0)
    #expect(complete?.stage == "Complete")
    #expect(p.sawComplete)
}

@Test func errorMapperRecognisesCommonFailures() {
    #expect(ErrorText.installMessage(for: "No device found with udid 0000").contains("не найден"))
    #expect(ErrorText.installMessage(for: "ERROR: Device is locked. Please unlock").contains("заблокирован"))
    #expect(ErrorText.installMessage(for: "ApplicationVerificationFailed 0xe8008015").contains("Apple ID"))
    #expect(ErrorText.installMessage(for: "not enough disk space").contains("места"))
    #expect(ErrorText.loginMessage(for: "invalid or expired 2FA code").contains("2FA"))
    #expect(ErrorText.loginMessage(for: "invalid credentials").contains("пароль"))
    #expect(ErrorText.downloadMessage(for: "license required", appName: "Авито").contains("Авито"))
}

@Test func installedAppsParsesJson() async throws {
    let runner = StubRunner(results: [.init(exitCode: 0, stdout: #"[{"CFBundleDisplayName":"СБПэй","CFBundleIdentifier":"ru.nspk.sbpay","CFBundleShortVersionString":"1.11.8"}]"#, stderr: "")])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    let apps = try await svc.installedApps(udid: "U1")
    #expect(apps == [InstalledApp(bundleID: "ru.nspk.sbpay", version: "1.11.8", displayName: "СБПэй")])
    let call = try #require(await runner.lastCall())
    #expect(Array(call.arguments.prefix(2)) == ["-u", "U1"])
    #expect(call.arguments.contains("--json"))
    #expect(call.arguments.filter { $0 == "-a" }.count == 3)
    #expect(Array(call.arguments.suffix(2)) == ["list", "--user"])
}

@Test func installTriesNextSinfWhenFirstFails() async throws {
    let runner = StubRunner(results: [
        .init(exitCode: 1, stdout: "", stderr: "ApplicationVerificationFailed"),
        .init(exitCode: 0, stdout: "Install: Complete", stderr: ""),
    ])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    let sinfs = [URL(fileURLWithPath: "/s/a.sinf"), URL(fileURLWithPath: "/s/b.sinf")]
    let log = try await svc.install(udid: "U1", ipaURL: URL(fileURLWithPath: "/x.ipa"), sinfURLs: sinfs, metadataURL: URL(fileURLWithPath: "/m.plist"), onLine: nil)
    #expect(log.contains("Install: Complete"))
    let calls = await runner.calls
    #expect(calls.count == 2)
    #expect(calls[0].arguments.contains("/s/a.sinf"))
    #expect(calls[1].arguments.contains("/s/b.sinf"))
    #expect(calls[1].arguments.contains("-m"))
}

@Test func installReportsMappedErrorWithLog() async throws {
    let runner = StubRunner(results: [.init(exitCode: 1, stdout: "Install: CreatingStagingDirectory (5%)", stderr: "Device is locked")])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    do {
        _ = try await svc.install(udid: "U1", ipaURL: URL(fileURLWithPath: "/x.ipa"), sinfURLs: [], metadataURL: nil, onLine: nil)
        Issue.record("expected DeviceInstallError")
    } catch let e as DeviceInstallError {
        #expect(e.message.contains("заблокирован"))
        #expect(e.log.contains("CreatingStagingDirectory"))
    }
}

@Test func purchasesMessageMapsExpiredSessionAndWrapsRaw() {
    #expect(ErrorText.purchasesMessage(for: "you must select an authenticated Apple ID account").contains("войдите"))
    #expect(ErrorText.purchasesMessage(for: "HTTP 500").contains("Не удалось обновить список покупок"))
    #expect(ErrorText.purchasesMessage(for: "HTTP 500").contains("HTTP 500"))
}

@Test func installErrorMapperHandlesDisconnectsAndDoesNotMisclassifyVerification() {
    #expect(ErrorText.installMessage(for: "ERROR: Could not connect to lockdownd: Invalid argument").contains("отключено"))
    #expect(ErrorText.installMessage(for: "Could not communicate with device").contains("отключено"))
    #expect(ErrorText.installMessage(for: "Install failed: connection reset by peer").contains("отключено"))
    #expect(ErrorText.installMessage(for: "ApplicationVerificationFailed: sinf not found").contains("Apple ID"))
    #expect(ErrorText.installMessage(for: "ERROR: Could not find device (not found)").contains("не найден"))
}

@Test func installedAppsThrowsOnInvalidJsonWithNeutralMessage() async throws {
    let runner = StubRunner(results: [.init(exitCode: 0, stdout: "not json", stderr: "")])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    do {
        _ = try await svc.installedApps(udid: "U1")
        Issue.record("expected DeviceListError")
    } catch let error as DeviceListError {
        #expect(error.message == "Не удалось разобрать список приложений на устройстве.")
    }
}

@Test func installLogIsCappedByBytesForCyrillicLines() async throws {
    let bigLine = String(repeating: "я", count: 40_000)
    let runner = StubRunner(results: [.init(exitCode: 0, stdout: bigLine, stderr: "")])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    let log = try await svc.install(udid: "U1", ipaURL: URL(fileURLWithPath: "/x.ipa"), sinfURLs: [], metadataURL: nil, onLine: nil)
    #expect(!log.isEmpty)
    #expect(log.utf8.count <= 65_536)
}

@Test func logoutMessageWrapsRawError() {
    let message = ErrorText.logoutMessage(for: "HTTP 500")
    #expect(message.contains("Не удалось выйти из аккаунта"))
    #expect(message.contains("HTTP 500"))
}


@Test func networkTransportAddsFlagToInstalledListAndInstall() async throws {
    let runner = StubRunner(results: [
        .init(exitCode: 0, stdout: "[]", stderr: ""),
        .init(exitCode: 0, stdout: "Install: Complete", stderr: ""),
    ])
    let svc = DeviceService(runner: runner, toolsDirectory: URL(fileURLWithPath: "/tools"))
    _ = try await svc.installedApps(udid: "U1", transport: .network)
    _ = try await svc.install(udid: "U1", ipaURL: URL(fileURLWithPath: "/x.ipa"), sinfURLs: [], metadataURL: nil, transport: .network, onLine: nil)
    let calls = await runner.calls
    #expect(Array(calls[0].arguments.prefix(3)) == ["-n", "-u", "U1"])
    #expect(Array(calls[1].arguments.prefix(4)) == ["-n", "-u", "U1", "install"])
}

@Test func networkInstallErrorsSuggestWiFiPairing() {
    let message = ErrorText.installMessage(for: "Could not connect to lockdownd: Mux error (-8)", network: true)
    #expect(message.contains("Wi-Fi"))
    #expect(message.contains("кабель"))
    #expect(ErrorText.installMessage(for: "Could not connect to lockdownd", network: false).contains("отключено"))
    #expect(!ErrorText.installMessage(for: "Could not connect to lockdownd", network: false).contains("iPhone"))
    #expect(!ErrorText.installedListMessage(for: "Could not connect to lockdownd: Mux error", network: true).contains("iPhone"))
    #expect(ErrorText.installedListMessage(for: "Could not connect to lockdownd: Mux error", network: true).contains("Wi-Fi"))
}


@Test func connectionClassifierAndNeutralErrorMessages() {
    #expect(ErrorText.isConnectionFailure("Could not connect to lockdownd: Mux error (-8)"))
    #expect(ErrorText.isConnectionFailure("connection reset by peer"))
    #expect(!ErrorText.isConnectionFailure("device locked"))
    let messages = [
        ErrorText.installMessage(for: "verification failed", network: false),
        ErrorText.installMessage(for: "locked", network: false),
        ErrorText.installMessage(for: "Could not connect to lockdownd", network: true),
        ErrorText.installMessage(for: "not found", network: false),
        ErrorText.installMessage(for: "no space", network: false),
        ErrorText.installMessage(for: "trust denied", network: false),
        ErrorText.installedListMessage(for: "not found", network: false),
    ]
    for message in messages {
        #expect(!message.contains("iPhone"))
    }
}
