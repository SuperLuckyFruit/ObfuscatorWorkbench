import FixtureSupport
import CryptoKit
import Foundation
import XCTest
@testable import BinaryIPAPipeline
import LanguageEngines
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels

final class BinaryIPAPipelineCoordinatorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BinaryIPAPipelineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testFullIPAPipelineWithCgBIPNGJSObfuscationAndCodesign() throws {
        let inputCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: inputCopy)

        // Extract original pebble.png for pixel-level comparison
        let origExtract = tempDir.appendingPathComponent("orig-extract", isDirectory: true)
        let origCtx = try IPAPackageHelper.unpackIPA(at: inputCopy, to: origExtract)
        let origPNGURL = origCtx.appBundleURL.appendingPathComponent("pebble.png")
        let origPNGData = try Data(contentsOf: origPNGURL)
        let origPNGSHA = SHA256.hash(data: origPNGData)
        let origRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: origPNGData))

        let db = try ProfileDatabase.inMemory()
        let coordinator = BinaryIPAPipelineCoordinator(database: db)

        let outputIPA = tempDir.appendingPathComponent("OrchardObfuscated.ipa")
        let options = BinaryIPAPipelineOptions(
            profileId: "ipa-ac6-profile",
            codesignIdentity: "-",
            seed: "ac6-seed-42",
            symbolMappings: [
                "OrchardCatalog": "MeadowRegistry",
                "countOrchardPebbles:": "countGardensPebbles:",
                "OrchardLedger": "MeadowWatcher"
            ],
            autoGenerateEqualLengthMappings: true,
            patchMachO: true,
            stripDWARF: false,
            syncNIBs: true,
            syncPlists: true,
            syncJSONAndText: true,
            obfuscateJS: true,
            mutateImages: true,
            imageMutationMode: .containerMetadata
        )

        let result = try coordinator.run(inputIPA: inputCopy, outputIPA: outputIPA, options: options)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputIPA.path))
        XCTAssertTrue(result.codesignApplied)
        XCTAssertEqual(result.codesignIdentity, "-")
        XCTAssertEqual(result.appliedSymbolMappings["OrchardCatalog"], "MeadowRegistry")
        XCTAssertEqual(result.appliedSymbolMappings["countOrchardPebbles:"], "countGardensPebbles:")
        XCTAssertEqual(result.appliedSymbolMappings["OrchardLedger"], "MeadowWatcher")
        XCTAssertGreaterThan(result.machOPatchesCount, 0)
        XCTAssertTrue(result.obfuscatedJSFiles.contains("probe.js"))
        XCTAssertTrue(result.mutatedImageFiles.contains("pebble.png"))
        XCTAssertTrue(result.patchedTextFiles.contains("references.json"))

        // Unpack output IPA and verify all artifacts
        let outExtract = tempDir.appendingPathComponent("out-extract", isDirectory: true)
        let outCtx = try IPAPackageHelper.unpackIPA(at: outputIPA, to: outExtract)

        // 1. Mach-O checks
        let outMachO = try MachOInspector.inspect(at: outCtx.executableURL)
        XCTAssertTrue(outMachO.hasCodeSignature)
        XCTAssertTrue(outMachO.allObjCClasses.contains("MeadowRegistry"))
        XCTAssertFalse(outMachO.allObjCClasses.contains("OrchardCatalog"))
        XCTAssertTrue(outMachO.allObjCSelectors.contains("countGardensPebbles:"))
        XCTAssertFalse(outMachO.allObjCSelectors.contains("countOrchardPebbles:"))
        XCTAssertTrue(outMachO.allSwiftTypeNames.contains("MeadowWatcher"))
        XCTAssertFalse(outMachO.allSwiftTypeNames.contains("OrchardLedger"))

        // 2. PNG CgBI tEXt + CRC32 + ImageIO bit-for-bit pixel match
        let outPNGData = try Data(contentsOf: outCtx.appBundleURL.appendingPathComponent("pebble.png"))
        XCTAssertNotEqual(origPNGSHA, SHA256.hash(data: outPNGData))
        let pngChunks = parsePNGChunks(outPNGData)
        XCTAssertEqual(pngChunks.first?.type, "CgBI")
        XCTAssertEqual(pngChunks.last?.type, "IEND")
        let textChunk = try XCTUnwrap(pngChunks.first(where: { $0.type == "tEXt" }))
        var crcPayload = Data("tEXt".utf8)
        crcPayload.append(textChunk.payload)
        XCTAssertEqual(textChunk.crc, ImageMutator.ieeeCRC32([UInt8](crcPayload)))

        let outRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: outPNGData))
        XCTAssertEqual(origRGBA.width, outRGBA.width)
        XCTAssertEqual(origRGBA.height, outRGBA.height)
        XCTAssertEqual(origRGBA.pixels, outRGBA.pixels)

        // 3. probe.js obfuscated and outputs pebbles:7 under JavaScriptCore
        let outJS = try String(contentsOf: outCtx.appBundleURL.appendingPathComponent("probe.js"), encoding: .utf8)
        XCTAssertFalse(outJS.contains("// ObjC selector"))
        XCTAssertFalse(outJS.contains("countOrchardPebbles:"))
        let jsValidation = PureSwiftJSObfuscator().validateSyncWithJavaScriptCore(outJS)
        XCTAssertTrue(jsValidation.succeeded, jsValidation.errorMessage ?? "JS validation failed")
        XCTAssertEqual(jsValidation.consoleOutputs, ["pebbles:7"])

        // 4. references.json synchronized cleanly
        let outRefJSON = try Data(contentsOf: outCtx.appBundleURL.appendingPathComponent("references.json"))
        let jsonDict = try XCTUnwrap(JSONSerialization.jsonObject(with: outRefJSON) as? [String: Any])
        XCTAssertEqual(jsonDict["objcClass"] as? String, "MeadowRegistry")
        XCTAssertEqual(jsonDict["selector"] as? String, "countGardensPebbles:")
        XCTAssertEqual(jsonDict["negative"] as? String, "CONTROL_Original")

        // 5. codesign --verify --deep --strict exit 0
        XCTAssertTrue(try IPAPackageHelper.verifyCodesign(appBundleURL: outCtx.appBundleURL))

        // 6. ProfileDatabase persistence check
        let persistedMappings = try db.listSymbolMappings(profileId: "ipa-ac6-profile")
        XCTAssertTrue(persistedMappings.contains(where: { $0.originalName == "OrchardCatalog" && $0.obfuscatedName == "MeadowRegistry" }))
        XCTAssertTrue(persistedMappings.contains(where: { $0.originalName == "countOrchardPebbles:" && $0.obfuscatedName == "countGardensPebbles:" }))
    }

    func testPipelineRejectsEqualLengthViolation() throws {
        let inputCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: inputCopy)

        let outputIPA = tempDir.appendingPathComponent("ShouldNotExist.ipa")
        let coordinator = BinaryIPAPipelineCoordinator()
        let options = BinaryIPAPipelineOptions(
            symbolMappings: ["OrchardCatalog": "BadLen"]
        )

        XCTAssertThrowsError(try coordinator.run(inputIPA: inputCopy, outputIPA: outputIPA, options: options)) { error in
            XCTAssertEqual(error as? WorkbenchError, .equalLengthViolation(original: "OrchardCatalog", mapped: "BadLen"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputIPA.path))
    }

    func testInspectIPAReturnsScanResult() throws {
        let inputCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: inputCopy)

        let scan = try BinaryIPAPipelineCoordinator().inspectIPA(at: inputCopy)
        XCTAssertEqual(scan.channel, .ipa)
        XCTAssertEqual(scan.projectKind, .ipaOnly)
        XCTAssertTrue(scan.symbols.contains(where: { $0.originalName == "OrchardCatalog" }))
        XCTAssertTrue(scan.symbols.contains(where: { $0.originalName == "countOrchardPebbles:" }))
        XCTAssertTrue(scan.resources.contains(where: { $0.relativePath == "pebble.png" && $0.kind == .image }))
        XCTAssertTrue(scan.resources.contains(where: { $0.relativePath == "probe.js" && $0.kind == .js }))
    }

    func testAutoreleaseAndUIApplicationDelegateSelectorsAreProtectedFromScanAndPatching() throws {
        let inputCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: inputCopy)

        let protectedSelectors: [String] = [
            "autorelease",
            "retain",
            "release",
            "dealloc",
            "applicationProtectedDataDidBecomeAvailable:",
            "applicationProtectedDataWillBecomeUnavailable:",
            "applicationShouldAutomaticallyLocalizeKeyCommands:",
            "applicationShouldRequestHealthAuthorization:",
            "applicationSignificantTimeChange:",
            "application:configurationForConnectingSceneSession:options:",
            "application:didDiscardSceneSessions:",
            "application:didFinishLaunchingWithOptions:",
            "applicationWillEnterForeground:",
            "applicationDidBecomeActive:",
            "window",
            "setWindow:"
        ]

        let coordinator = BinaryIPAPipelineCoordinator()
        let scan = try coordinator.inspectIPA(at: inputCopy)
        let scannedNames = Set(scan.symbols.map(\.originalName))

        for sel in protectedSelectors {
            XCTAssertFalse(scannedNames.contains(sel), "Protected selector '\(sel)' must not appear as an obfuscation candidate in inspectIPA")
        }
        XCTAssertFalse(scannedNames.contains(where: { $0.hasPrefix("application") }), "UIApplicationDelegate selector leaked into scan candidates")

        // Also run full auto-generated IPA obfuscation and verify none of these selectors are mapped or patched
        let outputIPA = tempDir.appendingPathComponent("OrchardProtected.ipa")
        let result = try coordinator.run(
            inputIPA: inputCopy,
            outputIPA: outputIPA,
            options: BinaryIPAPipelineOptions(
                seed: "protected-sel-regression",
                autoGenerateEqualLengthMappings: true
            )
        )

        for sel in protectedSelectors {
            XCTAssertNil(result.appliedSymbolMappings[sel], "Protected selector '\(sel)' must never be mapped")
        }
        XCTAssertFalse(result.appliedSymbolMappings.keys.contains(where: { $0.hasPrefix("application") }))

        // Business symbols must still be mapped & patched
        XCTAssertNotNil(result.appliedSymbolMappings["OrchardCatalog"])
        XCTAssertNotNil(result.appliedSymbolMappings["countOrchardPebbles:"])
        XCTAssertNotNil(result.appliedSymbolMappings["pebbleLabel"])
        XCTAssertNotNil(result.appliedSymbolMappings["setPebbleLabel:"])

        let outExtract = tempDir.appendingPathComponent("out-protected-extract", isDirectory: true)
        let outCtx = try IPAPackageHelper.unpackIPA(at: outputIPA, to: outExtract)
        let outMachO = try MachOInspector.inspect(at: outCtx.executableURL)
        let outSelectors = Set(outMachO.allObjCSelectors)

        for sel in protectedSelectors {
            XCTAssertTrue(outSelectors.contains(sel), "Protected selector '\(sel)' must remain intact in __TEXT,__objc_methname")
        }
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

    func testIPAPipelineOnProgressEmitsStagesWithSkippedOptionalStagesAndFullCompletion() throws {
        let inputCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: inputCopy)

        let db = try ProfileDatabase.inMemory()
        let coordinator = BinaryIPAPipelineCoordinator(database: db)

        // 1. Full enabled pipeline
        let fullOutput = tempDir.appendingPathComponent("OrchardFullProgress.ipa")
        let fullCollector = LockedProgressCollector()
        _ = try coordinator.run(
            inputIPA: inputCopy,
            outputIPA: fullOutput,
            options: BinaryIPAPipelineOptions(
                profileId: "ipa-progress-full",
                codesignIdentity: "-",
                seed: "ipa-progress-full-seed",
                autoGenerateEqualLengthMappings: true,
                patchMachO: true,
                syncNIBs: true,
                syncPlists: true,
                syncJSONAndText: true,
                obfuscateJS: true,
                mutateImages: true
            )
        ) { event in
            fullCollector.append(event)
        }

        let capturedFull = fullCollector.snapshot()
        let expectedStages = ["ipa.unpack", "ipa.mapping", "ipa.macho", "ipa.resources", "ipa.codesign"]
        XCTAssertTrue(capturedFull.allSatisfy { $0.pipeline == .ipaObfuscation })
        for stageId in expectedStages {
            XCTAssertTrue(
                capturedFull.contains(where: { $0.stageId == stageId && $0.status == .completed }),
                "Expected completed event for stage \(stageId)"
            )
        }

        var fullState = ExecutionPipelineState.initial(for: .ipaObfuscation)
        for event in capturedFull {
            fullState.apply(event)
        }
        XCTAssertTrue(fullState.stages.allSatisfy { $0.status == .completed })
        XCTAssertEqual(fullState.telemetry.overallProgress, 1.0, accuracy: 1e-9)
        XCTAssertFalse(fullState.telemetry.isRunning)
        XCTAssertEqual(fullState.telemetry.succeeded, true)
        XCTAssertGreaterThan(fullState.telemetry.filesProcessed, 0)
        XCTAssertGreaterThan(fullState.telemetry.symbolsProcessed, 0)
        XCTAssertGreaterThan(fullState.telemetry.resourcesProcessed, 0)
        XCTAssertGreaterThan(fullState.telemetry.artifactsProduced, 0)

        // 2. Optional stages disabled -> .skipped emitted for ipa.macho, ipa.resources, ipa.codesign
        let skippedOutput = tempDir.appendingPathComponent("OrchardSkippedProgress.ipa")
        let skipCollector = LockedProgressCollector()
        _ = try coordinator.run(
            inputIPA: inputCopy,
            outputIPA: skippedOutput,
            options: BinaryIPAPipelineOptions(
                profileId: nil,
                codesignIdentity: nil,
                seed: "ipa-progress-skip-seed",
                symbolMappings: [:],
                autoGenerateEqualLengthMappings: false,
                patchMachO: false,
                stripDWARF: false,
                syncNIBs: false,
                syncPlists: false,
                syncJSONAndText: false,
                obfuscateJS: false,
                mutateImages: false
            )
        ) { event in
            skipCollector.append(event)
        }

        let capturedSkipped = skipCollector.snapshot()
        XCTAssertTrue(capturedSkipped.contains(where: { $0.stageId == "ipa.unpack" && $0.status == .completed }))
        XCTAssertTrue(capturedSkipped.contains(where: { $0.stageId == "ipa.mapping" && $0.status == .completed }))
        XCTAssertTrue(capturedSkipped.contains(where: { $0.stageId == "ipa.macho" && $0.status == .skipped }))
        XCTAssertTrue(capturedSkipped.contains(where: { $0.stageId == "ipa.resources" && $0.status == .skipped }))
        XCTAssertTrue(capturedSkipped.contains(where: { $0.stageId == "ipa.codesign" && $0.status == .skipped }))

        var skippedState = ExecutionPipelineState.initial(for: .ipaObfuscation)
        for event in capturedSkipped {
            skippedState.apply(event)
        }
        XCTAssertEqual(skippedState.stages[0].status, .completed)
        XCTAssertEqual(skippedState.stages[1].status, .completed)
        XCTAssertEqual(skippedState.stages[2].status, .skipped)
        XCTAssertEqual(skippedState.stages[3].status, .skipped)
        XCTAssertEqual(skippedState.stages[4].status, .skipped)
        XCTAssertEqual(skippedState.telemetry.overallProgress, 1.0, accuracy: 1e-9)
        XCTAssertFalse(skippedState.telemetry.isRunning)
        XCTAssertEqual(skippedState.telemetry.succeeded, true)

        // 3. Failure path emits .failed on ipa.unpack
        let failOutput = tempDir.appendingPathComponent("OrchardFailProgress.ipa")
        let failCollector = LockedProgressCollector()
        XCTAssertThrowsError(
            try coordinator.run(
                inputIPA: inputCopy,
                outputIPA: failOutput,
                options: BinaryIPAPipelineOptions(symbolMappings: ["OrchardCatalog": "BadLen"])
            ) { event in
                failCollector.append(event)
            }
        )
        let capturedFail = failCollector.snapshot()
        XCTAssertTrue(capturedFail.contains(where: { $0.stageId == "ipa.unpack" && $0.status == .failed && $0.logLevel == .error }))
        var failState = ExecutionPipelineState.initial(for: .ipaObfuscation)
        for event in capturedFail {
            failState.apply(event)
        }
        XCTAssertFalse(failState.telemetry.isRunning)
        XCTAssertEqual(failState.telemetry.succeeded, false)
    }

    func testCompiledNIBArchiveAndNSKeyedArchiverSynchronization() throws {
        // 1. Compile a real NIBArchive via /usr/bin/ibtool
        let xibURL = tempDir.appendingPathComponent("Sample.xib")
        let nibURL = tempDir.appendingPathComponent("Sample.nib")
        let xibContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.XIB" version="3.0" toolsVersion="21507" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES">
            <dependencies><plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="21507"/></dependencies>
            <objects>
                <placeholder placeholderIdentifier="IBFilesOwner" id="-1" userLabel="File's Owner" customClass="OrchardCatalog">
                    <connections><outlet property="pebbleLabel" destination="v1" id="o1"/></connections>
                </placeholder>
                <placeholder placeholderIdentifier="IBFirstResponder" id="-2" customClass="UIResponder"/>
                <view contentMode="scaleToFill" id="v1" customClass="OrchardCatalog"/>
            </objects>
        </document>
        """
        try xibContent.write(to: xibURL, atomically: true, encoding: .utf8)

        let ibtool = Process()
        ibtool.executableURL = URL(fileURLWithPath: "/usr/bin/ibtool")
        ibtool.arguments = ["--compile", nibURL.path, xibURL.path]
        try ibtool.run()
        ibtool.waitUntilExit()
        try XCTSkipUnless(ibtool.terminationStatus == 0 && FileManager.default.fileExists(atPath: nibURL.path), "ibtool compile unavailable")

        let beforeInspect = try CompiledNIBSynchronizer.inspect(at: nibURL)
        XCTAssertEqual(beforeInspect.format, .nibArchive)
        XCTAssertTrue(beforeInspect.classNames.contains("OrchardCatalog"))
        XCTAssertTrue(beforeInspect.outletNames.contains("pebbleLabel"))

        let changed = try CompiledNIBSynchronizer.synchronize(
            at: nibURL,
            symbolMappings: [
                "OrchardCatalog": "MeadowRegistry",
                "pebbleLabel": "stoneBadge"
            ]
        )
        XCTAssertTrue(changed)

        let afterInspect = try CompiledNIBSynchronizer.inspect(at: nibURL)
        XCTAssertEqual(afterInspect.format, .nibArchive)
        XCTAssertTrue(afterInspect.classNames.contains("MeadowRegistry"))
        XCTAssertFalse(afterInspect.classNames.contains("OrchardCatalog"))
        XCTAssertTrue(afterInspect.outletNames.contains("stoneBadge"))
        XCTAssertFalse(afterInspect.outletNames.contains("pebbleLabel"))

        // 2. Also test NSKeyedArchiver binary plist NIB
        let keyedNibURL = tempDir.appendingPathComponent("Keyed.nib")
        let keyedPlist: [String: Any] = [
            "$archiver": "NSKeyedArchiver",
            "$version": 100_000,
            "$top": ["root": 1],
            "$objects": [
                "$null",
                ["$classname": "OrchardCatalog", "UILabel": "pebbleLabel"]
            ]
        ]
        let keyedData = try PropertyListSerialization.data(fromPropertyList: keyedPlist, format: .binary, options: 0)
        try keyedData.write(to: keyedNibURL)

        let keyedChanged = try CompiledNIBSynchronizer.synchronize(
            at: keyedNibURL,
            symbolMappings: ["OrchardCatalog": "MeadowRegistry", "pebbleLabel": "stoneBadge"]
        )
        XCTAssertTrue(keyedChanged)
        let keyedInspect = try CompiledNIBSynchronizer.inspect(at: keyedNibURL)
        XCTAssertEqual(keyedInspect.format, .nsKeyedArchiver)
        XCTAssertTrue(keyedInspect.classNames.contains("MeadowRegistry"))
        XCTAssertTrue(keyedInspect.outletNames.contains("stoneBadge"))
    }

    private func parsePNGChunks(_ data: Data) -> [(type: String, payload: Data, crc: UInt32)] {
        let bytes = [UInt8](data)
        var chunks: [(String, Data, UInt32)] = []
        var offset = 8
        while offset + 12 <= bytes.count {
            let len = (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
            let type = String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? "????"
            let payload = Data(bytes[(offset + 8)..<(offset + 8 + len)])
            let crcOffset = offset + 8 + len
            let crc = (UInt32(bytes[crcOffset]) << 24) | (UInt32(bytes[crcOffset + 1]) << 16) | (UInt32(bytes[crcOffset + 2]) << 8) | UInt32(bytes[crcOffset + 3])
            chunks.append((type, payload, crc))
            offset += 12 + len
        }
        return chunks
    }
}
