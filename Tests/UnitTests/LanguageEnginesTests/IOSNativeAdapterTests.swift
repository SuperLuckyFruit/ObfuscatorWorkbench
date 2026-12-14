import FixtureSupport
import XCTest
import ProfileStore
import WorkbenchModels
@testable import LanguageEngines

final class LanguageEnginesTests_IOSNativeAdapter: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func copyFixture(from path: String) throws -> URL {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("IOSNativeTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: dest)
        tempDirs.append(dest)
        return dest
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IOSNativeSynth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    func testScanProbeSourceAndSwiftCompareFixtures() async throws {
        let workDir = try copyFixture(from: TestFixtures.swiftCompareURL.path)
        let coordinator = LanguageEngineCoordinator()
        XCTAssertEqual(coordinator.detectWorkspaceKind(in: workDir), .iosNative)

        let scanResult = try await coordinator.scan(in: workDir)
        let symbolsByName = Dictionary(grouping: scanResult.symbols, by: \.originalName)

        // @objc bridged symbols flagged
        let ledger = try XCTUnwrap(symbolsByName["OrchardLedger"]?.first)
        XCTAssertTrue(ledger.riskFlags.contains(.objcBridged))
        XCTAssertEqual(ledger.language, .swift)

        let tally = try XCTUnwrap(symbolsByName["tallyOrchard:"]?.first)
        XCTAssertTrue(tally.riskFlags.contains(.objcBridged))
        XCTAssertEqual(tally.language, .swift)

        // Pure Swift symbols scanned cleanly
        XCTAssertNotNil(symbolsByName["OrchardCrate"]?.first)
        XCTAssertNotNil(symbolsByName["pearCount"]?.first)
        XCTAssertNotNil(symbolsByName["displayTally()"]?.first)
        XCTAssertNotNil(symbolsByName["OrchardBin"]?.first)
        XCTAssertNotNil(symbolsByName["crate"]?.first)
        XCTAssertNotNil(symbolsByName["describeBin()"]?.first)

        // Objective-C symbols scanned cleanly while system symbols excluded
        XCTAssertNotNil(symbolsByName["OrchardCatalog"]?.first)
        XCTAssertNotNil(symbolsByName["pebbleLabel"]?.first)
        XCTAssertNotNil(symbolsByName["countOrchardPebbles:"]?.first)
        XCTAssertNotNil(symbolsByName["OrchardDelegate"]?.first)

        XCTAssertNil(symbolsByName["window"])
        XCTAssertNil(symbolsByName["application:didFinishLaunchingWithOptions:"])
        XCTAssertNil(symbolsByName["main"])
        XCTAssertNil(symbolsByName["initWithFrame:"])
    }

    func testTransformSwiftCompareSyncsObjCAndMemberwiseInitAndReferences() async throws {
        let workDir = try copyFixture(from: TestFixtures.swiftCompareURL.path)
        let coordinator = LanguageEngineCoordinator()
        let scanResult = try await coordinator.scan(in: workDir)

        let profile = ObfuscationProfile(
            id: "prof-swift-compare",
            projectId: "proj-1",
            name: "SwiftCompare",
            randomSeed: "swift-compare-seed-42"
        )
        let plan = try coordinator.buildTransformPlan(for: profile, scanResult: scanResult)
        let result = try await coordinator.applyTransform(plan: plan, in: workDir)

        XCTAssertTrue(result.transformedFiles.contains("OrchardLedger.swift"))
        XCTAssertTrue(result.transformedFiles.contains("main.m"))
        XCTAssertTrue(result.transformedFiles.contains("references.json"))
        XCTAssertTrue(result.transformedFiles.contains("probe.js"))

        let swiftContent = try String(contentsOf: workDir.appendingPathComponent("OrchardLedger.swift"), encoding: .utf8)
        let objcContent = try String(contentsOf: workDir.appendingPathComponent("main.m"), encoding: .utf8)
        let refJSON = try String(contentsOf: workDir.appendingPathComponent("references.json"), encoding: .utf8)

        // @objc(OrchardLedger) and class name synced
        let ledgerMap = try XCTUnwrap(plan.symbolMappings.first(where: { $0.originalName == "OrchardLedger" }))
        XCTAssertTrue(swiftContent.contains("@objc(\(ledgerMap.obfuscatedName))"))
        XCTAssertTrue(swiftContent.contains("class \(ledgerMap.obfuscatedName)"))
        XCTAssertFalse(swiftContent.contains("OrchardLedger"))

        // Memberwise init `OrchardCrate(pearCount: 3)` synced cleanly!
        let crateMap = try XCTUnwrap(plan.symbolMappings.first(where: { $0.originalName == "OrchardCrate" }))
        let pearMap = try XCTUnwrap(plan.symbolMappings.first(where: { $0.originalName == "pearCount" }))
        XCTAssertTrue(swiftContent.contains("\(crateMap.obfuscatedName)(\(pearMap.obfuscatedName): 3)"))
        XCTAssertFalse(swiftContent.contains("OrchardCrate"))
        XCTAssertFalse(swiftContent.contains("pearCount"))

        // ObjC class, property, multi-part selector renamed
        let catalogMap = try XCTUnwrap(plan.symbolMappings.first(where: { $0.originalName == "OrchardCatalog" }))
        let selMap = try XCTUnwrap(plan.symbolMappings.first(where: { $0.originalName == "countOrchardPebbles:" }))
        XCTAssertTrue(objcContent.contains(catalogMap.obfuscatedName))
        XCTAssertTrue(objcContent.contains(selMap.obfuscatedName.replacingOccurrences(of: ":", with: "")))
        XCTAssertFalse(objcContent.contains("OrchardCatalog"))
        XCTAssertFalse(objcContent.contains("countOrchardPebbles"))
        // System APIs preserved in ObjC
        XCTAssertTrue(objcContent.contains("application:(UIApplication *)application didFinishLaunchingWithOptions:"))
        XCTAssertTrue(objcContent.contains("initWithFrame:UIScreen.mainScreen.bounds"))

        // references.json updated while negative control untouched
        XCTAssertTrue(refJSON.contains(catalogMap.obfuscatedName))
        XCTAssertTrue(refJSON.contains("CONTROL_Original"))
        XCTAssertFalse(refJSON.contains("\"OrchardCatalog\""))

        // probe.js obfuscated and still evaluates to "pebbles:7" in JavaScriptCore
        let jsContent = try String(contentsOf: workDir.appendingPathComponent("probe.js"), encoding: .utf8)
        let validation = PureSwiftJSObfuscator().validateSyncWithJavaScriptCore(jsContent)
        XCTAssertTrue(validation.succeeded)
        XCTAssertEqual(validation.consoleOutputs, ["pebbles:7"])

        // Compile the transformed Swift file with swiftc to verify syntactic/semantic validity!
        if let sdk = LanguageEngineUtilities.resolveIPhoneOSSDKPath() {
            let swiftcCheck = try LanguageEngineUtilities.runProcess(
                executablePath: "/usr/bin/xcrun",
                arguments: [
                    "swiftc", "-typecheck",
                    "-target", "arm64-apple-ios15.0",
                    "-sdk", sdk,
                    workDir.appendingPathComponent("OrchardLedger.swift").path
                ]
            )
            XCTAssertEqual(swiftcCheck.exitCode, 0, "Transformed Swift failed typecheck: \(swiftcCheck.stderr)")
        }
    }

    func testCodableCodingKeysSynthesisAndRealJSONDecoding() async throws {
        let dir = try makeTempDir()
        let swiftFile = dir.appendingPathComponent("OrderModel.swift")
        let swiftSrc = """
        import Foundation

        struct LegacyOrder: Codable {
            let orderTitle: String
            var itemQuantity: Int
        }

        struct ExplicitKeyOrder: Codable {
            let customerAlias: String
            enum CodingKeys: String, CodingKey {
                case customerAlias = "customer_alias"
            }
        }
        """
        try swiftSrc.write(to: swiftFile, atomically: true, encoding: .utf8)

        let adapter = IOSNativeAdapter()
        let scanned = try await adapter.scanSymbols(in: dir, systemSymbols: .shared)

        let orderTitle = scanned.first(where: { $0.originalName == "orderTitle" })
        XCTAssertNotNil(orderTitle)
        XCTAssertTrue(orderTitle?.riskFlags.contains(.codableProperty) == true)

        let profile = ObfuscationProfile(id: "p-codable", projectId: "proj", name: "Codable", randomSeed: "codable-seed")
        let mappings = [
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .class, originalName: "LegacyOrder", obfuscatedName: "MeadowVoucher"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .property, originalName: "orderTitle", obfuscatedName: "voucherLabel"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .property, originalName: "itemQuantity", obfuscatedName: "parcelTotal"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .class, originalName: "ExplicitKeyOrder", obfuscatedName: "HarborReceipt"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .property, originalName: "customerAlias", obfuscatedName: "patronHandle")
        ]
        let plan = SourceTransformPlan(profile: profile, symbolMappings: mappings)
        let result = try await adapter.applyTransform(plan: plan, in: dir)

        XCTAssertTrue(result.codableTypesPatched.contains("LegacyOrder"))
        XCTAssertTrue(result.codableTypesPatched.contains("ExplicitKeyOrder"))

        let rewritten = try String(contentsOf: swiftFile, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("struct MeadowVoucher: Codable"))
        XCTAssertTrue(rewritten.contains("case voucherLabel = \"orderTitle\""))
        XCTAssertTrue(rewritten.contains("case parcelTotal = \"itemQuantity\""))
        XCTAssertTrue(rewritten.contains("case patronHandle = \"customer_alias\""))

        // Compile and run a real JSONDecoder harness against the transformed file on macOS!
        let harnessFile = dir.appendingPathComponent("main.swift")
        let harness = """
        import Foundation

        let legacyJSON = #"{"orderTitle":"Apples","itemQuantity":12}"#.data(using: .utf8)!
        let decoded1 = try JSONDecoder().decode(MeadowVoucher.self, from: legacyJSON)

        let explicitJSON = #"{"customer_alias":"OrchardVIP"}"#.data(using: .utf8)!
        let decoded2 = try JSONDecoder().decode(HarborReceipt.self, from: explicitJSON)

        print("\\(decoded1.voucherLabel):\\(decoded1.parcelTotal):\\(decoded2.patronHandle)")
        """
        try harness.write(to: harnessFile, atomically: true, encoding: .utf8)

        let binOut = dir.appendingPathComponent("codable_runner")
        let compileRes = try LanguageEngineUtilities.runProcess(
            executablePath: "/usr/bin/swiftc",
            arguments: [swiftFile.path, harnessFile.path, "-o", binOut.path]
        )
        XCTAssertEqual(compileRes.exitCode, 0, "Codable harness compile failed: \(compileRes.stderr)")

        let runRes = try LanguageEngineUtilities.runProcess(executablePath: binOut.path, arguments: [])
        XCTAssertEqual(runRes.exitCode, 0)
        XCTAssertEqual(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "Apples:12:OrchardVIP")
    }

