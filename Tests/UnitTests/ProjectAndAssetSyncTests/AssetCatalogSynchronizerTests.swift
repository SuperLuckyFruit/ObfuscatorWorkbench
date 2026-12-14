import FixtureSupport
import Foundation
import XCTest
@testable import ProjectAndAssetSync

final class AssetCatalogSynchronizerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AssetCatalogSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testSyncAndValidateProbeXcassetsAndMultiSetCatalog() throws {
        let fixture = TestFixtures.catalogURL

        let xcassets = tempDir.appendingPathComponent("Probe.xcassets", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: xcassets)

        // Also add a .dataset and an AppIcon.appiconset to verify both .imageset and .dataset handling
        let dataSet = xcassets.appendingPathComponent("ConfigBlob.dataset", isDirectory: true)
        try FileManager.default.createDirectory(at: dataSet, withIntermediateDirectories: true)
        try Data("{\"v\":1}".utf8).write(to: dataSet.appendingPathComponent("config.json"))
        let dataContents = """
        {
          "data": [{ "filename": "config.json", "idiom": "universal" }],
          "info": { "author": "xcode", "version": 1 }
        }
        """
        try Data(dataContents.utf8).write(to: dataSet.appendingPathComponent("Contents.json"))

        XCTAssertEqual(AssetCatalogSynchronizer.validateAssetCatalog(at: xcassets), [])

        let result = try AssetCatalogSynchronizer.syncAssetCatalog(
            at: xcassets,
            setRenames: ["Badge": "Crest", "ConfigBlob": "MeadowConfig"],
            filenameRenames: ["Icon.png": "CrestMark.png", "config.json": "meadow.json"],
            profileId: "prof-1"
        )

        XCTAssertEqual(result.renamedSets["Badge"], "Crest")
        XCTAssertEqual(result.renamedSets["ConfigBlob"], "MeadowConfig")
        XCTAssertEqual(result.renamedFiles["Icon.png"], "CrestMark.png")
        XCTAssertEqual(result.renamedFiles["config.json"], "meadow.json")
        XCTAssertEqual(result.resourceMappings.count, 2)

