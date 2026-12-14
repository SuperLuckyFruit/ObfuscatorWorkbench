import FixtureSupport
import CryptoKit
import Foundation
import MachO
import XCTest
@testable import BinaryIPAPipeline
import WorkbenchModels

final class MachOPatcherTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MachOPatcherTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func copyProbeBinary(named: String = "OrchardProbe") throws -> URL {
        let ipaCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: ipaCopy)
        let extractDir = tempDir.appendingPathComponent("extract-\(UUID().uuidString)", isDirectory: true)
        let ctx = try IPAPackageHelper.unpackIPA(at: ipaCopy, to: extractDir)
        let targetBin = tempDir.appendingPathComponent(named)
        try FileManager.default.copyItem(at: ctx.executableURL, to: targetBin)
        return targetBin
    }

    func testRejectsEqualLengthViolationWithoutCorruptingBinary() throws {
        let binURL = try copyProbeBinary()
        let beforeSHA = SHA256.hash(data: try Data(contentsOf: binURL))

        let request = MachOPatchRequest(symbolMappings: [
            "OrchardCatalog": "TooShort"
        ])

        XCTAssertThrowsError(try MachOPatcher.patch(binaryURL: binURL, request: request)) { error in
            XCTAssertEqual(error as? WorkbenchError, .equalLengthViolation(original: "OrchardCatalog", mapped: "TooShort"))
        }

        let afterSHA = SHA256.hash(data: try Data(contentsOf: binURL))
        XCTAssertEqual(beforeSHA, afterSHA)
    }

    func testRejectsEncryptedMachOBinary() throws {
        let binURL = try copyProbeBinary()
        var data = try Data(contentsOf: binURL)

        let ncmds = Int(UInt32(data[16]) | (UInt32(data[17]) << 8) | (UInt32(data[18]) << 16) | (UInt32(data[19]) << 24))
        var cmdOff = 32
        var modified = false
        for _ in 0..<ncmds {
            let cmd = UInt32(data[cmdOff]) | (UInt32(data[cmdOff + 1]) << 8) | (UInt32(data[cmdOff + 2]) << 16) | (UInt32(data[cmdOff + 3]) << 24)
            let cmdsize = Int(UInt32(data[cmdOff + 4]) | (UInt32(data[cmdOff + 5]) << 8) | (UInt32(data[cmdOff + 6]) << 16) | (UInt32(data[cmdOff + 7]) << 24))
            if cmd == UInt32(LC_ENCRYPTION_INFO_64) {
                data[cmdOff + 16] = 1
                modified = true
                break
            }
            cmdOff += cmdsize
        }
        XCTAssertTrue(modified)
        try data.write(to: binURL)

        let request = MachOPatchRequest(symbolMappings: ["OrchardCatalog": "MeadowRegistry"])
        XCTAssertThrowsError(try MachOPatcher.patch(binaryURL: binURL, request: request)) { error in
            guard case .encryptedBinaryUnsupported = error as? WorkbenchError else {
                XCTFail("Expected encryptedBinaryUnsupported, got \(error)")
                return
            }
        }
    }

    func testInPlacePatchingAndSwiftNominalTypePreservesSwift5RelativeOffsets() throws {
        let binURL = try copyProbeBinary()
        let beforeData = try Data(contentsOf: binURL)
        let beforeInfo = try MachOInspector.inspect(data: beforeData, filePath: binURL.path)
        let beforeArch = try XCTUnwrap(beforeInfo.primaryArchitecture)
        let swift5TypesSec = try XCTUnwrap(beforeArch.sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__swift5_types" }))
        let swift5Start = Int(swift5TypesSec.fileOffset)
        let swift5End = swift5Start + Int(swift5TypesSec.size)
        let beforeSwift5Bytes = beforeData[swift5Start..<swift5End]

        // Equal-length mappings:
        // OrchardCatalog (14) -> MeadowRegistry (14)
        // countOrchardPebbles: (20) -> countGardensPebbles: (20)
        // OrchardLedger (13) -> MeadowWatcher (13)
        // pebbleLabel (11) -> stoneBadges (11) -> auto-syncs setPebbleLabel: (15) -> setStoneBadges: (15)
        // STONE_LABEL_TEST (16) -> BRICK_LABEL_TEST (16)
        let request = MachOPatchRequest(symbolMappings: [
            "OrchardCatalog": "MeadowRegistry",
            "countOrchardPebbles:": "countGardensPebbles:",
            "OrchardLedger": "MeadowWatcher",
            "pebbleLabel": "stoneBadges",
            "STONE_LABEL_TEST": "BRICK_LABEL_TEST"
        ])

        let result = try MachOPatcher.patch(binaryURL: binURL, request: request)
        XCTAssertGreaterThanOrEqual(result.patchedLocationsCount, 6)
        XCTAssertEqual(result.appliedMappings["setPebbleLabel:"], "setStoneBadges:")

        let afterData = try Data(contentsOf: binURL)
        XCTAssertEqual(beforeData.count, afterData.count)
        // __swift5_types relative offset table MUST remain untouched bit-for-bit!
        XCTAssertEqual(beforeSwift5Bytes, afterData[swift5Start..<swift5End])

        let afterInfo = try MachOInspector.inspect(data: afterData, filePath: binURL.path)
        let afterArch = try XCTUnwrap(afterInfo.primaryArchitecture)

        XCTAssertTrue(afterArch.objcClasses.contains("MeadowRegistry"))
        XCTAssertFalse(afterArch.objcClasses.contains("OrchardCatalog"))

        XCTAssertTrue(afterArch.objcSelectors.contains("countGardensPebbles:"))
        XCTAssertFalse(afterArch.objcSelectors.contains("countOrchardPebbles:"))

        XCTAssertTrue(afterArch.objcSelectors.contains("stoneBadges"))
        XCTAssertTrue(afterArch.objcSelectors.contains("setStoneBadges:"))
        XCTAssertFalse(afterArch.objcSelectors.contains("pebbleLabel"))
        XCTAssertFalse(afterArch.objcSelectors.contains("setPebbleLabel:"))

        XCTAssertTrue(afterArch.cstrings.contains("BRICK_LABEL_TEST"))
        XCTAssertFalse(afterArch.cstrings.contains("STONE_LABEL_TEST"))

        // Swift nominal type descriptor resolved through untouched __swift5_types points to MeadowWatcher in __TEXT,__const
        XCTAssertTrue(afterArch.swiftTypeNames.contains("MeadowWatcher"))
        XCTAssertFalse(afterArch.swiftTypeNames.contains("OrchardLedger"))
        let patchedSwiftEntry = try XCTUnwrap(afterArch.swiftNominalTypeEntries.first(where: { $0.name == "MeadowWatcher" }))
        XCTAssertEqual(patchedSwiftEntry.nameSectionKey, "__TEXT,__const")
        XCTAssertEqual(patchedSwiftEntry.parentModuleName, "OrchardProbe")
    }

    func testStripDWARFAndPatch() throws {
        let binURL = try copyProbeBinary(named: "OrchardProbeStripped")
        let originalSize = try Data(contentsOf: binURL).count

        let request = MachOPatchRequest(
            symbolMappings: ["OrchardCatalog": "MeadowRegistry"],
            stripDWARF: true
        )
        let result = try MachOPatcher.patch(binaryURL: binURL, request: request)
        XCTAssertTrue(result.strippedDWARF)
        let strippedSize = try Data(contentsOf: binURL).count
        XCTAssertLessThan(strippedSize, originalSize)

        let info = try MachOInspector.inspect(at: binURL)
        XCTAssertTrue(info.allObjCClasses.contains("MeadowRegistry"))
        XCTAssertFalse(info.allObjCClasses.contains("OrchardCatalog"))
    }
}
