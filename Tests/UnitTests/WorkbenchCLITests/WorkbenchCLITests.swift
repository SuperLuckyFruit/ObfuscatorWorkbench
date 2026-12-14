import FixtureSupport
import Foundation
import ProfileStore
import WorkbenchModels
import XCTest

final class WorkbenchCLITests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(prefix: String = "WorkbenchCLITest") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func repoRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // WorkbenchCLITests
            .deletingLastPathComponent() // UnitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ObfuscatorWorkbench
    }

    private func locateCLIExecutable() throws -> URL {
        let fm = FileManager.default
        let bundleSibling = Bundle(for: WorkbenchCLITests.self).bundleURL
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

    private struct CLIResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private func runCLI(_ arguments: [String], workingDirectory: URL? = nil) throws -> CLIResult {
        let exe = try locateCLIExecutable()
        return try runProcess(
            executableURL: exe,
            arguments: arguments,
            workingDirectory: workingDirectory ?? repoRootURL()
        )
    }

    private func runProcess(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL? = nil
    ) throws -> CLIResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        final class Box: @unchecked Sendable {
            var data = Data()
        }
        let outBox = Box()
        let errBox = Box()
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

        return CLIResult(
            exitCode: process.terminationStatus,
            stdout: String(data: outBox.data, encoding: .utf8) ?? "",
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }

    // MARK: - 1. Help & Invalid Argument Exit Codes

    func testHelpAndInvalidArgumentsExitCodes() throws {
        let helpRes = try runCLI(["--help"])
        XCTAssertEqual(helpRes.exitCode, 0)
        XCTAssertTrue(helpRes.stdout.contains("obf-workbench"))
        XCTAssertTrue(helpRes.stdout.contains("profile"))
        XCTAssertTrue(helpRes.stdout.contains("obfuscate-source"))
        XCTAssertTrue(helpRes.stdout.contains("obfuscate-ipa"))
        XCTAssertTrue(helpRes.stdout.contains("verify-integrity"))

        let shortHelpRes = try runCLI(["-h"])
        XCTAssertEqual(shortHelpRes.exitCode, 0)
        XCTAssertTrue(shortHelpRes.stdout.contains("SUBCOMMANDS"))

        let subHelpRes = try runCLI(["diff-audit", "--help"])
        XCTAssertEqual(subHelpRes.exitCode, 0)
        XCTAssertTrue(subHelpRes.stdout.contains("--baseline"))

        // No arguments -> exit 2
        let noArgs = try runCLI([])
        XCTAssertEqual(noArgs.exitCode, 2)

        // Unknown subcommand -> exit 2
        let unknownSub = try runCLI(["nonexistent-cmd"])
        XCTAssertEqual(unknownSub.exitCode, 2)

        // Unknown flag -> exit 2
        let unknownFlag = try runCLI(["scan", "/tmp", "--bogus-flag"])
        XCTAssertEqual(unknownFlag.exitCode, 2)

        // Missing required --out for obfuscate-ipa -> exit 2
        let missingOut = try runCLI(["obfuscate-ipa", "/tmp/in.ipa"])
        XCTAssertEqual(missingOut.exitCode, 2)

        // Missing required --name for profile create -> exit 2
        let missingProfileName = try runCLI(["profile", "create", "--project", "/tmp/proj"])
        XCTAssertEqual(missingProfileName.exitCode, 2)

        // Conflicting --fixed-mapping and --new-mapping -> exit 2
        let conflictingFlags = try runCLI([
            "obfuscate-source", "/tmp/proj", "--fixed-mapping", "--new-mapping"
        ])
        XCTAssertEqual(conflictingFlags.exitCode, 2)

        // Invalid enum value -> exit 2
        let badTier = try runCLI([
            "profile", "create", "--name", "p1", "--project", "/tmp/proj", "--tier", "invalid_tier"
        ])
        XCTAssertEqual(badTier.exitCode, 2)
    }

    // MARK: - 2. Profile CRUD

    func testProfileCreateListShowWithTempDatabase() throws {
        let tmp = try makeTempDir(prefix: "CLIProfile")
        let dbPath = tmp.appendingPathComponent("workbench.sqlite3").path
        let projCopy = tmp.appendingPathComponent("ProbeSource")
        try FileManager.default.copyItem(at: TestFixtures.probeSourceURL, to: projCopy)

        let createRes = try runCLI([
            "--db", dbPath,
            "profile", "create",
            "--id", "prof-cli-01",
            "--name", "OrchardAlpha",
            "--project", projCopy.path,
            "--channel", "source",
            "--mode", "clone",
            "--tier", "enterprise",
            "--runtime", "sdk",
            "--seed", "alpha-seed-77",
            "--new-mapping"
        ])
        XCTAssertEqual(createRes.exitCode, 0, "stderr: \(createRes.stderr)")

        let createdProfile = try JSONDecoder().decode(ObfuscationProfile.self, from: Data(createRes.stdout.utf8))
        XCTAssertEqual(createdProfile.id, "prof-cli-01")
        XCTAssertEqual(createdProfile.name, "OrchardAlpha")
        XCTAssertEqual(createdProfile.channel, .source)
        XCTAssertEqual(createdProfile.workspaceMode, .clone)
        XCTAssertEqual(createdProfile.complianceTier, .enterpriseHardened)
        XCTAssertEqual(createdProfile.runtimeMode, .standaloneSDK)
        XCTAssertEqual(createdProfile.randomSeed, "alpha-seed-77")
        XCTAssertFalse(createdProfile.reuseFixedMapping)

        let listRes = try runCLI([
            "--db", dbPath,
            "profile", "list",
            "--project", createdProfile.projectId
        ])
        XCTAssertEqual(listRes.exitCode, 0, "stderr: \(listRes.stderr)")
        let listed = try JSONDecoder().decode([ObfuscationProfile].self, from: Data(listRes.stdout.utf8))
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed.first?.id, "prof-cli-01")

        let showRes = try runCLI([
            "profile", "show",
            "--profile", "prof-cli-01",
            "--db", dbPath
        ])
        XCTAssertEqual(showRes.exitCode, 0, "stderr: \(showRes.stderr)")
        let shown = try JSONDecoder().decode(ObfuscationProfile.self, from: Data(showRes.stdout.utf8))
        XCTAssertEqual(shown, createdProfile)

        let missingShow = try runCLI(["--db", dbPath, "profile", "show", "--profile", "does-not-exist"])
        XCTAssertEqual(missingShow.exitCode, 1)
    }

    // MARK: - 3. Scan (Source & IPA + Auto-Upsert)

    func testScanSourceAndIPAOutputsJSONAndAutoUpsertsProfile() throws {
        let tmp = try makeTempDir(prefix: "CLIScan")
        let dbPath = tmp.appendingPathComponent("scan.sqlite3").path
        let srcCopy = tmp.appendingPathComponent("ProbeSource")
        let ipaCopy = tmp.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.probeSourceURL, to: srcCopy)
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: ipaCopy)

        let srcOut = tmp.appendingPathComponent("source_scan.json")
        let srcRes = try runCLI([
            "--db", dbPath,
            "scan", srcCopy.path,
            "--profile", "scan-src-prof",
            "--output", srcOut.path
        ])
        XCTAssertEqual(srcRes.exitCode, 0, "stderr: \(srcRes.stderr)")

        let srcScan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: srcOut))
        XCTAssertEqual(srcScan.projectKind, .iosNative)
        XCTAssertEqual(srcScan.channel, .source)
        XCTAssertTrue(srcScan.symbols.contains(where: { $0.originalName == "OrchardLedger" }))

        let ipaOut = tmp.appendingPathComponent("ipa_scan.json")
        let ipaRes = try runCLI([
            "--db", dbPath,
            "scan", ipaCopy.path,
            "--output", ipaOut.path
        ])
        XCTAssertEqual(ipaRes.exitCode, 0, "stderr: \(ipaRes.stderr)")

        let ipaScan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: ipaOut))
        XCTAssertEqual(ipaScan.projectKind, .ipaOnly)
        XCTAssertEqual(ipaScan.channel, .ipa)
        XCTAssertTrue(ipaScan.symbols.contains(where: { $0.originalName == "OrchardCatalog" }))

        // Verify auto-upsert created both profiles cleanly in SQLite
        let db = try ProfileDatabase(path: dbPath)
        XCTAssertNotNil(try db.fetchProfile(id: "scan-src-prof"))
        XCTAssertEqual(try db.listProfiles().count, 2)
    }

    // MARK: - 4. Diff-Audit & Verify-Integrity

    func testDiffAuditAndVerifyIntegrity() throws {
        let tmp = try makeTempDir(prefix: "CLIAudit")
        let dbPath = tmp.appendingPathComponent("audit.sqlite3").path
        let baseIPA = tmp.appendingPathComponent("OrchardProbe.ipa")
        let targetIPA = tmp.appendingPathComponent("OrchardVariant.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: baseIPA)
        try FileManager.default.copyItem(at: TestFixtures.orchardVariantIPAURL, to: targetIPA)

        let htmlURL = tmp.appendingPathComponent("reports/audit.html")
        let jsonURL = tmp.appendingPathComponent("reports/audit.json")
        let csvURL = tmp.appendingPathComponent("reports/symbol_diff.csv")

        let diffRes = try runCLI([
            "--db", dbPath,
            "diff-audit",
            "--baseline", baseIPA.path,
            "--target", targetIPA.path,
            "--html", htmlURL.path,
            "--json", jsonURL.path,
            "--csv", csvURL.path,
            "--exclude-third-party-sdk",
            "--fail-on-gate"
        ])
        XCTAssertEqual(diffRes.exitCode, 0, "stderr: \(diffRes.stderr)")

        let report = try JSONDecoder().decode(AuditReport.self, from: Data(contentsOf: jsonURL))
        XCTAssertEqual(report.diffMetrics.totalBaselineFiles, 6)
        XCTAssertEqual(report.diffMetrics.changedFilesCount, 4)
        XCTAssertGreaterThan(report.diffMetrics.overallDiffScore, 0.0)
        XCTAssertTrue(report.integrityResult.overallPassed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: htmlURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: csvURL.path))

        // Verify audit_reports row persisted with auto-upserted profile FK
        let db = try ProfileDatabase(path: dbPath)
        let savedReports = try db.listAuditReports()
        XCTAssertEqual(savedReports.count, 1)
        XCTAssertEqual(savedReports.first?.id, report.id)
        XCTAssertEqual(savedReports.first?.integrityPassed, true)

        // verify-integrity standalone on OrchardProbe.ipa -> exit 0
        let integrityJSON = tmp.appendingPathComponent("integrity.json")
        let verifyOK = try runCLI([
            "verify-integrity", baseIPA.path,
            "--json", integrityJSON.path
        ])
        XCTAssertEqual(verifyOK.exitCode, 0, "stderr: \(verifyOK.stderr)")
        let gateResult = try JSONDecoder().decode(IntegrityGateResult.self, from: Data(contentsOf: integrityJSON))
        XCTAssertTrue(gateResult.overallPassed)

        // Broken xcassets project -> verify-integrity exits 1 and diff-audit --fail-on-gate exits 1
        let brokenProj = tmp.appendingPathComponent("BrokenAssetProject", isDirectory: true)
        let assetImageset = brokenProj.appendingPathComponent("Assets.xcassets/Logo.imageset", isDirectory: true)
        try FileManager.default.createDirectory(at: assetImageset, withIntermediateDirectories: true)
        try #"{"images":[{"idiom":"universal","filename":"missing_logo.png","scale":"1x"}],"info":{"author":"xcode","version":1}}"#
            .write(to: assetImageset.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

        let verifyFail = try runCLI(["verify-integrity", brokenProj.path])
        XCTAssertEqual(verifyFail.exitCode, 1)
        XCTAssertTrue(verifyFail.stderr.contains("asset_catalog") || verifyFail.stdout.contains("failed"))

        let diffFailOnGate = try runCLI([
            "--db", dbPath,
            "diff-audit",
            "--baseline", brokenProj.path,
            "--target", brokenProj.path,
            "--fail-on-gate"
        ])
        XCTAssertEqual(diffFailOnGate.exitCode, 1)
    }

    // MARK: - 5. Obfuscate-IPA (Equal-Length Enforcement + Full Pipeline)

    func testObfuscateIPAUnequalLengthFailsAndValidPipelineSucceeds() throws {
        let tmp = try makeTempDir(prefix: "CLIIPA")
        let dbPath = tmp.appendingPathComponent("ipa.sqlite3").path
        let inputIPA = tmp.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: inputIPA)

        // 1. Unequal-length mapping -> exit 1
        let badMapURL = tmp.appendingPathComponent("bad_map.json")
        try #"{"OrchardCatalog": "TooShort"}"#.write(to: badMapURL, atomically: true, encoding: .utf8)
        let badOutIPA = tmp.appendingPathComponent("BadOut.ipa")

        let badRes = try runCLI([
            "--db", dbPath,
            "obfuscate-ipa", inputIPA.path,
            "--out", badOutIPA.path,
            "--mapping-json", badMapURL.path
        ])
        XCTAssertEqual(badRes.exitCode, 1)
        XCTAssertTrue(badRes.stderr.contains("Equal-length") || badRes.stderr.contains("equal"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: badOutIPA.path))

        // 2. Equal-length mapping + codesign "-" + mutate-images + obfuscate-js (with --profile omitted to verify auto-upsert)
        let goodMapURL = tmp.appendingPathComponent("good_map.json")
        try #"{"OrchardCatalog": "MeadowRegistry", "countOrchardPebbles:": "countGardensPebbles:"}"#
            .write(to: goodMapURL, atomically: true, encoding: .utf8)
        let goodOutIPA = tmp.appendingPathComponent("GoodOut.ipa")

        let okRes = try runCLI([
            "--db", dbPath,
            "obfuscate-ipa", inputIPA.path,
            "--out", goodOutIPA.path,
            "--mapping-json", goodMapURL.path,
            "--codesign-identity", "-",
            "--seed", "cli-ipa-seed",
            "--mutate-images",
            "--obfuscate-js"
        ])
        XCTAssertEqual(okRes.exitCode, 0, "stderr: \(okRes.stderr)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: goodOutIPA.path))

        let summaryObj = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(okRes.stdout.utf8)) as? [String: Any]
        )
        let profileId = try XCTUnwrap(summaryObj["profileId"] as? String)
        XCTAssertEqual(summaryObj["codesignApplied"] as? Bool, true)
        XCTAssertGreaterThan(summaryObj["machOPatchesCount"] as? Int ?? 0, 0)

        let db = try ProfileDatabase(path: dbPath)
        let savedMappings = try db.listSymbolMappings(profileId: profileId)
        XCTAssertTrue(savedMappings.contains(where: { $0.originalName == "OrchardCatalog" && $0.obfuscatedName == "MeadowRegistry" }))
    }

    // MARK: - 6. Obfuscate-Source (Clone + In-Place + Rollback) & Symbolicate & Vocab-Extract

    func testObfuscateSourceCloneInplaceRollbackVocabAndSymbolicate() throws {
        let tmp = try makeTempDir(prefix: "CLISource")
        let dbPath = tmp.appendingPathComponent("source.sqlite3").path
        let sourceCopy = tmp.appendingPathComponent("ProbeSource")
        try FileManager.default.copyItem(at: TestFixtures.probeSourceURL, to: sourceCopy)

        let baselineHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)

        // 1. vocab-extract
        let vocabRes = try runCLI([
            "--db", dbPath,
            "vocab-extract", sourceCopy.path,
            "--pack", "orchard_custom_pack"
        ])
        XCTAssertEqual(vocabRes.exitCode, 0, "stderr: \(vocabRes.stderr)")
        let vocabJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(vocabRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(vocabJSON["packName"] as? String, "orchard_custom_pack")
        XCTAssertGreaterThan(vocabJSON["tokensExtracted"] as? Int ?? 0, 0)

        let db = try ProfileDatabase(path: dbPath)
        XCTAssertFalse(try db.listVocabTokens(packName: "orchard_custom_pack").isEmpty)

        // 2. obfuscate-source in clone mode with LLVM pass config
        let llvmConfigURL = tmp.appendingPathComponent("llvm_pass.json")
        try #"{"dylibPath":"/tmp/libObfPass.dylib","mllvmFlags":["-irobf-bcf"],"enabled":true}"#
            .write(to: llvmConfigURL, atomically: true, encoding: .utf8)
        let cloneOut = tmp.appendingPathComponent("ProbeSourceClone")

        let cloneRes = try runCLI([
            "--db", dbPath,
            "obfuscate-source", sourceCopy.path,
            "--profile", "prof-src-clone",
            "--out", cloneOut.path,
            "--tier", "appstore",
            "--runtime", "inline",
            "--llvm-pass-config", llvmConfigURL.path,
            "--seed", "cli-clone-seed",
            "--fixed-mapping"
        ])
        XCTAssertEqual(cloneRes.exitCode, 0, "stderr: \(cloneRes.stderr)")

        // Source directory untouched in clone mode
        XCTAssertEqual(try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy), baselineHashes)

        let cloneJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(cloneRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(cloneJSON["profileId"] as? String, "prof-src-clone")
        XCTAssertTrue(cloneJSON["snapshotId"] is NSNull)
        XCTAssertEqual(cloneJSON["outputPath"] as? String, cloneOut.standardizedFileURL.path)
        XCTAssertGreaterThan(cloneJSON["symbolsRenamed"] as? Int ?? 0, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloneOut.appendingPathComponent("ObfuscatorPass.xcconfig").path))

        // 3. symbolicate using persisted mappings from prof-src-clone
        let mappings = try db.listSymbolMappings(profileId: "prof-src-clone", includeExcluded: false)
        let sampleMapping = try XCTUnwrap(mappings.first(where: { $0.originalName != $0.obfuscatedName }))

        let crashFile = tmp.appendingPathComponent("sample.crash")
        let crashContent = """
        Process:             OrchardProbe [1234]
        Exception Type:      EXC_CRASH (SIGABRT)

        Thread 0 Crashed:
        0   OrchardProbe                 0x0000000100004000 \(sampleMapping.obfuscatedName) + 32

        Binary Images:
        0x100000000 - 0x1000fffff OrchardProbe arm64 <11111111-2222-3333-4444-555555555555> /var/containers/OrchardProbe
        """
        try crashContent.write(to: crashFile, atomically: true, encoding: .utf8)

        let symbolicatedOut = tmp.appendingPathComponent("symbolicated.json")
        let symRes = try runCLI([
            "--db", dbPath,
            "symbolicate", crashFile.path,
            "--profile", "prof-src-clone",
            "--out", symbolicatedOut.path
        ])
        XCTAssertEqual(symRes.exitCode, 0, "stderr: \(symRes.stderr)")

        let symResult = try JSONDecoder().decode(SymbolicationResult.self, from: Data(contentsOf: symbolicatedOut))
        XCTAssertEqual(symResult.profileId, "prof-src-clone")
        XCTAssertEqual(symResult.frames.first?.restoredSymbol, sampleMapping.originalName)
        XCTAssertTrue(symResult.restoredText.contains(sampleMapping.originalName))

        // 4. obfuscate-source --inplace + rollback
        let inplaceRes = try runCLI([
            "--db", dbPath,
            "obfuscate-source", sourceCopy.path,
            "--profile", "prof-src-inplace",
            "--inplace",
            "--seed", "cli-inplace-seed"
        ])
        XCTAssertEqual(inplaceRes.exitCode, 0, "stderr: \(inplaceRes.stderr)")
        let inplaceJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(inplaceRes.stdout.utf8)) as? [String: Any])
        let snapshotId = try XCTUnwrap(inplaceJSON["snapshotId"] as? String)
        XCTAssertFalse(snapshotId.isEmpty)

        let mutatedHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertNotEqual(mutatedHashes, baselineHashes)

        let rollbackRes = try runCLI([
            "--db", dbPath,
            "rollback",
            "--snapshot", snapshotId
        ])
        XCTAssertEqual(rollbackRes.exitCode, 0, "stderr: \(rollbackRes.stderr)")
        let rollbackJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(rollbackRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(rollbackJSON["restored"] as? Bool, true)
        XCTAssertEqual(rollbackJSON["snapshotId"] as? String, snapshotId)

        let restoredHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertEqual(restoredHashes, baselineHashes, "Rollback must restore 100% per-file SHA-256 parity")
    }

    // MARK: - 7. Build-Export (Invalid Args + Real ProbeSource Export)

    func testBuildExportInvalidArgsAndProbeSourceUnsignedExport() throws {
        let missingScheme = try runCLI(["build-export", "/tmp/proj", "--out", "/tmp/out"])
        XCTAssertEqual(missingScheme.exitCode, 2)

        let badSigning = try runCLI([
            "build-export", "/tmp/proj", "--scheme", "OrchardProbe", "--out", "/tmp/out", "--signing", "bogus"
        ])
        XCTAssertEqual(badSigning.exitCode, 2)

        let tmp = try makeTempDir(prefix: "CLIBuildExport")
        let srcCopy = tmp.appendingPathComponent("ProbeSource")
        let exportOut = tmp.appendingPathComponent("ExportOut")
        try FileManager.default.copyItem(at: TestFixtures.probeSourceURL, to: srcCopy)

        let res = try runCLI([
            "build-export", srcCopy.path,
            "--scheme", "OrchardProbe",
            "--configuration", "Release",
            "--out", exportOut.path,
            "--signing", "unsigned"
        ])
        XCTAssertEqual(res.exitCode, 0, "stderr: \(res.stderr)")

        let exportResult = try JSONDecoder().decode(BuildExportResult.self, from: Data(res.stdout.utf8))
        XCTAssertTrue(exportResult.succeeded)
        XCTAssertEqual(exportResult.signingStatus, .unsigned)
        let ipaPath = try XCTUnwrap(exportResult.ipaPath)
        let dsymPath = try XCTUnwrap(exportResult.dsymPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ipaPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dsymPath))
    }

    // MARK: - 8. Missing Input File Does Not Leave Orphaned Profile Rows

    func testMissingInputsDoNotCreateOrphanedProfilesInDatabase() throws {
        let tmp = try makeTempDir(prefix: "CLINoOrphan")
        let dbPath = tmp.appendingPathComponent("orphan_check.sqlite3").path

        let missingDiff = try runCLI([
            "--db", dbPath,
            "diff-audit",
            "--baseline", tmp.appendingPathComponent("missing_base.ipa").path,
            "--target", tmp.appendingPathComponent("missing_target.ipa").path,
            "--profile", "orphan-diff-prof"
        ])
        XCTAssertEqual(missingDiff.exitCode, 1)

        let missingSym = try runCLI([
            "--db", dbPath,
            "symbolicate",
            tmp.appendingPathComponent("missing.crash").path,
            "--profile", "orphan-sym-prof"
        ])
        XCTAssertEqual(missingSym.exitCode, 1)

        let db = try ProfileDatabase(path: dbPath)
        XCTAssertNil(try db.fetchProfile(id: "orphan-diff-prof"))
        XCTAssertNil(try db.fetchProfile(id: "orphan-sym-prof"))
        XCTAssertTrue(try db.listProfiles().isEmpty)
    }

    // MARK: - 9. upload-ipa --inspect-only

    func testUploadIPAInspectOnlyOutputsPackageMetadata() throws {
        let tmp = try makeTempDir(prefix: "CLIUploadInspect")
        let outJSON = tmp.appendingPathComponent("inspect.json")

        let res = try runCLI([
            "upload-ipa",
            TestFixtures.orchardProbeIPAURL.path,
            "--inspect-only",
            "--json", outJSON.path
        ])
        XCTAssertEqual(res.exitCode, 0, "stderr: \(res.stderr)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outJSON.path))

        let jsonData = try Data(contentsOf: outJSON)
        let decoded = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
        XCTAssertNotNil(decoded?["bundleIdentifier"] as? String)
        XCTAssertNotNil(decoded?["appDisplayName"] as? String)
        let archs = decoded?["architectures"] as? [String] ?? []
        XCTAssertTrue(archs.contains("arm64"))
    }
}
