import FixtureSupport
import AuditAndReport
import BinaryIPAPipeline
import Foundation
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels
import XCTest

final class AuditAndReportTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditAndReportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - AC-1: Dual IPA Diff & Report Export

    func testCompareOrchardProbeVsOrchardVariantAndExportReport() async throws {
        let baseCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        let variantCopy = tempDir.appendingPathComponent("OrchardVariant.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: baseCopy)
        try FileManager.default.copyItem(at: TestFixtures.orchardVariantIPAURL, to: variantCopy)

        let engine = AuditEngine()
        let options = AuditCompareOptions(
            excludeThirdPartySDK: true,
            knownOldPrefixes: ["Orchard"],
            complianceTier: .appstoreCompliant
        )

        let report = try await engine.runFullAudit(
            baseline: baseCopy,
            target: variantCopy,
            profileId: nil,
            options: options,
            database: nil
        )

        // Exact 6 bundle members, 4 changed + 2 unchanged matching expected.json
        XCTAssertEqual(report.diffMetrics.totalBaselineFiles, 6)
        XCTAssertEqual(report.diffMetrics.fileEntries.count, 6)
        XCTAssertEqual(report.diffMetrics.changedFilesCount, 4)

        let expectedData = try Data(contentsOf: TestFixtures.expectedComparisonJSONURL)
        let expectedJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: expectedData) as? [String: Any])
        let expectedFileResults = try XCTUnwrap(expectedJSON["file_results"] as? [[String: Any]])

        let entryByPath = Dictionary(uniqueKeysWithValues: report.diffMetrics.fileEntries.map { ($0.relativePath, $0) })
        for expected in expectedFileResults {
            let member = try XCTUnwrap(expected["member"] as? String)
            let relName = member.replacingOccurrences(of: "Payload/OrchardProbe.app/", with: "")
            let entry = try XCTUnwrap(entryByPath[relName], "Missing diff entry for \(relName)")
            XCTAssertEqual(entry.changed, expected["changed"] as? Bool, "Mismatch changed flag for \(relName)")
            XCTAssertEqual(entry.baselineSHA256, expected["base_sha256"] as? String, "Mismatch base SHA for \(relName)")
            XCTAssertEqual(entry.targetSHA256, expected["variant_sha256"] as? String, "Mismatch variant SHA for \(relName)")
        }

        // Verify symbol & image dimensions
        XCTAssertGreaterThan(report.diffMetrics.matchedSymbolsCount, 0)
        XCTAssertGreaterThan(report.diffMetrics.changedSymbolsCount, 0)
        XCTAssertGreaterThan(report.diffMetrics.symbolDiffScore, 0.0)
        XCTAssertGreaterThan(report.diffMetrics.imageDiffScore, 0.0)
        XCTAssertGreaterThan(report.diffMetrics.overallDiffScore, 0.0)
        XCTAssertLessThanOrEqual(report.diffMetrics.overallDiffScore, 100.0)

        // Residual risks should include unchanged OrchardLedger & OrchardDelegate, and MUST NOT list replaced OrchardCatalog / countOrchardPebbles:
        let residualIds = Set(report.residualRisks.map(\.identifier))
        XCTAssertTrue(residualIds.contains("OrchardLedger"))
        XCTAssertTrue(residualIds.contains("OrchardDelegate"))
        XCTAssertFalse(residualIds.contains("OrchardCatalog"))
        XCTAssertFalse(residualIds.contains("countOrchardPebbles:"))

        // Verify 4 Integrity Gates: Gate 1 & 2 .notApplicable, Gate 3 & 4 .passed, unsigned
        XCTAssertTrue(report.integrityResult.overallPassed)
        XCTAssertEqual(report.integrityResult.signatureStatus, .unsigned)
        let gatesByKind = Dictionary(uniqueKeysWithValues: report.integrityResult.gates.map { ($0.gate, $0) })
        XCTAssertEqual(gatesByKind[.assetCatalog]?.status, .notApplicable)
        XCTAssertEqual(gatesByKind[.interfaceBuilder]?.status, .notApplicable)
        XCTAssertEqual(gatesByKind[.projectAndPlist]?.status, .passed)
        XCTAssertEqual(gatesByKind[.packageAndSignature]?.status, .passed)

        // Export HTML, JSON, CSV
        let outDir = tempDir.appendingPathComponent("exports", isDirectory: true)
        let htmlURL = outDir.appendingPathComponent("audit.html")
        let jsonURL = outDir.appendingPathComponent("audit.json")
        let csvURL = outDir.appendingPathComponent("audit.csv")

        try engine.exportReport(report: report, htmlURL: htmlURL, jsonURL: jsonURL, csvURL: csvURL)

        let html = try String(contentsOf: htmlURL, encoding: .utf8)
        XCTAssertTrue(html.contains("<svg"))
        XCTAssertTrue(html.contains(report.id))
        XCTAssertFalse(html.contains("{{"))
        XCTAssertFalse(html.contains("}}"))

        let exportedJSON = try Data(contentsOf: jsonURL)
        let decodedReport = try JSONDecoder().decode(AuditReport.self, from: exportedJSON)
        XCTAssertEqual(decodedReport.id, report.id)
        XCTAssertEqual(decodedReport.diffMetrics.changedFilesCount, 4)

        let csv = try String(contentsOf: csvURL, encoding: .utf8)
        XCTAssertTrue(csv.contains("section,identifier,status"))
        XCTAssertTrue(csv.contains("file_diff,pebble.png,modified"))
        XCTAssertTrue(csv.contains("integrity_gate,package_and_signature,passed"))
    }

    // MARK: - AC-5: Integrity Gates (Assets.car / xcassets, XIB / Storyboard, pbxproj, codesign)

    func testIntegrityGatesPassWhenSynchronizedAndFailOnSilentCorruption() async throws {
        let projectDir = tempDir.appendingPathComponent("GateProject", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        // 1. Valid .xcassets with 1x1 PNG
        let xcassets = projectDir.appendingPathComponent("Assets.xcassets", isDirectory: true)
        let badgeSet = xcassets.appendingPathComponent("Badge.imageset", isDirectory: true)
        try FileManager.default.createDirectory(at: badgeSet, withIntermediateDirectories: true)
        try Data("{\"info\":{\"author\":\"xcode\",\"version\":1}}".utf8)
            .write(to: xcassets.appendingPathComponent("Contents.json"))
        try make1x1PNGData().write(to: badgeSet.appendingPathComponent("Icon.png"))
        let contentsJSON = """
        {
          "images": [{ "filename": "Icon.png", "idiom": "universal", "scale": "1x" }],
          "info": { "author": "xcode", "version": 1 }
        }
        """
        try Data(contentsJSON.utf8).write(to: badgeSet.appendingPathComponent("Contents.json"))

        // 2. Valid .xib and .storyboard
        let xibURL = projectDir.appendingPathComponent("Orchard.xib")
        let sbURL = projectDir.appendingPathComponent("Orchard.storyboard")
        try Data(validXIBXML.utf8).write(to: xibURL)
        try Data(validStoryboardXML.utf8).write(to: sbURL)

        // 3. Valid minimal project.pbxproj with GENERATE_INFOPLIST_FILE = YES (no Info.plist on disk)
        let xcodeproj = projectDir.appendingPathComponent("GateProject.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: xcodeproj, withIntermediateDirectories: true)
        try writeMinimalPbxproj(at: xcodeproj.appendingPathComponent("project.pbxproj"), generateInfoPlist: true)

        // Clone baseline
        let baselineDir = tempDir.appendingPathComponent("GateProjectBaseline", isDirectory: true)
        try FileManager.default.copyItem(at: projectDir, to: baselineDir)

        let engine = AuditEngine()

        // Valid baseline passes all 4 gates standalone and with baseline
        let passStandalone = try await engine.verifyIntegrity(target: projectDir, baseline: nil)
        XCTAssertTrue(passStandalone.overallPassed, "Expected standalone valid project to pass: \(passStandalone.gates)")
        XCTAssertEqual(passStandalone.gates.first(where: { $0.gate == .assetCatalog })?.status, .passed)
        XCTAssertEqual(passStandalone.gates.first(where: { $0.gate == .interfaceBuilder })?.status, .passed)
        XCTAssertEqual(passStandalone.gates.first(where: { $0.gate == .projectAndPlist })?.status, .passed)
        XCTAssertEqual(passStandalone.gates.first(where: { $0.gate == .packageAndSignature })?.status, .passed)

        // Synchronized rename passes both standalone and with baseline
        let syncedDir = tempDir.appendingPathComponent("GateProjectSynced", isDirectory: true)
        try FileManager.default.copyItem(at: projectDir, to: syncedDir)
        _ = try AssetCatalogSynchronizer.syncAssetCatalog(
            at: syncedDir.appendingPathComponent("Assets.xcassets"),
            setRenames: ["Badge": "Crest"],
            filenameRenames: ["Icon.png": "Crest.png"]
        )
        _ = try InterfaceBuilderSynchronizer.synchronize(
            at: syncedDir.appendingPathComponent("Orchard.xib"),
            regenerateIDsWithSeed: "sync-seed"
        )
        _ = try InterfaceBuilderSynchronizer.synchronize(
            at: syncedDir.appendingPathComponent("Orchard.storyboard"),
            classMappings: ["OrchardBoardOwner": "MeadowBoardOwner"],
            regenerateIDsWithSeed: "sync-seed"
        )
        let passSyncedWithBase = try await engine.verifyIntegrity(target: syncedDir, baseline: baselineDir)
        XCTAssertTrue(passSyncedWithBase.overallPassed, "Expected synchronized project to pass: \(passSyncedWithBase.gates)")

        // Silent corruption 1: move PNG without updating Contents.json -> MUST fail standalone & with baseline!
        let brokenAssetDir = tempDir.appendingPathComponent("GateBrokenAsset", isDirectory: true)
        try FileManager.default.copyItem(at: projectDir, to: brokenAssetDir)
        let oldImg = brokenAssetDir.appendingPathComponent("Assets.xcassets/Badge.imageset/Icon.png")
        let newImg = brokenAssetDir.appendingPathComponent("Assets.xcassets/Badge.imageset/Orphan.png")
        try FileManager.default.moveItem(at: oldImg, to: newImg)

        let failAssetStandalone = try await engine.verifyIntegrity(target: brokenAssetDir, baseline: nil)
        XCTAssertFalse(failAssetStandalone.overallPassed)
        let assetGateStandalone = try XCTUnwrap(failAssetStandalone.gates.first(where: { $0.gate == .assetCatalog }))
        XCTAssertEqual(assetGateStandalone.status, .failed)
        XCTAssertTrue(assetGateStandalone.details.joined(separator: "\n").contains("Icon.png"))

        let failAssetWithBase = try await engine.verifyIntegrity(target: brokenAssetDir, baseline: baselineDir)
        XCTAssertFalse(failAssetWithBase.overallPassed)
        XCTAssertEqual(failAssetWithBase.gates.first(where: { $0.gate == .assetCatalog })?.status, .failed)

        // Silent corruption 2: mutate XIB & Storyboard id without updating destination -> MUST fail standalone & with baseline!
        let brokenIBDir = tempDir.appendingPathComponent("GateBrokenIB", isDirectory: true)
        try FileManager.default.copyItem(at: projectDir, to: brokenIBDir)
        let brokenXib = brokenIBDir.appendingPathComponent("Orchard.xib")
        let brokenXibText = try String(contentsOf: brokenXib, encoding: .utf8)
            .replacingOccurrences(of: #"id="oLD-v1-001""#, with: #"id="nEW-v1-002""#)
        try Data(brokenXibText.utf8).write(to: brokenXib)

        let brokenSb = brokenIBDir.appendingPathComponent("Orchard.storyboard")
        let brokenSbText = try String(contentsOf: brokenSb, encoding: .utf8)
            .replacingOccurrences(of: #"id="oLD-v1-001""#, with: #"id="nEW-v1-002""#)
        try Data(brokenSbText.utf8).write(to: brokenSb)

        let failIBStandalone = try await engine.verifyIntegrity(target: brokenIBDir, baseline: nil)
        XCTAssertFalse(failIBStandalone.overallPassed)
        let ibGateStandalone = try XCTUnwrap(failIBStandalone.gates.first(where: { $0.gate == .interfaceBuilder }))
        XCTAssertEqual(ibGateStandalone.status, .failed)
        XCTAssertTrue(ibGateStandalone.details.joined(separator: "\n").contains("oLD-v1-001"))

        let failIBWithBase = try await engine.verifyIntegrity(target: brokenIBDir, baseline: baselineDir)
        XCTAssertFalse(failIBWithBase.overallPassed)
        XCTAssertEqual(failIBWithBase.gates.first(where: { $0.gate == .interfaceBuilder })?.status, .failed)
    }

    func testGate4SignatureVerificationAdHocAndTampered() async throws {
        let unpackDir = tempDir.appendingPathComponent("UnpackedApp", isDirectory: true)
        let ctx = try IPAPackageHelper.unpackIPA(at: TestFixtures.orchardProbeIPAURL, to: unpackDir)

        try IPAPackageHelper.codesign(appBundleURL: ctx.appBundleURL, identity: "-")

        let engine = AuditEngine()
        let signedResult = try await engine.verifyIntegrity(target: ctx.appBundleURL)
        XCTAssertTrue(signedResult.overallPassed)
        XCTAssertEqual(signedResult.signatureStatus, .adHocSigned)
        XCTAssertEqual(signedResult.gates.first(where: { $0.gate == .packageAndSignature })?.status, .passed)

        // Tamper with a signed bundle file -> codesign --verify MUST fail Gate 4
        try Data("tampered".utf8).write(to: ctx.appBundleURL.appendingPathComponent("probe.js"))
        let tamperedResult = try await engine.verifyIntegrity(target: ctx.appBundleURL)
        XCTAssertFalse(tamperedResult.overallPassed)
        XCTAssertEqual(tamperedResult.signatureStatus, .invalid)
        XCTAssertEqual(tamperedResult.gates.first(where: { $0.gate == .packageAndSignature })?.status, .failed)
    }

    // MARK: - Privacy & Compliance Scanner

    func testPrivacyAndComplianceScannerFlagsPtraceAndMissingPrivacyManifest() async throws {
        let srcDir = tempDir.appendingPathComponent("PrivacySample", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let swiftFile = """
        import Foundation
        final class SecurityProbe {
            func checkDebugger() {
                ptrace(31, 0, 0, 0)
            }
            func loadPrefs() {
                _ = UserDefaults.standard.string(forKey: "token")
            }
        }
        """
        try Data(swiftFile.utf8).write(to: srcDir.appendingPathComponent("SecurityProbe.swift"))

        let engine = AuditEngine()
        let appStoreAudit = try await engine.scanPrivacyAndCompliance(
            target: srcDir,
            tier: .appstoreCompliant,
            knownOldPrefixes: ["SecurityProbe"]
        )
        XCTAssertGreaterThan(appStoreAudit.criticalCount, 0)
        XCTAssertTrue(appStoreAudit.findings.contains(where: {
            $0.category == .privateAPI && $0.identifier == "ptrace" && $0.severity == .critical
        }))
        XCTAssertTrue(appStoreAudit.findings.contains(where: {
            $0.category == .missingPrivacyManifest && $0.identifier == "NSPrivacyAccessedAPICategoryUserDefaults" && $0.severity == .critical
        }))
        XCTAssertTrue(appStoreAudit.findings.contains(where: {
            $0.category == .residualPrefix && $0.identifier == "SecurityProbe"
        }))

        // Enterprise hardened downgrades ptrace from critical to warning
        let enterpriseAudit = try await engine.scanPrivacyAndCompliance(
            target: srcDir,
            tier: .enterpriseHardened,
            knownOldPrefixes: []
        )
        XCTAssertTrue(enterpriseAudit.findings.contains(where: {
            $0.category == .privateAPI && $0.identifier == "ptrace" && $0.severity == .warning
        }))

        // Adding valid PrivacyInfo.xcprivacy clears NSPrivacyAccessedAPICategoryUserDefaults finding
        let privacyPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>NSPrivacyAccessedAPITypes</key>
            <array>
                <dict>
                    <key>NSPrivacyAccessedAPIType</key>
                    <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
                    <key>NSPrivacyAccessedAPITypeReasons</key>
                    <array>
                        <string>CA92.1</string>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """
        try Data(privacyPlist.utf8).write(to: srcDir.appendingPathComponent("PrivacyInfo.xcprivacy"))
        let afterManifest = try await engine.scanPrivacyAndCompliance(
            target: srcDir,
            tier: .appstoreCompliant,
            knownOldPrefixes: []
        )
        XCTAssertFalse(afterManifest.findings.contains(where: { $0.category == .missingPrivacyManifest }))
    }

    // MARK: - AC-8: Crash & IPS Symbolication (+ dSYM / atos)

    func testCrashAndIPSSymbolicationWithDatabaseAndAtos() async throws {
        let db = try ProfileDatabase.inMemory()
        let (_, profile) = try db.ensureProjectAndProfile(
            profileId: "sym-prof-1",
            projectPath: tempDir.path,
            projectKind: .iosNative,
            channel: .source,
            seed: "sym-seed"
        )

        try db.upsertSymbolMappings([
            SymbolMappingEntry(
                profileId: profile.id,
                language: .objc,
                symbolKind: .class,
                originalName: "OrchardCatalog",
                obfuscatedName: "MeadowRegistry",
                sourceFile: "OrchardCatalog.m",
                sourceLine: 18
            ),
            SymbolMappingEntry(
                profileId: profile.id,
                language: .objc,
                symbolKind: .method,
                originalName: "countOrchardPebbles:",
                obfuscatedName: "countGardensPebbles:",
                sourceFile: "OrchardCatalog.m",
                sourceLine: 24
            ),
            SymbolMappingEntry(
                profileId: profile.id,
                language: .swift,
                symbolKind: .class,
                originalName: "OrchardLedger",
                obfuscatedName: "MeadowWatcher",
                sourceFile: "OrchardLedger.swift",
                sourceLine: 3
            )
        ])

        try db.upsertResourceMappings([
            ResourceMappingEntry(
                profileId: profile.id,
                resourceKind: .sourceFile,
                originalPath: "OrchardCatalog.m",
                obfuscatedPath: "MeadowRegistry.m"
            )
        ])

        let engine = AuditEngine()

        // 1. Classic .crash format
        let crashLog = """
        Incident Identifier: 11111111-2222-3333-4444-555555555555
        Process:             OrchardProbe [1234]
        Code Type:           ARM-64 (Native)

        Thread 0 Crashed:
        0   OrchardProbe                   0x0000000100004abc -[MeadowRegistry countGardensPebbles:] + 44
        1   OrchardProbe                   0x0000000100005120 MeadowWatcher.tally(_:) + 16

        Binary Images:
        0x100000000 - 0x10000ffff OrchardProbe arm64 <AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE> /var/containers/OrchardProbe.app/OrchardProbe
        """
        let crashURL = tempDir.appendingPathComponent("sample.crash")
        try Data(crashLog.utf8).write(to: crashURL)

        let crashResult = try await engine.symbolicate(
            crashLogURL: crashURL,
            profileId: profile.id,
            dsymURL: nil,
            database: db
        )
        XCTAssertEqual(crashResult.binaryUUID, "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")
        XCTAssertEqual(crashResult.frames.count, 2)
        XCTAssertEqual(crashResult.frames[0].restoredSymbol, "-[OrchardCatalog countOrchardPebbles:]")
        XCTAssertEqual(crashResult.frames[1].restoredSymbol, "OrchardLedger.tally(_:)")
        XCTAssertTrue(crashResult.restoredText.contains("-[OrchardCatalog countOrchardPebbles:]"))
        XCTAssertTrue(crashResult.restoredText.contains("OrchardLedger.tally(_:)"))

        // 2. Apple JSON .ips v2 format
        let ipsHeader = #"{"app_name":"OrchardProbe","bug_type":"309","timestamp":"2026-12-11 12:00:00.00 +0000"}"#
        let ipsBody = """
        {
          "procName": "OrchardProbe",
          "usedImages": [
            { "name": "OrchardProbe", "base": 4294967296, "arch": "arm64", "uuid": "12345678-1234-1234-1234-1234567890AB" }
          ],
          "threads": [
            {
              "triggered": true,
              "frames": [
                { "imageIndex": 0, "imageOffset": 19132, "symbol": "-[MeadowRegistry countGardensPebbles:]", "symbolLocation": 44 },
                { "imageIndex": 0, "imageOffset": 20768, "symbol": "MeadowWatcher.tally(_:)", "symbolLocation": 16 }
              ]
            }
          ]
        }
        """
        let ipsURL = tempDir.appendingPathComponent("sample.ips")
        try Data((ipsHeader + "\n" + ipsBody).utf8).write(to: ipsURL)

        let ipsResult = try await engine.symbolicate(
            crashLogURL: ipsURL,
            profileId: profile.id,
            dsymURL: nil,
            database: db
        )
        XCTAssertEqual(ipsResult.binaryUUID, "12345678-1234-1234-1234-1234567890AB")
        XCTAssertEqual(ipsResult.frames.count, 2)
        XCTAssertEqual(ipsResult.frames[0].restoredSymbol, "-[OrchardCatalog countOrchardPebbles:]")
        XCTAssertEqual(ipsResult.frames[1].restoredSymbol, "OrchardLedger.tally(_:)")
        XCTAssertTrue(ipsResult.restoredText.contains("OrchardCatalog"))
        XCTAssertTrue(ipsResult.restoredText.contains("OrchardLedger"))

        // 3. Real macOS arm64 binary + .dSYM + /usr/bin/atos integration
        let dsymWorkDir = tempDir.appendingPathComponent("DsymWork", isDirectory: true)
        try FileManager.default.createDirectory(at: dsymWorkDir, withIntermediateDirectories: true)
        let srcFile = dsymWorkDir.appendingPathComponent("MeadowRegistry.swift")
        let swiftSrc = """
        import Foundation
        public final class MeadowWatcher {
            @inline(never) public func tally() -> Int { 42 }
        }
        """
        try Data(swiftSrc.utf8).write(to: srcFile)

        let mainFile = dsymWorkDir.appendingPathComponent("main.swift")
        let mainSrc = """
        @main
        struct Runner {
            static func main() {
                print(MeadowWatcher().tally())
            }
        }
        """
        try Data(mainSrc.utf8).write(to: mainFile)

        let objURL = dsymWorkDir.appendingPathComponent("MeadowRegistry.o")
        let mainObjURL = dsymWorkDir.appendingPathComponent("main.o")
        let compileObjProc = Process()
        compileObjProc.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        compileObjProc.arguments = ["-g", "-parse-as-library", "-c", srcFile.path, mainFile.path, "-module-name", "TinyProbe"]
        compileObjProc.currentDirectoryURL = dsymWorkDir
        try compileObjProc.run()
        compileObjProc.waitUntilExit()
        XCTAssertEqual(compileObjProc.terminationStatus, 0)

        let binURL = dsymWorkDir.appendingPathComponent("TinyProbe")
        let linkProc = Process()
        linkProc.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        linkProc.arguments = ["-g", "-o", binURL.path, objURL.path, mainObjURL.path]
        try linkProc.run()
        linkProc.waitUntilExit()
        XCTAssertEqual(linkProc.terminationStatus, 0)

        let dsymURL = dsymWorkDir.appendingPathComponent("TinyProbe.dSYM")
        let dsymProc = Process()
        dsymProc.executableURL = URL(fileURLWithPath: "/usr/bin/dsymutil")
        dsymProc.arguments = [binURL.path, "-o", dsymURL.path]
        try dsymProc.run()
        dsymProc.waitUntilExit()
        XCTAssertEqual(dsymProc.terminationStatus, 0)

        let inspected = try MachOInspector.inspect(at: binURL)
        let arch = try XCTUnwrap(inspected.primaryArchitecture)
        let textSec = try XCTUnwrap(arch.sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__text" }))
        let textSegmentVM = arch.vmBaseAddressOrZero
        // Find a function start that atos resolves inside MeadowWatcher
        let candidateAddrs = arch.functionStarts.isEmpty ? [textSec.vmAddress] : arch.functionStarts
        let frameLines = candidateAddrs.enumerated().map { idx, addr in
            "\(idx)   TinyProbe                      \(String(format: "0x%llx", addr)) \(String(format: "0x%llx", addr)) + 0"
        }.joined(separator: "\n")

        let atosCrash = """
        Process:             TinyProbe [999]
        Code Type:           ARM-64 (Native)

        Thread 0 Crashed:
        \(frameLines)

        Binary Images:
        \(String(format: "0x%llx", textSegmentVM)) - \(String(format: "0x%llx", textSegmentVM + 0x10000)) TinyProbe arm64 <\(arch.uuid ?? "00000000-0000-0000-0000-000000000000")> \(binURL.path)
        """
        let atosCrashURL = dsymWorkDir.appendingPathComponent("atos.crash")
        try Data(atosCrash.utf8).write(to: atosCrashURL)

        let atosResult = try await engine.symbolicate(
            crashLogURL: atosCrashURL,
            profileId: profile.id,
            dsymURL: dsymURL,
            database: db
        )
        XCTAssertFalse(atosResult.frames.isEmpty)
        XCTAssertTrue(
            atosResult.frames.contains(where: { ($0.restoredSymbol ?? "").contains("OrchardLedger") }),
            "Expected atos + ProfileDatabase to restore MeadowWatcher -> OrchardLedger, got: \(atosResult.frames.compactMap(\.restoredSymbol))"
        )
    }

    func testStandaloneCrashSymbolicationWithMappingJSONAndNoProfile() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StandaloneSym-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let crashText = """
        Incident Identifier: 12345678-1234-1234-1234-1234567890AB
        Process:             OrchardProbe [412]

        Thread 0 Crashed:
        0   OrchardProbe                  0x0000000104001200 -[MeadowVault syncHarborLedger:] + 44
        1   OrchardProbe                  0x0000000104001310 -[CedarRouter openDock:] + 20
        """
        let crashURL = tmpDir.appendingPathComponent("standalone.crash")
        try Data(crashText.utf8).write(to: crashURL)

        // 1. Dictionary [String: String] mapping JSON (no SQLite DB, empty profileId)
        let dictJSONURL = tmpDir.appendingPathComponent("dict_mappings.json")
        let dictData = try JSONEncoder().encode([
            "OrchardVault": "MeadowVault",
            "syncSettlement:": "syncHarborLedger:"
        ])
        try dictData.write(to: dictJSONURL)

        let engine = AuditEngine()
        let dictResult = try await engine.symbolicate(
            crashLogURL: crashURL,
            profileId: "",
            dsymURL: nil,
            mappingJSONURL: dictJSONURL,
            database: nil
        )
        XCTAssertEqual(dictResult.frames.count, 2)
        XCTAssertTrue(dictResult.restoredText.contains("OrchardVault"))
        XCTAssertTrue(dictResult.restoredText.contains("syncSettlement:"))

        // 2. Exported { profileId, symbols: [SymbolMappingEntry], resources: [...] } JSON (no SQLite DB)
        struct ExportPayload: Codable {
            let profileId: String
            let symbols: [SymbolMappingEntry]
            let resources: [ResourceMappingEntry]
        }
        let exportJSONURL = tmpDir.appendingPathComponent("exported_mappings.json")
        let exportData = try JSONEncoder().encode(ExportPayload(
            profileId: "exported-prof",
            symbols: [
                SymbolMappingEntry(profileId: "exported-prof", language: .objc, symbolKind: .class, originalName: "HarborRouter", obfuscatedName: "CedarRouter", excluded: false),
                SymbolMappingEntry(profileId: "exported-prof", language: .objc, symbolKind: .method, originalName: "launchDock:", obfuscatedName: "openDock:", excluded: false)
            ],
            resources: []
        ))
        try exportData.write(to: exportJSONURL)

        let exportResult = try await engine.symbolicate(
            crashLogURL: crashURL,
            profileId: "",
            dsymURL: nil,
            mappingJSONURL: exportJSONURL,
            database: nil
        )
        XCTAssertTrue(exportResult.restoredText.contains("HarborRouter"))
        XCTAssertTrue(exportResult.restoredText.contains("launchDock:"))
    }

    // MARK: - Fixture Helpers

    private var validXIBXML: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.XIB" version="3.0" toolsVersion="25408" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="NO" useTraitCollections="YES" colorMatched="YES">
            <device id="retina6_12" orientation="portrait" appearance="light"/>
            <dependencies><deployment identifier="iOS"/><plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="25404"/></dependencies>
            <objects>
                <placeholder placeholderIdentifier="IBFilesOwner" id="-1" userLabel="File's Owner" customClass="UIViewController">
                    <connections><outlet property="view" destination="oLD-v1-001" id="out-vw-001"/></connections>
                </placeholder>
                <placeholder placeholderIdentifier="IBFirstResponder" id="-2" customClass="UIResponder"/>
                <view contentMode="scaleToFill" id="oLD-v1-001"><rect key="frame" x="0.0" y="0.0" width="390" height="844"/></view>
            </objects>
        </document>
        """
    }

    private var validStoryboardXML: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="25408" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="NO" useTraitCollections="YES" colorMatched="YES" initialViewController="ctr-vc-001">
            <device id="retina6_12" orientation="portrait" appearance="light"/>
            <dependencies><deployment identifier="iOS"/><plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="25404"/></dependencies>
            <scenes><scene sceneID="scn-or-001"><objects>
                <viewController id="ctr-vc-001" customClass="OrchardBoardOwner" sceneMemberID="viewController">
                    <view key="view" contentMode="scaleToFill" id="bas-vw-001"><rect key="frame" x="0.0" y="0.0" width="390" height="844"/>
                        <subviews><view contentMode="scaleToFill" id="oLD-v1-001"><rect key="frame" x="20" y="30" width="70" height="40"/></view></subviews>
                    </view>
                    <connections><outlet property="probeView" destination="oLD-v1-001" id="out-vw-001"/></connections>
                </viewController>
                <placeholder placeholderIdentifier="IBFirstResponder" id="fst-rs-001" userLabel="First Responder" sceneMemberID="firstResponder"/>
            </objects></scene></scenes>
        </document>
        """
    }

    private func make1x1PNGData() throws -> Data {
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        return try XCTUnwrap(Data(base64Encoded: base64))
    }

    private func writeMinimalPbxproj(at url: URL, generateInfoPlist: Bool) throws {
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

private extension MachOArchitectureSummary {
    var vmBaseAddressOrZero: UInt64 {
        if let text = sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__text" }),
           text.vmAddress >= UInt64(text.fileOffset) {
            return text.vmAddress - UInt64(text.fileOffset)
        }
        return 0x100000000
    }
}
