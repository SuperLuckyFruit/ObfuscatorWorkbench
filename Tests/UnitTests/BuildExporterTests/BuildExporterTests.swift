import FixtureSupport
import Foundation
import XCTest
@testable import BuildExporter
@testable import WorkbenchModels

private final class LockedCollector<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []

    func append(_ item: T) {
        lock.withLock {
            items.append(item)
        }
    }

    func snapshot() -> [T] {
        lock.withLock { items }
    }
}

final class BuildExporterTests: XCTestCase {
    private func makeTempProbeWorkspace() throws -> (root: URL, projectDir: URL, outputDir: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("BuildExporterTests-\(UUID().uuidString)")
        let projectDir = root.appendingPathComponent("ProbeSource")
        let outputDir = root.appendingPathComponent("Output")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        try fm.copyItem(at: TestFixtures.probeSourceURL, to: projectDir)
        return (root, projectDir, outputDir)
    }

    // MARK: - Log Parsing & Model Tests

    func testBuildLogParserClassifiesErrorsWarningsAndInfo() throws {
        let errorCases = [
            "/tmp/OrchardLedger.swift:12:5: error: cannot find 'missingVar' in scope",
            "main.m:18:1: fatal error: 'Missing.h' file not found",
            "clang: error: linker command failed with exit code 1 (use -v to see invocation)",
            "error: No signing certificate \"iOS Development\" found",
            "** ARCHIVE FAILED **",
            "** BUILD FAILED **"
        ]
        for line in errorCases {
            let parsed = BuildLogParser.parse(line, stream: .stderr)
            XCTAssertTrue(parsed.isError, "Expected error for: \(line)")
            XCTAssertFalse(parsed.isWarning, "Did not expect warning for: \(line)")
            XCTAssertEqual(parsed.level, .error)
        }

        let warningCases = [
            "2026-12-11 17:05:54.433 appintentsmetadataprocessor[75002:959102] warning: Metadata extraction skipped, no AppIntents.framework dependency found",
            "warning: All interface orientations must be supported unless the app requires full screen. (in target 'OrchardProbe' from project 'OrchardProbe')",
            "/tmp/main.m:20:9: warning: unused variable 'x' [-Wunused-variable]",
            "ld: warning: search path '/nonexistent' not found"
        ]
        for line in warningCases {
            let parsed = BuildLogParser.parse(line, stream: .stdout)
            XCTAssertTrue(parsed.isWarning, "Expected warning for: \(line)")
            XCTAssertFalse(parsed.isError, "Did not expect error for: \(line)")
            XCTAssertEqual(parsed.level, .warning)
        }

        let infoCases = [
            "CompileC /tmp/main.o /tmp/main.m normal arm64 objective-c com.apple.compilers.llvm.clang.1_0.compiler",
            "    -Werror=return-type -DERROR_HANDLER_OK=1",
            "note: Building targets in dependency order",
            "** ARCHIVE SUCCEEDED **"
        ]
        for line in infoCases {
            let parsed = BuildLogParser.parse(line, stream: .stdout)
            XCTAssertEqual(parsed.level, .info, "Expected info for: \(line)")
            XCTAssertFalse(parsed.isError)
            XCTAssertFalse(parsed.isWarning)
        }

        // Codable + Equatable + Sendable round-trip
        let sample = BuildLogLine(text: "warning: sample", stream: .stderr, timestamp: 1700000000)
        let data = try JSONEncoder().encode(sample)
        let decoded = try JSONDecoder().decode(BuildLogLine.self, from: data)
        XCTAssertEqual(decoded, sample)
        XCTAssertTrue(decoded.isWarning)
    }

    // MARK: - Project Discovery Tests

