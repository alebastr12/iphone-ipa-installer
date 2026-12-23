import Foundation
import Testing
@testable import IPAInstallerCore

@Test func decodesStatusWithNullAccount() throws {
    let json = #"{"account":null,"accounts":[],"activeAccountId":"","authenticated":false,"os":"darwin","version":"2.8.1b-webGUI"}"#
    let s = try JSONDecoder().decode(EngineStatus.self, from: Data(json.utf8))
    #expect(s.authenticated == false); #expect(s.account == nil); #expect(s.version == "2.8.1b-webGUI")
}

@Test func decodesStatusWithAccount() throws {
    let json = #"{"account":{"id":"a515c63c","email":"user@example.com","name":"Test User","storefront":"143517-2,34","dsid":"433785804","authenticated":true,"active":true},"accounts":[{"id":"a515c63c","email":"user@example.com","name":"Test User","storefront":"143517-2,34","dsid":"433785804","authenticated":true,"active":true}],"activeAccountId":"a515c63c","authenticated":true,"version":"2.8.1b-webGUI"}"#
    let s = try JSONDecoder().decode(EngineStatus.self, from: Data(json.utf8))
    #expect(s.account?.dsid == "433785804"); #expect(s.accounts.count == 1)
}

@Test func decodesHiddenPurchaseWithEmptyBundleId() throws {
    let json = #"{"success":true,"count":2,"cached":true,"fetchedAt":1797791766,"items":[{"appId":492224193,"bundleId":"","name":"СберБанк Онлайн — с Салютом","purchaseDate":"2017-04-16 00:00:00","platforms":["iphone"],"hiddenFromStorefront":true},{"appId":1037126344,"bundleId":"com.apple.configurator.ui","name":"Apple Configurator","version":"2.21","platforms":["macos"]}]}"#
    let r = try JSONDecoder().decode(PurchasesResponse.self, from: Data(json.utf8))
    #expect(r.items.count == 2)
    #expect(r.items[0].bundleId == ""); #expect(r.items[0].version == nil); #expect(r.items[0].hiddenFromStorefront == true)
}

