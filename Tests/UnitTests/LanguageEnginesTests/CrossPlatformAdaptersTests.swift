import XCTest
import ProfileStore
import WorkbenchModels
@testable import LanguageEngines

final class LanguageEnginesTests_CrossPlatformAdapters: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    // MARK: - 1. UniAppH5Adapter

    func testUniAppH5AdapterScanAndTransform() async throws {
        let root = try makeTempDir(prefix: "UniAppTest")
        let wwwDir = root.appendingPathComponent("Pandora/apps/H5Demo/www", isDirectory: true)
        try FileManager.default.createDirectory(at: wwwDir, withIntermediateDirectories: true)

        try """
        {
          "id": "H5Demo",
          "name": "OrchardH5",
          "launch_path": "index.html"
        }
        """.write(to: wwwDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)

        try """
        // App entry script
        function calculateHarvestBonus(crates) {
            return "bonus:" + (crates * 2);
        }
        function onLaunch() {
            window.webkit.messageHandlers.orchardChannel.postMessage(calculateHarvestBonus(4));
        }
        console.log(calculateHarvestBonus(3));
        """.write(to: wwwDir.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)

        try """
        <!DOCTYPE html>
        <html>
        <!-- header comment -->
        <head><link rel="stylesheet" href="app.css"></head>
        <body><script src="app.js"></script></body>
        </html>
        """.write(to: wwwDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)

        try """
        /* main theme */
        .orchard-card {
            color: #222222;
            padding: 12px;
        }
        """.write(to: wwwDir.appendingPathComponent("app.css"), atomically: true, encoding: .utf8)

        let coordinator = LanguageEngineCoordinator()
        XCTAssertEqual(coordinator.detectWorkspaceKind(in: root), .uniapp)

        let scan = try await coordinator.scan(in: root)
        let onLaunch = scan.symbols.first(where: { $0.originalName == "onLaunch" })
        XCTAssertNotNil(onLaunch)
        XCTAssertTrue(onLaunch?.excluded == true)
        XCTAssertTrue(onLaunch?.riskFlags.contains(.crossPlatformBridge) == true)

        let helper = scan.symbols.first(where: { $0.originalName == "calculateHarvestBonus" })
        XCTAssertNotNil(helper)
        XCTAssertFalse(helper?.excluded == true)

        let profile = ObfuscationProfile(id: "p-uni", projectId: "proj-uni", name: "Uni", randomSeed: "uni-seed-1")
        let plan = try coordinator.buildTransformPlan(for: profile, scanResult: scan)
        let result = try await coordinator.applyTransform(plan: plan, in: root)

        XCTAssertTrue(result.transformedFiles.contains("Pandora/apps/H5Demo/www/app.js"))
        XCTAssertTrue(result.transformedFiles.contains("Pandora/apps/H5Demo/www/index.html"))
        XCTAssertTrue(result.transformedFiles.contains("Pandora/apps/H5Demo/www/app.css"))

        let obfJS = try String(contentsOf: wwwDir.appendingPathComponent("app.js"), encoding: .utf8)
        XCTAssertFalse(obfJS.contains("calculateHarvestBonus"))
        XCTAssertTrue(obfJS.contains("onLaunch"))
        XCTAssertTrue(obfJS.contains("window.webkit.messageHandlers.orchardChannel.postMessage"))

        // Verify JavaScriptCore evaluation executes without error and logs "bonus:6"
        let jsVal = PureSwiftJSObfuscator().validateSyncWithJavaScriptCore(obfJS)
        XCTAssertTrue(jsVal.succeeded)
        XCTAssertEqual(jsVal.consoleOutputs, ["bonus:6"])

        let minHTML = try String(contentsOf: wwwDir.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertFalse(minHTML.contains("header comment"))
        let minCSS = try String(contentsOf: wwwDir.appendingPathComponent("app.css"), encoding: .utf8)
        XCTAssertFalse(minCSS.contains("main theme"))
    }

    // MARK: - 2. FlutterAdapter

    func testFlutterAdapterScanTransformAndExemptions() async throws {
        let root = try makeTempDir(prefix: "FlutterTest")
        let libDir = root.appendingPathComponent("lib", isDirectory: true)
        let iosDir = root.appendingPathComponent("ios/Runner", isDirectory: true)
        try FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: iosDir, withIntermediateDirectories: true)

        try """
        name: orchard_flutter
        flutter:
          assets:
            - assets/pebble.png
        """.write(to: root.appendingPathComponent("pubspec.yaml"), atomically: true, encoding: .utf8)

        try """
        // Flutter ledger service
        class OrchardLedgerService {
          final String ledgerTag = "OrchardSecretLabel";

          @pragma('vm:entry-point')
          static void nativeBackgroundEntry() {}

          Future<String> fetchBucketSummary() async {
            const channelName = 'orchard/channel';
            final channel = MethodChannel(channelName);
            return ledgerTag;
          }

          static OrchardLedgerService fromJson(Map<String, dynamic> json) {
            return OrchardLedgerService();
          }
        }
        """.write(to: libDir.appendingPathComponent("ledger_service.dart"), atomically: true, encoding: .utf8)

        try """
        import Foundation
        final class RunnerHelper {
            func pingRunner() -> String { "ok" }
        }
        """.write(to: iosDir.appendingPathComponent("RunnerHelper.swift"), atomically: true, encoding: .utf8)

        let coordinator = LanguageEngineCoordinator()
        XCTAssertEqual(coordinator.detectWorkspaceKind(in: root), .flutter)

        let scan = try await coordinator.scan(in: root)
        XCTAssertNotNil(scan.symbols.first(where: { $0.language == .dart && $0.originalName == "OrchardLedgerService" }))
        XCTAssertNotNil(scan.symbols.first(where: { $0.language == .dart && $0.originalName == "fetchBucketSummary" }))
        XCTAssertNotNil(scan.symbols.first(where: { $0.language == .swift && $0.originalName == "RunnerHelper" }))

        let entryPoint = scan.symbols.first(where: { $0.originalName == "nativeBackgroundEntry" })
        XCTAssertTrue(entryPoint?.excluded == true)

        let fromJson = scan.symbols.first(where: { $0.originalName == "fromJson" })
        XCTAssertTrue(fromJson?.excluded == true)

        let profile = ObfuscationProfile(id: "p-fl", projectId: "proj-fl", name: "Flutter", randomSeed: "flutter-seed-1")
        var plan = try coordinator.buildTransformPlan(for: profile, scanResult: scan)
        plan.resourceMappings = [
            ResourceMappingEntry(profileId: profile.id, resourceKind: .image, originalPath: "assets/pebble.png", obfuscatedPath: "assets/stone_icon.png")
        ]

        let result = try await coordinator.applyTransform(plan: plan, in: root)
        XCTAssertTrue(result.transformedFiles.contains("lib/ledger_service.dart"))
        XCTAssertTrue(result.transformedFiles.contains("pubspec.yaml"))
        XCTAssertTrue(result.transformedFiles.contains("ios/Runner/RunnerHelper.swift"))

        let dartOut = try String(contentsOf: libDir.appendingPathComponent("ledger_service.dart"), encoding: .utf8)
        XCTAssertFalse(dartOut.contains("OrchardLedgerService"))
        XCTAssertFalse(dartOut.contains("fetchBucketSummary"))
        XCTAssertFalse(dartOut.contains("\"OrchardSecretLabel\""))
        XCTAssertTrue(dartOut.contains("utf8.decode"))
        // Const & MethodChannel & entry-point & fromJson preserved
        XCTAssertTrue(dartOut.contains("'orchard/channel'"))
        XCTAssertTrue(dartOut.contains("nativeBackgroundEntry"))
        XCTAssertTrue(dartOut.contains("fromJson"))

        let pubspecOut = try String(contentsOf: root.appendingPathComponent("pubspec.yaml"), encoding: .utf8)
        XCTAssertTrue(pubspecOut.contains("assets/stone_icon.png"))
    }

    // MARK: - 3. UnityCocosAdapter

    func testUnityAndCocosAdapters() async throws {
        let unityRoot = try makeTempDir(prefix: "UnityTest")
        let scriptsDir = unityRoot.appendingPathComponent("Assets/Scripts", isDirectory: true)
        let unityXcode = unityRoot.appendingPathComponent("Unity-iPhone.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unityXcode, withIntermediateDirectories: true)

        try """
        using System.Runtime.InteropServices;
        using UnityEngine;

        public class OrchardHarvester : MonoBehaviour {
            [SerializeField]
            private int crateCapacity = 10;

            [DllImport("__Internal")]
            private static extern void nativeOrchardPing();

            [MonoPInvokeCallback(typeof(System.Action))]
            public static void OnNativeDone() {}

            void Start() {
                string label = "HarvestReady";
                ComputeYield(label);
                UnitySendMessage("GameObj", "OnUnityReady", "ok");
            }

            private int ComputeYield(string tag) {
                return crateCapacity;
            }
        }
        """.write(to: scriptsDir.appendingPathComponent("OrchardHarvester.cs"), atomically: true, encoding: .utf8)

        let coordinator = LanguageEngineCoordinator()
        XCTAssertEqual(coordinator.detectWorkspaceKind(in: unityRoot), .unity)

        let scan = try await coordinator.scan(in: unityRoot)
        XCTAssertNotNil(scan.symbols.first(where: { $0.language == .csharp && $0.originalName == "OrchardHarvester" }))
        XCTAssertNotNil(scan.symbols.first(where: { $0.language == .csharp && $0.originalName == "ComputeYield" }))
        XCTAssertTrue(scan.symbols.first(where: { $0.originalName == "nativeOrchardPing" })?.excluded == true)
        XCTAssertTrue(scan.symbols.first(where: { $0.originalName == "OnNativeDone" })?.excluded == true)
        XCTAssertTrue(scan.symbols.first(where: { $0.originalName == "Start" })?.excluded == true)
        XCTAssertTrue(scan.symbols.first(where: { $0.originalName == "crateCapacity" })?.excluded == true)

        let unityProfile = ObfuscationProfile(id: "p-u", projectId: "proj-u", name: "Unity", randomSeed: "unity-seed-1")
        let unityPlan = try coordinator.buildTransformPlan(for: unityProfile, scanResult: scan)
        _ = try await coordinator.applyTransform(plan: unityPlan, in: unityRoot)

        let csOut = try String(contentsOf: scriptsDir.appendingPathComponent("OrchardHarvester.cs"), encoding: .utf8)
        XCTAssertFalse(csOut.contains("OrchardHarvester"))
        XCTAssertFalse(csOut.contains("ComputeYield"))
        XCTAssertFalse(csOut.contains("\"HarvestReady\""))
        XCTAssertTrue(csOut.contains("nativeOrchardPing"))
        XCTAssertTrue(csOut.contains("OnNativeDone"))
        XCTAssertTrue(csOut.contains("crateCapacity"))
        XCTAssertTrue(csOut.contains("UnitySendMessage(\"GameObj\", \"OnUnityReady\", \"ok\")"))

        // Cocos Lua fixture
        let cocosRoot = try makeTempDir(prefix: "CocosTest")
        try """
        -- Cocos scene script
        local OrchardScene = class("OrchardScene")
        function OrchardScene:onEnter()
            local bannerTitle = "CocosOrchard"
            self:refreshCounter(bannerTitle)
        end
        function OrchardScene:refreshCounter(titleText)
            tolua.cast(self, "cc.Node")
        end
        """.write(to: cocosRoot.appendingPathComponent("OrchardScene.lua"), atomically: true, encoding: .utf8)

        XCTAssertEqual(coordinator.detectWorkspaceKind(in: cocosRoot), .cocos)
        let cocosScan = try await coordinator.scan(in: cocosRoot)
        XCTAssertNotNil(cocosScan.symbols.first(where: { $0.language == .lua && $0.originalName == "OrchardScene" }))
        XCTAssertNotNil(cocosScan.symbols.first(where: { $0.language == .lua && $0.originalName == "refreshCounter" }))
        XCTAssertTrue(cocosScan.symbols.first(where: { $0.originalName == "onEnter" })?.excluded == true)

        let cocosProfile = ObfuscationProfile(id: "p-c", projectId: "proj-c", name: "Cocos", randomSeed: "cocos-seed-1")
        let cocosPlan = try coordinator.buildTransformPlan(for: cocosProfile, scanResult: cocosScan)
        _ = try await coordinator.applyTransform(plan: cocosPlan, in: cocosRoot)

        let luaOut = try String(contentsOf: cocosRoot.appendingPathComponent("OrchardScene.lua"), encoding: .utf8)
        XCTAssertFalse(luaOut.contains("refreshCounter"))
        XCTAssertFalse(luaOut.contains("\"CocosOrchard\""))
        XCTAssertTrue(luaOut.contains("onEnter"))
        XCTAssertTrue(luaOut.contains("tolua.cast"))
    }

    // MARK: - 4. ReactNativeAdapter

    func testReactNativeAdapterScanTransformAndRCTExemptions() async throws {
        let root = try makeTempDir(prefix: "RNTest")
        let iosDir = root.appendingPathComponent("ios", isDirectory: true)
        try FileManager.default.createDirectory(at: iosDir, withIntermediateDirectories: true)

        try """
        {
          "name": "OrchardRN",
          "dependencies": {
            "react-native": "0.74.0"
          }
        }
        """.write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        try """
        function computeBasketScore(appleCount) {
            NativeModules.OrchardNativeBridge.recordScore(appleCount);
            return "score:" + appleCount;
        }
        console.log(computeBasketScore(9));
        """.write(to: root.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)

        try """
        #import <Foundation/Foundation.h>
        @interface OrchardNativeBridge : NSObject
        - (void)recordScore:(NSInteger)score;
        - (NSString *)internalHelper;
        @end
        @implementation OrchardNativeBridge
        RCT_EXPORT_MODULE(OrchardNativeBridge)
        RCT_EXPORT_METHOD(recordScore:(NSInteger)score) {}
        - (NSString *)internalHelper { return @"ok"; }
        @end
        """.write(to: iosDir.appendingPathComponent("OrchardNativeBridge.m"), atomically: true, encoding: .utf8)

        let coordinator = LanguageEngineCoordinator()
        XCTAssertEqual(coordinator.detectWorkspaceKind(in: root), .reactNative)

        let scan = try await coordinator.scan(in: root)
        let exportedClass = scan.symbols.first(where: { $0.language == .objc && $0.originalName == "OrchardNativeBridge" })
        XCTAssertTrue(exportedClass?.excluded == true)
        XCTAssertTrue(exportedClass?.riskFlags.contains(.crossPlatformBridge) == true)

        let exportedMethod = scan.symbols.first(where: { $0.language == .objc && $0.originalName == "recordScore:" })
        XCTAssertTrue(exportedMethod?.excluded == true)

        let internalHelper = scan.symbols.first(where: { $0.language == .objc && $0.originalName == "internalHelper" })
        XCTAssertNotNil(internalHelper)
        XCTAssertFalse(internalHelper?.excluded == true)

        let profile = ObfuscationProfile(id: "p-rn", projectId: "proj-rn", name: "RN", randomSeed: "rn-seed-1")
        let plan = try coordinator.buildTransformPlan(for: profile, scanResult: scan)
        let result = try await coordinator.applyTransform(plan: plan, in: root)

        XCTAssertTrue(result.transformedFiles.contains("index.js"))
        XCTAssertTrue(result.transformedFiles.contains("ios/OrchardNativeBridge.m"))

        let obfJS = try String(contentsOf: root.appendingPathComponent("index.js"), encoding: .utf8)
        XCTAssertFalse(obfJS.contains("computeBasketScore"))
        XCTAssertTrue(obfJS.contains("NativeModules.OrchardNativeBridge.recordScore"))
        let jsVal = PureSwiftJSObfuscator().validateSyncWithJavaScriptCore(obfJS)
        XCTAssertTrue(jsVal.succeeded)
        XCTAssertEqual(jsVal.consoleOutputs, ["score:9"])

        let obfObjC = try String(contentsOf: iosDir.appendingPathComponent("OrchardNativeBridge.m"), encoding: .utf8)
        XCTAssertTrue(obfObjC.contains("RCT_EXPORT_MODULE(OrchardNativeBridge)"))
        XCTAssertTrue(obfObjC.contains("RCT_EXPORT_METHOD(recordScore:"))
        XCTAssertFalse(obfObjC.contains("internalHelper"))
    }

    func testReactNativeEmptyExportModuleAndBridgeMacrosReproducer() async throws {
        let root = try makeTempDir(prefix: "RNEmptyExportTest")
        let iosDir = root.appendingPathComponent("ios", isDirectory: true)
        try FileManager.default.createDirectory(at: iosDir, withIntermediateDirectories: true)

        try """
        {
          "name": "OrchardRNRepro",
          "dependencies": { "react-native": "0.74.0" }
        }
        """.write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        try """
        function runProbe() {
            NativeModules.OrchardBridge.ping();
            return "ok";
        }
        console.log(runProbe());
        """.write(to: root.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)

        try """
        #import <Foundation/Foundation.h>
        @interface OrchardBridge : NSObject
        - (void)internalHelper;
        @end
        @implementation OrchardBridge
        RCT_EXPORT_MODULE();
        RCT_EXPORT_METHOD(ping) {}
        - (void)internalHelper {}
        @end
        """.write(to: iosDir.appendingPathComponent("OrchardBridge.m"), atomically: true, encoding: .utf8)

        let coordinator = LanguageEngineCoordinator()
        let scan = try await coordinator.scan(in: root)

        // RCT_EXPORT_MODULE / RCT_EXPORT_METHOD must NEVER be emitted as renamable symbols
        XCTAssertNil(scan.symbols.first(where: { $0.originalName == "RCT_EXPORT_MODULE" }))
        XCTAssertNil(scan.symbols.first(where: { $0.originalName == "RCT_EXPORT_METHOD" }))

        // Empty RCT_EXPORT_MODULE() must exempt the enclosing @implementation class `OrchardBridge`
        let bridgeClass = scan.symbols.first(where: { $0.language == .objc && $0.originalName == "OrchardBridge" })
        XCTAssertNotNil(bridgeClass)
        XCTAssertTrue(bridgeClass?.excluded == true)
        XCTAssertTrue(bridgeClass?.riskFlags.contains(.crossPlatformBridge) == true)

        let profile = ObfuscationProfile(id: "p-rn-repro", projectId: "proj-rn-repro", name: "RNRepro", randomSeed: "rn-repro-seed")
        let plan = try coordinator.buildTransformPlan(for: profile, scanResult: scan)
        _ = try await coordinator.applyTransform(plan: plan, in: root)

        let obfObjC = try String(contentsOf: iosDir.appendingPathComponent("OrchardBridge.m"), encoding: .utf8)
        XCTAssertTrue(obfObjC.contains("@interface OrchardBridge"))
        XCTAssertTrue(obfObjC.contains("@implementation OrchardBridge"))
        XCTAssertTrue(obfObjC.contains("RCT_EXPORT_MODULE();"))
        XCTAssertTrue(obfObjC.contains("RCT_EXPORT_METHOD(ping)"))
        XCTAssertFalse(obfObjC.contains("internalHelper"))

        let obfJS = try String(contentsOf: root.appendingPathComponent("index.js"), encoding: .utf8)
        XCTAssertTrue(obfJS.contains("NativeModules.OrchardBridge.ping()"))
    }

    func testCSharpCaseLabelsAndDefaultParametersPreserved() throws {
        let cs = """
        public class SwitchProbe {
            public string Evaluate(string kind, string fallback = "DefaultTag") {
                switch (kind) {
                    case "OrchardCase":
                        return "DynamicResult";
                    default:
                        return fallback;
                }
            }
        }
        """
        let processor = PureSwiftCSharpProcessor()
        let out = processor.rewrite(
            source: cs,
            renameMap: ["SwitchProbe": "HarborSwitch"],
            encryptStrings: true,
            stripComments: true,
            injectJunk: false,
            seed: "cs-const-seed",
            systemSymbols: .shared
        )

        XCTAssertTrue(out.contains("case \"OrchardCase\":"))
        XCTAssertTrue(out.contains("string fallback = \"DefaultTag\""))
        XCTAssertFalse(out.contains("\"DynamicResult\""))
        XCTAssertTrue(out.contains("Decode(new byte[]"))
    }
}
