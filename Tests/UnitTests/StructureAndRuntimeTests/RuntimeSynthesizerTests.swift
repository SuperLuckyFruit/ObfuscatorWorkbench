import Foundation
import ProfileStore
import WorkbenchModels
import XCTest
@testable import StructureAndRuntime

final class StructureAndRuntimeTests_RuntimeSynthesizer: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(prefix: String = "RuntimeSynthTest") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func runTool(_ path: String, args: [String], cwd: URL? = nil) throws -> (code: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        if let cwd { process.currentDirectoryURL = cwd }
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

    // MARK: - Polymorphic Inline Swift Compile & Execute

    func testPolymorphicInlineSwiftCompilesAndExecutesAllCiphers() throws {
        let tempDir = try makeTempDir(prefix: "PolySwift")
        let sdk = try macOSSDKPath()
        let synthesizer = RuntimeSynthesizer()
        let testCases: [(id: UInt32, value: String)] = [
            (0, ""),
            (1, "Orchard"),
            (2, "青果"),
            (3, "🍎")
        ]

        for cipher in PolymorphicCipherKind.allCases {
            let helperCode = synthesizer.generatePolymorphicSwiftHelper(
                entries: testCases,
                helperTypeName: "MeadowTextVault",
                cipher: cipher,
                complianceTier: .appstoreCompliant,
                seed: "seed-swift-\(cipher.rawValue)"
            )
            XCTAssertFalse(helperCode.contains("+load"))
            XCTAssertFalse(helperCode.contains("RuntimeShield"))
            XCTAssertFalse(helperCode.contains("ptrace"))

            let cipherDir = tempDir.appendingPathComponent("case_\(cipher.rawValue)", isDirectory: true)
            try FileManager.default.createDirectory(at: cipherDir, withIntermediateDirectories: true)
            let helperURL = cipherDir.appendingPathComponent("Vault_\(cipher.rawValue).swift")
            let driverURL = cipherDir.appendingPathComponent("main.swift")
            let binURL = cipherDir.appendingPathComponent("runner_\(cipher.rawValue)")

            let driverCode = """
            import Foundation
            let values = [
                MeadowTextVault.decode(0),
                MeadowTextVault.decode(1),
                MeadowTextVault.decode(2),
                MeadowTextVault.decode(3)
            ]
            precondition(MeadowTextVault.verifyEnvironment())
            let json = try! JSONSerialization.data(withJSONObject: values)
            print(String(data: json, encoding: .utf8)!)
            """

            try helperCode.write(to: helperURL, atomically: true, encoding: .utf8)
            try driverCode.write(to: driverURL, atomically: true, encoding: .utf8)

            let compileRes = try runTool("/usr/bin/xcrun", args: [
                "swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0",
                helperURL.path, driverURL.path, "-o", binURL.path
            ])
            XCTAssertEqual(compileRes.code, 0, "swiftc failed for \(cipher): \(compileRes.stderr)")

            let runRes = try runTool(binURL.path, args: [])
            XCTAssertEqual(runRes.code, 0, "binary failed for \(cipher): \(runRes.stderr)")

            let decoded = try JSONDecoder().decode([String].self, from: Data(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
            XCTAssertEqual(decoded, ["", "Orchard", "青果", "🍎"], "Mismatch for Swift cipher \(cipher)")
        }
    }

    // MARK: - Polymorphic Inline Objective-C Compile & Execute

    func testPolymorphicInlineObjCCompilesAndExecutesAllCiphers() throws {
        let tempDir = try makeTempDir(prefix: "PolyObjC")
        let sdk = try macOSSDKPath()
        let synthesizer = RuntimeSynthesizer()
        let testCases: [(id: UInt32, value: String)] = [
            (0, ""),
            (1, "Orchard"),
            (2, "青果"),
            (3, "🍎")
        ]

        for cipher in PolymorphicCipherKind.allCases {
            let helper = synthesizer.generatePolymorphicObjCHelper(
                entries: testCases,
                prefix: "HarborVault",
                cipher: cipher,
                complianceTier: .appstoreCompliant,
                seed: "seed-objc-\(cipher.rawValue)",
                clangEnableObjCWeak: false
            )
            XCTAssertFalse(helper.implSource.contains("+ (void)load"))
            XCTAssertFalse(helper.implSource.contains("+(void)load"))
            XCTAssertFalse(helper.implSource.contains("RuntimeShield"))
            XCTAssertFalse(helper.implSource.contains("__weak"))

            let headerURL = tempDir.appendingPathComponent(helper.headerName)
            let implURL = tempDir.appendingPathComponent(helper.implName)
            let mainURL = tempDir.appendingPathComponent("main_\(cipher.rawValue).m")
            let binURL = tempDir.appendingPathComponent("objc_runner_\(cipher.rawValue)")

            let mainSource = """
            #import <Foundation/Foundation.h>
            #import "\(helper.headerName)"

            int main(int argc, const char *argv[]) {
                @autoreleasepool {
                    if (!HarborVaultVerifyEnvironment()) { return 2; }
                    NSArray *arr = @[
                        \(helper.functionName)(0),
                        \(helper.functionName)(1),
                        \(helper.functionName)(2),
                        \(helper.functionName)(3)
                    ];
                    NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:nil];
                    NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                    printf("%s\\n", str.UTF8String);
                }
                return 0;
            }
            """

            try helper.headerSource.write(to: headerURL, atomically: true, encoding: .utf8)
            try helper.implSource.write(to: implURL, atomically: true, encoding: .utf8)
            try mainSource.write(to: mainURL, atomically: true, encoding: .utf8)

            let compileRes = try runTool("/usr/bin/xcrun", args: [
                "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
                "-fobjc-arc", "-framework", "Foundation",
                "-I", tempDir.path,
                implURL.path, mainURL.path, "-o", binURL.path
            ])
            XCTAssertEqual(compileRes.code, 0, "clang failed for \(cipher): \(compileRes.stderr)")

            let runRes = try runTool(binURL.path, args: [])
            XCTAssertEqual(runRes.code, 0, "objc binary failed for \(cipher): \(runRes.stderr)")

            let decoded = try JSONDecoder().decode([String].self, from: Data(runRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
            XCTAssertEqual(decoded, ["", "Orchard", "青果", "🍎"], "Mismatch for ObjC cipher \(cipher)")
        }
    }

    // MARK: - Standalone Static SDK (xcframework + RuntimeShield.dat + Host Execution)

    func testStandaloneSDKBuildsStaticXCFrameworkAndExecutesEncryptedDat() throws {
        let tempDir = try makeTempDir(prefix: "StandaloneSDK")
        let synthesizer = RuntimeSynthesizer()
        let entries: [(id: UInt32, value: String)] = [
            (0, ""),
            (1, "Orchard"),
            (2, "青果"),
            (3, "🍎")
        ]

        // 1. Build iPhoneOS static RuntimeShield.xcframework + RuntimeShield.dat
        let xcfwRes = try synthesizer.buildStandaloneSDK(
            in: tempDir,
            entries: entries,
            complianceTier: .appstoreCompliant,
            seed: "standalone-sdk-seed"
        )
        let xcfwURL = tempDir.appendingPathComponent(xcfwRes.xcframeworkRelPath)
        let datURL = tempDir.appendingPathComponent(xcfwRes.datRelPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: xcfwURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: datURL.path))

        let sliceBinary = xcfwURL
            .appendingPathComponent("ios-arm64/RuntimeShield.framework/RuntimeShield")
        let slicePlist = xcfwURL
            .appendingPathComponent("ios-arm64/RuntimeShield.framework/Info.plist")
        let sliceModuleMap = xcfwURL
            .appendingPathComponent("ios-arm64/RuntimeShield.framework/Modules/module.modulemap")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sliceBinary.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: slicePlist.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sliceModuleMap.path))

        let fileInfo = try runTool("/usr/bin/file", args: [sliceBinary.path])
        XCTAssertTrue(fileInfo.stdout.contains("ar archive"), "Expected static archive, got: \(fileInfo.stdout)")

        // Ensure plaintext strings are NOT leaked in RuntimeShield.dat
        let datBytes = try Data(contentsOf: datURL)
        let datLossy = String(decoding: datBytes, as: UTF8.self)
        XCTAssertFalse(datLossy.contains("Orchard"))
        XCTAssertFalse(datLossy.contains("青果"))
        XCTAssertFalse(datLossy.contains("🍎"))

        // 2. Compile & execute host macOS static library against RuntimeShield.dat (both ObjC & Swift)
        let hostDir = tempDir.appendingPathComponent("host", isDirectory: true)
        let hostArtifacts = try synthesizer.buildHostStaticSDKTestArtifacts(
            in: hostDir,
            entries: entries,
            complianceTier: .appstoreCompliant,
            seed: "standalone-sdk-seed"
        )
        let sdk = try macOSSDKPath()

        let objcDriver = hostDir.appendingPathComponent("host_objc.m")
        let objcBin = hostDir.appendingPathComponent("host_objc_bin")
        let objcSrc = """
        #import <Foundation/Foundation.h>
        #import <RuntimeShield/RuntimeShield.h>

        int main(int argc, const char *argv[]) {
            @autoreleasepool {
                RuntimeShieldSetDataBlobPath("\(hostArtifacts.datURL.path)");
                if (!RuntimeShieldVerifyEnvironment()) { return 2; }
                NSArray *arr = @[
                    RuntimeShieldDecodeString(0),
                    RuntimeShieldDecodeString(1),
                    RuntimeShieldDecodeString(2),
                    RuntimeShieldDecodeString(3)
                ];
                NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:nil];
                NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                printf("%s\\n", str.UTF8String);
            }
            return 0;
        }
        """
        try objcSrc.write(to: objcDriver, atomically: true, encoding: .utf8)

        let clangRes = try runTool("/usr/bin/xcrun", args: [
            "clang", "-arch", "arm64", "-isysroot", sdk, "-mmacosx-version-min=14.0",
            "-fobjc-arc", "-framework", "Foundation",
            "-I", hostArtifacts.headerDirURL.deletingLastPathComponent().path,
            objcDriver.path, hostArtifacts.staticLibURL.path, "-o", objcBin.path
        ])
        XCTAssertEqual(clangRes.code, 0, clangRes.stderr)

        let objcRun = try runTool(objcBin.path, args: [])
        XCTAssertEqual(objcRun.code, 0, objcRun.stderr)
        let objcDecoded = try JSONDecoder().decode([String].self, from: Data(objcRun.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        XCTAssertEqual(objcDecoded, ["", "Orchard", "青果", "🍎"])

        // Swift consumer importing RuntimeShield modulemap + linking libRuntimeShield.a
        let swiftDriver = hostDir.appendingPathComponent("main.swift")
        let swiftBin = hostDir.appendingPathComponent("host_swift_bin")
        let swiftDriverSrc = """
        import Foundation
        import RuntimeShield

        RuntimeShieldSetDataBlobPath("\(hostArtifacts.datURL.path)")
        precondition(RuntimeShieldBridge.verifyEnvironment())
        let arr = [
            RuntimeShieldBridge.decode(0),
            RuntimeShieldBridge.decode(1),
            RuntimeShieldBridge.decode(2),
            RuntimeShieldBridge.decode(3)
        ]
        let data = try! JSONSerialization.data(withJSONObject: arr)
        print(String(data: data, encoding: .utf8)!)
        """
        try swiftDriverSrc.write(to: swiftDriver, atomically: true, encoding: .utf8)

        let swiftCompile = try runTool("/usr/bin/xcrun", args: [
            "swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14.0",
            "-I", hostArtifacts.headerDirURL.path,
            hostArtifacts.swiftBridgeURL.path, swiftDriver.path,
            hostArtifacts.staticLibURL.path, "-o", swiftBin.path
        ])
        XCTAssertEqual(swiftCompile.code, 0, swiftCompile.stderr)

        let swiftRun = try runTool(swiftBin.path, args: [])
        XCTAssertEqual(swiftRun.code, 0, swiftRun.stderr)
        let swiftDecoded = try JSONDecoder().decode([String].self, from: Data(swiftRun.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        XCTAssertEqual(swiftDecoded, ["", "Orchard", "青果", "🍎"])
    }

    // MARK: - ComplianceTier Verification & Unsafe Directive Skipping

    func testComplianceTiersAppStoreVsEnterpriseHardened() throws {
        let synthesizer = RuntimeSynthesizer()
        let appStoreObjC = synthesizer.generateComplianceGuardObjC(functionName: "CheckEnv", tier: .appstoreCompliant)
        XCTAssertFalse(appStoreObjC.contains("ptrace"))
        XCTAssertFalse(appStoreObjC.contains("P_TRACED"))
        XCTAssertFalse(appStoreObjC.contains("sysctl"))
        XCTAssertFalse(appStoreObjC.contains("svc #0x80"))
        XCTAssertFalse(appStoreObjC.contains("_dyld_"))
        XCTAssertFalse(appStoreObjC.contains("dladdr"))

        let enterpriseObjC = synthesizer.generateComplianceGuardObjC(functionName: "CheckEnv", tier: .enterpriseHardened)
        XCTAssertTrue(enterpriseObjC.contains("sysctl"))
        XCTAssertTrue(enterpriseObjC.contains("P_TRACED"))
        XCTAssertTrue(enterpriseObjC.contains("svc #0x80"))
        XCTAssertTrue(enterpriseObjC.contains("!TARGET_OS_SIMULATOR"))
        XCTAssertTrue(enterpriseObjC.contains("_dyld_image_count"))
        XCTAssertTrue(enterpriseObjC.contains("dladdr"))
        XCTAssertTrue(enterpriseObjC.contains("class_getMethodImplementation"))
        XCTAssertTrue(enterpriseObjC.contains("objc_getClass"))
    }

    func testSkipsDirectivesCodingKeysAttributesAndLocalizedKeys() throws {
        let tempDir = try makeTempDir(prefix: "SkipLiterals")
        let swiftCode = """
        import Foundation

        @available(iOS 15.0, *)
        @objc(SafeBox)
        final class SafeBox: NSObject, Codable {
            enum CodingKeys: String, CodingKey {
                case itemTitle = "item_title"
            }
            var itemTitle: String = "default_item"
            func greet() -> String {
                let loc = NSLocalizedString("greeting_key", comment: "")
                let msg = "Orchard"
                return loc + msg
            }
        }
        """
        let objcCode = """
        #import <Foundation/Foundation.h>
        @interface SafeObj : NSObject
        - (NSString *)formatWithArg:(NSString *)x;
        @end
        @implementation SafeObj
        - (NSString *)formatWithArg:(NSString *)x {
            static NSString *const kPinned = @"pinned_const";
            NSString *dyn = @"青果";
            return [NSString stringWithFormat:@"%@-%@-%@", kPinned, dyn, x];
        }
        @end
        """

        try swiftCode.write(to: tempDir.appendingPathComponent("SafeBox.swift"), atomically: true, encoding: .utf8)
        try objcCode.write(to: tempDir.appendingPathComponent("SafeObj.m"), atomically: true, encoding: .utf8)

        let res = try RuntimeSynthesizer().synthesize(
            in: tempDir,
            mode: .polymorphicInline,
            complianceTier: .appstoreCompliant,
            seed: "skip-test"
        )

        let updatedSwift = try String(contentsOf: tempDir.appendingPathComponent("SafeBox.swift"), encoding: .utf8)
        let updatedObjC = try String(contentsOf: tempDir.appendingPathComponent("SafeObj.m"), encoding: .utf8)

        XCTAssertTrue(updatedSwift.contains(#"case itemTitle = "item_title""#))
        XCTAssertTrue(updatedSwift.contains(#"NSLocalizedString("greeting_key""#))
        XCTAssertFalse(updatedSwift.contains(#""Orchard""#))

        XCTAssertTrue(updatedObjC.contains(#"static NSString *const kPinned = @"pinned_const";"#))
        XCTAssertTrue(updatedObjC.contains(#"stringWithFormat:@"%@-%@-%@""#))
        XCTAssertFalse(updatedObjC.contains(#"@"青果""#))
        XCTAssertGreaterThanOrEqual(res.encryptedStringsCount, 2)
    }
}
