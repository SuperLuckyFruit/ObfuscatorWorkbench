import FixtureSupport
import AuditAndReport
import BinaryIPAPipeline
import CryptoKit
import Foundation
import LanguageEngines
import ProfileStore
import ProjectAndAssetSync
import StructureAndRuntime
import WorkbenchModels
import XCTest

extension OrchardProbeE2ETests {

    // MARK: - AC-5: Integrity Gates Against Silent Corruption

    func testAC5_IntegrityGatesAgainstSilentCorruption() async throws {
        let tmp = try makeTempDir(prefix: "AC5")

        // 1. Construct baseline Xcode project with .xcassets, .xib, .storyboard, and project.pbxproj
        let baselineDir = tmp.appendingPathComponent("GateBaselineProject", isDirectory: true)
        let xcassets = baselineDir.appendingPathComponent("Assets.xcassets", isDirectory: true)
        let badgeSet = xcassets.appendingPathComponent("Badge.imageset", isDirectory: true)
        try FileManager.default.createDirectory(at: badgeSet, withIntermediateDirectories: true)
        try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8)
            .write(to: xcassets.appendingPathComponent("Contents.json"))
        try make1x1PNGData().write(to: badgeSet.appendingPathComponent("Icon.png"))
        try Data(#"{"images":[{"filename":"Icon.png","idiom":"universal","scale":"1x"}],"info":{"author":"xcode","version":1}}"#.utf8)
            .write(to: badgeSet.appendingPathComponent("Contents.json"))

        _ = try copyReadOnlyFixture(TestFixtures.interfaceBuilderURL.appendingPathComponent("Orchard.xib"), into: baselineDir)
        _ = try copyReadOnlyFixture(TestFixtures.interfaceBuilderURL.appendingPathComponent("Orchard.storyboard"), into: baselineDir)

        let xcodeproj = baselineDir.appendingPathComponent("GateProject.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: xcodeproj, withIntermediateDirectories: true)
        try writeMinimalPbxproj(at: xcodeproj.appendingPathComponent("project.pbxproj"), generateInfoPlist: true)

        // 2. Synchronized rename passes all 4 gates (both CLI verify-integrity and AuditEngine)
        let syncedDir = tmp.appendingPathComponent("GateSyncedProject", isDirectory: true)
        try FileManager.default.copyItem(at: baselineDir, to: syncedDir)
        _ = try AssetCatalogSynchronizer.syncAssetCatalog(
            at: syncedDir.appendingPathComponent("Assets.xcassets"),
            setRenames: ["Badge": "MeadowCrest"],
            filenameRenames: ["Icon.png": "MeadowCrest.png"]
        )
        _ = try InterfaceBuilderSynchronizer.synchronize(
            at: syncedDir.appendingPathComponent("Orchard.xib"),
            regenerateIDsWithSeed: "ac5-sync-seed"
        )
        _ = try InterfaceBuilderSynchronizer.synchronize(
            at: syncedDir.appendingPathComponent("Orchard.storyboard"),
            classMappings: ["OrchardBoardOwner": "MeadowBoardOwner"],
            regenerateIDsWithSeed: "ac5-sync-seed"
        )
        try PbxprojSynchronizer.regenerateUUIDs(in: syncedDir, seed: "ac5-sync-seed")

        let syncedJSON = tmp.appendingPathComponent("synced_integrity.json")
        let cliPass = try runCLI([
            "verify-integrity", syncedDir.path,
            "--baseline", baselineDir.path,
            "--json", syncedJSON.path
        ])
        XCTAssertEqual(cliPass.exitCode, 0, "verify-integrity failed on synchronized project: \(cliPass.stderr)\n\(cliPass.stdout)")
        let syncedGateResult = try JSONDecoder().decode(IntegrityGateResult.self, from: Data(contentsOf: syncedJSON))
        XCTAssertTrue(syncedGateResult.overallPassed)
        XCTAssertEqual(syncedGateResult.gates.first(where: { $0.gate == .assetCatalog })?.status, .passed)
        XCTAssertEqual(syncedGateResult.gates.first(where: { $0.gate == .interfaceBuilder })?.status, .passed)
        XCTAssertEqual(syncedGateResult.gates.first(where: { $0.gate == .projectAndPlist })?.status, .passed)
        XCTAssertEqual(syncedGateResult.gates.first(where: { $0.gate == .packageAndSignature })?.status, .passed)

        // 3. Silent corruption A: break Contents.json filename sync without breaking JSON/PNG syntax
        let brokenAssetsDir = tmp.appendingPathComponent("GateBrokenAssets", isDirectory: true)
        try FileManager.default.copyItem(at: baselineDir, to: brokenAssetsDir)
        try FileManager.default.moveItem(
            at: brokenAssetsDir.appendingPathComponent("Assets.xcassets/Badge.imageset/Icon.png"),
            to: brokenAssetsDir.appendingPathComponent("Assets.xcassets/Badge.imageset/DesyncedIcon.png")
        )

        let failAssetJSON1 = tmp.appendingPathComponent("fail_asset_standalone.json")
        let failAssetStandalone = try runCLI([
            "verify-integrity", brokenAssetsDir.path,
            "--json", failAssetJSON1.path
        ])
        XCTAssertEqual(failAssetStandalone.exitCode, 1)
        let assetGate1 = try JSONDecoder().decode(IntegrityGateResult.self, from: Data(contentsOf: failAssetJSON1))
        XCTAssertFalse(assetGate1.overallPassed)
        let g1Standalone = try XCTUnwrap(assetGate1.gates.first(where: { $0.gate == .assetCatalog }))
        XCTAssertEqual(g1Standalone.status, .failed)
        XCTAssertTrue(g1Standalone.details.joined(separator: "\n").contains("Icon.png"))

        let failAssetWithBase = try runCLI([
            "verify-integrity", brokenAssetsDir.path,
            "--baseline", baselineDir.path
        ])
        XCTAssertEqual(failAssetWithBase.exitCode, 1)
        XCTAssertTrue(failAssetWithBase.stderr.contains("asset_catalog") || failAssetWithBase.stdout.contains("Icon.png"))

        // 4. Silent corruption B: break XIB & Storyboard destination ID without breaking XML syntax
        let brokenIBDir = tmp.appendingPathComponent("GateBrokenIB", isDirectory: true)
        try FileManager.default.copyItem(at: baselineDir, to: brokenIBDir)
        for fileName in ["Orchard.xib", "Orchard.storyboard"] {
            let url = brokenIBDir.appendingPathComponent(fileName)
            let updated = try String(contentsOf: url, encoding: .utf8)
                .replacingOccurrences(of: #"id="oLD-v1-001""#, with: #"id="bRK-v1-999""#)
            try Data(updated.utf8).write(to: url)
        }

        let failIBJSON1 = tmp.appendingPathComponent("fail_ib_standalone.json")
        let failIBStandalone = try runCLI([
            "verify-integrity", brokenIBDir.path,
            "--json", failIBJSON1.path
        ])
        XCTAssertEqual(failIBStandalone.exitCode, 1)
        let ibResult1 = try JSONDecoder().decode(IntegrityGateResult.self, from: Data(contentsOf: failIBJSON1))
        XCTAssertFalse(ibResult1.overallPassed)
        let g2Standalone = try XCTUnwrap(ibResult1.gates.first(where: { $0.gate == .interfaceBuilder }))
        XCTAssertEqual(g2Standalone.status, .failed)
        XCTAssertTrue(g2Standalone.failingArtifacts.contains("Orchard.xib"))
        XCTAssertTrue(g2Standalone.failingArtifacts.contains("Orchard.storyboard"))
        XCTAssertTrue(g2Standalone.details.joined(separator: "\n").contains("oLD-v1-001"))

        let failIBJSON2 = tmp.appendingPathComponent("fail_ib_baseline.json")
        let failIBWithBase = try runCLI([
            "verify-integrity", brokenIBDir.path,
            "--baseline", baselineDir.path,
            "--json", failIBJSON2.path
        ])
        XCTAssertEqual(failIBWithBase.exitCode, 1)
        let ibResult2 = try JSONDecoder().decode(IntegrityGateResult.self, from: Data(contentsOf: failIBJSON2))
        XCTAssertEqual(ibResult2.gates.first(where: { $0.gate == .interfaceBuilder })?.status, .failed)
    }

    // MARK: - AC-6: IPA In-Place Patching, PNG tEXt+CRC32, JS & codesign

    func testAC6_IPAInPlacePatchingPNGCRC32JSAndCodesign() throws {
        let tmp = try makeTempDir(prefix: "AC6")
        let dbPath = tmp.appendingPathComponent("ac6.sqlite3").path
        let inputIPA = try copyReadOnlyFixture(TestFixtures.orchardProbeIPAURL, into: tmp, named: "OrchardProbe.ipa")

        // Unpack original IPA to inspect baseline PNG RGBA pixels and __swift5_types table bytes
        let baseUnpack = tmp.appendingPathComponent("base_unpack", isDirectory: true)
        let baseCtx = try IPAPackageHelper.unpackIPA(at: inputIPA, to: baseUnpack)
        let origMachOData = try Data(contentsOf: baseCtx.executableURL)
        let origMachOInfo = try MachOInspector.inspect(data: origMachOData, filePath: baseCtx.executableURL.path)
        let origArch = try XCTUnwrap(origMachOInfo.primaryArchitecture)
        XCTAssertTrue(origArch.swiftTypeNames.contains("OrchardProbe"))
        XCTAssertTrue(origArch.swiftTypeNames.contains("OrchardLedger"))

        let swift5TypesSec = try XCTUnwrap(
            origArch.sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__swift5_types" })
        )
        let swift5Range = Int(swift5TypesSec.fileOffset)..<(Int(swift5TypesSec.fileOffset) + Int(swift5TypesSec.size))
        let origSwift5Bytes = origMachOData[swift5Range]

        let origPNGData = try Data(contentsOf: baseCtx.appBundleURL.appendingPathComponent("pebble.png"))
        let origPNGSHA = sha256Hex(of: origPNGData)
        let origRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: origPNGData))

        // 1. Unequal-length symbol mapping -> CLI exit 1 AND library throws equalLengthViolation
        let badMapURL = tmp.appendingPathComponent("bad_map.json")
        try #"{"OrchardCatalog":"TooLongName"}"#.write(to: badMapURL, atomically: true, encoding: .utf8)
        let badOutIPA = tmp.appendingPathComponent("BadOut.ipa")

        let badCLI = try runCLI([
            "--db", dbPath,
            "obfuscate-ipa", inputIPA.path,
            "--out", badOutIPA.path,
            "--mapping-json", badMapURL.path
        ])
        XCTAssertEqual(badCLI.exitCode, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: badOutIPA.path))

