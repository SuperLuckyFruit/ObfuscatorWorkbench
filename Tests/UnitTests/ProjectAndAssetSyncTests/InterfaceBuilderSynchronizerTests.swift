import FixtureSupport
import Foundation
import XCTest
@testable import ProjectAndAssetSync

final class InterfaceBuilderSynchronizerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IBSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testSyncXibAndStoryboardUpdatesClassesImagesAndAllIDReferences() throws {
        let baseXib = TestFixtures.interfaceBuilderURL.appendingPathComponent("Orchard.xib")
        let baseSb = TestFixtures.interfaceBuilderURL.appendingPathComponent("Orchard.storyboard")

        let xibCopy = tempDir.appendingPathComponent("Orchard.xib")
        let sbCopy = tempDir.appendingPathComponent("Orchard.storyboard")
        try FileManager.default.copyItem(at: baseXib, to: xibCopy)
        try FileManager.default.copyItem(at: baseSb, to: sbCopy)

        let xibRes = try InterfaceBuilderSynchronizer.synchronize(
            at: xibCopy,
            classMappings: ["UIViewController": "UIViewController"],
            regenerateIDsWithSeed: "ib-seed-1"
        )
        XCTAssertGreaterThan(xibRes.updatedIDs, 0)
        XCTAssertGreaterThan(xibRes.updatedReferences, 0)
        XCTAssertEqual(InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: xibCopy), [])

        // Verify -1 / -2 placeholders were preserved in XIB
        let xibText = try String(contentsOf: xibCopy, encoding: .utf8)
        XCTAssertTrue(xibText.contains(#"id="-1""#))
        XCTAssertTrue(xibText.contains(#"id="-2""#))
        XCTAssertFalse(xibText.contains("oLD-v1-001"))

        let sbRes = try InterfaceBuilderSynchronizer.synchronize(
            at: sbCopy,
            classMappings: ["OrchardBoardOwner": "MeadowBoardOwner"],
            regenerateIDsWithSeed: "ib-seed-1"
        )
        XCTAssertEqual(sbRes.updatedClasses, 1)
        XCTAssertGreaterThanOrEqual(sbRes.updatedIDs, 4)
        XCTAssertGreaterThanOrEqual(sbRes.updatedReferences, 2) // initialViewController + outlet destination
        XCTAssertEqual(InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: sbCopy), [])

        let sbText = try String(contentsOf: sbCopy, encoding: .utf8)
        XCTAssertTrue(sbText.contains("MeadowBoardOwner"))
        XCTAssertFalse(sbText.contains("OrchardBoardOwner"))
        XCTAssertFalse(sbText.contains("ctr-vc-001"))
        XCTAssertFalse(sbText.contains("oLD-v1-001"))
    }

    func testSyncConstraintsSeguesActionsAndImageReferences() throws {
        let richStoryboard = """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="25408" targetRuntime="iOS.CocoaTouch" initialViewController="vc-100">
            <scenes>
                <scene sceneID="scn-1">
                    <objects>
                        <viewController id="vc-100" customClass="OrchardViewController" sceneMemberID="viewController">
                            <view key="view" id="vw-100">
                                <subviews>
                                    <imageView id="img-100" image="pebble.png"/>
                                    <button id="btn-100">
                                        <connections>
                                            <action selector="didTapPebble:" destination="vc-100" eventType="touchUpInside" id="act-100"/>
                                            <segue destination="vc-200" kind="show" id="seg-100"/>
                                        </connections>
                                    </button>
                                </subviews>
                                <constraints>
                                    <constraint firstItem="img-100" firstAttribute="top" secondItem="vw-100" secondAttribute="top" id="cns-100"/>
                                </constraints>
                            </view>
                        </viewController>
                        <viewController id="vc-200" customClass="DetailOwner"/>
                    </objects>
                </scene>
            </scenes>
            <resources>
                <image name="pebble.png" width="32" height="32"/>
            </resources>
        </document>
        """
        let sbURL = tempDir.appendingPathComponent("Rich.storyboard")
        try richStoryboard.write(to: sbURL, atomically: true, encoding: .utf8)

        let res = try InterfaceBuilderSynchronizer.synchronize(
            at: sbURL,
            classMappings: ["OrchardViewController": "MeadowViewController"],
            imageMappings: ["pebble.png": "cobble.png"],
            idMappings: [
                "vc-100": "vc-900",
                "vc-200": "vc-901",
                "vw-100": "vw-900",
                "img-100": "img-900",
                "btn-100": "btn-900"
            ],
            actionSelectorMappings: ["didTapPebble:": "didTapCobble:"]
        )

        XCTAssertEqual(res.updatedClasses, 1)
        XCTAssertEqual(res.updatedImages, 2) // imageView + resources/image
        XCTAssertEqual(res.updatedIDs, 5)
        XCTAssertEqual(res.updatedReferences, 5) // initialViewController, action destination, segue destination, firstItem, secondItem
        XCTAssertEqual(InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: sbURL), [])

        let updated = try String(contentsOf: sbURL, encoding: .utf8)
        XCTAssertTrue(updated.contains("MeadowViewController"))
        XCTAssertTrue(updated.contains("cobble.png"))
        XCTAssertTrue(updated.contains(#"initialViewController="vc-900""#))
        XCTAssertTrue(updated.contains(#"firstItem="img-900""#))
        XCTAssertTrue(updated.contains(#"secondItem="vw-900""#))
        XCTAssertTrue(updated.contains(#"selector="didTapCobble:""#))
        XCTAssertFalse(updated.contains("pebble.png"))
    }

    func testValidationDetectsDanglingDestinationsAndConstraints() throws {
        for name in ["Orchard.xib", "Orchard.storyboard"] {
            let base = TestFixtures.interfaceBuilderURL.appendingPathComponent(name)
            let broken = tempDir.appendingPathComponent(name)
            let xml = try String(contentsOf: base, encoding: .utf8)
                .replacingOccurrences(of: #"id="oLD-v1-001""#, with: #"id="bRK-v1-999""#)
            try xml.write(to: broken, atomically: true, encoding: .utf8)
            let errors = InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: broken)
            XCTAssertTrue(errors.contains(where: { $0.contains("oLD-v1-001") }), name)
        }

        // Also test dangling firstItem/secondItem constraint
        let brokenConstraintXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.XIB" version="3.0">
            <objects>
                <view id="root-1">
                    <constraints>
                        <constraint firstItem="missing-view" secondItem="root-1" id="c-1"/>
                    </constraints>
                </view>
            </objects>
        </document>
        """
        let cURL = tempDir.appendingPathComponent("BrokenConstraint.xib")
        try brokenConstraintXML.write(to: cURL, atomically: true, encoding: .utf8)
        let errors = InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: cURL)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors[0].contains("firstItem='missing-view'"))

        // Also test dangling rootViewController attribute
        let brokenRootVCXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" rootViewController="missing-root-vc">
            <scenes/>
        </document>
        """
        let rURL = tempDir.appendingPathComponent("BrokenRootVC.storyboard")
        try brokenRootVCXML.write(to: rURL, atomically: true, encoding: .utf8)
        let rootErrors = InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: rURL)
        XCTAssertEqual(rootErrors.count, 1)
        XCTAssertTrue(rootErrors[0].contains("rootViewController='missing-root-vc'"))
    }
}
