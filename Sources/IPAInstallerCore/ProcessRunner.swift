import Foundation
import Dispatch

public struct ProcessLine: Equatable, Sendable {
    public enum Stream: Sendable { case stdout, stderr }
    public let stream: Stream
    public let text: String

    public init(stream: Stream, text: String) {
        self.stream = stream
        self.text = text
    }
}

public struct ProcessResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum ProcessError: Error, Equatable {
    case launchFailed(String)
    case timedOut(seconds: Double)
}

public protocol ProcessRunning: Sendable {
    /// `onLine` вызывается последовательно (не параллельно из stdout и stderr).
    func run(executable: URL, arguments: [String], timeout: TimeInterval?,
             onLine: (@Sendable (ProcessLine) -> Void)?) async throws -> ProcessResult
}

public struct ProcessRunner: ProcessRunning {
    private let maxCapturedBytes: Int
    private let maxLineBytes: Int

    public init(maxCapturedBytes: Int = 512 * 1024, maxLineBytes: Int = 256 * 1024) {
        self.maxCapturedBytes = maxCapturedBytes
        self.maxLineBytes = max(maxLineBytes, 1)
    }

    public func run(executable: URL, arguments: [String], timeout: TimeInterval?,
                    onLine: (@Sendable (ProcessLine) -> Void)?) async throws -> ProcessResult {
        let execution = ProcessExecution(executable: executable, arguments: arguments, timeout: timeout,
                                         maxCapturedBytes: maxCapturedBytes, maxLineBytes: maxLineBytes, onLine: onLine)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                execution.start(continuation: continuation)
            }
        } onCancel: {
            execution.cancel()
        }
    }
}

private final class ProcessExecution: @unchecked Sendable {
    private let executable: URL
    private let arguments: [String]
    private let timeout: TimeInterval?
    private let maxCapturedBytes: Int
    private let maxLineBytes: Int
    private let onLine: (@Sendable (ProcessLine) -> Void)?
    private let process = Process()
    private let lock = NSLock()
    private let emitLock = NSLock()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var continuation: CheckedContinuation<ProcessResult, Error>?
    private var finished = false
    private var cancelled = false
    private var exitCode: Int32 = 0
    private var stdoutData = Data()
    private var stderrData = Data()
    private var stdoutPending = Data()
    private var stderrPending = Data()

    init(executable: URL, arguments: [String], timeout: TimeInterval?, maxCapturedBytes: Int,
         maxLineBytes: Int, onLine: (@Sendable (ProcessLine) -> Void)?) {
        self.executable = executable
        self.arguments = arguments
        self.timeout = timeout
        self.maxCapturedBytes = maxCapturedBytes
        self.maxLineBytes = maxLineBytes
        self.onLine = onLine
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
    }

    func start(continuation: CheckedContinuation<ProcessResult, Error>) {
        lock.lock()
        self.continuation = continuation
        if cancelled {
            finished = true
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        do {
            try process.run()
        } catch {
            finished = true
            lock.unlock()
            continuation.resume(throwing: ProcessError.launchFailed(error.localizedDescription))
            return
        }
        lock.unlock()

        let group = DispatchGroup()
        group.enter(); group.enter(); group.enter()
        let outHandle = stdoutPipe.fileHandleForReading
        let errHandle = stderrPipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            readLoop(handle: outHandle, stream: .stdout)
            flushPending(stream: .stdout)
            group.leave()
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            readLoop(handle: errHandle, stream: .stderr)
            flushPending(stream: .stderr)
            group.leave()
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            process.waitUntilExit()
            let status = process.terminationStatus
            lock.lock()
            exitCode = status
            lock.unlock()
            group.leave()
        }
        group.notify(queue: .global(qos: .userInitiated)) { [self] in
            completeNormally()
        }

        if let timeout {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { [self] in
                timeoutFired()
            }
        }
    }

    func cancel() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        cancelled = true
        finished = true
        let cont = continuation
        continuation = nil
        let running = process.isRunning
        lock.unlock()
        if running { terminate() }
        cont?.resume(throwing: CancellationError())
    }

    private func timeoutFired() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let running = process.isRunning
        lock.unlock()
        if running { terminate() }
        cont?.resume(throwing: ProcessError.timedOut(seconds: timeout ?? 0))
    }

    private func completeNormally() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let code = exitCode
        let out = String(decoding: stdoutData, as: UTF8.self)
        let err = String(decoding: stderrData, as: UTF8.self)
        lock.unlock()
        cont?.resume(returning: ProcessResult(exitCode: code, stdout: out, stderr: err))
    }

    private func terminate() {
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [self] in
            // Проверяем именно наш Process, а не kill(pid, 0): PID может успеть
            // переиспользоваться другим процессом.
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    private func readLoop(handle: FileHandle, stream: ProcessLine.Stream) {
        while true {
            let data = handle.availableData
            if data.isEmpty { break }
            consume(data, stream: stream)
        }
    }

    private func consume(_ data: Data, stream: ProcessLine.Stream) {
        var lines: [String] = []
        lock.lock()
        switch stream {
        case .stdout:
            appendCaptured(&stdoutData, data)
            appendLines(&stdoutPending, data, into: &lines)
        case .stderr:
            appendCaptured(&stderrData, data)
            appendLines(&stderrPending, data, into: &lines)
        }
        lock.unlock()
        emit(lines, stream: stream)
    }

    private func appendCaptured(_ buffer: inout Data, _ data: Data) {
        guard buffer.count < maxCapturedBytes else { return }
        let take = min(maxCapturedBytes - buffer.count, data.count)
        buffer.append(data.prefix(take))
    }

    private func appendLines(_ pending: inout Data, _ data: Data, into lines: inout [String]) {
        pending.append(data)
        var lineStart = pending.startIndex
        var index = pending.startIndex
        while index < pending.endIndex {
            let byte = pending[index]
            if byte == 0x0A || byte == 0x0D {
                if index > lineStart {
                    lines.append(String(decoding: pending[lineStart..<index], as: UTF8.self))
                }
                lineStart = pending.index(after: index)
            }
            index = pending.index(after: index)
        }
        if lineStart > pending.startIndex {
            pending.removeSubrange(pending.startIndex..<lineStart)
        }
        // Очень длинная строка без перевода строки не должна копить память бесконечно:
        // отдаём её кусками по maxLineBytes.
        while pending.count > maxLineBytes {
            let end = pending.index(pending.startIndex, offsetBy: maxLineBytes)
            lines.append(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
            pending.removeSubrange(pending.startIndex..<end)
        }
    }

    private func flushPending(stream: ProcessLine.Stream) {
        var lines: [String] = []
        lock.lock()
        switch stream {
        case .stdout:
            if !stdoutPending.isEmpty {
                lines.append(String(decoding: stdoutPending, as: UTF8.self))
                stdoutPending.removeAll()
            }
        case .stderr:
            if !stderrPending.isEmpty {
                lines.append(String(decoding: stderrPending, as: UTF8.self))
                stderrPending.removeAll()
            }
        }
        lock.unlock()
        emit(lines, stream: stream)
    }

    private func emit(_ lines: [String], stream: ProcessLine.Stream) {
        guard let onLine else { return }
        emitLock.lock()
        defer { emitLock.unlock() }
        for text in lines where !text.isEmpty {
            onLine(ProcessLine(stream: stream, text: text))
        }
    }
}
