import Foundation
import Testing
@testable import IPAInstallerCore

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ProcessLine] = []
    func append(_ line: ProcessLine) {
        lock.lock(); items.append(line); lock.unlock()
    }
    func snapshot() -> [ProcessLine] {
        lock.lock(); defer { lock.unlock() }; return items
    }
}

@Test func echoSucceeds() async throws {
    let r = try await ProcessRunner().run(executable: URL(fileURLWithPath: "/bin/echo"), arguments: ["hello"], timeout: 5, onLine: nil)
    #expect(r.exitCode == 0)
    #expect(r.stdout.contains("hello"))
}

@Test func exitCodeStderrAndCarriageReturnLines() async throws {
    let lines = LockedLines()
    let r = try await ProcessRunner().run(
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "printf 'a\\rb\\n'; echo err >&2; exit 3"],
        timeout: 5, onLine: { lines.append($0) })
    #expect(r.exitCode == 3)
    #expect(r.stderr.contains("err"))
    let texts = lines.snapshot().map(\.text)
    #expect(texts.contains("a"))
    #expect(texts.contains("b"))
}

@Test func cancellationStopsChild() async throws {
    let start = ContinuousClock.now
    let task = Task {
        try await ProcessRunner().run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: nil, onLine: nil)
    }
    try await Task.sleep(for: .milliseconds(150))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(ContinuousClock.now - start < .seconds(3))
}

@Test func timeoutThrows() async throws {
    await #expect(throws: ProcessError.timedOut(seconds: 0.3)) {
        try await ProcessRunner().run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: 0.3, onLine: nil)
    }
}

@Test func outputIsCapped() async throws {
    let r = try await ProcessRunner(maxCapturedBytes: 100).run(
        executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "head -c 5000 /dev/zero | tr '\\0' x"], timeout: 5, onLine: nil)
    #expect(r.exitCode == 0)
    #expect(r.stdout.count <= 120)
}

@Test func longLineWithoutNewlineIsSplitToMaxLineBytes() async throws {
    let lines = LockedLines()
    let r = try await ProcessRunner(maxCapturedBytes: 100, maxLineBytes: 100).run(
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "printf '%0200d' 0"], timeout: 5, onLine: { lines.append($0) })
    #expect(r.exitCode == 0)
    let texts = lines.snapshot().map(\.text)
    #expect(texts.joined() == String(repeating: "0", count: 200))
    #expect(texts.allSatisfy { $0.count <= 100 })
}
