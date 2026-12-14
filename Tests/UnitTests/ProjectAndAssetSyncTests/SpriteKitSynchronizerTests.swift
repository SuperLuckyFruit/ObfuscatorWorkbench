import AppKit
import FixtureSupport
import Foundation
import SpriteKit
import XCTest
@testable import ProjectAndAssetSync

final class SpriteKitSynchronizerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpriteKitSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    private func createMinimalSceneArchive(at url: URL) throws {
        let scene = SKScene(size: CGSize(width: 320, height: 480))
        scene.name = "OrchardScene"

        let heroSprite = SKSpriteNode(texture: SKTexture(imageNamed: "pebble"))
        heroSprite.name = "OrchardSprite"
        heroSprite.size = CGSize(width: 48, height: 48)

        let childSprite = SKSpriteNode(texture: SKTexture(imageNamed: "leaf.png"))
        childSprite.name = "LeafNode"
        childSprite.size = CGSize(width: 16, height: 16)
        heroSprite.addChild(childSprite)

        let shape = SKShapeNode(rectOf: CGSize(width: 24, height: 24))
        shape.fillTexture = SKTexture(imageNamed: "pebble")
        scene.addChild(heroSprite)
        scene.addChild(shape)

        let data = try NSKeyedArchiver.archivedData(withRootObject: scene, requiringSecureCoding: false)
        try data.write(to: url, options: [.atomic])
    }

    @MainActor
    func testSpriteKitSyncUpdatesTextureNamesAndPreservesSize() throws {
        // Register test textures while SpriteKit creates and decodes the sample scene.
        let png = TestFixtures.probeSourceURL.appendingPathComponent("pebble.png")
        let textures = try ["pebble", "leaf.png", "cobble", "petal.png"].map { name in
            let image = try XCTUnwrap(NSImage(contentsOf: png))
            XCTAssertTrue(image.setName(name))
            return image
        }
        defer { for image in textures { image.setName(nil) } }
        let sksURL = tempDir.appendingPathComponent("Level1.sks")
        try createMinimalSceneArchive(at: sksURL)

        let beforeNames = try SpriteKitSynchronizer.inspectTextureNames(at: sksURL)
        XCTAssertTrue(beforeNames.contains("pebble"))
        XCTAssertTrue(beforeNames.contains("leaf.png"))

        let result = try SpriteKitSynchronizer.synchronize(
            at: sksURL,
            textureRenames: [
                "pebble": "cobble",
                "leaf.png": "petal.png"
            ],
            nodeRenames: [
                "OrchardSprite": "MeadowSprite"
            ]
        )

        XCTAssertEqual(result.updatedTextures, 3) // heroSprite + childSprite + shape.fillTexture
        XCTAssertEqual(result.updatedNodeNames, 1)

        let afterNames = try SpriteKitSynchronizer.inspectTextureNames(at: sksURL)
        XCTAssertFalse(afterNames.contains("pebble"))
        XCTAssertFalse(afterNames.contains("leaf.png"))
        XCTAssertTrue(afterNames.contains("cobble"))
        XCTAssertTrue(afterNames.contains("petal.png"))

        // Unarchive directly and verify node hierarchy & preserved size
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: Data(contentsOf: sksURL))
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        let scene = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? SKScene)
        let renamedSprite = try XCTUnwrap(scene.childNode(withName: "MeadowSprite") as? SKSpriteNode)
        XCTAssertEqual(renamedSprite.size, CGSize(width: 48, height: 48))
        XCTAssertEqual(SpriteKitSynchronizer.extractTextureName(try XCTUnwrap(renamedSprite.texture)), "cobble")
    }
}
