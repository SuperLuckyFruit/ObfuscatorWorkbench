import FixtureSupport
import Foundation
import MachO
import XCTest
@testable import BinaryIPAPipeline
import WorkbenchModels

final class MachOInspectorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MachOInspectorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testInspectOrchardProbeAndVariantIPAs() throws {
        let probeExtract = tempDir.appendingPathComponent("probe", isDirectory: true)
        let probeCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: probeCopy)
        let probeCtx = try IPAPackageHelper.unpackIPA(at: probeCopy, to: probeExtract)
        let probeInfo = try MachOInspector.inspect(at: probeCtx.executableURL)

        XCTAssertFalse(probeInfo.isFat)
        let arch = try XCTUnwrap(probeInfo.primaryArchitecture)
        XCTAssertEqual(arch.archName, "arm64")
        XCTAssertEqual(arch.cpuType, CPU_TYPE_ARM64)
        XCTAssertTrue(arch.is64Bit)
        XCTAssertFalse(arch.isEncrypted)
        XCTAssertFalse(arch.hasCodeSignature)
        XCTAssertNotNil(arch.uuid)
        XCTAssertGreaterThan(arch.textSectionSize, 0)
        XCTAssertEqual(arch.textInstructionWords.count, Int(arch.textSectionSize) / 4)
        XCTAssertFalse(arch.functionStarts.isEmpty)
        XCTAssertEqual(arch.functionStarts, arch.functionStarts.sorted())

        // ObjC classes & selectors
        XCTAssertTrue(arch.objcClasses.contains("OrchardCatalog"))
        XCTAssertTrue(arch.objcClasses.contains("OrchardDelegate"))
        XCTAssertTrue(arch.objcClasses.contains("OrchardLedger"))
        XCTAssertTrue(arch.objcSelectors.contains("countOrchardPebbles:"))
        XCTAssertTrue(arch.objcSelectors.contains("tallyOrchard:"))
        XCTAssertTrue(arch.objcSelectors.contains("pebbleLabel"))
        XCTAssertTrue(arch.objcSelectors.contains("setPebbleLabel:"))

        // CStrings & Swift5 resolved nominal types in __TEXT,__const
        XCTAssertTrue(arch.cstrings.contains("STONE_LABEL_TEST"))
        XCTAssertTrue(arch.swiftTypeNames.contains("OrchardLedger"))
        XCTAssertTrue(arch.swiftTypeNames.contains("OrchardProbe"))
        let ledgerEntry = try XCTUnwrap(arch.swiftNominalTypeEntries.first(where: { $0.name == "OrchardLedger" }))
        XCTAssertEqual(ledgerEntry.nameSectionKey, "__TEXT,__const")
        XCTAssertEqual(ledgerEntry.parentModuleName, "OrchardProbe")
        XCTAssertEqual(ledgerEntry.parentNameSectionKey, "__TEXT,__const")

        // Ensure __swift5_typeref is parsed cleanly and symtab captures defined/imported symbols
        XCTAssertTrue(arch.swiftTypeRefs.contains("So8NSObjectC"))
        XCTAssertTrue(arch.importedSymbols.contains("_objc_msgSend"))
        XCTAssertTrue(arch.definedSymbols.contains("_main"))

        // Compare with OrchardVariant.ipa
        let variantExtract = tempDir.appendingPathComponent("variant", isDirectory: true)
        let variantCopy = tempDir.appendingPathComponent("OrchardVariant.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardVariantIPAURL, to: variantCopy)
        let variantCtx = try IPAPackageHelper.unpackIPA(at: variantCopy, to: variantExtract)
        let variantInfo = try MachOInspector.inspect(at: variantCtx.executableURL)

        let vArch = try XCTUnwrap(variantInfo.primaryArchitecture)
        XCTAssertTrue(vArch.objcClasses.contains("OrchardBasket"))
        XCTAssertFalse(vArch.objcClasses.contains("OrchardCatalog"))
        XCTAssertTrue(vArch.objcSelectors.contains("countBasketPebbles:"))
        XCTAssertFalse(vArch.objcSelectors.contains("countOrchardPebbles:"))
        XCTAssertFalse(vArch.isEncrypted)
        XCTAssertFalse(vArch.hasCodeSignature)
    }

    func testInspectSyntheticFatAndEncryptedMachO() throws {
        let probeExtract = tempDir.appendingPathComponent("probe-fat", isDirectory: true)
        let probeCopy = tempDir.appendingPathComponent("OrchardProbe.ipa")
        try FileManager.default.copyItem(at: TestFixtures.orchardProbeIPAURL, to: probeCopy)
        let probeCtx = try IPAPackageHelper.unpackIPA(at: probeCopy, to: probeExtract)
        var sliceBytes = try Data(contentsOf: probeCtx.executableURL)

        // Flip cryptid in LC_ENCRYPTION_INFO_64 and cpusubtype to ARM64E on slice 2
        var encryptedSlice = sliceBytes
        let subtypeRaw = UInt32(bitPattern: CPU_SUBTYPE_ARM64E)
        encryptedSlice[8] = UInt8(subtypeRaw & 0xFF)
        encryptedSlice[9] = UInt8((subtypeRaw >> 8) & 0xFF)
        encryptedSlice[10] = UInt8((subtypeRaw >> 16) & 0xFF)
        encryptedSlice[11] = UInt8((subtypeRaw >> 24) & 0xFF)
        let ncmds = Int(readUInt32LE(encryptedSlice, at: 16))
        var cmdOff = 32
        var flipped = false
        for _ in 0..<ncmds {
            let cmd = readUInt32LE(encryptedSlice, at: cmdOff)
            let cmdsize = Int(readUInt32LE(encryptedSlice, at: cmdOff + 4))
            if cmd == UInt32(LC_ENCRYPTION_INFO_64) {
                encryptedSlice[cmdOff + 16] = 1
                encryptedSlice[cmdOff + 17] = 0
                encryptedSlice[cmdOff + 18] = 0
                encryptedSlice[cmdOff + 19] = 0
                flipped = true
                break
            }
            cmdOff += cmdsize
        }
        XCTAssertTrue(flipped)

        // Assemble a valid FAT_MAGIC header wrapping two slices
        let slice1Offset: UInt32 = 4096
        let slice2Offset: UInt32 = slice1Offset + UInt32(((sliceBytes.count + 4095) / 4096) * 4096)
        var fatData = Data(count: Int(slice2Offset) + encryptedSlice.count)
        writeUInt32BE(UInt32(FAT_MAGIC), into: &fatData, at: 0)
        writeUInt32BE(2, into: &fatData, at: 4)

        // arch 0
        writeUInt32BE(UInt32(bitPattern: CPU_TYPE_ARM64), into: &fatData, at: 8)
        writeUInt32BE(UInt32(bitPattern: CPU_SUBTYPE_ARM64_ALL), into: &fatData, at: 12)
        writeUInt32BE(slice1Offset, into: &fatData, at: 16)
        writeUInt32BE(UInt32(sliceBytes.count), into: &fatData, at: 20)
        writeUInt32BE(12, into: &fatData, at: 24)

        // arch 1
        writeUInt32BE(UInt32(bitPattern: CPU_TYPE_ARM64), into: &fatData, at: 28)
        writeUInt32BE(UInt32(bitPattern: CPU_SUBTYPE_ARM64E), into: &fatData, at: 32)
        writeUInt32BE(slice2Offset, into: &fatData, at: 36)
        writeUInt32BE(UInt32(encryptedSlice.count), into: &fatData, at: 40)
        writeUInt32BE(12, into: &fatData, at: 44)

        fatData.replaceSubrange(Int(slice1Offset)..<(Int(slice1Offset) + sliceBytes.count), with: sliceBytes)
        fatData.replaceSubrange(Int(slice2Offset)..<(Int(slice2Offset) + encryptedSlice.count), with: encryptedSlice)
        sliceBytes.removeAll()

        let fatResult = try MachOInspector.inspect(data: fatData, filePath: "synthetic-fat")
        XCTAssertTrue(fatResult.isFat)
        XCTAssertEqual(fatResult.architectures.count, 2)
        XCTAssertFalse(fatResult.architectures[0].isEncrypted)
        XCTAssertTrue(fatResult.architectures[1].isEncrypted)
        XCTAssertTrue(fatResult.isEncrypted)
        XCTAssertEqual(fatResult.architectures[1].archName, "arm64e")
    }

    private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private func writeUInt32BE(_ value: UInt32, into data: inout Data, at offset: Int) {
        data[offset] = UInt8((value >> 24) & 0xFF)
        data[offset + 1] = UInt8((value >> 16) & 0xFF)
        data[offset + 2] = UInt8((value >> 8) & 0xFF)
        data[offset + 3] = UInt8(value & 0xFF)
    }
}
