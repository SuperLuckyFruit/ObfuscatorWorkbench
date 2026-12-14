import Foundation

public enum WorkbenchError: Error, LocalizedError, Sendable, Equatable, Hashable {
    case invalidArguments(String)
    case fileNotFound(String)
    case sqliteFailure(String)
    case snapshotIntegrityMismatch(String)
    case equalLengthViolation(original: String, mapped: String)
    case encryptedBinaryUnsupported(String)
    case machOParseFailure(String)
    case compilerInvocationFailed(tool: String, exitCode: Int32, stderr: String)
    case integrityGateFailed([GateCheckResult])
    case xcodebuildFailed(exitCode: Int32, logTail: String)
    case unsupportedFormat(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidArguments(message):
            return "Invalid arguments: \(message)"
        case let .fileNotFound(path):
            return "File not found: \(path)"
        case let .sqliteFailure(reason):
            return "SQLite operation failed: \(reason)"
        case let .snapshotIntegrityMismatch(detail):
            return "Snapshot integrity verification failed: \(detail)"
        case let .equalLengthViolation(original, mapped):
            return "Equal-length Mach-O symbol constraint violated: '\(original)' (\(original.utf8.count) UTF-8 bytes) != '\(mapped)' (\(mapped.utf8.count) UTF-8 bytes)"
        case let .encryptedBinaryUnsupported(detail):
            return "Encrypted binary (FairPlay cryptid != 0) is not supported: \(detail)"
        case let .machOParseFailure(detail):
            return "Failed to parse Mach-O binary: \(detail)"
        case let .compilerInvocationFailed(tool, exitCode, stderr):
            return "Compiler invocation '\(tool)' failed with exit code \(exitCode): \(stderr)"
        case let .integrityGateFailed(gates):
            let failing = gates.filter { $0.status == .failed }.map { "\($0.gate.rawValue): \($0.summary)" }
            return "Integrity gate verification failed: \(failing.joined(separator: "; "))"
        case let .xcodebuildFailed(exitCode, logTail):
            return "xcodebuild failed with exit code \(exitCode): \(logTail)"
        case let .unsupportedFormat(detail):
            return "Unsupported format: \(detail)"
        }
    }
}