    func testDiscoverProjectFromDirectoryAndXcodeproj() async throws {
        let (root, projectDir, _) = try makeTempProbeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = XcodeBuildService()

        let dirInfo = try await service.discoverProject(at: projectDir)
        XCTAssertEqual(dirInfo.containerKind, .project)
        XCTAssertTrue(dirInfo.containerPath.hasSuffix("OrchardProbe.xcodeproj"))
        XCTAssertEqual(dirInfo.name, "OrchardProbe")
        XCTAssertEqual(dirInfo.schemes, ["OrchardProbe"])
        XCTAssertEqual(dirInfo.targets, ["OrchardProbe"])
        XCTAssertTrue(dirInfo.configurations.contains("Release"))
        XCTAssertTrue(dirInfo.configurations.contains("Debug"))

        let xcodeprojURL = projectDir.appendingPathComponent("OrchardProbe.xcodeproj")
        let directInfo = try await service.discoverProject(at: xcodeprojURL)
        XCTAssertEqual(directInfo, dirInfo)

        // Codable check
        let encoded = try JSONEncoder().encode(dirInfo)
        let decoded = try JSONDecoder().decode(XcodeProjectInfo.self, from: encoded)
        XCTAssertEqual(decoded, dirInfo)
    }

    func testDiscoverProjectThrowsWhenMissing() async throws {
        let service = XcodeBuildService()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("NonExistent-\(UUID().uuidString)")
        do {
            _ = try await service.discoverProject(at: missing)
            XCTFail("Expected fileNotFound error")
        } catch let error as WorkbenchError {
            if case .fileNotFound = error {
                // expected
            } else {
                XCTFail("Unexpected WorkbenchError: \(error)")
            }
        }
    }

    // MARK: - Real xcodebuild Build & Export Tests

    func testBuildAndExportUnsignedDebugProducesIPAAndDSYM() async throws {
        let (root, projectDir, outputDir) = try makeTempProbeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        // Write an xcconfig to verify -xcconfig passthrough works end-to-end
        let xcconfigURL = root.appendingPathComponent("TestPass.xcconfig")
        try "GCC_PREPROCESSOR_DEFINITIONS = $(inherited) OBF_BUILD_EXPORTER_TEST=1\n".write(
            to: xcconfigURL,
            atomically: true,
            encoding: .utf8
        )

        let service = XcodeBuildService()
        let collectedLogs = LockedCollector<BuildLogLine>()

        // Use Debug configuration specifically to verify DEBUG_INFORMATION_FORMAT=dwarf-with-dsym overrides Debug's 'dwarf'
        let options = BuildExportOptions(
            projectPath: projectDir.path,
            scheme: "OrchardProbe",
            configuration: "Debug",
            outputDirectory: outputDir.path,
            signingMode: .unsigned,
            exportOptionsPlistPath: nil,
            xcconfigPath: xcconfigURL.path,
            architecture: "arm64"
        )

        let result = try await service.buildAndExport(options: options) { line in
            collectedLogs.append(line)
        }

        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.signingStatus, .unsigned)
        XCTAssertTrue(result.errors.isEmpty, "Unexpected build errors: \(result.errors)")
        XCTAssertFalse(result.warnings.isEmpty, "Expected standard Xcode warnings from OrchardProbe")

