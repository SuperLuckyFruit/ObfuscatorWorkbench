import FixtureSupport
import Foundation
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels
import XCTest
@testable import StructureAndRuntime

final class StructureAndRuntimeTests_Transforms: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(prefix: String = "StructTrans") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func runTool(_ path: String, args: [String]) throws -> (code: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private func macOSSDKPath() throws -> String {
        let res = try runTool("/usr/bin/xcrun", args: ["--sdk", "macosx", "--show-sdk-path"])
        XCTAssertEqual(res.code, 0, res.stderr)
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - FunctionSplitter Tests

    func testObjCFunctionSplitterBoxesEscapingVarsCopiesBlocksAndRespectsNoWeak() throws {
        let tempDir = try makeTempDir(prefix: "ObjCSplit")
        let sdk = try macOSSDKPath()

        let objcSrc = """
        #import <Foundation/Foundation.h>

        @interface SplitWorker : NSObject
        - (NSString *)computeWithLabel:(NSString *)label base:(NSInteger)base;
        - (NSInteger)unsafeLoopMethod:(NSInteger)limit;
        - (NSInteger)unsafeTryCatchMethod;
        @end

        @implementation SplitWorker
        - (NSString *)computeWithLabel:(NSString *)label base:(NSInteger)base {
            NSInteger count = base;
            NSString *(^formatter)(NSString *, NSInteger) = ^NSString *(NSString *s, NSInteger n) {
                return [NSString stringWithFormat:@"%@-%ld", s, (long)n];
            };
            count = count + 7;
            NSString *tag = formatter(label, count);
            return [NSString stringWithFormat:@"%@:%ld", tag, (long)count];
        }

        - (NSInteger)unsafeLoopMethod:(NSInteger)limit {
            NSInteger sum = 0;
            for (NSInteger i = 0; i < limit; i++) {
                sum += i;
            }
            return sum;
        }

        - (NSInteger)unsafeTryCatchMethod {
            @try {
                return 42;
            } @catch (NSException *ex) {
                return -1;
            }
        }
        @end

        int main(int argc, const char *argv[]) {
            @autoreleasepool {
                SplitWorker *w = [SplitWorker new];
                NSString *res = [w computeWithLabel:@"orchard" base:10];
                printf("%s|%ld|%ld\\n", res.UTF8String, (long)[w unsafeLoopMethod:4], (long)[w unsafeTryCatchMethod]);
            }
            return 0;
        }
        """

        let fileURL = tempDir.appendingPathComponent("SplitWorker.m")
        try objcSrc.write(to: fileURL, atomically: true, encoding: .utf8)

        let splitter = FunctionSplitter()
        let result = try splitter.splitFunctions(
            in: tempDir,
            seed: "split-objc-seed",
            clangEnableObjCWeak: false
        )

        XCTAssertEqual(result.splitFunctionsCount, 1)
        XCTAssertEqual(result.skippedUnsafeFunctionsCount, 2)

        let rewritten = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("OBFSplit_SplitWorker_"))
        XCTAssertTrue(rewritten.contains("[formatter copy]"))
        XCTAssertTrue(rewritten.contains("NSValue valueWithBytes:"))
        XCTAssertTrue(rewritten.contains("NSMutableArray"))
        XCTAssertFalse(rewritten.contains("__weak"), "CLANG_ENABLE_OBJC_WEAK = NO must never emit __weak")

        let binURL = tempDir.appendingPathComponent("split_objc_bin")
        let compileRes = try runTool("/usr/bin/xcrun", args: [
            "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
            "-fobjc-arc", "-framework", "Foundation",
            fileURL.path, "-o", binURL.path
        ])
        XCTAssertEqual(compileRes.code, 0, "clang failed: \(compileRes.stderr)\nSource:\n\(rewritten)")

        let runRes = try runTool(binURL.path, args: [])
        XCTAssertEqual(runRes.code, 0)
        XCTAssertEqual(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "orchard-17:17|6|42")
    }

    func testSwiftFunctionSplitterExtractsPrivateHelperAndSkipsUnsafe() throws {
        let tempDir = try makeTempDir(prefix: "SwiftSplit")
        let sdk = try macOSSDKPath()

        let swiftSrc = """
        import Foundation

        func computeBatch(seedValue: Int, label: String) -> String {
            var total: Int = seedValue
            let tag: String = label + ":v1"
            total += 12
            let summary: String = tag + ":" + String(total)
            return summary
        }

        func unsafeWithDeferAndDoCatch(flag: Bool) throws -> Int {
            defer { _ = flag }
            do {
                return flag ? 1 : 0
            }
        }

        func unsafeInoutAndPointer(value: inout Int) {
            value += 1
            withUnsafeMutablePointer(to: &value) { ptr in
                ptr.pointee += 2
            }
        }

        var v = 5
        unsafeInoutAndPointer(value: &v)
        let out = computeBatch(seedValue: 8, label: "crate")
        let dc = try! unsafeWithDeferAndDoCatch(flag: true)
        print("\\(out)|\\(v)|\\(dc)")
        """

        let fileURL = tempDir.appendingPathComponent("SwiftSplit.swift")
        try swiftSrc.write(to: fileURL, atomically: true, encoding: .utf8)

        let result = try FunctionSplitter().splitFunctions(in: tempDir, seed: "split-swift-seed")
        XCTAssertEqual(result.splitFunctionsCount, 1)
        XCTAssertEqual(result.skippedUnsafeFunctionsCount, 2)

        let rewritten = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("private func _obfSplitHelper_"))

        let binURL = tempDir.appendingPathComponent("split_swift_bin")
        let compileRes = try runTool("/usr/bin/xcrun", args: [
            "swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0",
            fileURL.path, "-o", binURL.path
        ])
        XCTAssertEqual(compileRes.code, 0, "swiftc failed: \(compileRes.stderr)\nSource:\n\(rewritten)")

        let runRes = try runTool(binURL.path, args: [])
        XCTAssertEqual(runRes.code, 0)
        XCTAssertEqual(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "crate:v1:20|8|1")
    }

    // MARK: - ControlFlowTransformer Tests

    func testControlFlowTransformerFlattensShufflesAndPreservesBehavior() throws {
        let tempDir = try makeTempDir(prefix: "CFGTrans")
        let sdk = try macOSSDKPath()

        let objcSrc = """
        #import <Foundation/Foundation.h>

        @interface CfgProbe : NSObject
        - (NSInteger)firstMethod:(NSInteger)x;
        - (NSString *)secondMethod:(NSString *)s;
        @end

        @implementation CfgProbe
        - (NSInteger)firstMethod:(NSInteger)x {
            x += 3;
            x *= 2;
            return x;
        }
        - (NSString *)secondMethod:(NSString *)s {
            return [s uppercaseString];
        }
        @end

        int main(int argc, const char *argv[]) {
            @autoreleasepool {
                CfgProbe *p = [CfgProbe new];
                printf("%ld:%s\\n", (long)[p firstMethod:5], [p secondMethod:@"abc"].UTF8String);
            }
            return 0;
        }
        """

        let swiftSrc = """
        import Foundation

        final class SwiftCfgProbe {
            func alpha(v: Int) -> Int {
                var acc = v
                acc += 4
                acc *= 3
                return acc
            }
            func beta(s: String) -> String {
                return s + "!"
            }
        }

        let sp = SwiftCfgProbe()
        print("\\(sp.alpha(v: 2))|\\(sp.beta(s: "ok"))")
        """

        let objcURL = tempDir.appendingPathComponent("CfgProbe.m")
        let swiftURL = tempDir.appendingPathComponent("SwiftCfgProbe.swift")
        try objcSrc.write(to: objcURL, atomically: true, encoding: .utf8)
        try swiftSrc.write(to: swiftURL, atomically: true, encoding: .utf8)

        let res = try ControlFlowTransformer().transform(in: tempDir, seed: "cfg-seed-1")
        XCTAssertGreaterThanOrEqual(res.flattenedFunctionsCount, 1)
        XCTAssertGreaterThanOrEqual(res.opaquePredicatesInjected, 2)
        XCTAssertEqual(res.shuffledTypesCount, 2)

        let rewrittenObjC = try String(contentsOf: objcURL, encoding: .utf8)
        XCTAssertTrue(rewrittenObjC.contains("switch (__obfState)"))
        XCTAssertTrue(rewrittenObjC.contains("__obfAnchor_"))

        let objcBin = tempDir.appendingPathComponent("cfg_objc_bin")
        let c1 = try runTool("/usr/bin/xcrun", args: [
            "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
            "-fobjc-arc", "-framework", "Foundation", objcURL.path, "-o", objcBin.path
        ])
        XCTAssertEqual(c1.code, 0, c1.stderr)
        let r1 = try runTool(objcBin.path, args: [])
        XCTAssertEqual(r1.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "16:ABC")

        let swiftBin = tempDir.appendingPathComponent("cfg_swift_bin")
        let c2 = try runTool("/usr/bin/xcrun", args: [
            "swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0",
            swiftURL.path, "-o", swiftBin.path
        ])
        XCTAssertEqual(c2.code, 0, c2.stderr)
        let r2 = try runTool(swiftBin.path, args: [])
        XCTAssertEqual(r2.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "18|ok!")
    }

    // MARK: - AntiDCEGenerator Tests

    func testAntiDCEGeneratorRetainsSymbolsInReleaseBuildAndRespectsNoWeak() throws {
        let tempDir = try makeTempDir(prefix: "AntiDCE")
        let sdk = try macOSSDKPath()

        let mainM = """
        #import <Foundation/Foundation.h>
        @interface AppEntry : NSObject
        - (NSInteger)runEntry;
        @end
        @implementation AppEntry
        - (NSInteger)runEntry {
            return 1;
        }
        @end
        int main(int argc, const char *argv[]) {
            @autoreleasepool {
                return (int)[[AppEntry new] runEntry] - 1;
            }
        }
        """
        let helperSwift = """
        import Foundation
        final class HostHelper {
            func ping() -> String { "pong" }
        }
        """
        try mainM.write(to: tempDir.appendingPathComponent("main.m"), atomically: true, encoding: .utf8)
        try helperSwift.write(to: tempDir.appendingPathComponent("HostHelper.swift"), atomically: true, encoding: .utf8)

        let res = try AntiDCEGenerator().generateAndInject(
            in: tempDir,
            classCount: 2,
            seed: "antidce-seed",
            clangEnableObjCWeak: false
        )
        XCTAssertEqual(res.generatedClasses.count, 2)
        XCTAssertGreaterThanOrEqual(res.injectedCallCount, 2)

        for file in res.generatedFiles {
            let text = try String(contentsOf: tempDir.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.contains("__weak"))
        }

        // Compile ObjC files with -Os (Release optimization) and verify Anti-DCE class survives DCE
        let objcSources = res.generatedFiles.filter { $0.hasSuffix(".m") }.map { tempDir.appendingPathComponent($0).path }
        let binURL = tempDir.appendingPathComponent("antidce_release_bin")
        let clangRes = try runTool("/usr/bin/xcrun", args: [
            "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
            "-Os", "-fobjc-arc", "-framework", "Foundation",
            "-I", tempDir.path,
            tempDir.appendingPathComponent("main.m").path
        ] + objcSources + ["-o", binURL.path])
        XCTAssertEqual(clangRes.code, 0, clangRes.stderr)

        let nmRes = try runTool("/usr/bin/nm", args: [binURL.path])
        XCTAssertEqual(nmRes.code, 0)
        XCTAssertTrue(nmRes.stdout.contains("OBJC_CLASS_$_"), "Generated Anti-DCE ObjC class should survive -Os optimization")
    }

    // MARK: - LLVMPassConfigInjector Tests

    func testLLVMPassConfigInjectorGeneratesAndWiresXCConfig() throws {
        let tempDir = try makeTempDir(prefix: "LLVMPass")
        let fixturePbx = TestFixtures.probeSourceURL
        let projDir = tempDir.appendingPathComponent("ProbeCopy", isDirectory: true)
        try FileManager.default.copyItem(at: fixturePbx, to: projDir)

        let config = LLVMPassConfig(
            dylibPath: "/opt/obf/libObfPass.dylib",
            otherCFlags: ["-DOBF_C=1"],
            otherCPlusPlusFlags: ["-DOBF_CXX=1"],
            otherSwiftFlags: ["-DOBF_SWIFT"],
            mllvmFlags: ["-fla", "-sub"],
            enabled: true
        )

        let injRes = try LLVMPassConfigInjector().inject(config: config, into: projDir, seed: "llvm-test")
        XCTAssertEqual(injRes.xcconfigRelativePath, "ObfuscatorPass.xcconfig")
        XCTAssertTrue(injRes.wiredToXcodeProject)

        let xcconfigText = try String(contentsOf: projDir.appendingPathComponent("ObfuscatorPass.xcconfig"), encoding: .utf8)
        XCTAssertTrue(xcconfigText.contains("OTHER_CFLAGS = $(inherited) -fpass-plugin=/opt/obf/libObfPass.dylib -DOBF_C=1 -mllvm -fla -mllvm -sub"))
        XCTAssertTrue(xcconfigText.contains("OTHER_CPLUSPLUSFLAGS = $(inherited) -fpass-plugin=/opt/obf/libObfPass.dylib -DOBF_CXX=1 -mllvm -fla -mllvm -sub"))
        XCTAssertTrue(xcconfigText.contains("OTHER_SWIFT_FLAGS = $(inherited) -load-pass-plugin=/opt/obf/libObfPass.dylib -DOBF_SWIFT -Xllvm -fla -Xllvm -sub"))

        let pbxErrors = PbxprojSynchronizer.validatePbxprojAndPlist(in: projDir)
        XCTAssertEqual(pbxErrors, [])
    }

    // MARK: - Gate 2 Regression Tests

    func testControlFlowAndAntiDCEHandleMultilineIfAndProtocolFollowedByClass() throws {
        let tempDir = try makeTempDir(prefix: "RegSwiftProtocolIf")
        let sdk = try macOSSDKPath()

        let swiftSrc = """
        import Foundation

        protocol OrchardProtocol { func f() }
        class OrchardImpl: OrchardProtocol {
            var count: Int = 0
            func f() {
                if count == 0 {
                    count += 10
                } else {
                    count += 20
                }
                count *= 2
            }
            func compute(flag: Bool) -> Int {
                var val = 1
                if flag {
                    val += 4
                } else {
                    val += 8
                }
                val *= 3
                return val
            }
        }

        let impl = OrchardImpl()
        impl.f()
        print("\\(impl.count)|\\(impl.compute(flag: true))|\\(impl.compute(flag: false))")
        """

        let fileDir = tempDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
        let swiftURL = fileDir.appendingPathComponent("main.swift")
        try swiftSrc.write(to: swiftURL, atomically: true, encoding: .utf8)

        let cfgRes = try ControlFlowTransformer().transform(in: fileDir, seed: "reg-multiline-if")
        XCTAssertGreaterThanOrEqual(cfgRes.flattenedFunctionsCount, 1)

        let dceRes = try AntiDCEGenerator().generateAndInject(in: fileDir, classCount: 1, seed: "reg-dce-proto")
        XCTAssertGreaterThanOrEqual(dceRes.injectedCallCount, 1)

        let rewritten = try String(contentsOf: swiftURL, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("protocol OrchardProtocol { func f() }"), "Protocol declaration must remain intact")

        let allSwiftFiles = dceRes.generatedFiles.filter { $0.hasSuffix(".swift") }
            .map { fileDir.appendingPathComponent($0).path } + [swiftURL.path]
        let binURL = tempDir.appendingPathComponent("reg_swift_bin")
        let compileRes = try runTool("/usr/bin/xcrun", args: [
            "swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0"
        ] + allSwiftFiles + ["-o", binURL.path])
        XCTAssertEqual(compileRes.code, 0, "swiftc failed: \(compileRes.stderr)\nSource:\n\(rewritten)")

        let runRes = try runTool(binURL.path, args: [])
        XCTAssertEqual(runRes.code, 0, runRes.stderr)
        XCTAssertEqual(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "20|15|27")
    }

    func testObjCFunctionSplitterHandlesBlockTypedMethodParameter() throws {
        let tempDir = try makeTempDir(prefix: "RegBlockParam")
        let sdk = try macOSSDKPath()

        let objcSrc = """
        #import <Foundation/Foundation.h>

        @interface BlockRunner : NSObject
        - (NSInteger)runWithBase:(NSInteger)base handler:(NSInteger (^)(NSInteger))handler;
        @end

        @implementation BlockRunner
        - (NSInteger)runWithBase:(NSInteger)base handler:(NSInteger (^)(NSInteger))handler {
            NSInteger step = base + 2;
            step = step * 3;
            NSInteger outVal = handler ? handler(step) : step;
            return outVal + 1;
        }
        @end

        int main(int argc, const char *argv[]) {
            @autoreleasepool {
                BlockRunner *r = [BlockRunner new];
                NSInteger result = [r runWithBase:4 handler:^NSInteger(NSInteger v) {
                    return v + 10;
                }];
                printf("%ld\\n", (long)result);
            }
            return 0;
        }
        """

        let fileURL = tempDir.appendingPathComponent("BlockRunner.m")
        try objcSrc.write(to: fileURL, atomically: true, encoding: .utf8)

        let splitRes = try FunctionSplitter().splitFunctions(
            in: tempDir,
            seed: "reg-block-param",
            clangEnableObjCWeak: false
        )
        XCTAssertEqual(splitRes.splitFunctionsCount, 1)

        let rewritten = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(rewritten.contains("NSInteger (^handler)(NSInteger)"))

        let binURL = tempDir.appendingPathComponent("reg_block_param_bin")
        let compileRes = try runTool("/usr/bin/xcrun", args: [
            "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
            "-fobjc-arc", "-framework", "Foundation",
            fileURL.path, "-o", binURL.path
        ])
        XCTAssertEqual(compileRes.code, 0, "clang failed: \(compileRes.stderr)\nSource:\n\(rewritten)")

        let runRes = try runTool(binURL.path, args: [])
        XCTAssertEqual(runRes.code, 0)
        // (4 + 2) * 3 = 18; handler(18) = 28; 28 + 1 = 29
        XCTAssertEqual(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "29")
    }
}