@Test func decodesLogin2FAAndDownloadJob() throws {
    let login = try JSONDecoder().decode(LoginResponse.self, from: Data(#"{"success":false,"authCodeRequired":true,"loginAttemptId":"abc","message":"2FA verification code is required"}"#.utf8))
    #expect(login.authCodeRequired == true); #expect(login.loginAttemptId == "abc")
    let job = try JSONDecoder().decode(DownloadJobDTO.self, from: Data(#"{"id":"job_1","appName":"СБПэй","bundleId":"ru.nspk.sbpay","appId":1574648369,"version":"1.11.8","progress":42.5,"bytesRead":100,"totalBytes":200,"speed":"1.2 MB/s","status":"downloading"}"#.utf8))
    #expect(job.status == "downloading"); #expect(job.bytesRead == 100)
}

@Test func decodesDevices() throws {
    let json = #"{"success":true,"devices":[{"udid":"00000000-0000000000000001","name":"iPhone Test","productType":"iPhone17,3","productVersion":"27.2.1","paired":true,"usb":true,"wireless":true,"batteryPercent":87,"onPower":true}]}"#
    struct DevicesEnvelope: Decodable { let success: Bool?; let devices: [DeviceInfo] }
    let d = try JSONDecoder().decode(DevicesEnvelope.self, from: Data(json.utf8))
    #expect(d.devices.first?.name == "iPhone Test")
    #expect(d.devices.first?.productVersion == "27.2.1")
    #expect(d.devices.first?.batteryPercent == 87)
    #expect(d.devices.first?.onPower == true)
}

@Test func launchArgumentsAndFreePort() throws {
    #expect(EngineServer.launchArguments(port: 54329) == ["gui", "--no-browser", "--host", "127.0.0.1", "--port", "54329"])
    let p = try EngineServer.freePort()
    #expect(p > 1024 && p <= 65535)
}

@Test func startFailsFastWhenEngineBinaryMissing() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let server = EngineServer(helpersDirectory: dir)
    await #expect(throws: EngineError.self) { _ = try await server.start() }
}

@Test func staleEngineProcessesAreDetectedAndKilled() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fake = dir.appendingPathComponent("ipatool")
    try "#!/bin/sh\ntrap 'kill $child 2>/dev/null; exit 0' TERM INT\nsleep 30 &\nchild=$!\nwait $child\n".write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let proc = Process()
    proc.executableURL = fake
    proc.arguments = EngineServer.launchArguments(port: 1)
    try proc.run()
    defer { if proc.isRunning { proc.terminate() } }
    try await Task.sleep(for: .milliseconds(300))
    let pids = EngineServer.staleEnginePIDs(helpersDirectory: dir)
    #expect(pids.contains(proc.processIdentifier))
    EngineServer.terminateStaleEngines(helpersDirectory: dir)
    try await Task.sleep(for: .milliseconds(500))
    #expect(!proc.isRunning)
}


final class HangingURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

@Test func engineClientMapsTaskCancellationToCancellationError() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [HangingURLProtocol.self]
    let session = URLSession(configuration: config)
    let client = EngineClient(baseURL: URL(string: "http://127.0.0.1:1")!, session: session)
    let task = Task { try await client.status() }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}


@Test func terminateStaleEnginesWaitsForStubbornProcess() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fake = dir.appendingPathComponent("ipatool")
    let ready = dir.appendingPathComponent("ready")
    try "#!/bin/sh\ntrap '' TERM\ntouch \"$READY_FILE\"\nwhile true; do sleep 1; done\n".write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let proc = Process()
    proc.executableURL = fake
    proc.arguments = EngineServer.launchArguments(port: 1)
    proc.environment = ["READY_FILE": ready.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    try proc.run()
    defer { if proc.isRunning { kill(proc.processIdentifier, SIGKILL) } }
    for _ in 0..<40 where !FileManager.default.fileExists(atPath: ready.path) {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(FileManager.default.fileExists(atPath: ready.path))
    let start = ContinuousClock.now
    EngineServer.terminateStaleEngines(helpersDirectory: dir)
    let elapsed = ContinuousClock.now - start
    if elapsed < .seconds(1.5) {
        Issue.record("terminateStaleEngines did not wait for process exit")
        kill(proc.processIdentifier, SIGKILL)
        proc.waitUntilExit()
        return
    }
    proc.waitUntilExit()
    #expect(proc.terminationReason == .uncaughtSignal)
}

final class StaticResponseURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func purchasesSurfacesEngineMessageWhenSuccessFalse() async throws {
    StaticResponseURLProtocol.handler = { _ in (200, Data(#"{"success":false,"message":"you must select an authenticated Apple ID account to view purchases"}"#.utf8)) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StaticResponseURLProtocol.self]
    let client = EngineClient(baseURL: URL(string: "http://127.0.0.1:1")!, session: URLSession(configuration: config))
    do {
        _ = try await client.purchases(accountId: "acc", refresh: false)
        Issue.record("expected EngineError")
    } catch let error as EngineError {
        #expect(error.message.contains("authenticated"))
    }
}


@Test func deviceTransportPrefersUSBOverNetwork() throws {
    let usb = try JSONDecoder().decode(DeviceInfo.self, from: Data(#"{"udid":"U1","name":"iPhone","usb":true,"wireless":true}"#.utf8))
    let wifi = try JSONDecoder().decode(DeviceInfo.self, from: Data(#"{"udid":"U2","name":"iPhone","network":true,"wireless":true}"#.utf8))
    #expect(usb.transport == .usb)
    #expect(wifi.transport == .network)
    #expect(usb.batteryPercent == nil)
}

@Test func readinessProbeUsesStaticRootNotStatus() {
    let base = URL(string: "http://127.0.0.1:12345")!
    let probe = EngineServer.readinessProbeURL(baseURL: base)
    #expect(probe.path == "/")
    #expect(!probe.absoluteString.contains("api/status"))
    #expect(probe.absoluteString == "http://127.0.0.1:12345/")
}