    func testBridgingHeaderAndRiskFlagsDetection() async throws {
        let dir = try makeTempDir()
        try """
        #import "SharedHelper.h"
        """.write(to: dir.appendingPathComponent("App-Bridging-Header.h"), atomically: true, encoding: .utf8)

        try """
        #import <Foundation/Foundation.h>
        @interface SharedHelper : NSObject
        - (NSString *)computeTag;
        @end
        """.write(to: dir.appendingPathComponent("SharedHelper.h"), atomically: true, encoding: .utf8)

        try """
        #import "SharedHelper.h"
        @implementation SharedHelper
        + (void)load {}
        - (NSString *)computeTag {
            id cls = NSClassFromString(@"SharedHelper");
            return [cls description];
        }
        - (IBAction)handleTap:(id)sender {}
        @end
        """.write(to: dir.appendingPathComponent("SharedHelper.m"), atomically: true, encoding: .utf8)

        try """
        import Foundation
        final class BridgeConsumer {
            func run() -> String { SharedHelper().computeTag() }
        }
        """.write(to: dir.appendingPathComponent("Consumer.swift"), atomically: true, encoding: .utf8)

        let adapter = IOSNativeAdapter()
        let symbols = try await adapter.scanSymbols(in: dir, systemSymbols: .shared)

        let loadMethod = try XCTUnwrap(symbols.first(where: { $0.originalName == "load" }))
        XCTAssertTrue(loadMethod.riskFlags.contains(.plusLoadMethod))
        XCTAssertTrue(loadMethod.excluded)

        let sharedHelper = try XCTUnwrap(symbols.first(where: { $0.originalName == "SharedHelper" }))
        XCTAssertTrue(sharedHelper.riskFlags.contains(.objcBridged))

        let ibAction = try XCTUnwrap(symbols.first(where: { $0.originalName == "handleTap:" }))
        XCTAssertTrue(ibAction.riskFlags.contains(.ibOutletOrAction))

        // Apply rename to SharedHelper & computeTag and verify both ObjC and Swift consumer are synced
        let profile = ObfuscationProfile(id: "p-bridge", projectId: "proj", name: "Bridge", randomSeed: "bridge-seed")
        let mappings = [
            SymbolMappingEntry(profileId: profile.id, language: .objc, symbolKind: .class, originalName: "SharedHelper", obfuscatedName: "MeadowProxy", riskFlags: [.objcBridged], sourceFile: "SharedHelper.h"),
            SymbolMappingEntry(profileId: profile.id, language: .objc, symbolKind: .method, originalName: "computeTag", obfuscatedName: "resolveBadge", riskFlags: [.objcBridged], sourceFile: "SharedHelper.h")
        ]
        let result = try await adapter.applyTransform(plan: SourceTransformPlan(profile: profile, symbolMappings: mappings), in: dir)
        XCTAssertFalse(result.bridgedSymbolsSynced.isEmpty)

        let swiftConsumer = try String(contentsOf: dir.appendingPathComponent("Consumer.swift"), encoding: .utf8)
        let objcImpl = try String(contentsOf: dir.appendingPathComponent("SharedHelper.m"), encoding: .utf8)
        XCTAssertTrue(swiftConsumer.contains("MeadowProxy().resolveBadge()"))
        XCTAssertTrue(objcImpl.contains("@implementation MeadowProxy"))
        XCTAssertTrue(objcImpl.contains("- (NSString *)resolveBadge"))
    }

