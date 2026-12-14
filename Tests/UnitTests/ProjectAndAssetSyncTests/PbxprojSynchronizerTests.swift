import FixtureSupport
import Foundation
import XCTest
@testable import ProjectAndAssetSync

final class PbxprojSynchronizerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PbxprojSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testExtractBuildInfoFromProbeSource() throws {
        let fixture = TestFixtures.probeSourceURL

        let copyDir = tempDir.appendingPathComponent("ProbeSource", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: copyDir)
        let xcodeprojURL = copyDir.appendingPathComponent("OrchardProbe.xcodeproj", isDirectory: true)

        let info = try PbxprojSynchronizer.extractBuildInfo(from: xcodeprojURL)
        XCTAssertEqual(info.projectName, "OrchardProbe")
        XCTAssertEqual(info.targetNames, ["OrchardProbe"])
        XCTAssertEqual(info.schemes, ["OrchardProbe"])
        XCTAssertTrue(info.generateInfoPlistFile)
        XCTAssertFalse(info.clangEnableObjcWeak) // OrchardProbe target explicitly sets CLANG_ENABLE_OBJC_WEAK = NO
        XCTAssertEqual(Set(info.sourceFileRelativePaths), Set(["main.m", "OrchardLedger.swift"]))
        XCTAssertEqual(Set(info.resourceFileRelativePaths), Set(["pebble.png", "references.json", "probe.js"]))
        XCTAssertTrue(PbxprojSynchronizer.validatePbxprojAndPlist(in: copyDir).isEmpty)
    }

    func testDeterministicUUIDRegenerationAndXcodebuildCompatibility() throws {
        let fixture = TestFixtures.probeSourceURL

        let copyA1 = tempDir.appendingPathComponent("ProjA1", isDirectory: true)
        let copyA2 = tempDir.appendingPathComponent("ProjA2", isDirectory: true)
        let copyB = tempDir.appendingPathComponent("ProjB", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: copyA1)
        try FileManager.default.copyItem(at: fixture, to: copyA2)
        try FileManager.default.copyItem(at: fixture, to: copyB)

        let mapA1 = try PbxprojSynchronizer.regenerateUUIDs(in: copyA1.appendingPathComponent("OrchardProbe.xcodeproj"), seed: "seed-alpha")
        let mapA2 = try PbxprojSynchronizer.regenerateUUIDs(in: copyA2.appendingPathComponent("OrchardProbe.xcodeproj"), seed: "seed-alpha")
        let mapB = try PbxprojSynchronizer.regenerateUUIDs(in: copyB.appendingPathComponent("OrchardProbe.xcodeproj"), seed: "seed-beta")

        XCTAssertFalse(mapA1.isEmpty)
        XCTAssertEqual(mapA1, mapA2)
        XCTAssertNotEqual(Set(mapA1.values), Set(mapB.values))
        for newID in mapA1.values {
            XCTAssertTrue(PbxprojSynchronizer.is24HexUUID(newID))
        }
        XCTAssertTrue(Set(mapA1.keys).isDisjoint(with: Set(mapA1.values)))

        // Validate syntax, zero duplicates, zero dangling references
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: copyA1), [])

        // Verify scheme BlueprintIdentifier was synchronized and xcodebuild still parses cleanly
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcodebuild")
        proc.arguments = ["-list", "-json", "-project", copyA1.appendingPathComponent("OrchardProbe.xcodeproj").path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let json = try JSONSerialization.jsonObject(with: outData) as? [String: Any]
        let projectDict = json?["project"] as? [String: Any]
        XCTAssertEqual(projectDict?["targets"] as? [String], ["OrchardProbe"])
    }

    func testAddFilesRenameRefsXCFrameworkXCConfigAndTargets() throws {
        let fixture = TestFixtures.probeSourceURL

        let copyDir = tempDir.appendingPathComponent("ProbeMutations", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: copyDir)
        let xcodeproj = copyDir.appendingPathComponent("OrchardProbe.xcodeproj", isDirectory: true)

        // Rename file references
        let renamedCount = try PbxprojSynchronizer.renameFileReferences(
            in: xcodeproj,
            renames: [
                "pebble.png": "cobble.png",
                "OrchardLedger.swift": "MeadowLedger.swift"
            ]
        )
        XCTAssertEqual(renamedCount, 2)

        // Add source, resource, xcframework, xcconfig
        try PbxprojSynchronizer.addSourceFiles(["AntiDCE01.swift", "RuntimeDecoder.m", "RuntimeDecoder.h"], to: xcodeproj, seed: "add-src")
        try PbxprojSynchronizer.addResourceFiles(["RuntimeShield.dat"], to: xcodeproj, seed: "add-res")
        try PbxprojSynchronizer.addFrameworkXCFramework("Frameworks/RuntimeShield.xcframework", to: xcodeproj, seed: "add-fw")
        try PbxprojSynchronizer.attachXCConfig("ObfuscatorPass.xcconfig", to: xcodeproj, seed: "add-cfg")

        // Rename target & group
        try PbxprojSynchronizer.renameProjectAndTargets(
            in: xcodeproj,
            targetRenames: ["OrchardProbe": "MeadowProbe"],
            groupRenames: ["Frameworks": "Libraries"]
        )

        let info = try PbxprojSynchronizer.extractBuildInfo(from: xcodeproj)
        XCTAssertEqual(info.targetNames, ["MeadowProbe"])
        XCTAssertTrue(info.sourceFileRelativePaths.contains("MeadowLedger.swift"))
        XCTAssertTrue(info.sourceFileRelativePaths.contains("AntiDCE01.swift"))
        XCTAssertTrue(info.sourceFileRelativePaths.contains("RuntimeDecoder.m"))
        XCTAssertFalse(info.sourceFileRelativePaths.contains("RuntimeDecoder.h")) // Headers not compiled in Sources phase
        XCTAssertTrue(info.allFileRelativePaths.contains("RuntimeDecoder.h"))
        XCTAssertTrue(info.resourceFileRelativePaths.contains("cobble.png"))
        XCTAssertTrue(info.resourceFileRelativePaths.contains("RuntimeShield.dat"))
        XCTAssertTrue(info.frameworkSearchPaths.contains("$(PROJECT_DIR)/Frameworks"))

        // Verify baseConfigurationReference & bridging/prefix extraction on synthetic config
        let pbxURL = try PbxprojSynchronizer.resolvePbxprojURL(xcodeproj)
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: pbxURL), format: nil) as! [String: Any]
        let objects = plist["objects"] as! [String: [String: Any]]
        let hasBaseConfig = objects.values.contains {
            ($0["isa"] as? String) == "XCBuildConfiguration" && $0["baseConfigurationReference"] != nil
        }
        XCTAssertTrue(hasBaseConfig)
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: copyDir), [])
    }

    func testExtractBuildSettingsBridgingAndPrefixHeaders() throws {
        let pbxURL = tempDir.appendingPathComponent("project.pbxproj")
        let plist: [String: Any] = [
            "archiveVersion": 1,
            "objectVersion": 56,
            "rootObject": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA".prefix(24).description,
            "objects": [
                "AAAAAAAAAAAAAAAAAAAAAAAA": [
                    "isa": "PBXProject",
                    "mainGroup": "BBBBBBBBBBBBBBBBBBBBBBBB",
                    "buildConfigurationList": "CCCCCCCCCCCCCCCCCCCCCCCC",
                    "targets": ["DDDDDDDDDDDDDDDDDDDDDDDD"]
                ],
                "BBBBBBBBBBBBBBBBBBBBBBBB": [
                    "isa": "PBXGroup",
                    "children": [],
                    "sourceTree": "<group>"
                ],
                "CCCCCCCCCCCCCCCCCCCCCCCC": [
                    "isa": "XCConfigurationList",
                    "buildConfigurations": ["EEEEEEEEEEEEEEEEEEEEEEEE"]
                ],
                "DDDDDDDDDDDDDDDDDDDDDDDD": [
                    "isa": "PBXNativeTarget",
                    "name": "DemoApp",
                    "buildConfigurationList": "FFFFFFFFFFFFFFFFFFFFFFFF",
                    "buildPhases": []
                ],
                "EEEEEEEEEEEEEEEEEEEEEEEE": [
                    "isa": "XCBuildConfiguration",
                    "name": "Release",
                    "buildSettings": [
                        "CLANG_ENABLE_OBJC_WEAK": "YES",
                        "HEADER_SEARCH_PATHS": ["$(inherited)", "$(SRCROOT)/Headers"]
                    ]
                ],
                "FFFFFFFFFFFFFFFFFFFFFFFF": [
                    "isa": "XCConfigurationList",
                    "buildConfigurations": ["111111111111111111111111"]
                ],
                "111111111111111111111111": [
                    "isa": "XCBuildConfiguration",
                    "name": "Release",
                    "buildSettings": [
                        "SWIFT_OBJC_BRIDGING_HEADER": "Demo/Demo-Bridging-Header.h",
                        "GCC_PREFIX_HEADER": "Demo/Prefix.pch",
                        "INFOPLIST_FILE": "Demo/Info.plist",
                        "CLANG_ENABLE_OBJC_WEAK": "YES",
                        "FRAMEWORK_SEARCH_PATHS": "$(SRCROOT)/Vendor"
                    ]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: pbxURL)

        let info = try PbxprojSynchronizer.extractBuildInfo(from: pbxURL)
        XCTAssertEqual(info.swiftObjcBridgingHeader, "Demo/Demo-Bridging-Header.h")
        XCTAssertEqual(info.bridgingHeaders, ["Demo/Demo-Bridging-Header.h"])
        XCTAssertEqual(info.gccPrefixHeaders, ["Demo/Prefix.pch"])
        XCTAssertEqual(info.infoPlistFiles, ["Demo/Info.plist"])
        XCTAssertTrue(info.clangEnableObjcWeak)
        XCTAssertTrue(info.headerSearchPaths.contains("$(SRCROOT)/Headers"))
        XCTAssertTrue(info.frameworkSearchPaths.contains("$(SRCROOT)/Vendor"))
        XCTAssertEqual(PbxprojSynchronizer.validatePbxprojAndPlist(in: tempDir), [])
    }

    func testValidationDetectsDuplicateUUIDsDanglingRefsAndBadPlist() throws {
        // 1. Duplicate 24-hex UUID in OpenStep pbxproj
        let dupPbx = """
        // !$*UTF8*$!
        {
            archiveVersion = 1;
            objectVersion = 46;
            objects = {
                AAAAAAAAAAAAAAAAAAAAAAAA = { isa = PBXGroup; children = (); sourceTree = "<group>"; };
                AAAAAAAAAAAAAAAAAAAAAAAA = { isa = PBXGroup; children = (); sourceTree = "<group>"; };
                BBBBBBBBBBBBBBBBBBBBBBBB = { isa = PBXProject; buildConfigurationList = CCCCCCCCCCCCCCCCCCCCCCCC; mainGroup = AAAAAAAAAAAAAAAAAAAAAAAA; targets = (); };
                CCCCCCCCCCCCCCCCCCCCCCCC = { isa = XCConfigurationList; buildConfigurations = (); };
            };
            rootObject = BBBBBBBBBBBBBBBBBBBBBBBB;
        }
        """
        let dupURL = tempDir.appendingPathComponent("Dup.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: dupURL, withIntermediateDirectories: true)
        try dupPbx.write(to: dupURL.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)

        let dupErrors = PbxprojSynchronizer.validatePbxprojAndPlist(in: dupURL)
        XCTAssertTrue(dupErrors.contains(where: { $0.contains("Duplicate 24-hex UUID") && $0.contains("AAAAAAAAAAAAAAAAAAAAAAAA") }))

        // 2. Dangling fileRef and dangling group child
        let danglingDir = tempDir.appendingPathComponent("Dangling.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: danglingDir, withIntermediateDirectories: true)
        let danglingPlist: [String: Any] = [
            "archiveVersion": 1,
            "objectVersion": 46,
            "rootObject": "BBBBBBBBBBBBBBBBBBBBBBBB",
            "objects": [
                "AAAAAAAAAAAAAAAAAAAAAAAA": [
                    "isa": "PBXGroup",
                    "children": ["DEADBEEFDEADBEEFDEADBEEF"],
                    "sourceTree": "<group>"
                ],
                "BBBBBBBBBBBBBBBBBBBBBBBB": [
                    "isa": "PBXProject",
                    "mainGroup": "AAAAAAAAAAAAAAAAAAAAAAAA",
                    "buildConfigurationList": "CCCCCCCCCCCCCCCCCCCCCCCC",
                    "targets": []
                ],
                "CCCCCCCCCCCCCCCCCCCCCCCC": [
                    "isa": "XCConfigurationList",
                    "buildConfigurations": []
                ],
                "123456789012345678901234": [
                    "isa": "PBXBuildFile",
                    "fileRef": "999999999999999999999999"
                ]
            ]
        ]
        try PropertyListSerialization.data(fromPropertyList: danglingPlist, format: .xml, options: 0)
            .write(to: danglingDir.appendingPathComponent("project.pbxproj"))

        let danglingErrors = PbxprojSynchronizer.validatePbxprojAndPlist(in: danglingDir)
        XCTAssertTrue(danglingErrors.contains(where: { $0.contains("Dangling fileRef") }))
        XCTAssertTrue(danglingErrors.contains(where: { $0.contains("Dangling child") }))

        // 3. Invalid plist
        let badPlist = tempDir.appendingPathComponent("Broken.plist")
        try Data("<plist><not-closed>".utf8).write(to: badPlist)
        let plistErrors = PbxprojSynchronizer.validatePbxprojAndPlist(in: badPlist)
        XCTAssertFalse(plistErrors.isEmpty)
    }

    func testGroupNestedFileRenamePreservesGroupRelativePath() throws {
        let pbxURL = tempDir.appendingPathComponent("project.pbxproj")
        let plist: [String: Any] = [
            "archiveVersion": 1,
            "objectVersion": 56,
            "rootObject": "AAAAAAAAAAAAAAAAAAAAAAAA",
            "objects": [
                "AAAAAAAAAAAAAAAAAAAAAAAA": [
                    "isa": "PBXProject",
                    "mainGroup": "BBBBBBBBBBBBBBBBBBBBBBBB",
                    "buildConfigurationList": "CCCCCCCCCCCCCCCCCCCCCCCC",
                    "targets": ["DDDDDDDDDDDDDDDDDDDDDDDD"]
                ],
                "BBBBBBBBBBBBBBBBBBBBBBBB": [
                    "isa": "PBXGroup",
                    "children": ["111111111111111111111111"],
                    "sourceTree": "<group>"
                ],
                "111111111111111111111111": [
                    "isa": "PBXGroup",
                    "path": "Sources",
                    "children": ["222222222222222222222222"],
                    "sourceTree": "<group>"
                ],
                "222222222222222222222222": [
                    "isa": "PBXFileReference",
                    "lastKnownFileType": "sourcecode.swift",
                    "path": "Foo.swift",
                    "sourceTree": "<group>"
                ],
                "333333333333333333333333": [
                    "isa": "PBXBuildFile",
                    "fileRef": "222222222222222222222222"
                ],
                "444444444444444444444444": [
                    "isa": "PBXSourcesBuildPhase",
                    "files": ["333333333333333333333333"]
                ],
                "DDDDDDDDDDDDDDDDDDDDDDDD": [
                    "isa": "PBXNativeTarget",
                    "name": "NestedDemo",
                    "buildConfigurationList": "CCCCCCCCCCCCCCCCCCCCCCCC",
                    "buildPhases": ["444444444444444444444444"]
                ],
                "CCCCCCCCCCCCCCCCCCCCCCCC": [
                    "isa": "XCConfigurationList",
                    "buildConfigurations": []
                ]
            ]
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: pbxURL)

        let updated = try PbxprojSynchronizer.renameFileReferences(
            in: pbxURL,
            renames: ["Sources/Foo.swift": "Sources/Bar.swift"]
        )
        XCTAssertEqual(updated, 1)

        let info = try PbxprojSynchronizer.extractBuildInfo(from: pbxURL)
        XCTAssertEqual(info.sourceFileRelativePaths, ["Sources/Bar.swift"])

        let rawPlist = try PropertyListSerialization.propertyList(from: Data(contentsOf: pbxURL), format: nil) as! [String: Any]
        let objects = rawPlist["objects"] as! [String: [String: Any]]
        XCTAssertEqual(objects["222222222222222222222222"]?["path"] as? String, "Bar.swift")
    }
}
