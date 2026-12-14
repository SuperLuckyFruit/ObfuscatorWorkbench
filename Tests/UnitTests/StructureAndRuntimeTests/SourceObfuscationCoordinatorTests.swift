import FixtureSupport
import BuildExporter
import Foundation
import JavaScriptCore
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels
import XCTest
@testable import StructureAndRuntime

final class StructureAndRuntimeTests_Coordinator: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(prefix: String = "CoordTest") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func copyFixture(from path: String, into parent: URL, name: String) throws -> URL {
        let src = URL(fileURLWithPath: path)
        let dst = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: src, to: dst)
        return dst
    }

    func testCloneObfuscationOnSwiftCompareBuildsCleanlyWithXcodebuild() async throws {
        let root = try makeTempDir(prefix: "AC2Clone")
        let sourceCopy = try copyFixture(from: TestFixtures.swiftCompareURL.path, into: root, name: "SwiftCompareSource")
        let cloneDest = root.appendingPathComponent("SwiftCompareClone", isDirectory: true)
        let exportOut = root.appendingPathComponent("ExportOut", isDirectory: true)

        let baselineHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)

        let db = try ProfileDatabase.inMemory()
        let coordinator = SourceObfuscationCoordinator(database: db)

        var options = ObfuscationOptions()
        options.functionSplitting = true
        options.controlFlowObfuscation = true
        options.antiDCEInjection = true
        options.antiDCEClassCount = 2
        options.encryptStrings = true
        options.mutateImages = true
        options.obfuscateJS = true
        options.regenerateProjectUUIDs = true

        let summary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: sourceCopy,
            outputDirectory: cloneDest,
            profileId: "prof-ac2-inline",
            workspaceMode: .clone,
            complianceTier: .appstoreCompliant,
            runtimeMode: .polymorphicInline,
            randomSeed: "ac2-seed-alpha",
            reuseFixedMapping: true,
            options: options
        ))

        // 1. Source directory must remain 100% untouched
        let afterSourceHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertEqual(baselineHashes, afterSourceHashes, "Clone mode must never modify source directory")

        XCTAssertNil(summary.snapshotId)
        XCTAssertGreaterThan(summary.symbolsRenamed, 0)
        XCTAssertGreaterThan(summary.resourcesUpdated, 0)

        // 2. Database persisted mappings
        let savedMappings = try db.listSymbolMappings(profileId: summary.profileId)
        XCTAssertEqual(savedMappings.count, summary.appliedMappings.count)
        let savedResources = try db.listResourceMappings(profileId: summary.profileId)
        XCTAssertGreaterThan(savedResources.count, 0)

        // 3. pbxproj integrity clean
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: cloneDest), [])

        // 4. probe.js obfuscated and still prints pebbles:7
        let jsText = try String(contentsOf: cloneDest.appendingPathComponent("probe.js"), encoding: .utf8)
        let origJS = try String(contentsOf: sourceCopy.appendingPathComponent("probe.js"), encoding: .utf8)
        XCTAssertNotEqual(jsText, origJS)
        var captured: [String] = []
        let jsCtx = JSContext()!
        jsCtx.evaluateScript("var __out = []; var console = { log: function(v) { __out.push(String(v)); } };")
        jsCtx.evaluateScript(jsText)
        if let arr = jsCtx.objectForKeyedSubscript("__out")?.toArray() as? [String] {
            captured = arr
        }
        XCTAssertEqual(captured, ["pebbles:7"])

        // 5. Compile cloned project with XcodeBuildService (xcodebuild -sdk iphoneos -arch arm64)
        let buildRes = try await XcodeBuildService().buildAndExport(options: BuildExportOptions(
            projectPath: cloneDest.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: exportOut.path,
            signingMode: .unsigned,
            architecture: "arm64"
        ))
        XCTAssertTrue(buildRes.succeeded, "xcodebuild failed: \(buildRes.errors)")
        XCTAssertNotNil(buildRes.ipaPath)
        XCTAssertNotNil(buildRes.dsymPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: buildRes.ipaPath!))
    }

    func testStandaloneSDKModeBuildsCleanlyWithXcodebuild() async throws {
        let root = try makeTempDir(prefix: "AC4SDK")
        let sourceCopy = try copyFixture(from: TestFixtures.probeSourceURL.path, into: root, name: "ProbeSource")
        let cloneDest = root.appendingPathComponent("ProbeSDKClone", isDirectory: true)
        let exportOut = root.appendingPathComponent("ExportSDKOut", isDirectory: true)

        let db = try ProfileDatabase.inMemory()
        let coordinator = SourceObfuscationCoordinator(database: db)

        var options = ObfuscationOptions()
        options.antiDCEInjection = true
        options.antiDCEClassCount = 1
        options.encryptStrings = true

        let summary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: sourceCopy,
            outputDirectory: cloneDest,
            profileId: "prof-sdk-probe",
            workspaceMode: .clone,
            complianceTier: .appstoreCompliant,
            runtimeMode: .standaloneSDK,
            randomSeed: "sdk-build-seed",
            options: options
        ))

        XCTAssertGreaterThan(summary.symbolsRenamed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloneDest.appendingPathComponent("RuntimeShield.xcframework").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloneDest.appendingPathComponent("RuntimeShield.dat").path))
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: cloneDest), [])

        let buildRes = try await XcodeBuildService().buildAndExport(options: BuildExportOptions(
            projectPath: cloneDest.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: exportOut.path,
            signingMode: .unsigned,
            architecture: "arm64"
        ))
        XCTAssertTrue(buildRes.succeeded, "xcodebuild standaloneSDK failed: \(buildRes.errors)")
        XCTAssertNotNil(buildRes.ipaPath)
    }

    func testFixedMappingReuseVariantIsolationAndInPlaceRollback() async throws {
        let root = try makeTempDir(prefix: "AC7Reuse")
        let sourceCopy = try copyFixture(from: TestFixtures.swiftCompareURL.path, into: root, name: "FixtureSrc")
        let cloneA1 = root.appendingPathComponent("CloneA1", isDirectory: true)
        let cloneA2 = root.appendingPathComponent("CloneA2", isDirectory: true)
        let cloneB = root.appendingPathComponent("CloneB", isDirectory: true)
        let backupRoot = root.appendingPathComponent("Backups", isDirectory: true)

        let db = try ProfileDatabase.inMemory()
        let coordinator = SourceObfuscationCoordinator(database: db)

        var opts = ObfuscationOptions()
        opts.antiDCEInjection = false
        opts.encryptStrings = false
        opts.mutateImages = false
        opts.obfuscateJS = false

        // Run 1 for profile A
        let sumA1 = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: sourceCopy,
            outputDirectory: cloneA1,
            profileId: "prof-A",
            workspaceMode: .clone,
            randomSeed: "seed-A",
            reuseFixedMapping: true,
            options: opts
        ))

        // Run 2 for profile A (reusing fixed mappings)
        let sumA2 = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: sourceCopy,
            outputDirectory: cloneA2,
            profileId: "prof-A",
            workspaceMode: .clone,
            randomSeed: "seed-A-changed-ignored",
            reuseFixedMapping: true,
            options: opts
        ))

        let mapA1 = Dictionary(uniqueKeysWithValues: sumA1.appliedMappings.map { ("\($0.language.rawValue):\($0.symbolKind.rawValue):\($0.originalName)", $0.obfuscatedName) })
        let mapA2 = Dictionary(uniqueKeysWithValues: sumA2.appliedMappings.map { ("\($0.language.rawValue):\($0.symbolKind.rawValue):\($0.originalName)", $0.obfuscatedName) })
        XCTAssertEqual(mapA1, mapA2, "reuseFixedMapping == true must yield 100% identical mappings")

        // Run profile B with distinct seed -> disjoint obfuscated names
        let sumB = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: sourceCopy,
            outputDirectory: cloneB,
            profileId: "prof-B",
            workspaceMode: .clone,
            randomSeed: "seed-B-totally-different",
            reuseFixedMapping: false,
            options: opts
        ))
        let namesA = Set(sumA1.appliedMappings.map(\.obfuscatedName))
        let namesB = Set(sumB.appliedMappings.map(\.obfuscatedName))
        XCTAssertTrue(namesA.isDisjoint(with: namesB), "Distinct seeds should produce disjoint symbol names: overlap=\(namesA.intersection(namesB))")

        // In-place snapshot + rollback
        let origHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        let inplaceSummary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: sourceCopy,
            profileId: "prof-inplace",
            workspaceMode: .inplaceWithSnapshot,
            randomSeed: "inplace-seed",
            snapshotBackupRoot: backupRoot
        ))
        let snapshotId = try XCTUnwrap(inplaceSummary.snapshotId)
        let mutatedHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertNotEqual(origHashes, mutatedHashes)

        try SnapshotManager(database: db).rollback(snapshotId: snapshotId, targetDir: sourceCopy)
        let restoredHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertEqual(origHashes, restoredHashes, "Rollback must restore 100% per-file SHA-256 match")
    }

    func testRenameFilesAndDirectoriesPropagatesResourceMappingsToFlutterAndUniApp() async throws {
        let root = try makeTempDir(prefix: "RegResProp")
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let pngData = try XCTUnwrap(Data(base64Encoded: pngBase64))

        // 1. Flutter fixture
        let flutterSrc = root.appendingPathComponent("FlutterApp", isDirectory: true)
        let flutterOut = root.appendingPathComponent("FlutterOut", isDirectory: true)
        try FileManager.default.createDirectory(at: flutterSrc.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: flutterSrc.appendingPathComponent("assets"), withIntermediateDirectories: true)

        try """
        name: orchard_flutter
        flutter:
          assets:
            - assets/hero_banner.png
        """.write(to: flutterSrc.appendingPathComponent("pubspec.yaml"), atomically: true, encoding: .utf8)

        try """
        class OrchardWidget {
          String bannerPath() {
            return "assets/hero_banner.png";
          }
        }
        """.write(to: flutterSrc.appendingPathComponent("lib/main.dart"), atomically: true, encoding: .utf8)
        try pngData.write(to: flutterSrc.appendingPathComponent("assets/hero_banner.png"))

        let db = try ProfileDatabase.inMemory()
        let coordinator = SourceObfuscationCoordinator(database: db)

        var opts = ObfuscationOptions()
        opts.renameFilesAndDirectories = true
        opts.encryptStrings = false
        opts.antiDCEInjection = false
        opts.mutateImages = false

        let flutterSummary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: flutterSrc,
            outputDirectory: flutterOut,
            profileId: "prof-flutter-res",
            workspaceMode: .clone,
            randomSeed: "flutter-res-seed",
            options: opts
        ))

        let imageMapping = try XCTUnwrap(flutterSummary.appliedResources.first(where: { $0.originalPath == "assets/hero_banner.png" }))
        XCTAssertNotEqual(imageMapping.obfuscatedPath, "assets/hero_banner.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: flutterOut.appendingPathComponent("assets/hero_banner.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: flutterOut.appendingPathComponent(imageMapping.obfuscatedPath).path))

        let updatedPubspec = try String(contentsOf: flutterOut.appendingPathComponent("pubspec.yaml"), encoding: .utf8)
        let updatedDart = try String(contentsOf: flutterOut.appendingPathComponent("lib/main.dart"), encoding: .utf8)
        XCTAssertTrue(updatedPubspec.contains(imageMapping.obfuscatedPath))
        XCTAssertFalse(updatedPubspec.contains("assets/hero_banner.png"))
        XCTAssertTrue(updatedDart.contains(imageMapping.obfuscatedPath))
        XCTAssertFalse(updatedDart.contains("assets/hero_banner.png"))

        // 2. UniApp fixture
        let uniSrc = root.appendingPathComponent("UniApp", isDirectory: true)
        let uniOut = root.appendingPathComponent("UniOut", isDirectory: true)
        let wwwDir = uniSrc.appendingPathComponent("Pandora/apps/Hello/www", isDirectory: true)
        try FileManager.default.createDirectory(at: wwwDir.appendingPathComponent("static"), withIntermediateDirectories: true)
        try """
        {
          "id": "__UNI__ORCHARD",
          "launch_path": "static/splash_logo.png"
        }
        """.write(to: wwwDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try """
        <html><body><img src="static/splash_logo.png"/></body></html>
        """.write(to: wwwDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try pngData.write(to: wwwDir.appendingPathComponent("static/splash_logo.png"))

        let uniSummary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: uniSrc,
            outputDirectory: uniOut,
            profileId: "prof-uni-res",
            workspaceMode: .clone,
            randomSeed: "uni-res-seed",
            options: opts
        ))
        let uniMapping = try XCTUnwrap(uniSummary.appliedResources.first(where: { $0.originalPath.hasSuffix("static/splash_logo.png") }))
        let newLogoName = (uniMapping.obfuscatedPath as NSString).lastPathComponent
        let updatedManifest = try String(contentsOf: uniOut.appendingPathComponent("Pandora/apps/Hello/www/manifest.json"), encoding: .utf8)
        let updatedHTML = try String(contentsOf: uniOut.appendingPathComponent("Pandora/apps/Hello/www/index.html"), encoding: .utf8)
        XCTAssertFalse(updatedManifest.contains("static/splash_logo.png"))
        XCTAssertTrue(updatedManifest.contains("static/\(newLogoName)"))
        XCTAssertFalse(updatedHTML.contains("static/splash_logo.png"))
        XCTAssertTrue(updatedHTML.contains("static/\(newLogoName)"))
    }

    private final class LockedProgressCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [ExecutionProgressEvent] = []

        func append(_ event: ExecutionProgressEvent) {
            lock.withLock {
                events.append(event)
            }
        }

        func snapshot() -> [ExecutionProgressEvent] {
            lock.withLock { events }
        }
    }

    func testObfuscateSourceEmitsProgressEventsAcrossAllFiveStages() async throws {
        let root = try makeTempDir(prefix: "M2SourceProgress")
        let sourceCopy = try copyFixture(from: TestFixtures.swiftCompareURL.path, into: root, name: "SwiftCompareSrc")
        let cloneDest = root.appendingPathComponent("SwiftCompareOut", isDirectory: true)

        let db = try ProfileDatabase.inMemory()
        let coordinator = SourceObfuscationCoordinator(database: db)

        let collector = LockedProgressCollector()

        var options = ObfuscationOptions()
        options.antiDCEInjection = true
        options.antiDCEClassCount = 1
        options.encryptStrings = true
        options.mutateImages = true
        options.obfuscateJS = true
        options.regenerateProjectUUIDs = true

        _ = try await coordinator.obfuscateSource(
            SourceObfuscationRequest(
                sourceProjectPath: sourceCopy,
                outputDirectory: cloneDest,
                profileId: "prof-m2-progress",
                workspaceMode: .clone,
                complianceTier: .appstoreCompliant,
                runtimeMode: .polymorphicInline,
                randomSeed: "m2-source-progress-seed",
                options: options
            )
        ) { event in
            collector.append(event)
        }

        let captured = collector.snapshot()
        XCTAssertFalse(captured.isEmpty)
        XCTAssertTrue(captured.allSatisfy { $0.pipeline == .sourceObfuscation })

        let expectedStages = ["source.scan", "source.plan", "source.transform", "source.structure", "source.verify"]
        for stageId in expectedStages {
            XCTAssertTrue(
                captured.contains(where: { $0.stageId == stageId && $0.status == .completed }),
                "Expected completed event for stage \(stageId)"
            )
        }

        var state = ExecutionPipelineState.initial(for: .sourceObfuscation)
        for event in captured {
            state.apply(event)
        }

        XCTAssertEqual(state.stages.map(\.id), expectedStages)
        XCTAssertTrue(state.stages.allSatisfy { $0.status == .completed })
        XCTAssertEqual(state.telemetry.overallProgress, 1.0, accuracy: 1e-9)
        XCTAssertFalse(state.telemetry.isRunning)
        XCTAssertEqual(state.telemetry.succeeded, true)
        XCTAssertGreaterThan(state.telemetry.filesProcessed, 0)
        XCTAssertGreaterThan(state.telemetry.symbolsProcessed, 0)
        XCTAssertGreaterThan(state.telemetry.resourcesProcessed, 0)
        XCTAssertGreaterThan(state.telemetry.artifactsProduced, 0)
    }

    func testObfuscateSourceFailureEmitsFailedStageEvent() async throws {
        let missingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MissingSource-\(UUID().uuidString)", isDirectory: true)
        let db = try ProfileDatabase.inMemory()
        let coordinator = SourceObfuscationCoordinator(database: db)

        let collector = LockedProgressCollector()

        do {
            _ = try await coordinator.obfuscateSource(
                SourceObfuscationRequest(
                    sourceProjectPath: missingDir,
                    profileId: "prof-m2-fail",
                    workspaceMode: .clone
                )
            ) { event in
                collector.append(event)
            }
            XCTFail("Expected fileNotFound error for missing source directory")
        } catch let error as WorkbenchError {
            guard case .fileNotFound = error else {
                return XCTFail("Unexpected WorkbenchError: \(error)")
            }
        }

        let captured = collector.snapshot()
        XCTAssertTrue(captured.contains(where: { $0.stageId == "source.scan" && $0.status == .running }))
        XCTAssertTrue(captured.contains(where: { $0.stageId == "source.scan" && $0.status == .failed && $0.logLevel == .error }))

        var state = ExecutionPipelineState.initial(for: .sourceObfuscation)
        for event in captured {
            state.apply(event)
        }
        XCTAssertFalse(state.telemetry.isRunning)
        XCTAssertEqual(state.telemetry.succeeded, false)
        XCTAssertEqual(state.telemetry.activeStageId, "source.scan")
        XCTAssertGreaterThanOrEqual(state.telemetry.errorCount, 1)
    }
}