    func testObjCPreprocessorMacroRenamingAcrossIfdefIfElifUndef() async throws {
        let dir = try makeTempDir()
        let mFile = dir.appendingPathComponent("MacroProbe.m")
        let src = """
        #import <Foundation/Foundation.h>
        #define ORCHARD_FLAG 1
        #ifdef ORCHARD_FLAG
        static int orchardEnabled = ORCHARD_FLAG;
        #endif
        #ifndef ORCHARD_FLAG
        static int orchardDisabled = 1;
        #elif defined(ORCHARD_FLAG)
        static int orchardElif = 2;
        #endif
        #if defined(ORCHARD_FLAG)
        static NSString *const kTag = @"ORCHARD_FLAG";
        #endif
        #undef ORCHARD_FLAG
        """
        try src.write(to: mFile, atomically: true, encoding: .utf8)

        let adapter = IOSNativeAdapter()
        let scanned = try await adapter.scanSymbols(in: dir, systemSymbols: .shared)
        XCTAssertNotNil(scanned.first(where: { $0.kind == .macro && $0.originalName == "ORCHARD_FLAG" }))

        let profile = ObfuscationProfile(id: "p-macro", projectId: "proj", name: "Macro", randomSeed: "macro-seed")
        let mappings = [
            SymbolMappingEntry(profileId: profile.id, language: .cCpp, symbolKind: .macro, originalName: "ORCHARD_FLAG", obfuscatedName: "MEADOW_TOGGLE")
        ]
        _ = try await adapter.applyTransform(plan: SourceTransformPlan(profile: profile, symbolMappings: mappings), in: dir)

        let rewritten = try String(contentsOf: mFile, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("#define MEADOW_TOGGLE 1"))
        XCTAssertTrue(rewritten.contains("#ifdef MEADOW_TOGGLE"))
        XCTAssertTrue(rewritten.contains("#ifndef MEADOW_TOGGLE"))
        XCTAssertTrue(rewritten.contains("#elif defined(MEADOW_TOGGLE)"))
        XCTAssertTrue(rewritten.contains("#if defined(MEADOW_TOGGLE)"))
        XCTAssertTrue(rewritten.contains("#undef MEADOW_TOGGLE"))
        // String literal must stay untouched
        XCTAssertTrue(rewritten.contains("@\"ORCHARD_FLAG\""))
    }

