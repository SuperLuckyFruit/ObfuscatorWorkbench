import CryptoKit
import Foundation
import ProfileStore
import WorkbenchModels
import XCTest

struct ProcessExecutionOutput: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

struct PNGChunkInfo: Sendable {
    let type: String
    let payload: Data
    let crc: UInt32
}

class OrchardProbeE2ETestCase: XCTestCase {
    private(set) var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    func makeTempDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    func copyReadOnlyFixture(_ sourceURL: URL, into parentDir: URL, named: String? = nil) throws -> URL {
        let dest = parentDir.appendingPathComponent(named ?? sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return dest
    }

    func repoRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // OrchardProbeE2ETests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ObfuscatorWorkbench
    }

    func locateCLIExecutable() throws -> URL {
        let fm = FileManager.default
        let bundleSibling = Bundle(for: OrchardProbeE2ETests.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("obf-workbench", isDirectory: false)
        if fm.isExecutableFile(atPath: bundleSibling.path) {
            return bundleSibling
        }

        let root = repoRootURL()
        let candidates = [
            root.appendingPathComponent(".build/arm64-apple-macosx/debug/obf-workbench"),
            root.appendingPathComponent(".build/debug/obf-workbench"),
            root.appendingPathComponent(".build/arm64-apple-macosx/release/obf-workbench"),
            root.appendingPathComponent(".build/release/obf-workbench")
        ]
        for candidate in candidates where fm.isExecutableFile(atPath: candidate.path) {
            return candidate
        }

        throw WorkbenchError.fileNotFound("Run swift build --product obf-workbench before running the CLI tests.")
    }

    func runCLI(_ arguments: [String], workingDirectory: URL? = nil) throws -> ProcessExecutionOutput {
        let exe = try locateCLIExecutable()
        return try runProcess(
            executableURL: exe,
            arguments: arguments,
            workingDirectory: workingDirectory ?? repoRootURL()
        )
    }

    func runProcess(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL? = nil,
        environment: [String: String] = [:]
    ) throws -> ProcessExecutionOutput {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, override in override }
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()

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

        return ProcessExecutionOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outBox.data, encoding: .utf8) ?? "",
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }

    func macOSSDKPath() throws -> String {
        let res = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["--sdk", "macosx", "--show-sdk-path"]
        )
        XCTAssertEqual(res.exitCode, 0, res.stderr)
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func iPhoneOSSDKPath() throws -> String {
        let res = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["--sdk", "iphoneos", "--show-sdk-path"]
        )
        XCTAssertEqual(res.exitCode, 0, res.stderr)
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func parsePNGChunks(_ data: Data) -> [PNGChunkInfo] {
        let bytes = [UInt8](data)
        var chunks: [PNGChunkInfo] = []
        var offset = 8
        while offset + 12 <= bytes.count {
            let len = (Int(bytes[offset]) << 24)
                | (Int(bytes[offset + 1]) << 16)
                | (Int(bytes[offset + 2]) << 8)
                | Int(bytes[offset + 3])
            guard offset + 12 + len <= bytes.count else { break }
            let type = String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? "????"
            let payload = Data(bytes[(offset + 8)..<(offset + 8 + len)])
            let crcOff = offset + 8 + len
            let crc = (UInt32(bytes[crcOff]) << 24)
                | (UInt32(bytes[crcOff + 1]) << 16)
                | (UInt32(bytes[crcOff + 2]) << 8)
                | UInt32(bytes[crcOff + 3])
            chunks.append(PNGChunkInfo(type: type, payload: payload, crc: crc))
            offset += 12 + len
        }
        return chunks
    }

    func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func make1x1PNGData() throws -> Data {
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        return try XCTUnwrap(Data(base64Encoded: base64))
    }

    func writeMinimalPbxproj(at url: URL, generateInfoPlist: Bool) throws {
        let plist: [String: Any] = [
            "archiveVersion": "1",
            "classes": [String: Any](),
            "objectVersion": "56",
            "rootObject": "AA0000000000000000000001",
            "objects": [
                "AA0000000000000000000001": [
                    "isa": "PBXProject",
                    "buildConfigurationList": "AA0000000000000000000002",
                    "mainGroup": "AA0000000000000000000003",
                    "targets": ["AA0000000000000000000004"]
                ],
                "AA0000000000000000000002": [
                    "isa": "XCConfigurationList",
                    "buildConfigurations": ["AA0000000000000000000005"]
                ],
                "AA0000000000000000000003": [
                    "isa": "PBXGroup",
                    "children": [String](),
                    "sourceTree": "<group>"
                ],
                "AA0000000000000000000004": [
                    "isa": "PBXNativeTarget",
                    "name": "GateProject",
                    "buildConfigurationList": "AA0000000000000000000006",
                    "buildPhases": [String]()
                ],
                "AA0000000000000000000005": [
                    "isa": "XCBuildConfiguration",
                    "name": "Release",
                    "buildSettings": [
                        "GENERATE_INFOPLIST_FILE": generateInfoPlist ? "YES" : "NO"
                    ]
                ],
                "AA0000000000000000000006": [
                    "isa": "XCConfigurationList",
                    "buildConfigurations": ["AA0000000000000000000005"]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)
    }
}