        XCTAssertThrowsError(
            try BinaryIPAPipelineCoordinator().run(
                inputIPA: inputIPA,
                outputIPA: badOutIPA,
                options: BinaryIPAPipelineOptions(symbolMappings: ["OrchardCatalog": "TooLongName"])
            )
        ) { error in
            XCTAssertEqual(error as? WorkbenchError, .equalLengthViolation(original: "OrchardCatalog", mapped: "TooLongName"))
        }

        // 2. Equal-length rename (OrchardCatalog -> MeadowRegistry, OrchardLedger -> MeadowWatcher), PNG tEXt+CRC32, JS, codesign "-"
        let goodMapURL = tmp.appendingPathComponent("good_map.json")
        try #"{"OrchardCatalog":"MeadowRegistry","countOrchardPebbles:":"countGardensPebbles:","OrchardLedger":"MeadowWatcher"}"#
            .write(to: goodMapURL, atomically: true, encoding: .utf8)
        let outIPA = tmp.appendingPathComponent("PatchedOrchardProbe.ipa")

        let okCLI = try runCLI([
            "--db", dbPath,
            "obfuscate-ipa", inputIPA.path,
            "--profile", "ac6-ipa-prof",
            "--out", outIPA.path,
            "--mapping-json", goodMapURL.path,
            "--codesign-identity", "-",
            "--seed", "ac6-e2e-seed",
            "--mutate-images",
            "--obfuscate-js"
        ])
        XCTAssertEqual(okCLI.exitCode, 0, "obfuscate-ipa failed: \(okCLI.stderr)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outIPA.path))

        let outUnpack = tmp.appendingPathComponent("out_unpack", isDirectory: true)
        let outCtx = try IPAPackageHelper.unpackIPA(at: outIPA, to: outUnpack)

        // 3. Mach-O checks: equal-length in-place patch + untouched __swift5_types int32_t relative offset table
        let outMachOData = try Data(contentsOf: outCtx.executableURL)
        XCTAssertEqual(outMachOData[swift5Range], origSwift5Bytes, "__swift5_types int32_t offset table must never be corrupted")

        let outMachO = try MachOInspector.inspect(data: outMachOData, filePath: outCtx.executableURL.path)
        XCTAssertTrue(outMachO.allObjCClasses.contains("MeadowRegistry"))
        XCTAssertFalse(outMachO.allObjCClasses.contains("OrchardCatalog"))
        XCTAssertTrue(outMachO.allObjCSelectors.contains("countGardensPebbles:"))
        XCTAssertFalse(outMachO.allObjCSelectors.contains("countOrchardPebbles:"))
        XCTAssertTrue(outMachO.allSwiftTypeNames.contains("MeadowWatcher"))
        XCTAssertTrue(outMachO.allSwiftTypeNames.contains("OrchardProbe"))
        XCTAssertFalse(outMachO.allSwiftTypeNames.contains("OrchardLedger"))

        // 4. PNG CgBI tEXt + IEEE CRC32 + ImageIO RGBA pixel bit-for-bit equality
        let outPNGData = try Data(contentsOf: outCtx.appBundleURL.appendingPathComponent("pebble.png"))
        XCTAssertNotEqual(sha256Hex(of: outPNGData), origPNGSHA)
        let chunks = parsePNGChunks(outPNGData)
        XCTAssertEqual(chunks.first?.type, "CgBI")
        XCTAssertEqual(chunks.last?.type, "IEND")
        let textChunk = try XCTUnwrap(chunks.first(where: { $0.type == "tEXt" }))
        var crcBytes = [UInt8]("tEXt".utf8)
        crcBytes.append(contentsOf: textChunk.payload)
        XCTAssertEqual(textChunk.crc, ImageMutator.ieeeCRC32(crcBytes))

        let outRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: outPNGData))
        XCTAssertEqual(outRGBA.width, origRGBA.width)
        XCTAssertEqual(outRGBA.height, origRGBA.height)
        XCTAssertEqual(outRGBA.pixels, origRGBA.pixels)

        // 5. JS obfuscation outputs "pebbles:7" in JavaScriptCore and node
        let outJSURL = outCtx.appBundleURL.appendingPathComponent("probe.js")
        let outJS = try String(contentsOf: outJSURL, encoding: .utf8)
        XCTAssertFalse(outJS.contains("describeOrchard"))
        let jscCheck = PureSwiftJSObfuscator().validateSyncWithJavaScriptCore(outJS)
        XCTAssertTrue(jscCheck.succeeded, jscCheck.errorMessage ?? "JSC failed")
        XCTAssertEqual(jscCheck.consoleOutputs, ["pebbles:7"])

        if let node = TestFixtures.nodeExecutableURL {
            let nodeRes = try runProcess(executableURL: node, arguments: [outJSURL.path])
            XCTAssertEqual(nodeRes.exitCode, 0, nodeRes.stderr)
            XCTAssertEqual(nodeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "pebbles:7")
        }

        // 6. codesign --verify --deep --strict exits 0
        let codesignVerify = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/codesign"),
            arguments: ["--verify", "--deep", "--strict", outCtx.appBundleURL.path]
        )
        XCTAssertEqual(codesignVerify.exitCode, 0, "codesign verify failed: \(codesignVerify.stderr)")
    }

    // MARK: - AC-7: Fixed Mapping Reuse, Multi-Variant Isolation & Rollback

    func testAC7_FixedMappingReuseMultiVariantIsolationAndRollback() async throws {
        let tmp = try makeTempDir(prefix: "AC7")
        let dbPath = tmp.appendingPathComponent("ac7.sqlite3").path
        let sourceCopy = try copyReadOnlyFixture(TestFixtures.swiftCompareURL, into: tmp, named: "SwiftCompareSource")
        let origHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)

        let outA1 = tmp.appendingPathComponent("VariantA1", isDirectory: true)
        let outA2 = tmp.appendingPathComponent("VariantA2", isDirectory: true)
        let outB = tmp.appendingPathComponent("VariantB", isDirectory: true)

        // 1. Profile A run 1 (fixed mapping) via CLI
        let resA1 = try runCLI([
            "--db", dbPath,
            "obfuscate-source", sourceCopy.path,
            "--profile", "ac7-prof-A",
            "--out", outA1.path,
            "--seed", "ac7-seed-alpha",
            "--fixed-mapping"
        ])
        XCTAssertEqual(resA1.exitCode, 0, resA1.stderr)

        let db = try ProfileDatabase(path: dbPath)
        let mappingsA1 = try db.listSymbolMappings(profileId: "ac7-prof-A", includeExcluded: false)
            .filter { $0.originalName != $0.obfuscatedName }
        XCTAssertFalse(mappingsA1.isEmpty)
        let mapDictA1 = Dictionary(uniqueKeysWithValues: mappingsA1.map { ("\($0.language.rawValue):\($0.symbolKind.rawValue):\($0.originalName)", $0.obfuscatedName) })

        // 2. Profile A run 2 with reuseFixedMapping == true -> 100% identical old->new mappings
        let resA2 = try runCLI([
            "--db", dbPath,
            "obfuscate-source", sourceCopy.path,
            "--profile", "ac7-prof-A",
            "--out", outA2.path,
            "--seed", "ac7-seed-alpha-reused",
            "--fixed-mapping"
        ])
        XCTAssertEqual(resA2.exitCode, 0, resA2.stderr)

        let mappingsA2 = try db.listSymbolMappings(profileId: "ac7-prof-A", includeExcluded: false)
            .filter { $0.originalName != $0.obfuscatedName }
        let mapDictA2 = Dictionary(uniqueKeysWithValues: mappingsA2.map { ("\($0.language.rawValue):\($0.symbolKind.rawValue):\($0.originalName)", $0.obfuscatedName) })
        XCTAssertEqual(mapDictA1, mapDictA2)

        // 3. Profile B with distinct randomSeed -> 0 business symbol overlap & high DiffScore between outputs
        let resB = try runCLI([
            "--db", dbPath,
            "obfuscate-source", sourceCopy.path,
            "--profile", "ac7-prof-B",
            "--out", outB.path,
            "--seed", "ac7-seed-beta-isolated",
            "--new-mapping"
        ])
        XCTAssertEqual(resB.exitCode, 0, resB.stderr)

        let mappingsB = try db.listSymbolMappings(profileId: "ac7-prof-B", includeExcluded: false)
            .filter { $0.originalName != $0.obfuscatedName }
        XCTAssertFalse(mappingsB.isEmpty)

        let obfSetA = Set(mappingsA1.map(\.obfuscatedName))
        let obfSetB = Set(mappingsB.map(\.obfuscatedName))
        XCTAssertTrue(obfSetA.isDisjoint(with: obfSetB), "Variant A and B overlapped on: \(obfSetA.intersection(obfSetB))")

        let (diffBetweenVariants, _) = try await AuditEngine().compare(baseline: outA1, target: outB)
        XCTAssertGreaterThan(diffBetweenVariants.symbolDiffScore, 0.5)
        XCTAssertGreaterThan(diffBetweenVariants.overallDiffScore, 25.0)

        // 4. In-place obfuscation + rollback --snapshot <id> -> 100% per-file SHA-256 parity (including removing added files)
        let inplaceRes = try runCLI([
            "--db", dbPath,
            "obfuscate-source", sourceCopy.path,
            "--profile", "ac7-prof-inplace",
            "--inplace",
            "--seed", "ac7-inplace-seed"
        ])
        XCTAssertEqual(inplaceRes.exitCode, 0, inplaceRes.stderr)
        let inplaceJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(inplaceRes.stdout.utf8)) as? [String: Any])
        let snapshotId = try XCTUnwrap(inplaceJSON["snapshotId"] as? String)
        XCTAssertFalse(snapshotId.isEmpty)

        let mutatedHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertNotEqual(mutatedHashes, origHashes)
        XCTAssertGreaterThan(mutatedHashes.count, origHashes.count, "In-place obfuscation should have added helper/Anti-DCE files")

        let rollbackRes = try runCLI([
            "--db", dbPath,
            "rollback",
            "--snapshot", snapshotId
        ])
        XCTAssertEqual(rollbackRes.exitCode, 0, rollbackRes.stderr)
        let rollbackJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(rollbackRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(rollbackJSON["restored"] as? Bool, true)

        let restoredHashes = try SnapshotManager.computeDirectoryFileHashes(in: sourceCopy)
        XCTAssertEqual(restoredHashes, origHashes, "Rollback must restore 100% per-file SHA-256 parity and delete added files")
    }

    // MARK: - AC-8: Crash Symbolication & Native arm64 .app Verification

    func testAC8_CrashSymbolicationAndNativeArm64App() throws {
        let tmp = try makeTempDir(prefix: "AC8")
        let dbPath = tmp.appendingPathComponent("ac8.sqlite3").path
        let db = try ProfileDatabase(path: dbPath)

        let (_, profile) = try db.ensureProjectAndProfile(
            profileId: "ac8-sym-prof",
            projectPath: tmp.path,
            projectKind: .iosNative,
            channel: .source,
            seed: "ac8-sym-seed"
        )
        try db.upsertSymbolMappings([
            SymbolMappingEntry(
                profileId: profile.id,
                language: .objc,
                symbolKind: .class,
                originalName: "OrchardCatalog",
                obfuscatedName: "MeadowRegistry",
                sourceFile: "main.m",
                sourceLine: 7
            ),
            SymbolMappingEntry(
                profileId: profile.id,
                language: .objc,
                symbolKind: .method,
                originalName: "countOrchardPebbles:",
                obfuscatedName: "countGardensPebbles:",
                sourceFile: "main.m",
                sourceLine: 8
            ),
            SymbolMappingEntry(
                profileId: profile.id,
                language: .swift,
                symbolKind: .class,
                originalName: "OrchardLedger",
                obfuscatedName: "MeadowWatcher",
                sourceFile: "OrchardLedger.swift",
                sourceLine: 2
            ),
            SymbolMappingEntry(
                profileId: profile.id,
                language: .swift,
                symbolKind: .method,
                originalName: "tallyOrchard(_:)",
                obfuscatedName: "auditHarvest(_:)",
                sourceFile: "OrchardLedger.swift",
                sourceLine: 3
            )
        ])

        // 1. Simulated .crash log via obf-workbench symbolicate
        let crashURL = tmp.appendingPathComponent("simulated.crash")
        try """
        Incident Identifier: 22222222-3333-4444-5555-666666666666
        Process:             OrchardProbe [5678]
        Code Type:           ARM-64 (Native)

        Thread 0 Crashed:
        0   OrchardProbe                   0x0000000100004120 -[MeadowRegistry countGardensPebbles:] + 28
        1   OrchardProbe                   0x0000000100004890 MeadowWatcher.auditHarvest(_:) + 16

        Binary Images:
        0x100000000 - 0x10000ffff OrchardProbe arm64 <AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE> /var/containers/OrchardProbe.app/OrchardProbe
        """.write(to: crashURL, atomically: true, encoding: .utf8)

        let crashOutURL = tmp.appendingPathComponent("crash_symbolicated.json")
        let crashCLI = try runCLI([
            "--db", dbPath,
            "symbolicate", crashURL.path,
            "--profile", profile.id,
            "--out", crashOutURL.path
        ])
        XCTAssertEqual(crashCLI.exitCode, 0, crashCLI.stderr)
        let crashSym = try JSONDecoder().decode(SymbolicationResult.self, from: Data(contentsOf: crashOutURL))
        XCTAssertEqual(crashSym.frames.count, 2)
        XCTAssertEqual(crashSym.frames[0].restoredSymbol, "-[OrchardCatalog countOrchardPebbles:]")
        XCTAssertEqual(crashSym.frames[1].restoredSymbol, "OrchardLedger.tallyOrchard(_:)")
        XCTAssertTrue(crashSym.restoredText.contains("OrchardCatalog"))
        XCTAssertTrue(crashSym.restoredText.contains("countOrchardPebbles:"))
        XCTAssertTrue(crashSym.restoredText.contains("OrchardLedger"))

        // 2. Simulated .ips (Apple JSON v2) log via obf-workbench symbolicate
        let ipsURL = tmp.appendingPathComponent("simulated.ips")
        let ipsHeader = #"{"app_name":"OrchardProbe","bug_type":"309","timestamp":"2026-12-11 13:00:00.00 +0000"}"#
        let ipsBody = """
        {
          "procName": "OrchardProbe",
          "usedImages": [
            { "name": "OrchardProbe", "base": 4294967296, "arch": "arm64", "uuid": "99999999-AAAA-BBBB-CCCC-DDDDDDDDDDDD" }
          ],
          "threads": [
            {
              "triggered": true,
              "frames": [
                { "imageIndex": 0, "imageOffset": 16672, "symbol": "-[MeadowRegistry countGardensPebbles:]", "symbolLocation": 28 },
                { "imageIndex": 0, "imageOffset": 18576, "symbol": "MeadowWatcher.auditHarvest(_:)", "symbolLocation": 16 }
              ]
            }
          ]
        }
        """
        try (ipsHeader + "\n" + ipsBody).write(to: ipsURL, atomically: true, encoding: .utf8)

        let ipsOutURL = tmp.appendingPathComponent("ips_symbolicated.json")
        let ipsCLI = try runCLI([
            "--db", dbPath,
            "symbolicate", ipsURL.path,
            "--profile", profile.id,
            "--out", ipsOutURL.path
        ])
        XCTAssertEqual(ipsCLI.exitCode, 0, ipsCLI.stderr)
        let ipsSym = try JSONDecoder().decode(SymbolicationResult.self, from: Data(contentsOf: ipsOutURL))
        XCTAssertEqual(ipsSym.frames.count, 2)
        XCTAssertEqual(ipsSym.frames[0].restoredSymbol, "-[OrchardCatalog countOrchardPebbles:]")
        XCTAssertEqual(ipsSym.frames[1].restoredSymbol, "OrchardLedger.tallyOrchard(_:)")
        XCTAssertTrue(ipsSym.restoredText.contains("OrchardLedger"))

        // 3. Real .dSYM + /usr/bin/atos verification via obf-workbench symbolicate --dsym
        let dsymDir = tmp.appendingPathComponent("AtosCheck", isDirectory: true)
        try FileManager.default.createDirectory(at: dsymDir, withIntermediateDirectories: true)
        let swiftSrcURL = dsymDir.appendingPathComponent("MeadowWatcher.swift")
        let mainSrcURL = dsymDir.appendingPathComponent("main.swift")
        try """
        import Foundation
        public final class MeadowWatcher {
            @inline(never) public func auditHarvest(_ fruit: String) -> String { "ledger:" + fruit }
        }
        """.write(to: swiftSrcURL, atomically: true, encoding: .utf8)
        try """
        @main
        struct AppEntry {
            static func main() {
                print(MeadowWatcher().auditHarvest("apple"))
            }
        }
        """.write(to: mainSrcURL, atomically: true, encoding: .utf8)

        let compileObj = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/swiftc"),
            arguments: ["-g", "-parse-as-library", "-c", swiftSrcURL.path, mainSrcURL.path, "-module-name", "AtosProbe"],
            workingDirectory: dsymDir
        )
        XCTAssertEqual(compileObj.exitCode, 0, compileObj.stderr)

        let binURL = dsymDir.appendingPathComponent("AtosProbe")
        let linkRes = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/swiftc"),
            arguments: ["-g", "-o", binURL.path, dsymDir.appendingPathComponent("MeadowWatcher.o").path, dsymDir.appendingPathComponent("main.o").path]
        )
        XCTAssertEqual(linkRes.exitCode, 0, linkRes.stderr)

        let dsymBundleURL = dsymDir.appendingPathComponent("AtosProbe.dSYM")
        let dsymRes = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/dsymutil"),
            arguments: [binURL.path, "-o", dsymBundleURL.path]
        )
        XCTAssertEqual(dsymRes.exitCode, 0, dsymRes.stderr)

        let machO = try MachOInspector.inspect(at: binURL)
        let arch = try XCTUnwrap(machO.primaryArchitecture)
        let textSec = try XCTUnwrap(arch.sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__text" }))
        let baseVM = textSec.vmAddress - UInt64(textSec.fileOffset)
        let addrs = arch.functionStarts.isEmpty ? [textSec.vmAddress] : arch.functionStarts
        let frameLines = addrs.enumerated().map { idx, addr in
            "\(idx)   AtosProbe                      \(String(format: "0x%llx", addr)) \(String(format: "0x%llx", addr)) + 0"
        }.joined(separator: "\n")

        let atosCrashURL = dsymDir.appendingPathComponent("atos.crash")
        try """
        Process:             AtosProbe [888]
        Code Type:           ARM-64 (Native)

        Thread 0 Crashed:
        \(frameLines)

        Binary Images:
        \(String(format: "0x%llx", baseVM)) - \(String(format: "0x%llx", baseVM + 0x10000)) AtosProbe arm64 <\(arch.uuid ?? "00000000-0000-0000-0000-000000000000")> \(binURL.path)
        """.write(to: atosCrashURL, atomically: true, encoding: .utf8)

        let atosOutURL = dsymDir.appendingPathComponent("atos_symbolicated.json")
        let atosCLI = try runCLI([
            "--db", dbPath,
            "symbolicate", atosCrashURL.path,
            "--profile", profile.id,
            "--dsym", dsymBundleURL.path,
            "--out", atosOutURL.path
        ])
        XCTAssertEqual(atosCLI.exitCode, 0, atosCLI.stderr)
        let atosSym = try JSONDecoder().decode(SymbolicationResult.self, from: Data(contentsOf: atosOutURL))
        XCTAssertTrue(
            atosSym.frames.contains(where: { ($0.restoredSymbol ?? "").contains("OrchardLedger") }),
            "Expected atos + SQLite mapping to restore OrchardLedger, got: \(atosSym.frames.compactMap(\.restoredSymbol))"
        )

        // A standalone swift test must not wait for the parent SwiftPM build lock.
        let repoRoot = repoRootURL()
        let requestedBuildRoot = ProcessInfo.processInfo.environment["OBF_BUILD_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? repoRoot.appendingPathComponent("build")
        let buildRoot: URL
        if FileManager.default.fileExists(atPath: requestedBuildRoot.appendingPathComponent("ObfuscatorWorkbench.app").path) {
            buildRoot = requestedBuildRoot
        } else {
            buildRoot = tmp.appendingPathComponent("standalone-build")
            let result = try runProcess(
                executableURL: URL(fileURLWithPath: "/bin/bash"),
                arguments: [repoRoot.appendingPathComponent("Scripts/build_app.sh").path],
                workingDirectory: repoRoot,
                environment: ["OBF_SWIFT_SCRATCH": tmp.appendingPathComponent("swiftpm").path,
                              "OBF_BUILD_ROOT": buildRoot.path]
            )
            guard result.exitCode == 0 else { return XCTFail("App build failed\n\(result.stderr)\n\(result.stdout)") }
        }
        let appBundleURL = buildRoot.appendingPathComponent("ObfuscatorWorkbench.app", isDirectory: true)
        let appExecutableURL = appBundleURL.appendingPathComponent("Contents/MacOS/ObfuscatorWorkbenchApp")
        guard FileManager.default.isExecutableFile(atPath: appExecutableURL.path) else {
            return XCTFail("Run bash Scripts/build_app.sh before running the packaged app tests.")
        }
        let binary = try Data(contentsOf: appExecutableURL, options: .mappedIfSafe)
        for path in [repoRoot.path, FileManager.default.homeDirectoryForCurrentUser.path] {
            XCTAssertNil(binary.range(of: Data((path + "/").utf8)), "The executable contains a local path")
        }
        for name in ["LICENSE", "THIRD_PARTY_NOTICES.md"] {
            let packaged = appBundleURL.appendingPathComponent("Contents/Resources/" + name)
            XCTAssertEqual(try Data(contentsOf: packaged), try Data(contentsOf: repoRoot.appendingPathComponent(name)))
        }

        // lipo -archs == arm64
        let lipoRes = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/lipo"),
            arguments: ["-archs", appExecutableURL.path]
        )
        XCTAssertEqual(lipoRes.exitCode, 0, lipoRes.stderr)
        XCTAssertEqual(lipoRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "arm64")

        // Info.plist validation
        let infoPlistURL = appBundleURL.appendingPathComponent("Contents/Info.plist")
        let plistData = try Data(contentsOf: infoPlistURL)
        let plistDict = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(plistDict["CFBundleExecutable"] as? String, "ObfuscatorWorkbenchApp")
        XCTAssertEqual(plistDict["CFBundleIdentifier"] as? String, "com.obfuscator.workbench")
        XCTAssertEqual(plistDict["CFBundlePackageType"] as? String, "APPL")
        XCTAssertEqual(plistDict["LSMinimumSystemVersion"] as? String, "14.0")
        XCTAssertEqual(plistDict["NSPrincipalClass"] as? String, "NSApplication")
        let locales = try XCTUnwrap(plistDict["CFBundleLocalizations"] as? [String])
        XCTAssertEqual(Set(locales), Set(AppLanguage.allCases.map(\.rawValue)))
        let resources = appBundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        for language in AppLanguage.allCases {
            let lproj = resources.appendingPathComponent(language.rawValue + ".lproj")
            for (file, key) in [("InfoPlist.strings", "CFBundleDisplayName"), ("Localizable.strings", "app.title")] {
                let data = try Data(contentsOf: lproj.appendingPathComponent(file))
                let strings = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
                XCTAssertEqual(strings?[key], L10n.tr("app.title", language), "\(language.rawValue)/\(file)")
            }
        }

        // Bundled Resources/
        let bundledResources = appBundleURL.appendingPathComponent("Contents/Resources/Resources", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundledResources.appendingPathComponent("DefaultVocabulary/nouns.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundledResources.appendingPathComponent("SystemSymbolLists/apple_objc_classes.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundledResources.appendingPathComponent("ReportTemplates/audit_report_template.html").path))
        // Check the shipped app directly. ResourceLocator can fall back to the
        // checkout when run on a developer Mac and hide a packaging error.
        for name in ["index.browser.js", "LICENSE.txt", "THIRD_PARTY_NOTICES.txt"] {
            let path = "ThirdParty/JavaScriptObfuscator/" + name
            let packaged = try Data(contentsOf: bundledResources.appendingPathComponent(path))
            let source = try Data(contentsOf: repoRoot.appendingPathComponent("Resources/" + path))
            XCTAssertFalse(packaged.isEmpty, path)
            XCTAssertEqual(SHA256.hash(data: packaged), SHA256.hash(data: source), path)
        }

        // codesign --verify --deep --strict == 0 and no quarantine xattr
        let codesignRes = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/codesign"),
            arguments: ["--verify", "--deep", "--strict", appBundleURL.path]
        )
        XCTAssertEqual(codesignRes.exitCode, 0, "App codesign verify failed: \(codesignRes.stderr)")

        let xattrCheck = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-p", "com.apple.quarantine", appBundleURL.path]
        )
        XCTAssertNotEqual(xattrCheck.exitCode, 0, "Bundled .app should not carry com.apple.quarantine")

        // Brief launch check without leaving a GUI process hanging
        let appProc = Process()
        appProc.executableURL = appExecutableURL
        let appOutPipe = Pipe()
        let appErrPipe = Pipe()
        appProc.standardOutput = appOutPipe
        appProc.standardError = appErrPipe
        try appProc.run()
        Thread.sleep(forTimeInterval: 1.0)
        let stillAlive = appProc.isRunning
        if stillAlive {
            appProc.terminate()
        }
        appProc.waitUntilExit()
        XCTAssertTrue(stillAlive, "ObfuscatorWorkbenchApp exited prematurely with status \(appProc.terminationStatus)")
    }
}