        let ipaPath = try XCTUnwrap(result.ipaPath)
        let dsymPath = try XCTUnwrap(result.dsymPath)
        let archivePath = try XCTUnwrap(result.archivePath)
        let appBundlePath = try XCTUnwrap(result.appBundlePath)

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: ipaPath), "Missing IPA at \(ipaPath)")
        XCTAssertTrue(fm.fileExists(atPath: dsymPath), "Missing dSYM at \(dsymPath)")
        XCTAssertTrue(fm.fileExists(atPath: archivePath), "Missing xcarchive at \(archivePath)")
        XCTAssertTrue(fm.fileExists(atPath: appBundlePath), "Missing .app at \(appBundlePath)")

        // Verify dSYM actually contains DWARF binary
        let dwarfBinary = URL(fileURLWithPath: dsymPath)
            .appendingPathComponent("Contents/Resources/DWARF/OrchardProbe")
        XCTAssertTrue(fm.fileExists(atPath: dwarfBinary.path), "Missing DWARF binary in .dSYM")

        // Verify unsigned app has no _CodeSignature
        let codeSigDir = URL(fileURLWithPath: appBundlePath).appendingPathComponent("_CodeSignature")
        XCTAssertFalse(fm.fileExists(atPath: codeSigDir.path))

        // Unpack IPA via ditto and verify Payload/OrchardProbe.app contents & arm64 architecture
        let unpackedDir = root.appendingPathComponent("UnpackedUnsigned")
        try fm.createDirectory(at: unpackedDir, withIntermediateDirectories: true)
        let unzipRes = try await ProcessRunner.run(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", ipaPath, unpackedDir.path]
        )
        XCTAssertEqual(unzipRes.exitCode, 0)

        let payloadApp = unpackedDir.appendingPathComponent("Payload/OrchardProbe.app")
        for expectedFile in ["OrchardProbe", "Info.plist", "PkgInfo", "pebble.png", "probe.js", "references.json"] {
            XCTAssertTrue(
                fm.fileExists(atPath: payloadApp.appendingPathComponent(expectedFile).path),
                "Missing \(expectedFile) inside unpacked IPA"
            )
        }

        let lipoRes = try await ProcessRunner.run(
            executablePath: "/usr/bin/lipo",
            arguments: ["-archs", payloadApp.appendingPathComponent("OrchardProbe").path]
        )
        XCTAssertEqual(lipoRes.exitCode, 0)
        XCTAssertTrue(lipoRes.stdout.contains("arm64"))

        // Verify streaming captured ** ARCHIVE SUCCEEDED **
        let logs = collectedLogs.snapshot()
        XCTAssertTrue(logs.contains(where: { $0.text.contains("ARCHIVE SUCCEEDED") }))
        XCTAssertTrue(logs.contains(where: { $0.isWarning }))
    }

    func testBuildAndExportAdHocSignsAndVerifiesWithCodesign() async throws {
        let (root, projectDir, outputDir) = try makeTempProbeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = XcodeBuildService()
        let options = BuildExportOptions(
            projectPath: projectDir.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: outputDir.path,
            signingMode: .adHoc,
            architecture: "arm64"
        )

        let result = try await service.buildAndExport(options: options)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.signingStatus, .adHocSigned)

        let ipaPath = try XCTUnwrap(result.ipaPath)
        let dsymPath = try XCTUnwrap(result.dsymPath)
        let appBundlePath = try XCTUnwrap(result.appBundlePath)

        XCTAssertTrue(FileManager.default.fileExists(atPath: ipaPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dsymPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appBundlePath))

        // Verify codesign on exported .app
        let verifyApp = try await ProcessRunner.run(
            executablePath: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appBundlePath]
        )
        XCTAssertEqual(verifyApp.exitCode, 0, "codesign --verify failed on .app: \(verifyApp.stderr)")

        // Unpack IPA and verify codesign on Payload/OrchardProbe.app inside the IPA
        let unpackedDir = root.appendingPathComponent("UnpackedAdHoc")
        try FileManager.default.createDirectory(at: unpackedDir, withIntermediateDirectories: true)
        let unzipRes = try await ProcessRunner.run(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", ipaPath, unpackedDir.path]
        )
        XCTAssertEqual(unzipRes.exitCode, 0)

        let payloadApp = unpackedDir.appendingPathComponent("Payload/OrchardProbe.app")
        let verifyPayload = try await ProcessRunner.run(
            executablePath: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", payloadApp.path]
        )
        XCTAssertEqual(verifyPayload.exitCode, 0, "codesign --verify failed on unpacked IPA payload: \(verifyPayload.stderr)")
    }

    func testBuildAndExportAutomaticFallsBackCleanlyToUnsigned() async throws {
        let (root, projectDir, outputDir) = try makeTempProbeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = XcodeBuildService()
        let options = BuildExportOptions(
            projectPath: projectDir.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: outputDir.path,
            signingMode: .automatic,
            architecture: "arm64"
        )

        let result = try await service.buildAndExport(options: options)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.signingStatus, .unsigned)
        XCTAssertTrue(
            result.warnings.contains(where: { $0.localizedCaseInsensitiveContains("falling back") }),
            "Expected fallback warning in result.warnings: \(result.warnings)"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(result.ipaPath)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(result.dsymPath)))
    }

    func testBuildAndExportStreamDeliversRealTimeLogsAndCapturesCompilerErrors() async throws {
        let (root, projectDir, outputDir) = try makeTempProbeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        // First test streaming success
        let service = XcodeBuildService()
        let successOptions = BuildExportOptions(
            projectPath: projectDir.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: outputDir.path,
            signingMode: .unsigned,
            architecture: "arm64"
        )

        var streamedLines: [BuildLogLine] = []
        for try await line in service.buildAndExportStream(options: successOptions) {
            streamedLines.append(line)
        }
        XCTAssertFalse(streamedLines.isEmpty)
        XCTAssertTrue(streamedLines.contains(where: { $0.text.contains("ARCHIVE SUCCEEDED") }))

        // Now introduce a syntax error into OrchardLedger.swift and verify error log capture + xcodebuildFailed
        let swiftFile = projectDir.appendingPathComponent("OrchardLedger.swift")
        let brokenSwift = "import Foundation\nlet broken: Int = \"not_an_int\"\n"
        try brokenSwift.write(to: swiftFile, atomically: true, encoding: .utf8)

        let errorCollector = LockedCollector<BuildLogLine>()
        do {
            _ = try await service.buildAndExport(options: successOptions) { line in
                errorCollector.append(line)
            }
            XCTFail("Expected xcodebuildFailed on broken Swift source")
        } catch let error as WorkbenchError {
            if case let .xcodebuildFailed(exitCode, logTail) = error {
                XCTAssertNotEqual(exitCode, 0)
                XCTAssertFalse(logTail.isEmpty)
            } else {
                XCTFail("Unexpected WorkbenchError: \(error)")
            }
        }

        let errorLines = errorCollector.snapshot().filter(\.isError)
        XCTAssertFalse(errorLines.isEmpty, "Expected streamed error BuildLogLines on failed build")
    }

    func testBuildLogLineCodableBackwardCompatibilityAndParserStageTagging() throws {
        // Legacy JSON without optional stageId and pipeline fields must decode cleanly
        let legacyJSON = Data("""
        {
          "text": "warning: legacy line",
          "stream": "stderr",
          "level": "warning",
          "timestamp": 1700000000
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(BuildLogLine.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.text, "warning: legacy line")
        XCTAssertEqual(decodedLegacy.stream, .stderr)
        XCTAssertEqual(decodedLegacy.level, .warning)
        XCTAssertEqual(decodedLegacy.timestamp, 1700000000)
        XCTAssertNil(decodedLegacy.stageId)
        XCTAssertNil(decodedLegacy.pipeline)

        let tagged = BuildLogParser.parse(
            "/tmp/Foo.swift:4:1: error: cannot find 'bar'",
            stream: .stderr,
            timestamp: 1700000123,
            stageId: "build.archive",
            pipeline: .xcodeBuildExport
        )
        XCTAssertEqual(tagged.level, .error)
        XCTAssertTrue(tagged.isError)
        XCTAssertEqual(tagged.stageId, "build.archive")
        XCTAssertEqual(tagged.pipeline, .xcodeBuildExport)

        let encoded = try JSONEncoder().encode(tagged)
        let roundTripped = try JSONDecoder().decode(BuildLogLine.self, from: encoded)
        XCTAssertEqual(roundTripped, tagged)
    }

    func testBuildAndExportOnProgressFailureAndFullFourStageFlow() async throws {
        let service = XcodeBuildService()

        // 1. Failure on empty scheme emits build.prepare -> .failed
        let emptySchemeProgress = LockedCollector<ExecutionProgressEvent>()
        let emptySchemeLogs = LockedCollector<BuildLogLine>()
        do {
            _ = try await service.buildAndExport(
                options: BuildExportOptions(
                    projectPath: "/tmp/NonExistent-\(UUID().uuidString)",
                    scheme: "   ",
                    configuration: "Release",
                    outputDirectory: "/tmp/out",
                    signingMode: .unsigned
                ),
                onProgress: { event in
                    emptySchemeProgress.append(event)
                },
                onLog: { line in
                    emptySchemeLogs.append(line)
                }
            )
            XCTFail("Expected invalidArguments error for empty scheme")
        } catch let error as WorkbenchError {
            guard case .invalidArguments = error else {
                return XCTFail("Expected invalidArguments, got \(error)")
            }
        }

        let emptyEvents = emptySchemeProgress.snapshot()
        XCTAssertTrue(emptyEvents.contains(where: { $0.pipeline == .xcodeBuildExport && $0.stageId == "build.prepare" && $0.status == .running }))
        XCTAssertTrue(emptyEvents.contains(where: { $0.pipeline == .xcodeBuildExport && $0.stageId == "build.prepare" && $0.status == .failed && $0.logLevel == .error }))

        var emptyState = ExecutionPipelineState.initial(for: .xcodeBuildExport)
        for event in emptyEvents {
            emptyState.apply(event)
        }
        XCTAssertFalse(emptyState.telemetry.isRunning)
        XCTAssertEqual(emptyState.telemetry.succeeded, false)
        XCTAssertEqual(emptyState.telemetry.activeStageId, "build.prepare")
        XCTAssertGreaterThanOrEqual(emptyState.telemetry.errorCount, 1)

        // 2. Failure on missing project path emits build.prepare -> .failed and stage-tagged BuildLogLine
        let missingProjectPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("MissingBuildProj-\(UUID().uuidString)")
        let missingProgress = LockedCollector<ExecutionProgressEvent>()
        let missingLogs = LockedCollector<BuildLogLine>()
        do {
            _ = try await service.buildAndExport(
                options: BuildExportOptions(
                    projectPath: missingProjectPath.path,
                    scheme: "OrchardProbe",
                    configuration: "Release",
                    outputDirectory: FileManager.default.temporaryDirectory.path,
                    signingMode: .unsigned
                ),
                onProgress: { event in
                    missingProgress.append(event)
                },
                onLog: { line in
                    missingLogs.append(line)
                }
            )
            XCTFail("Expected fileNotFound error for missing project")
        } catch let error as WorkbenchError {
            guard case .fileNotFound = error else {
                return XCTFail("Expected fileNotFound, got \(error)")
            }
        }

        let missingEvents = missingProgress.snapshot()
        XCTAssertTrue(missingEvents.contains(where: { $0.stageId == "build.prepare" && $0.status == .running }))
        XCTAssertTrue(missingEvents.contains(where: { $0.stageId == "build.prepare" && $0.status == .failed && $0.logLevel == .error }))

        var missingState = ExecutionPipelineState.initial(for: .xcodeBuildExport)
        for event in missingEvents {
            missingState.apply(event)
        }
        XCTAssertFalse(missingState.telemetry.isRunning)
        XCTAssertEqual(missingState.telemetry.succeeded, false)
        XCTAssertEqual(missingState.telemetry.activeStageId, "build.prepare")
        XCTAssertGreaterThanOrEqual(missingState.telemetry.errorCount, 1)

        // 3. Full 4-stage flow on ProbeSource verifies build.prepare -> build.archive -> build.export -> build.verify
        let (root, projectDir, outputDir) = try makeTempProbeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let fullProgress = LockedCollector<ExecutionProgressEvent>()
        let fullLogs = LockedCollector<BuildLogLine>()
        let result = try await service.buildAndExport(
            options: BuildExportOptions(
                projectPath: projectDir.path,
                scheme: "OrchardProbe",
                configuration: "Release",
                outputDirectory: outputDir.path,
                signingMode: .unsigned,
                architecture: "arm64"
            ),
            onProgress: { event in
                fullProgress.append(event)
            },
            onLog: { line in
                fullLogs.append(line)
            }
        )
        XCTAssertTrue(result.succeeded)

        let capturedProgress = fullProgress.snapshot()
        let capturedLogs = fullLogs.snapshot()
        let expectedStages = ["build.prepare", "build.archive", "build.export", "build.verify"]
        XCTAssertTrue(capturedProgress.allSatisfy { $0.pipeline == .xcodeBuildExport })
        for stageId in expectedStages {
            XCTAssertTrue(
                capturedProgress.contains(where: { $0.stageId == stageId && $0.status == .completed }),
                "Expected completed event for stage \(stageId)"
            )
        }
        XCTAssertTrue(capturedLogs.contains(where: { $0.stageId == "build.archive" && $0.pipeline == .xcodeBuildExport }))

        var fullState = ExecutionPipelineState.initial(for: .xcodeBuildExport)
        for event in capturedProgress {
            fullState.apply(event)
        }
        XCTAssertTrue(fullState.stages.allSatisfy { $0.status == .completed })
        XCTAssertEqual(fullState.telemetry.overallProgress, 1.0, accuracy: 1e-9)
        XCTAssertFalse(fullState.telemetry.isRunning)
        XCTAssertEqual(fullState.telemetry.succeeded, true)
        XCTAssertGreaterThan(fullState.telemetry.artifactsProduced, 0)
    }

    // MARK: - App Store IPA Inspection & Upload Service Tests

    func testInspectIPAExtractsBundleInfoArchAndSigningWarnings() async throws {
        let ipaURL = try TestFixtures.orchardProbeIPAURL

        let service = AppStoreUploadService()
        let info = try await service.inspectIPA(at: ipaURL)
        XCTAssertGreaterThan(info.fileSizeBytes, 0)
        XCTAssertFalse(info.appDisplayName.isEmpty)
        XCTAssertFalse(info.bundleIdentifier.isEmpty)
        XCTAssertTrue(info.architectures.contains("arm64"))
        // OrchardProbe.ipa is an unsigned/test fixture, so readiness warnings must flag non-App Store distribution signing
        XCTAssertFalse(info.isReadyForAppStoreUpload)
        XCTAssertFalse(info.readinessWarnings.isEmpty)
    }

    func testBuildAltoolCommandRedactsPasswordAndSupportsAuthModes() throws {
        // 1. Apple ID + raw App-Specific Password must use @env and never leak password in arguments
        let pwdReq = IPAUploadRequest(
            ipaPath: "/tmp/Demo.ipa",
            action: .uploadToAppStore,
            authMode: .appleIDPassword,
            appleID: "dev@example.com",
            appSpecificPassword: "abcd-efgh-ijkl-mnop",
            useKeychainItem: false,
            providerPublicID: "TEAM123",
            waitForProcessing: true
        )
        let pwdSpec = try AppStoreUploadService.buildAltoolCommand(for: pwdReq)
        XCTAssertTrue(pwdSpec.arguments.contains("--upload-package"))
        XCTAssertTrue(pwdSpec.arguments.contains("--wait"))
        XCTAssertTrue(pwdSpec.arguments.contains("-p"))
        XCTAssertTrue(pwdSpec.arguments.contains("@env:\(AppStoreUploadService.passwordEnvVarName)"))
        XCTAssertTrue(pwdSpec.arguments.contains("--provider-public-id"))
        XCTAssertFalse(pwdSpec.arguments.contains("abcd-efgh-ijkl-mnop"))
        XCTAssertFalse(pwdSpec.redactedDisplayCommand.contains("abcd-efgh-ijkl-mnop"))
        XCTAssertEqual(pwdSpec.environmentOverrides[AppStoreUploadService.passwordEnvVarName], "abcd-efgh-ijkl-mnop")

        // 2. Keychain item mode
        let kcReq = IPAUploadRequest(
            ipaPath: "/tmp/Demo.ipa",
            action: .validateOnly,
            authMode: .appleIDPassword,
            appleID: "dev@example.com",
            useKeychainItem: true,
            keychainItemName: "MY_ASC_PASS"
        )
        let kcSpec = try AppStoreUploadService.buildAltoolCommand(for: kcReq)
        XCTAssertTrue(kcSpec.arguments.contains("--validate-app"))
        XCTAssertTrue(kcSpec.arguments.contains("@keychain:MY_ASC_PASS"))
        XCTAssertNil(kcSpec.environmentOverrides[AppStoreUploadService.passwordEnvVarName])

        // 3. API Key + .p8 + Aspera transport
        let mockKeys = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: mockKeys, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mockKeys) }
        let tmpP8 = mockKeys.appendingPathComponent("AuthKey_TEST123456.p8")
        try "Mock file for the command builder".write(to: tmpP8, atomically: true, encoding: .utf8)

        let apiReq = IPAUploadRequest(
            ipaPath: "/tmp/Demo.ipa",
            action: .uploadToAppStore,
            authMode: .apiKey,
            apiKeyID: "TEST123456",
            apiIssuerID: "11111111-2222-3333-4444-555555555555",
            p8FilePath: tmpP8.path,
            transport: .aspera,
            throttleKbps: 50000
        )
        let apiSpec = try AppStoreUploadService.buildAltoolCommand(for: apiReq)
        XCTAssertTrue(apiSpec.arguments.contains("--api-key"))
        XCTAssertTrue(apiSpec.arguments.contains("TEST123456"))
        XCTAssertTrue(apiSpec.arguments.contains("--p8-file-path"))
        XCTAssertTrue(apiSpec.arguments.contains("--transport"))
        XCTAssertTrue(apiSpec.arguments.contains("Aspera"))
        XCTAssertTrue(apiSpec.arguments.contains("--throttle"))
        XCTAssertEqual(apiSpec.environmentOverrides["API_PRIVATE_KEYS_DIR"], tmpP8.deletingLastPathComponent().path)
    }

    func testExecuteUploadWithMockExecutableStreamsFourStagesAndDeliveryUUID() async throws {
        let ipaURL = try TestFixtures.orchardProbeIPAURL

        let mockScript = FileManager.default.temporaryDirectory.appendingPathComponent("mock-xcrun-\(UUID().uuidString).sh")
        let scriptBody = """
        #!/bin/sh
        if [ -z "$OBF_ASC_APP_PASSWORD" ]; then
          echo "ERROR: missing password env" >&2
          exit 1
        fi
        echo "Uploading package... 25% (640 kB/s)"
        echo "Uploading package... 80% (2.4 MB/s)"
        echo "Delivery UUID: 11111111-2222-3333-4444-555555555555"
        echo "No errors uploading package (100%)."
        exit 0
        """
        try scriptBody.write(to: mockScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockScript.path)
        defer { try? FileManager.default.removeItem(at: mockScript) }

        let service = AppStoreUploadService()
        let events = LockedCollector<ExecutionProgressEvent>()
        let logs = LockedCollector<BuildLogLine>()

        let req = IPAUploadRequest(
            ipaPath: ipaURL.path,
            action: .uploadToAppStore,
            authMode: .appleIDPassword,
            appleID: "tester@example.com",
            appSpecificPassword: "mock-app-password"
        )
        let result = try await service.executeUploadOrValidation(
            request: req,
            executablePath: mockScript.path,
            onProgress: { events.append($0) },
            onLog: { logs.append($0) }
        )

        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.deliveryUUID, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(result.averageSpeedDescription, "2.4 MB/s")

        var state = ExecutionPipelineState.initial(for: .appStoreUpload)
        for ev in events.snapshot() {
            state.apply(ev)
        }
        XCTAssertTrue(state.stages.allSatisfy { $0.status == .completed })
        XCTAssertEqual(state.telemetry.overallProgress, 1.0, accuracy: 1e-9)
        XCTAssertEqual(state.telemetry.succeeded, true)
        XCTAssertFalse(logs.snapshot().contains(where: { $0.text.contains("mock-app-password") }))
    }
}
