import Foundation
import Darwin

public final class EngineServer: @unchecked Sendable {
    private let helpersDirectory: URL
    private let lock = NSLock()
    private var process: Process?
    private var outputHandle: FileHandle?
    private var outputBuffer = Data()
    private var baseURL: URL?

    public init(helpersDirectory: URL) {
        self.helpersDirectory = helpersDirectory
    }

    public static func launchArguments(port: Int) -> [String] {
        ["gui", "--no-browser", "--host", "127.0.0.1", "--port", String(port)]
    }

    public static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw EngineError(message: "Не удалось подобрать свободный порт")
        }
        defer { close(fd) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw EngineError(message: "Не удалось подобрать свободный порт")
        }

        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(fd, sockaddrPointer, &length)
            }
        }
        guard nameResult == 0 else {
            throw EngineError(message: "Не удалось подобрать свободный порт")
        }
        return Int(UInt16(bigEndian: bound.sin_port))
    }

    public static func staleEnginePIDs(helpersDirectory: URL) -> [Int32] {
        let marker = helpersDirectory.appendingPathComponent("ipatool").path
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-f", marker + " gui"]
        let pipe = Pipe()
        pgrep.standardOutput = pipe
        pgrep.standardError = FileHandle.nullDevice
        do {
            try pgrep.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        pgrep.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            Int32(line.trimmingCharacters(in: .whitespaces))
        }.filter { $0 > 0 }
    }

    public static func terminateStaleEngines(helpersDirectory: URL) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let pids = staleEnginePIDs(helpersDirectory: helpersDirectory).filter { $0 != ownPID }
        guard !pids.isEmpty else { return }
        for pid in pids {
            kill(pid, SIGTERM)
        }
        // Ждём завершения, чтобы новый движок не стартовал поверх старого,
        // который ещё держит state/cookie-файлы и Keychain.
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if pids.allSatisfy({ kill($0, 0) != 0 }) { return }
            usleep(50_000)
        }
        for pid in pids where kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }

    /// URL для проверки готовности движка: статическая страница `/`, которая не
    /// обращается к Keychain и Apple ID (в отличие от `/api/status`).
    public static func readinessProbeURL(baseURL: URL) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.path = "/"
        components?.query = nil
        return components?.url ?? baseURL
    }

    public func start() async throws -> URL {
        let engineURL = helpersDirectory.appendingPathComponent("ipatool")
        guard FileManager.default.isExecutableFile(atPath: engineURL.path) else {
            throw EngineError(message: "Движок не найден: \(engineURL.path). Запустите scripts/fetch-helpers.sh и пересоберите приложение.")
        }
        // Если прошлый экземпляр приложения был убит без нормального завершения,
        // его движок мог остаться работать и делить состояние/Keychain.
        Self.terminateStaleEngines(helpersDirectory: helpersDirectory)
        var lastError: Error?
        for attempt in 1...2 {
            do {
                return try await startOnce(engineURL: engineURL)
            } catch {
                lastError = error
                stop()
                if attempt < 2 {
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }
        throw lastError ?? EngineError(message: "Движок не запустился")
    }

    private func startOnce(engineURL: URL) async throws -> URL {
        let port = try Self.freePort()
        let proc = Process()
        proc.executableURL = engineURL
        proc.arguments = Self.launchArguments(port: port)
        proc.currentDirectoryURL = helpersDirectory
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        lock.withLock {
            outputBuffer = Data()
            process = proc
            outputHandle = pipe.fileHandleForReading
            baseURL = nil
        }

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.appendOutput(data)
        }

        do {
            try proc.run()
        } catch {
            lock.withLock {
                process = nil
                outputHandle = nil
            }
            throw EngineError(message: "Не удалось запустить движок: \(error.localizedDescription)")
        }

        guard let base = URL(string: "http://127.0.0.1:\(port)") else {
            stop()
            throw EngineError(message: "Некорректный адрес движка")
        }

        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            if !proc.isRunning {
                let tail = capturedTail()
                stop()
                throw EngineError(message: "Движок завершился при запуске: \(tail)")
            }
            if await probe(baseURL: base) {
                lock.withLock { baseURL = base }
                return base
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        let tail = capturedTail()
        stop()
        throw EngineError(message: "Движок не запустился за 20 секунд: \(tail)")
    }

    public func stop() {
        lock.lock()
        let proc = process
        let handle = outputHandle
        process = nil
        outputHandle = nil
        baseURL = nil
        lock.unlock()
        handle?.readabilityHandler = nil
        guard let proc, proc.isRunning else { return }
        proc.terminate()
        // Ожидание завершения и SIGKILL — в фоне, чтобы не блокировать main thread.
        DispatchQueue.global(qos: .utility).async {
            var waited = 0
            while proc.isRunning && waited < 40 {
                usleep(50_000)
                waited += 1
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }

    private func probe(baseURL: URL) async -> Bool {
        var request = URLRequest(url: Self.readinessProbeURL(baseURL: baseURL))
        request.httpMethod = "GET"
        request.timeoutInterval = 1
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    private func appendOutput(_ data: Data) {
        lock.lock()
        outputBuffer.append(data)
        if outputBuffer.count > 65_536 {
            outputBuffer = outputBuffer.suffix(65_536)
        }
        lock.unlock()
    }

    private func capturedTail() -> String {
        lock.lock()
        let data = outputBuffer
        lock.unlock()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "(нет вывода)" : String(text.suffix(1500))
    }
}