    func testSwiftExternalParamLabelsAndPostCodableMemberwiseInit() async throws {
        let dir = try makeTempDir()
        let swiftFile = dir.appendingPathComponent("MixedCodableAndCrate.swift")
        let src = """
        import Foundation

        struct LegacyItem: Codable {
            let itemName: String
        }

        struct OrchardCrate {
            let pearCount: Int
        }

        func computeWeight(pearCount localCount: Int, bonusWeight: Int) -> Int {
            let crate = OrchardCrate(pearCount: localCount)
            return crate.pearCount + bonusWeight
        }
        """
        try src.write(to: swiftFile, atomically: true, encoding: .utf8)

        let adapter = IOSNativeAdapter()
        let profile = ObfuscationProfile(id: "p-ext", projectId: "proj", name: "Ext", randomSeed: "ext-seed")
        let mappings = [
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .class, originalName: "LegacyItem", obfuscatedName: "MeadowEntry"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .property, originalName: "itemName", obfuscatedName: "entryTitle"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .class, originalName: "OrchardCrate", obfuscatedName: "HarborBox"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .property, originalName: "pearCount", obfuscatedName: "berryTotal"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .method, originalName: "computeWeight", obfuscatedName: "tallyLoad"),
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .localVar, originalName: "localCount", obfuscatedName: "localQty")
        ]
        _ = try await adapter.applyTransform(plan: SourceTransformPlan(profile: profile, symbolMappings: mappings), in: dir)

        let rewritten = try String(contentsOf: swiftFile, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("func tallyLoad(pearCount localQty: Int, bonusWeight: Int)"))
        XCTAssertTrue(rewritten.contains("HarborBox(berryTotal: localQty)"))
        XCTAssertTrue(rewritten.contains("return crate.berryTotal + bonusWeight"))
        let harness = dir.appendingPathComponent("main.swift")
        try """
        import Foundation
        let json = #"{"itemName":"Plum"}"#.data(using: .utf8)!
        let item = try JSONDecoder().decode(MeadowEntry.self, from: json)
        let total = tallyLoad(pearCount: 4, bonusWeight: 6)
        print("\\(item.entryTitle):\\(total)")
        """.write(to: harness, atomically: true, encoding: .utf8)

        let bin = dir.appendingPathComponent("runner")
        let comp = try LanguageEngineUtilities.runProcess(
            executablePath: "/usr/bin/swiftc",
            arguments: [swiftFile.path, harness.path, "-o", bin.path]
        )
        XCTAssertEqual(comp.exitCode, 0, "Compile failed:\n\(rewritten)\nError: \(comp.stderr)")
        let run = try LanguageEngineUtilities.runProcess(executablePath: bin.path, arguments: [])
        XCTAssertEqual(run.exitCode, 0)
        XCTAssertEqual(run.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "Plum:10")
    }
}
