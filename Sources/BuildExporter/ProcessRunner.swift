import Foundation
import WorkbenchModels

struct ProcessExecutionResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let logLines: [BuildLogLine]
}

private final class LockedStreamAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var stdoutFull = Data()
    private var stderrFull = Data()
    private var lines: [BuildLogLine] = []
    private var stdoutEOF = false
    private var stderrEOF = false
    private var terminated = false
    private var continuation: CheckedContinuation<Int32, Error>?
    private var exitCode: Int32 = 0

    func append(data: Data, stream: BuildLogStream, onLine: (@Sendable (BuildLogLine) -> Void)?) {
        let emittedLines: [BuildLogLine] = lock.withLock {
            if stream == .stdout {
                stdoutFull.append(data)
                stdoutBuffer.append(data)
                return drainLines(from: &stdoutBuffer, stream: .stdout)
            } else {
                stderrFull.append(data)
                stderrBuffer.append(data)
                return drainLines(from: &stderrBuffer, stream: .stderr)
            }
        }
        for line in emittedLines {
            onLine?(line)
        }
    }

    func finishStream(_ stream: BuildLogStream, onLine: (@Sendable (BuildLogLine) -> Void)?) {
        let trailing: BuildLogLine? = lock.withLock {
            let line: BuildLogLine?
            if stream == .stdout {
                stdoutEOF = true
                line = flushRemainder(from: &stdoutBuffer, stream: .stdout)
            } else {
                stderrEOF = true
                line = flushRemainder(from: &stderrBuffer, stream: .stderr)
            }
            tryResumeIfReadyLocked()
            return line
        }
        if let trailing {
            onLine?(trailing)
        }
    }

    func markTerminated(exitCode: Int32) {
        lock.withLock {
            self.exitCode = exitCode
            self.terminated = true
            tryResumeIfReadyLocked()
        }
    }

    func setContinuation(_ continuation: CheckedContinuation<Int32, Error>) {
        lock.withLock {
            self.continuation = continuation
            tryResumeIfReadyLocked()
        }
    }

    func snapshot(exitCode: Int32) -> ProcessExecutionResult {
        lock.withLock {
            ProcessExecutionResult(
                exitCode: exitCode,
                stdout: String(decoding: stdoutFull, as: UTF8.self),
                stderr: String(decoding: stderrFull, as: UTF8.self),
                logLines: lines
            )
        }
    }

    private func drainLines(from buffer: inout Data, stream: BuildLogStream) -> [BuildLogLine] {
        var result: [BuildLogLine] = []
        let newline = UInt8(ascii: "\n")
        let carriageReturn = UInt8(ascii: "\r")

        while let idx = buffer.firstIndex(of: newline) {
            var slice = buffer[buffer.startIndex..<idx]
            if slice.last == carriageReturn {
                slice = slice.dropLast()
            }
            let text = String(decoding: slice, as: UTF8.self)
            let line = BuildLogParser.parse(text, stream: stream)
            lines.append(line)
            result.append(line)
            buffer.removeSubrange(buffer.startIndex...idx)
        }
        return result
    }

    private func flushRemainder(from buffer: inout Data, stream: BuildLogStream) -> BuildLogLine? {
        guard !buffer.isEmpty else { return nil }
        let carriageReturn = UInt8(ascii: "\r")
        var slice = buffer[...]
        if slice.last == carriageReturn {
            slice = slice.dropLast()
        }
        let text = String(decoding: slice, as: UTF8.self)
        buffer.removeAll(keepingCapacity: false)
        let line = BuildLogParser.parse(text, stream: stream)
        lines.append(line)
        return line
    }

    private func tryResumeIfReadyLocked() {
        guard terminated && stdoutEOF && stderrEOF, let cont = continuation else {
            return
        }
        continuation = nil
        cont.resume(returning: exitCode)
    }
}

package enum ProcessRunner {
    /// Probe a particular toolchain without committing it, or the system
    /// selection without inheriting a previously repaired app preference.
    package static func probe(_ executable: String, _ arguments: [String], directory: String?,
                              timeout: Duration = .seconds(6)) async -> (status: Int32, text: String)? {
        await withTaskGroup(of: (Int32, String)?.self) { group in
            group.addTask {
                var env = ProcessInfo.processInfo.environment
                if let directory { env["DEVELOPER_DIR"] = directory }
                env["LC_ALL"] = "C"
                guard let result = try? await run(executablePath: executable, arguments: arguments,
                                                  environment: env, applyPreference: false) else { return nil }
                let text = result.exitCode == 0 ? result.stdout : result.stderr + result.stdout
                return (result.exitCode, text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    static func run(
        executablePath: String,
        arguments: [String],
        workingDirectory: URL? = nil,
        environment: [String: String]? = nil,
        applyPreference: Bool = true,
        onLine: (@Sendable (BuildLogLine) -> Void)? = nil
    ) async throws -> ProcessExecutionResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        if let environment {
            process.environment = environment
        }
        if applyPreference { DeveloperToolchain.apply(to: process) }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let accumulator = LockedStreamAccumulator()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                accumulator.finishStream(.stdout, onLine: onLine)
            } else {
                accumulator.append(data: data, stream: .stdout, onLine: onLine)
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                accumulator.finishStream(.stderr, onLine: onLine)
            } else {
                accumulator.append(data: data, stream: .stderr, onLine: onLine)
            }
        }

        process.terminationHandler = { proc in
            accumulator.markTerminated(exitCode: proc.terminationStatus)
        }

        return try await withTaskCancellationHandler {
            let status: Int32 = try await withCheckedThrowingContinuation { continuation in
                accumulator.setContinuation(continuation)
                do {
                    try Task.checkCancellation()
                    try process.run()
                    if Task.isCancelled, process.isRunning { process.terminate() }
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    accumulator.finishStream(.stdout, onLine: nil)
                    accumulator.finishStream(.stderr, onLine: nil)
                    continuation.resume(throwing: error)
                }
            }
            return accumulator.snapshot(exitCode: status)
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