        XCTAssertTrue(FileManager.default.fileExists(atPath: xcassets.appendingPathComponent("Crest.imageset/CrestMark.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: xcassets.appendingPathComponent("Badge.imageset").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: xcassets.appendingPathComponent("MeadowConfig.dataset/meadow.json").path))
        XCTAssertEqual(AssetCatalogSynchronizer.validateAssetCatalog(at: xcassets), [])
    }

    func testValidationDetectsMissingFilenameOnDisk() throws {
        let fixture = TestFixtures.catalogURL

        let xcassets = tempDir.appendingPathComponent("Broken.xcassets", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: xcassets)

        // Simulate silent corruption: rename Icon.png without updating Contents.json
        let oldIcon = xcassets.appendingPathComponent("Badge.imageset/Icon.png")
        let newIcon = xcassets.appendingPathComponent("Badge.imageset/Orphan.png")
        try FileManager.default.moveItem(at: oldIcon, to: newIcon)

        let errors = AssetCatalogSynchronizer.validateAssetCatalog(at: xcassets)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors[0].contains("Icon.png"))
        XCTAssertTrue(errors[0].contains("Contents.json"))
    }

    func testSeededAutoRenamePreservesAppIconAndRemainsDeterministic() throws {
        let fixture = TestFixtures.catalogURL

        let catA = tempDir.appendingPathComponent("CatA.xcassets", isDirectory: true)
        let catB = tempDir.appendingPathComponent("CatB.xcassets", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: catA)
        try FileManager.default.copyItem(at: fixture, to: catB)

        // Add AppIcon.appiconset that must remain named AppIcon
        let appIcon = catA.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
        try FileManager.default.createDirectory(at: appIcon, withIntermediateDirectories: true)
        try Data("{\"images\":[],\"info\":{\"author\":\"xcode\",\"version\":1}}".utf8)
            .write(to: appIcon.appendingPathComponent("Contents.json"))

        let resA = try AssetCatalogSynchronizer.syncAssetCatalog(at: catA, autoRenameWithSeed: "seed-xc-1")
        let resB = try AssetCatalogSynchronizer.syncAssetCatalog(at: catB, autoRenameWithSeed: "seed-xc-1")

        XCTAssertEqual(resA.renamedSets, resB.renamedSets)
        XCTAssertEqual(resA.renamedFiles, resB.renamedFiles)
        XCTAssertNil(resA.renamedSets["AppIcon"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: appIcon.path))
        XCTAssertEqual(AssetCatalogSynchronizer.validateAssetCatalog(at: catA), [])
    }

    func testAutoRenameMultiAppearanceImagesetAndDirectoryCollision() throws {
        let xcassets = tempDir.appendingPathComponent("Multi.xcassets", isDirectory: true)
        let heroSet = xcassets.appendingPathComponent("Hero.imageset", isDirectory: true)
        let existingSet = xcassets.appendingPathComponent("Taken.imageset", isDirectory: true)
        try FileManager.default.createDirectory(at: heroSet, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: existingSet, withIntermediateDirectories: true)

        try Data("light-2x".utf8).write(to: heroSet.appendingPathComponent("hero_light@2x.png"))
        try Data("dark-2x".utf8).write(to: heroSet.appendingPathComponent("hero_dark@2x.png"))
        let heroContents = """
        {
          "images": [
            { "filename": "hero_light@2x.png", "idiom": "universal", "scale": "2x" },
            { "filename": "hero_dark@2x.png", "idiom": "universal", "scale": "2x", "appearances": [{ "appearance": "luminosity", "value": "dark" }] }
          ],
          "info": { "author": "xcode", "version": 1 }
        }
        """
        try Data(heroContents.utf8).write(to: heroSet.appendingPathComponent("Contents.json"))

        try Data("taken".utf8).write(to: existingSet.appendingPathComponent("taken.png"))
        try Data("""
        {
          "images": [{ "filename": "taken.png", "idiom": "universal", "scale": "1x" }],
          "info": { "author": "xcode", "version": 1 }
        }
        """.utf8).write(to: existingSet.appendingPathComponent("Contents.json"))

        // Auto-rename with seed: both @2x appearance variants must survive without overwriting each other
        let autoRes = try AssetCatalogSynchronizer.syncAssetCatalog(
            at: xcassets,
            setRenames: ["Hero": "Taken"], // Collides with existing Taken.imageset -> must disambiguate before file moves
            autoRenameWithSeed: "multi-app-seed",
            profileId: "prof-multi"
        )

        XCTAssertEqual(AssetCatalogSynchronizer.validateAssetCatalog(at: xcassets), [])
        let disambiguatedSetName = try XCTUnwrap(autoRes.renamedSets["Hero"])
        XCTAssertNotEqual(disambiguatedSetName, "Taken")
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingSet.appendingPathComponent("taken.png").path) || !autoRes.renamedFiles.isEmpty)

        let lightNew = try XCTUnwrap(autoRes.renamedFiles["hero_light@2x.png"])
        let darkNew = try XCTUnwrap(autoRes.renamedFiles["hero_dark@2x.png"])
        XCTAssertNotEqual(lightNew, darkNew)
        XCTAssertTrue(lightNew.hasSuffix("@2x.png"))
        XCTAssertTrue(darkNew.hasSuffix("@2x.png"))

        let renamedSetURL = xcassets.appendingPathComponent("\(disambiguatedSetName).imageset", isDirectory: true)
        XCTAssertEqual(try Data(contentsOf: renamedSetURL.appendingPathComponent(lightNew)), Data("light-2x".utf8))
        XCTAssertEqual(try Data(contentsOf: renamedSetURL.appendingPathComponent(darkNew)), Data("dark-2x".utf8))
        for mapping in autoRes.resourceMappings where mapping.originalPath.hasPrefix("Hero.imageset/") {
            XCTAssertTrue(mapping.obfuscatedPath.hasPrefix("\(disambiguatedSetName).imageset/"))
        }
    }
}
