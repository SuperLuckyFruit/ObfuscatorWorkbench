import CryptoKit
import Foundation
import WorkbenchModels

public protocol LanguageAdapter: Sendable {
    var stackKind: ProjectKind { get }
    var supportedLanguages: [SymbolLanguage] { get }
    func detect(in projectRoot: URL) -> Bool
    func scanSymbols(in projectRoot: URL, systemSymbols: SystemSymbolFilter) async throws -> [SymbolCandidate]
    func applyTransform(plan: SourceTransformPlan, in projectRoot: URL) async throws -> SourceTransformResult
}

public struct ProcessExecutionOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

enum LanguageEngineUtilities {
    static let ignoredDirectoryNames: Set<String> = [
        ".git", ".build", ".swiftpm", "DerivedData", "node_modules", "Pods",
        "Carthage", "build", ".dart_tool", ".gradle", ".idea", ".vscode",
        "xcuserdata"
    ]

    static func enumerateRegularFiles(
        in root: URL,
        extensions: Set<String>? = nil,
        skipDirectories: Set<String> = ignoredDirectoryNames
    ) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [URL] = []
        while let itemURL = enumerator.nextObject() as? URL {
            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                let name = itemURL.lastPathComponent
                if skipDirectories.contains(name)
                    || name.hasSuffix(".xcarchive")
                    || name.hasSuffix(".xcodeproj")
                    || name.hasSuffix(".xcworkspace")
                    || name.hasSuffix(".framework")
                    || name.hasSuffix(".xcframework")
                    || name.hasSuffix(".dSYM") {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            if let extensions {
                guard extensions.contains(itemURL.pathExtension.lowercased()) else { continue }
            }
            files.append(itemURL)
        }
        return files.sorted { $0.path < $1.path }
    }

    static func relativePath(of fileURL: URL, from rootURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath == rootPath {
            return "."
        }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if filePath.hasPrefix(prefix) {
            return String(filePath.dropFirst(prefix.count))
        }
        return fileURL.lastPathComponent
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFile url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return sha256Hex(of: data)
    }

    static func runProcess(
        executablePath: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        environment: [String: String]? = nil
    ) throws -> ProcessExecutionOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }
        if let environment {
            var merged = ProcessInfo.processInfo.environment
            for (k, v) in environment {
                merged[k] = v
            }
            process.environment = merged
        }
        DeveloperToolchain.apply(to: process)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        // Drain pipes before waitUntilExit using concurrent reads so large AST dumps never deadlock.
        let group = DispatchGroup()
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let stdout = String(data: outBox.data, encoding: .utf8) ?? ""
        let stderr = String(data: errBox.data, encoding: .utf8) ?? ""
        return ProcessExecutionOutput(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    static func resolveIPhoneOSSDKPath() -> String? {
        if let output = try? runProcess(
            executablePath: "/usr/bin/xcrun",
            arguments: ["--sdk", "iphoneos", "--show-sdk-path"]
        ), output.exitCode == 0 {
            let trimmed = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
}
