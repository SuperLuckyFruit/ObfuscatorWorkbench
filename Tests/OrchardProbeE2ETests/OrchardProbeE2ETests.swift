import FixtureSupport
import AuditAndReport
import BinaryIPAPipeline
import BuildExporter
import CryptoKit
import Foundation
import JavaScriptCore
import LanguageEngines
import MachO
import ProfileStore
import ProjectAndAssetSync
import StructureAndRuntime
import WorkbenchModels
import XCTest

final class OrchardProbeE2ETests: OrchardProbeE2ETestCase {

    // MARK: - AC-1: Dual IPA Diff & Reports

    func testAC1_DualIPADiffAndReports() async throws {
        let tmp = try makeTempDir(prefix: "AC1")
        let dbPath = tmp.appendingPathComponent("ac1.sqlite3").path
        let baselineIPA = try copyReadOnlyFixture(TestFixtures.orchardProbeIPAURL, into: tmp, named: "OrchardProbe.ipa")
        let targetIPA = try copyReadOnlyFixture(TestFixtures.orchardVariantIPAURL, into: tmp, named: "OrchardVariant.ipa")
        let expectedJSONCopy = try copyReadOnlyFixture(TestFixtures.expectedComparisonJSONURL, into: tmp, named: "expected.json")

        let htmlURL = tmp.appendingPathComponent("reports/audit.html")
        let jsonURL = tmp.appendingPathComponent("reports/audit.json")
        let csvURL = tmp.appendingPathComponent("reports/audit.csv")

        // 1. Run obf-workbench CLI diff-audit
        let cliRes = try runCLI([
            "--db", dbPath,
            "diff-audit",
            "--baseline", baselineIPA.path,
            "--target", targetIPA.path,
            "--html", htmlURL.path,
            "--json", jsonURL.path,
            "--csv", csvURL.path,
            "--exclude-third-party-sdk",
            "--fail-on-gate"
        ])
        XCTAssertEqual(cliRes.exitCode, 0, "diff-audit failed: \(cliRes.stderr)")

        let cliSummaryObj = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(cliRes.stdout.utf8)) as? [String: Any]
        )
        XCTAssertEqual(cliSummaryObj["overallPassed"] as? Bool, true)

        // 2. Parse exported JSON report and verify against expected.json
        XCTAssertTrue(FileManager.default.fileExists(atPath: htmlURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: csvURL.path))

        let report = try JSONDecoder().decode(AuditReport.self, from: Data(contentsOf: jsonURL))
        XCTAssertEqual(report.diffMetrics.totalBaselineFiles, 6)
        XCTAssertEqual(report.diffMetrics.fileEntries.count, 6)
        XCTAssertEqual(report.diffMetrics.changedFilesCount, 4)

        let expectedJSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: expectedJSONCopy)) as? [String: Any]
        )
        let expectedFileResults = try XCTUnwrap(expectedJSON["file_results"] as? [[String: Any]])
        XCTAssertEqual(expectedFileResults.count, 6)

        let entriesByPath = Dictionary(uniqueKeysWithValues: report.diffMetrics.fileEntries.map { ($0.relativePath, $0) })
        for expected in expectedFileResults {
            let member = try XCTUnwrap(expected["member"] as? String)
            let relName = member.replacingOccurrences(of: "Payload/OrchardProbe.app/", with: "")
            let entry = try XCTUnwrap(entriesByPath[relName], "Missing file diff entry for \(relName)")
            XCTAssertEqual(entry.changed, expected["changed"] as? Bool, "Unexpected changed state for \(relName)")
            XCTAssertEqual(entry.baselineSHA256, expected["base_sha256"] as? String, "Baseline SHA mismatch for \(relName)")
            XCTAssertEqual(entry.targetSHA256, expected["variant_sha256"] as? String, "Target SHA mismatch for \(relName)")
        }

        XCTAssertEqual(entriesByPath["Info.plist"]?.changed, false)
        XCTAssertEqual(entriesByPath["PkgInfo"]?.changed, false)
        XCTAssertEqual(entriesByPath["OrchardProbe"]?.changed, true)
        XCTAssertEqual(entriesByPath["pebble.png"]?.changed, true)
        XCTAssertEqual(entriesByPath["probe.js"]?.changed, true)
        XCTAssertEqual(entriesByPath["references.json"]?.changed, true)

        // 3. Verify symbol replacement (OrchardCatalog -> OrchardBasket, countOrchardPebbles: -> countBasketPebbles:)
        let baseUnpack = tmp.appendingPathComponent("base_unpack", isDirectory: true)
        let targetUnpack = tmp.appendingPathComponent("target_unpack", isDirectory: true)
        let baseCtx = try IPAPackageHelper.unpackIPA(at: baselineIPA, to: baseUnpack)
        let targetCtx = try IPAPackageHelper.unpackIPA(at: targetIPA, to: targetUnpack)
        let baseMachO = try MachOInspector.inspect(at: baseCtx.executableURL)
        let targetMachO = try MachOInspector.inspect(at: targetCtx.executableURL)

        XCTAssertTrue(baseMachO.allObjCClasses.contains("OrchardCatalog"))
        XCTAssertFalse(baseMachO.allObjCClasses.contains("OrchardBasket"))
        XCTAssertTrue(targetMachO.allObjCClasses.contains("OrchardBasket"))
        XCTAssertFalse(targetMachO.allObjCClasses.contains("OrchardCatalog"))

        XCTAssertTrue(baseMachO.allObjCSelectors.contains("countOrchardPebbles:"))
        XCTAssertFalse(baseMachO.allObjCSelectors.contains("countBasketPebbles:"))
        XCTAssertTrue(targetMachO.allObjCSelectors.contains("countBasketPebbles:"))
        XCTAssertFalse(targetMachO.allObjCSelectors.contains("countOrchardPebbles:"))

        // Also cross-check AuditEngine library API directly
        let engineReport = try await AuditEngine().runFullAudit(
            baseline: baselineIPA,
            target: targetIPA,
            options: AuditCompareOptions(excludeThirdPartySDK: true, knownOldPrefixes: ["Orchard"], complianceTier: .appstoreCompliant)
        )
        let engineResiduals = Set(engineReport.residualRisks.map(\.identifier))
        XCTAssertTrue(engineResiduals.contains("OrchardLedger"))
        XCTAssertFalse(engineResiduals.contains("OrchardCatalog"))
        XCTAssertFalse(engineResiduals.contains("countOrchardPebbles:"))

        // 4. Verify DiffScore dimensions & Integrity Gates
        XCTAssertGreaterThan(report.diffMetrics.fileDiffScore, 0.0)
        XCTAssertGreaterThan(report.diffMetrics.symbolDiffScore, 0.0)
        XCTAssertGreaterThan(report.diffMetrics.imageDiffScore, 0.0)
        XCTAssertGreaterThan(report.diffMetrics.overallDiffScore, 0.0)
        XCTAssertLessThanOrEqual(report.diffMetrics.overallDiffScore, 100.0)

        XCTAssertTrue(report.integrityResult.overallPassed)
        XCTAssertEqual(report.integrityResult.signatureStatus, .unsigned)
        let gatesByKind = Dictionary(uniqueKeysWithValues: report.integrityResult.gates.map { ($0.gate, $0) })
        XCTAssertEqual(gatesByKind[.assetCatalog]?.status, .notApplicable)
        XCTAssertEqual(gatesByKind[.interfaceBuilder]?.status, .notApplicable)
        XCTAssertEqual(gatesByKind[.projectAndPlist]?.status, .passed)
        XCTAssertEqual(gatesByKind[.packageAndSignature]?.status, .passed)

        // 5. Verify offline HTML & CSV parse cleanly
        let htmlContent = try String(contentsOf: htmlURL, encoding: .utf8)
        XCTAssertTrue(htmlContent.contains("<!DOCTYPE html>") || htmlContent.contains("<html"))
        XCTAssertTrue(htmlContent.contains("<svg"))
        XCTAssertTrue(htmlContent.contains(report.id))
        XCTAssertFalse(htmlContent.contains("{{"))
        XCTAssertFalse(htmlContent.contains("}}"))
        XCTAssertFalse(htmlContent.contains("https://cdn."))

        let csvContent = try String(contentsOf: csvURL, encoding: .utf8)
        let csvLines = csvContent.split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertGreaterThanOrEqual(csvLines.count, 10)
        XCTAssertEqual(csvLines.first, "section,identifier,status,baseline_value,target_value,detail")
        XCTAssertTrue(csvLines.contains(where: { $0.hasPrefix("file_diff,OrchardProbe,modified,") }))
        XCTAssertTrue(csvLines.contains(where: { $0.hasPrefix("file_diff,pebble.png,modified,") }))
        XCTAssertTrue(csvLines.contains(where: { $0.hasPrefix("file_diff,Info.plist,unchanged,") }))
    }

    // MARK: - AC-2: Source Clone Obfuscation + Zero-Error xcodebuild

    func testAC2_SourceCloneObfuscationAndXcodebuild() async throws {
        let tmp = try makeTempDir(prefix: "AC2")
        let dbPath = tmp.appendingPathComponent("ac2.sqlite3").path

        let probeBaseline = try copyReadOnlyFixture(TestFixtures.probeSourceURL, into: tmp, named: "ProbeSourceBaseline")
        let swiftCompareBaseline = try copyReadOnlyFixture(TestFixtures.swiftCompareURL, into: tmp, named: "SwiftCompareBaseline")

        let probeHashesBefore = try SnapshotManager.computeDirectoryFileHashes(in: probeBaseline)
        let swiftCompareHashesBefore = try SnapshotManager.computeDirectoryFileHashes(in: swiftCompareBaseline)

        let probeClone = tmp.appendingPathComponent("ProbeSourceClone", isDirectory: true)
        let swiftCompareClone = tmp.appendingPathComponent("SwiftCompareClone", isDirectory: true)

        // 1. Obfuscate ProbeSource via real obf-workbench CLI (clone mode, polymorphic inline, Anti-DCE, pbxproj sync)
        let cliObfRes = try runCLI([
            "--db", dbPath,
            "obfuscate-source", probeBaseline.path,
            "--profile", "ac2-probe-clone",
            "--out", probeClone.path,
            "--tier", "appstore",
            "--runtime", "inline",
            "--seed", "ac2-probe-seed-01"
        ])
        XCTAssertEqual(cliObfRes.exitCode, 0, "obfuscate-source failed: \(cliObfRes.stderr)")
        let cliJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(cliObfRes.stdout.utf8)) as? [String: Any])
        XCTAssertGreaterThan(cliJSON["symbolsRenamed"] as? Int ?? 0, 0)
        XCTAssertTrue(cliJSON["snapshotId"] is NSNull)

        // 2. Obfuscate SwiftCompare via SourceObfuscationCoordinator API (clone mode, polymorphic inline, Anti-DCE, pbxproj sync)
        let db = try ProfileDatabase(path: dbPath)
        let coordinator = SourceObfuscationCoordinator(database: db)
        var options = ObfuscationOptions()
        options.encryptStrings = true
        options.antiDCEInjection = true
        options.antiDCEClassCount = 2
        options.regenerateProjectUUIDs = true
        options.mutateImages = true
        options.obfuscateJS = true

        let swiftSummary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: swiftCompareBaseline,
            outputDirectory: swiftCompareClone,
            profileId: "ac2-swift-clone",
            workspaceMode: .clone,
            complianceTier: .appstoreCompliant,
            runtimeMode: .polymorphicInline,
            randomSeed: "ac2-swift-seed-02",
            options: options
        ))
        XCTAssertGreaterThan(swiftSummary.symbolsRenamed, 0)
        XCTAssertGreaterThan(swiftSummary.resourcesUpdated, 0)

        // 3. Assert 0 SHA-256 changes in both baseline directories
        XCTAssertEqual(try SnapshotManager.computeDirectoryFileHashes(in: probeBaseline), probeHashesBefore)
        XCTAssertEqual(try SnapshotManager.computeDirectoryFileHashes(in: swiftCompareBaseline), swiftCompareHashesBefore)

        // Verify polymorphic inline helpers & Anti-DCE files generated and pbxproj synced cleanly
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: probeClone), [])
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: swiftCompareClone), [])
        let cloneSwiftText = try String(contentsOf: swiftCompareClone.appendingPathComponent("OrchardLedger.swift"), encoding: .utf8)
        XCTAssertFalse(cloneSwiftText.contains("OrchardLedger"))
        XCTAssertFalse(cloneSwiftText.contains("OrchardCrate"))

        // 4. Compile BOTH cloned outputs via BuildExporter (xcodebuild -sdk iphoneos -arch arm64) with exit code 0
        let probeExportDir = tmp.appendingPathComponent("ProbeExport", isDirectory: true)
        let swiftExportDir = tmp.appendingPathComponent("SwiftCompareExport", isDirectory: true)
        let buildService = XcodeBuildService()

        let probeBuild = try await buildService.buildAndExport(options: BuildExportOptions(
            projectPath: probeClone.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: probeExportDir.path,
            signingMode: .unsigned,
            architecture: "arm64"
        ))
        XCTAssertTrue(probeBuild.succeeded, "ProbeSource clone xcodebuild failed: \(probeBuild.errors)")
        let probeIPA = try XCTUnwrap(probeBuild.ipaPath)
        let probeDSYM = try XCTUnwrap(probeBuild.dsymPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: probeIPA))
        XCTAssertTrue(FileManager.default.fileExists(atPath: probeDSYM))

        let swiftBuild = try await buildService.buildAndExport(options: BuildExportOptions(
            projectPath: swiftCompareClone.path,
            scheme: "OrchardProbe",
            configuration: "Release",
            outputDirectory: swiftExportDir.path,
            signingMode: .unsigned,
            architecture: "arm64"
        ))
        XCTAssertTrue(swiftBuild.succeeded, "SwiftCompare clone xcodebuild failed: \(swiftBuild.errors)")
        let swiftIPA = try XCTUnwrap(swiftBuild.ipaPath)
        let swiftDSYM = try XCTUnwrap(swiftBuild.dsymPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: swiftIPA))
        XCTAssertTrue(FileManager.default.fileExists(atPath: swiftDSYM))

        // Verify compiled IPAs contain valid arm64 Mach-O and dSYM contains DWARF binary
        let unpackDir = tmp.appendingPathComponent("VerifyCompiledIPA", isDirectory: true)
        let unpacked = try IPAPackageHelper.unpackIPA(at: URL(fileURLWithPath: swiftIPA), to: unpackDir)
        let inspected = try MachOInspector.inspect(at: unpacked.executableURL)
        XCTAssertEqual(inspected.primaryArchitecture?.archName, "arm64")
        XCTAssertFalse(inspected.allObjCClasses.contains("OrchardCatalog"))
        XCTAssertFalse(inspected.allSwiftTypeNames.contains("OrchardLedger"))

        let dwarfFile = URL(fileURLWithPath: swiftDSYM).appendingPathComponent("Contents/Resources/DWARF/OrchardProbe")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dwarfFile.path))
    }

    // MARK: - AC-3: @objc Bridging & Codable CodingKeys

    func testAC3_ObjCBridgingAndCodableCodingKeys() async throws {
        let tmp = try makeTempDir(prefix: "AC3")
        let dbPath = tmp.appendingPathComponent("ac3.sqlite3").path
        let probeCopy = try copyReadOnlyFixture(TestFixtures.probeSourceURL, into: tmp, named: "ProbeSource")
        let swiftCopy = try copyReadOnlyFixture(TestFixtures.swiftCompareURL, into: tmp, named: "SwiftCompare")

        // 1. CLI scan on ProbeSource and LanguageEngineCoordinator scan on SwiftCompare
        let probeScanJSON = tmp.appendingPathComponent("probe_scan.json")
        let scanCLI = try runCLI([
            "--db", dbPath,
            "scan", probeCopy.path,
            "--output", probeScanJSON.path
        ])
        XCTAssertEqual(scanCLI.exitCode, 0, "scan failed: \(scanCLI.stderr)")
        let probeScan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: probeScanJSON))
        let probeByName = Dictionary(grouping: probeScan.symbols, by: \.originalName)
        XCTAssertTrue(probeByName["OrchardLedger"]?.first?.riskFlags.contains(.objcBridged) == true)
        XCTAssertTrue(probeByName["tallyOrchard:"]?.first?.riskFlags.contains(.objcBridged) == true)

        let langCoord = LanguageEngineCoordinator()
        let swiftScan = try await langCoord.scan(in: swiftCopy)
        let swiftByName = Dictionary(grouping: swiftScan.symbols, by: \.originalName)

        XCTAssertTrue(swiftByName["OrchardLedger"]?.first?.riskFlags.contains(.objcBridged) == true)
        XCTAssertTrue(swiftByName["tallyOrchard:"]?.first?.riskFlags.contains(.objcBridged) == true)

        // Pure Swift symbols scanned
        for expectedSwiftSymbol in ["OrchardBin", "OrchardCrate", "pearCount", "crate", "describeBin()", "displayTally()"] {
            XCTAssertNotNil(swiftByName[expectedSwiftSymbol]?.first, "Missing Swift symbol \(expectedSwiftSymbol)")
        }

        // 2. Transform SwiftCompare and verify @objc bridging + synthesized memberwise init OrchardCrate(pearCount:)
        let profile = ObfuscationProfile(
            id: "ac3-bridge-prof",
            projectId: "ac3-proj",
            name: "AC3Bridge",
            randomSeed: "ac3-bridge-seed-99"
        )
        let plan = try langCoord.buildTransformPlan(for: profile, scanResult: swiftScan)
        let transformRes = try await langCoord.applyTransform(plan: plan, in: swiftCopy)
        XCTAssertTrue(transformRes.transformedFiles.contains("OrchardLedger.swift"))
        XCTAssertTrue(transformRes.transformedFiles.contains("main.m"))

        let mapByOrig = Dictionary(uniqueKeysWithValues: plan.symbolMappings.map { ($0.originalName, $0.obfuscatedName) })
        let obfLedger = try XCTUnwrap(mapByOrig["OrchardLedger"])
        let obfTally = try XCTUnwrap(mapByOrig["tallyOrchard:"])
        let obfCrate = try XCTUnwrap(mapByOrig["OrchardCrate"])
        let obfPear = try XCTUnwrap(mapByOrig["pearCount"])
        let obfBin = try XCTUnwrap(mapByOrig["OrchardBin"])
        let obfCrateProp = try XCTUnwrap(mapByOrig["crate"])
        let obfDisplayTally = try XCTUnwrap(mapByOrig["displayTally()"])
        let obfDescribeBin = try XCTUnwrap(mapByOrig["describeBin()"])

        let swiftContent = try String(contentsOf: swiftCopy.appendingPathComponent("OrchardLedger.swift"), encoding: .utf8)
        XCTAssertTrue(swiftContent.contains("@objc(\(obfLedger))"))
        XCTAssertTrue(swiftContent.contains("class \(obfLedger): NSObject"))
        let obfTallyBase = obfTally.replacingOccurrences(of: ":", with: "")
        XCTAssertTrue(swiftContent.contains("@objc public func \(obfTallyBase)("))
        XCTAssertTrue(swiftContent.contains("struct \(obfCrate)"))
        XCTAssertTrue(swiftContent.contains("let \(obfPear): Int"))
        XCTAssertTrue(swiftContent.contains("final class \(obfBin)"))
        XCTAssertTrue(swiftContent.contains("private let \(obfCrateProp) = \(obfCrate)(\(obfPear): 3)"))
        XCTAssertTrue(swiftContent.contains("func \(obfDisplayTally.replacingOccurrences(of: "()", with: ""))()"))
        XCTAssertTrue(swiftContent.contains("func \(obfDescribeBin.replacingOccurrences(of: "()", with: ""))()"))
        XCTAssertFalse(swiftContent.contains("OrchardLedger"))
        XCTAssertFalse(swiftContent.contains("OrchardCrate"))
        XCTAssertFalse(swiftContent.contains("OrchardBin"))
        XCTAssertFalse(swiftContent.contains("pearCount"))

        let sdk = try iPhoneOSSDKPath()
        let typecheckRes = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: [
                "swiftc", "-typecheck",
                "-target", "arm64-apple-ios15.0",
                "-sdk", sdk,
                swiftCopy.appendingPathComponent("OrchardLedger.swift").path
            ]
        )
        XCTAssertEqual(typecheckRes.exitCode, 0, "Transformed Swift typecheck failed: \(typecheckRes.stderr)")

        // 3. Codable Swift model fixture -> synthesized CodingKeys + compiled binary decodes legacy JSON 100%
        let codableDir = tmp.appendingPathComponent("CodableFixture", isDirectory: true)
        try FileManager.default.createDirectory(at: codableDir, withIntermediateDirectories: true)
        let modelURL = codableDir.appendingPathComponent("HarvestRecord.swift")
        let modelSource = """
        import Foundation

        public struct HarvestBasket: Codable {
            public let orchardTitle: String
            public var basketWeight: Int
            public let organicFlag: Bool
        }
        """
        try modelSource.write(to: modelURL, atomically: true, encoding: .utf8)

        let codableScan = try await langCoord.scan(in: codableDir)
        XCTAssertTrue(codableScan.symbols.first(where: { $0.originalName == "orchardTitle" })?.riskFlags.contains(.codableProperty) == true)

        let codableProfile = ObfuscationProfile(
            id: "ac3-codable-prof",
            projectId: "ac3-codable-proj",
            name: "AC3Codable",
            randomSeed: "ac3-codable-seed"
        )
        let codablePlan = try langCoord.buildTransformPlan(for: codableProfile, scanResult: codableScan)
        let codableRes = try await langCoord.applyTransform(plan: codablePlan, in: codableDir)
        XCTAssertTrue(codableRes.codableTypesPatched.contains("HarvestBasket"))

        let codableMap = Dictionary(uniqueKeysWithValues: codablePlan.symbolMappings.map { ($0.originalName, $0.obfuscatedName) })
        let obfModelType = try XCTUnwrap(codableMap["HarvestBasket"])
        let obfTitle = try XCTUnwrap(codableMap["orchardTitle"])
        let obfWeight = try XCTUnwrap(codableMap["basketWeight"])
        let obfFlag = try XCTUnwrap(codableMap["organicFlag"])

        let patchedModel = try String(contentsOf: modelURL, encoding: .utf8)
        XCTAssertTrue(patchedModel.contains("enum CodingKeys: String, CodingKey"))
        XCTAssertTrue(patchedModel.contains("case \(obfTitle) = \"orchardTitle\""))
        XCTAssertTrue(patchedModel.contains("case \(obfWeight) = \"basketWeight\""))
        XCTAssertTrue(patchedModel.contains("case \(obfFlag) = \"organicFlag\""))

        let harnessURL = codableDir.appendingPathComponent("main.swift")
        let harnessCode = """
        import Foundation

        let legacyJSON = #"{"orchardTitle":"FujiOrchard","basketWeight":42,"organicFlag":true}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(\(obfModelType).self, from: legacyJSON)
        print("\\(decoded.\(obfTitle))|\\(decoded.\(obfWeight))|\\(decoded.\(obfFlag))")
        """
        try harnessCode.write(to: harnessURL, atomically: true, encoding: .utf8)

        let runnerBin = codableDir.appendingPathComponent("codable_runner")
        let compileRes = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/swiftc"),
            arguments: [modelURL.path, harnessURL.path, "-o", runnerBin.path]
        )
        XCTAssertEqual(compileRes.exitCode, 0, "Codable binary compile failed: \(compileRes.stderr)")

        let runRes = try runProcess(executableURL: runnerBin, arguments: [])
        XCTAssertEqual(runRes.exitCode, 0, runRes.stderr)
        XCTAssertEqual(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "FujiOrchard|42|true")
    }

    // MARK: - AC-4: String Encryption & JS Obfuscation Semantic Equivalence

    func testAC4_StringEncryptionAndJSObfuscationEquivalence() throws {
        let tmp = try makeTempDir(prefix: "AC4")
        let sdk = try macOSSDKPath()
        let synthesizer = RuntimeSynthesizer()
        let testPairs: [(id: UInt32, value: String)] = [
            (0, ""),
            (1, "Orchard"),
            (2, "青果"),
            (3, "🍎")
        ]
        let expectedStrings = ["", "Orchard", "青果", "🍎"]

        // 1. Polymorphic Inline Swift & Objective-C helpers compile & execute with 100% equality & zero +load
        for cipher in PolymorphicCipherKind.allCases {
            // Swift inline
            let swiftHelperName = "MeadowVault_\(cipher.rawValue)"
            let swiftCode = synthesizer.generatePolymorphicSwiftHelper(
                entries: testPairs,
                helperTypeName: swiftHelperName,
                cipher: cipher,
                complianceTier: .appstoreCompliant,
                seed: "ac4-swift-\(cipher.rawValue)"
            )
            XCTAssertFalse(swiftCode.contains("+load"))
            XCTAssertFalse(swiftCode.contains("RuntimeShield"))

            let swiftDir = tmp.appendingPathComponent("swift_\(cipher.rawValue)", isDirectory: true)
            try FileManager.default.createDirectory(at: swiftDir, withIntermediateDirectories: true)
            let helperFile = swiftDir.appendingPathComponent("Helper.swift")
            let mainFile = swiftDir.appendingPathComponent("main.swift")
            let binFile = swiftDir.appendingPathComponent("swift_bin")
            try swiftCode.write(to: helperFile, atomically: true, encoding: .utf8)
            try """
            import Foundation
            let out = [\(swiftHelperName).decode(0), \(swiftHelperName).decode(1), \(swiftHelperName).decode(2), \(swiftHelperName).decode(3)]
            precondition(\(swiftHelperName).verifyEnvironment())
            let json = try! JSONSerialization.data(withJSONObject: out)
            print(String(data: json, encoding: .utf8)!)
            """.write(to: mainFile, atomically: true, encoding: .utf8)

            let sc = try runProcess(
                executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0", helperFile.path, mainFile.path, "-o", binFile.path]
            )
            XCTAssertEqual(sc.exitCode, 0, "swiftc failed for \(cipher): \(sc.stderr)")
            let sr = try runProcess(executableURL: binFile, arguments: [])
            XCTAssertEqual(sr.exitCode, 0, sr.stderr)
            let swiftDecoded = try JSONDecoder().decode([String].self, from: Data(sr.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
            XCTAssertEqual(swiftDecoded, expectedStrings)

            // ObjC inline
            let objcPrefix = "HarborCodec_\(cipher.rawValue)"
            let objcHelper = synthesizer.generatePolymorphicObjCHelper(
                entries: testPairs,
                prefix: objcPrefix,
                cipher: cipher,
                complianceTier: .appstoreCompliant,
                seed: "ac4-objc-\(cipher.rawValue)",
                clangEnableObjCWeak: false
            )
            XCTAssertFalse(objcHelper.implSource.contains("+ (void)load"))
            XCTAssertFalse(objcHelper.implSource.contains("+(void)load"))

            let objcDir = tmp.appendingPathComponent("objc_\(cipher.rawValue)", isDirectory: true)
            try FileManager.default.createDirectory(at: objcDir, withIntermediateDirectories: true)
            let hURL = objcDir.appendingPathComponent(objcHelper.headerName)
            let mURL = objcDir.appendingPathComponent(objcHelper.implName)
            let driverURL = objcDir.appendingPathComponent("main.m")
            let objcBin = objcDir.appendingPathComponent("objc_bin")

            try objcHelper.headerSource.write(to: hURL, atomically: true, encoding: .utf8)
            try objcHelper.implSource.write(to: mURL, atomically: true, encoding: .utf8)
            try """
            #import <Foundation/Foundation.h>
            #import "\(objcHelper.headerName)"
            int main(void) {
                @autoreleasepool {
                    if (!\(objcPrefix)VerifyEnvironment()) { return 2; }
                    NSArray *arr = @[\(objcHelper.functionName)(0), \(objcHelper.functionName)(1), \(objcHelper.functionName)(2), \(objcHelper.functionName)(3)];
                    NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:nil];
                    printf("%s\\n", [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] UTF8String]);
                }
                return 0;
            }
            """.write(to: driverURL, atomically: true, encoding: .utf8)

            let cc = try runProcess(
                executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: [
                    "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
                    "-fobjc-arc", "-framework", "Foundation",
                    "-I", objcDir.path,
                    mURL.path, driverURL.path, "-o", objcBin.path
                ]
            )
            XCTAssertEqual(cc.exitCode, 0, "clang failed for \(cipher): \(cc.stderr)")
            let orun = try runProcess(executableURL: objcBin, arguments: [])
            XCTAssertEqual(orun.exitCode, 0, orun.stderr)
            let objcDecoded = try JSONDecoder().decode([String].self, from: Data(orun.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
            XCTAssertEqual(objcDecoded, expectedStrings)
        }

        // 2. Standalone SDK (RuntimeShield.xcframework + RuntimeShield.dat) + Host execution
        let sdkDir = tmp.appendingPathComponent("StandaloneSDK", isDirectory: true)
        try FileManager.default.createDirectory(at: sdkDir, withIntermediateDirectories: true)
        let xcfwResult = try synthesizer.buildStandaloneSDK(
            in: sdkDir,
            entries: testPairs,
            complianceTier: .appstoreCompliant,
            seed: "ac4-standalone-seed"
        )
        let xcfwURL = sdkDir.appendingPathComponent(xcfwResult.xcframeworkRelPath)
        let datURL = sdkDir.appendingPathComponent(xcfwResult.datRelPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: xcfwURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: datURL.path))
        let datRaw = try Data(contentsOf: datURL)
        XCTAssertFalse(String(decoding: datRaw, as: UTF8.self).contains("Orchard"))
        XCTAssertFalse(String(decoding: datRaw, as: UTF8.self).contains("青果"))

        let hostDir = tmp.appendingPathComponent("StandaloneHost", isDirectory: true)
        let hostArtifacts = try synthesizer.buildHostStaticSDKTestArtifacts(
            in: hostDir,
            entries: testPairs,
            complianceTier: .appstoreCompliant,
            seed: "ac4-standalone-seed"
        )

        let hostObjCMain = hostDir.appendingPathComponent("host_main.m")
        let hostObjCBin = hostDir.appendingPathComponent("host_objc_bin")
        try """
        #import <Foundation/Foundation.h>
        #import <RuntimeShield/RuntimeShield.h>
        int main(void) {
            @autoreleasepool {
                RuntimeShieldSetDataBlobPath("\(hostArtifacts.datURL.path)");
                if (!RuntimeShieldVerifyEnvironment()) { return 2; }
                NSArray *arr = @[RuntimeShieldDecodeString(0), RuntimeShieldDecodeString(1), RuntimeShieldDecodeString(2), RuntimeShieldDecodeString(3)];
                NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:nil];
                printf("%s\\n", [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] UTF8String]);
            }
            return 0;
        }
        """.write(to: hostObjCMain, atomically: true, encoding: .utf8)

        let hostCC = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: [
                "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
                "-fobjc-arc", "-framework", "Foundation",
                "-I", hostArtifacts.headerDirURL.deletingLastPathComponent().path,
                hostObjCMain.path, hostArtifacts.staticLibURL.path, "-o", hostObjCBin.path
            ]
        )
        XCTAssertEqual(hostCC.exitCode, 0, hostCC.stderr)
        let hostObjCRun = try runProcess(executableURL: hostObjCBin, arguments: [])
        XCTAssertEqual(hostObjCRun.exitCode, 0, hostObjCRun.stderr)
        XCTAssertEqual(
            try JSONDecoder().decode([String].self, from: Data(hostObjCRun.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
            expectedStrings
        )

        let hostSwiftMain = hostDir.appendingPathComponent("main.swift")
        let hostSwiftBin = hostDir.appendingPathComponent("host_swift_bin")
        try """
        import Foundation
        import RuntimeShield
        RuntimeShieldSetDataBlobPath("\(hostArtifacts.datURL.path)")
        precondition(RuntimeShieldBridge.verifyEnvironment())
        let arr = [RuntimeShieldBridge.decode(0), RuntimeShieldBridge.decode(1), RuntimeShieldBridge.decode(2), RuntimeShieldBridge.decode(3)]
        let data = try! JSONSerialization.data(withJSONObject: arr)
        print(String(data: data, encoding: .utf8)!)
        """.write(to: hostSwiftMain, atomically: true, encoding: .utf8)

        let hostSC = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: [
                "swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0",
                "-I", hostArtifacts.headerDirURL.path,
                hostArtifacts.swiftBridgeURL.path, hostSwiftMain.path,
                hostArtifacts.staticLibURL.path, "-o", hostSwiftBin.path
            ]
        )
        XCTAssertEqual(hostSC.exitCode, 0, hostSC.stderr)
        let hostSwiftRun = try runProcess(executableURL: hostSwiftBin, arguments: [])
        XCTAssertEqual(hostSwiftRun.exitCode, 0, hostSwiftRun.stderr)
        XCTAssertEqual(
            try JSONDecoder().decode([String].self, from: Data(hostSwiftRun.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
            expectedStrings
        )

        // 3. JS obfuscation on copy of ProbeSource/probe.js -> node + JavaScriptCore both output "pebbles:7"
        let jsCopy = try copyReadOnlyFixture(TestFixtures.probeSourceURL.appendingPathComponent("probe.js"), into: tmp, named: "probe.js")
        let origJS = try String(contentsOf: jsCopy, encoding: .utf8)
        let jsObfuscator = PureSwiftJSObfuscator()
        let obfJSResult = try jsObfuscator.obfuscate(
            source: origJS,
            config: JSObfuscationConfig(seed: "ac4-js-seed", validateWithJavaScriptCore: true)
        )
        XCTAssertNotEqual(obfJSResult.code, origJS)
        XCTAssertFalse(obfJSResult.renamedIdentifiers.isEmpty)
        XCTAssertFalse(obfJSResult.code.contains("describeOrchard"))
        XCTAssertFalse(obfJSResult.code.contains("ObjC selector referenced by bridge"))

        let origJSC = jsObfuscator.validateSyncWithJavaScriptCore(origJS)
        let obfJSC = jsObfuscator.validateSyncWithJavaScriptCore(obfJSResult.code)
        XCTAssertTrue(origJSC.succeeded)
        XCTAssertTrue(obfJSC.succeeded)
        XCTAssertEqual(origJSC.consoleOutputs, ["pebbles:7"])
        XCTAssertEqual(obfJSC.consoleOutputs, ["pebbles:7"])

        if let node = TestFixtures.nodeExecutableURL {
            let obfJSFile = tmp.appendingPathComponent("probe.obf.js")
            try obfJSResult.code.write(to: obfJSFile, atomically: true, encoding: .utf8)
            let nodeOrig = try runProcess(executableURL: node, arguments: [jsCopy.path])
            let nodeObf = try runProcess(executableURL: node, arguments: [obfJSFile.path])
            XCTAssertEqual(nodeOrig.exitCode, 0, nodeOrig.stderr)
            XCTAssertEqual(nodeObf.exitCode, 0, nodeObf.stderr)
            XCTAssertEqual(nodeOrig.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "pebbles:7")
            XCTAssertEqual(nodeObf.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "pebbles:7")
        }
    }
}
