import FixtureSupport
import XCTest
import WorkbenchModels
@testable import LanguageEngines

final class LanguageEnginesTests_PureSwiftJSObfuscator: XCTestCase {
    func testEmbeddedComponentWorksWithoutNodeOrCLI() throws {
        XCTAssertEqual(ScriptComponent.location, .bundled)
        let source = "console.log('apple', 1 + 2);"
        let output = try XCTUnwrap(ScriptComponent.run(source: source))
        XCTAssertNotEqual(output, source)
        let result = PureSwiftJSObfuscator().validateSyncWithJavaScriptCore(output)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.consoleOutputs, ["apple 3"])
    }

    func testRepairRejectsUnexpectedBytesAndPreservesLastGoodCopy() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("index.browser.js")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let package = try XCTUnwrap(ScriptComponent.component()).1
        XCTAssertThrowsError(try ScriptComponent.install(Data([1, 2]), at: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try ScriptComponent.install(package, at: file)
        XCTAssertEqual(ScriptComponent.component(bundled: nil, installed: file)?.0, .installed)
        XCTAssertThrowsError(try ScriptComponent.install(Data([1, 2]), at: file))
        XCTAssertEqual(try Data(contentsOf: file), package)
    }

    func testObfuscateProbeJSAndVerifyWithJavaScriptCoreAndNode() throws {
        let original = try String(contentsOf: TestFixtures.probeSourceURL.appendingPathComponent("probe.js"), encoding: .utf8)
        let obfuscator = PureSwiftJSObfuscator()

        let config = JSObfuscationConfig(
            renameIdentifiers: true,
            encryptStrings: true,
            stripComments: true,
            minify: true,
            seed: "probe-js-seed-1",
            validateWithJavaScriptCore: true
        )

        let result = try obfuscator.obfuscate(source: original, config: config)

        XCTAssertTrue(result.validatedByJavaScriptCore)
        XCTAssertEqual(result.consoleOutputs, ["pebbles:7"])
        XCTAssertNotEqual(result.code, original)
        XCTAssertFalse(result.code.contains("describeOrchard"))
        XCTAssertFalse(result.code.contains("ObjC selector referenced by bridge"))
        XCTAssertFalse(result.code.contains("\"pebbles:\""))
        XCTAssertGreaterThanOrEqual(result.encodedStringCount, 1)

        // Also execute via node if installed on host
        if let nodePath = TestFixtures.nodeExecutableURL?.path {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("probe_obf_\(UUID().uuidString).js")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try result.code.write(to: tmp, atomically: true, encoding: .utf8)
            let out = try LanguageEngineUtilities.runProcess(executablePath: nodePath, arguments: [tmp.path])
            XCTAssertEqual(out.exitCode, 0)
            XCTAssertEqual(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "pebbles:7")
        }
    }

    func testPreservesWebKitMessageHandlersNativeModulesAndDOMGlobals() throws {
        let js = """
        // Bridge sample
        function sendMetrics(payloadValue) {
            var formatted = JSON.stringify({ count: payloadValue });
            window.webkit.messageHandlers.orchardBridge.postMessage(formatted);
            NativeModules.OrchardBridge.syncLedger(formatted);
            return Math.max(payloadValue, 1);
        }
        console.log(sendMetrics(5));
        """
        let obfuscator = PureSwiftJSObfuscator()
        let result = try obfuscator.obfuscate(
            source: js,
            config: JSObfuscationConfig(
                renameIdentifiers: true,
                encryptStrings: true,
                stripComments: true,
                minify: true,
                seed: "bridge-seed",
                validateWithJavaScriptCore: false
            )
        )

        XCTAssertFalse(result.code.contains("sendMetrics"))
        XCTAssertFalse(result.code.contains("payloadValue"))
        XCTAssertTrue(result.code.contains("window.webkit.messageHandlers.orchardBridge.postMessage"))
        XCTAssertTrue(result.code.contains("NativeModules.OrchardBridge.syncLedger"))
        XCTAssertTrue(result.code.contains("JSON.stringify"))
        XCTAssertTrue(result.code.contains("Math.max"))
        XCTAssertTrue(result.code.contains("console.log"))
    }

    func testPreservesES6ShorthandObjectPropertyAndDestructuringKeys() throws {
        let js = """
        function buildBag(bar) {
            return { bar };
        }
        function readBag(sourceObj) {
            const { bar } = sourceObj;
            return bar;
        }
        const handler = {
            bar() { return 11; }
        };
        console.log(buildBag(9).bar + ":" + readBag({ bar: 42 }) + ":" + handler.bar());
        """
        let obfuscator = PureSwiftJSObfuscator()
        let result = try obfuscator.obfuscate(
            source: js,
            config: JSObfuscationConfig(
                renameIdentifiers: true,
                encryptStrings: true,
                stripComments: true,
                minify: true,
                seed: "es6-shorthand-seed",
                explicitSymbolMap: ["bar": "_renamedBar"],
                validateWithJavaScriptCore: true
            )
        )

        XCTAssertTrue(result.validatedByJavaScriptCore)
        XCTAssertEqual(result.consoleOutputs, ["9:42:11"])
        XCTAssertTrue(result.code.contains("bar:_renamedBar"))
    }
}
