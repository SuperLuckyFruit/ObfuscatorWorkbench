import Foundation
import MachO
import WorkbenchModels

public struct MachOInspector: Sendable {
    public init() {}

    public static func isMachO(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 8), prefix.count >= 4 else { return false }
        return isMachO(data: prefix)
    }

    public static func isMachO(data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let magicLE = readUInt32(from: data, at: 0, littleEndian: true)
        let magicBE = readUInt32(from: data, at: 0, littleEndian: false)
        let validLEMagics: Set<UInt32> = [
            UInt32(MH_MAGIC_64),
            UInt32(MH_CIGAM_64),
            UInt32(MH_MAGIC),
            UInt32(MH_CIGAM)
        ]
        if validLEMagics.contains(magicLE) {
            return true
        }
        if magicBE == UInt32(FAT_MAGIC) || magicBE == UInt32(FAT_MAGIC_64) {
            return true
        }
        return false
    }

    public static func inspect(at url: URL) throws -> MachOInspectionResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkbenchError.fileNotFound(url.path)
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        return try inspect(data: data, filePath: url.path)
    }

    public static func inspect(data: Data, filePath: String = "<memory>") throws -> MachOInspectionResult {
        guard data.count >= 4 else {
            throw WorkbenchError.machOParseFailure("File too small (\(data.count) bytes) at \(filePath)")
        }

        let magicBE = readUInt32(from: data, at: 0, littleEndian: false)
        if magicBE == UInt32(FAT_MAGIC) || magicBE == UInt32(FAT_MAGIC_64) {
            let isFat64 = (magicBE == UInt32(FAT_MAGIC_64))
            return try parseFatBinary(data: data, filePath: filePath, isFat64: isFat64)
        }

        let arch = try parseThinSlice(
            data: data,
            sliceOffset: 0,
            sliceSize: UInt64(data.count),
            filePath: filePath
        )
        return MachOInspectionResult(filePath: filePath, isFat: false, architectures: [arch])
    }

    // MARK: - Fat Parsing

    private static func parseFatBinary(data: Data, filePath: String, isFat64: Bool) throws -> MachOInspectionResult {
        guard data.count >= 8 else {
            throw WorkbenchError.machOParseFailure("Truncated FAT header at \(filePath)")
        }
        let nfatArch = Int(readUInt32(from: data, at: 4, littleEndian: false))
        guard nfatArch > 0, nfatArch <= 64 else {
            throw WorkbenchError.machOParseFailure("Invalid FAT arch count \(nfatArch) at \(filePath)")
        }

        let entrySize = isFat64 ? 32 : 20
        let headerEnd = 8 + nfatArch * entrySize
        guard data.count >= headerEnd else {
            throw WorkbenchError.machOParseFailure("Truncated FAT arch table at \(filePath)")
        }

        var architectures: [MachOArchitectureSummary] = []
        architectures.reserveCapacity(nfatArch)

        for index in 0..<nfatArch {
            let entryOffset = 8 + index * entrySize
            let sliceOffset: UInt64
            let sliceSize: UInt64
            if isFat64 {
                sliceOffset = readUInt64(from: data, at: entryOffset + 8, littleEndian: false)
                sliceSize = readUInt64(from: data, at: entryOffset + 16, littleEndian: false)
            } else {
                sliceOffset = UInt64(readUInt32(from: data, at: entryOffset + 8, littleEndian: false))
                sliceSize = UInt64(readUInt32(from: data, at: entryOffset + 12, littleEndian: false))
            }

            guard sliceOffset <= UInt64(data.count),
                  sliceSize <= UInt64(data.count) - sliceOffset else {
                throw WorkbenchError.machOParseFailure("FAT slice \(index) out of bounds at \(filePath)")
            }

            let arch = try parseThinSlice(
                data: data,
                sliceOffset: sliceOffset,
                sliceSize: sliceSize,
                filePath: filePath
            )
            architectures.append(arch)
        }

        return MachOInspectionResult(filePath: filePath, isFat: true, architectures: architectures)
    }

    // MARK: - Thin Slice Parsing

    private struct SegmentRange {
        let name: String
        let vmAddress: UInt64
        let vmSize: UInt64
        let fileOffset: UInt64
        let fileSize: UInt64
    }

    private static func parseThinSlice(
        data: Data,
        sliceOffset: UInt64,
        sliceSize: UInt64,
        filePath: String
    ) throws -> MachOArchitectureSummary {
        let base = Int(sliceOffset)
        let end = base + Int(sliceSize)
        guard sliceSize >= 28, end <= data.count else {
            throw WorkbenchError.machOParseFailure("Truncated Mach-O slice at offset \(sliceOffset) in \(filePath)")
        }

        let rawMagicLE = readUInt32(from: data, at: base, littleEndian: true)
        let is64Bit: Bool
        let littleEndian: Bool
        switch rawMagicLE {
        case UInt32(MH_MAGIC_64):
            is64Bit = true
            littleEndian = true
        case UInt32(MH_CIGAM_64):
            is64Bit = true
            littleEndian = false
        case UInt32(MH_MAGIC):
            is64Bit = false
            littleEndian = true
        case UInt32(MH_CIGAM):
            is64Bit = false
            littleEndian = false
        default:
            throw WorkbenchError.machOParseFailure("Unsupported Mach-O magic 0x\(String(rawMagicLE, radix: 16)) at \(filePath)")
        }

        let headerSize = is64Bit ? 32 : 28
        guard Int(sliceSize) >= headerSize else {
            throw WorkbenchError.machOParseFailure("Truncated Mach-O header at \(filePath)")
        }

        let cpuType = Int32(bitPattern: readUInt32(from: data, at: base + 4, littleEndian: littleEndian))
        let cpuSubtype = Int32(bitPattern: readUInt32(from: data, at: base + 8, littleEndian: littleEndian))
        let ncmds = Int(readUInt32(from: data, at: base + 16, littleEndian: littleEndian))
        let sizeofcmds = Int(readUInt32(from: data, at: base + 20, littleEndian: littleEndian))

        guard headerSize + sizeofcmds <= Int(sliceSize) else {
            throw WorkbenchError.machOParseFailure("Load commands exceed slice size at \(filePath)")
        }

        var segments: [SegmentRange] = []
        var sections: [MachOSectionSummary] = []
        var isEncrypted = false
        var cryptId: UInt32 = 0
        var hasCodeSignature = false
        var uuidString: String?
        var hasDWARFSegments = false
        var functionStartsOffset: UInt32 = 0
        var functionStartsSize: UInt32 = 0
        var symtabInfo: (symoff: UInt32, nsyms: UInt32, stroff: UInt32, strsize: UInt32)?

        var cmdOffset = base + headerSize
        let commandsEnd = cmdOffset + sizeofcmds

        for _ in 0..<ncmds {
            guard cmdOffset + 8 <= commandsEnd else {
                throw WorkbenchError.machOParseFailure("Truncated load command at offset \(cmdOffset) in \(filePath)")
            }
            let cmd = readUInt32(from: data, at: cmdOffset, littleEndian: littleEndian)
            let cmdsize = Int(readUInt32(from: data, at: cmdOffset + 4, littleEndian: littleEndian))
            guard cmdsize >= 8, cmdOffset + cmdsize <= commandsEnd else {
                throw WorkbenchError.machOParseFailure("Invalid load command size \(cmdsize) at offset \(cmdOffset)")
            }

            switch cmd {
            case UInt32(LC_SEGMENT_64):
                guard cmdsize >= 72 else {
                    throw WorkbenchError.machOParseFailure("Truncated LC_SEGMENT_64 at \(cmdOffset)")
                }
                let segName = readFixedCString(from: data, at: cmdOffset + 8, maxLength: 16)
                let vmaddr = readUInt64(from: data, at: cmdOffset + 24, littleEndian: littleEndian)
                let vmsize = readUInt64(from: data, at: cmdOffset + 32, littleEndian: littleEndian)
                let fileoff = readUInt64(from: data, at: cmdOffset + 40, littleEndian: littleEndian)
                let filesize = readUInt64(from: data, at: cmdOffset + 48, littleEndian: littleEndian)
                let nsects = Int(readUInt32(from: data, at: cmdOffset + 64, littleEndian: littleEndian))

                if segName == "__DWARF" {
                    hasDWARFSegments = true
                }
                segments.append(SegmentRange(
                    name: segName,
                    vmAddress: vmaddr,
                    vmSize: vmsize,
                    fileOffset: fileoff,
                    fileSize: filesize
                ))

                let sectBase = cmdOffset + 72
                guard sectBase + nsects * 80 <= cmdOffset + cmdsize else {
                    throw WorkbenchError.machOParseFailure("Truncated section_64 list in \(segName)")
                }
                for sIdx in 0..<nsects {
                    let sOff = sectBase + sIdx * 80
                    let sectName = readFixedCString(from: data, at: sOff, maxLength: 16)
                    let sectSegName = readFixedCString(from: data, at: sOff + 16, maxLength: 16)
                    let addr = readUInt64(from: data, at: sOff + 32, littleEndian: littleEndian)
                    let size = readUInt64(from: data, at: sOff + 40, littleEndian: littleEndian)
                    let offset = readUInt32(from: data, at: sOff + 48, littleEndian: littleEndian)
                    let align = readUInt32(from: data, at: sOff + 52, littleEndian: littleEndian)
                    let flags = readUInt32(from: data, at: sOff + 64, littleEndian: littleEndian)

                    sections.append(MachOSectionSummary(
                        segmentName: sectSegName.isEmpty ? segName : sectSegName,
                        sectionName: sectName,
                        vmAddress: addr,
                        size: size,
                        fileOffset: offset,
                        align: align,
                        flags: flags
                    ))
                }

            case UInt32(LC_SEGMENT):
                guard cmdsize >= 56 else {
                    throw WorkbenchError.machOParseFailure("Truncated LC_SEGMENT at \(cmdOffset)")
                }
                let segName = readFixedCString(from: data, at: cmdOffset + 8, maxLength: 16)
                let vmaddr = UInt64(readUInt32(from: data, at: cmdOffset + 24, littleEndian: littleEndian))
                let vmsize = UInt64(readUInt32(from: data, at: cmdOffset + 28, littleEndian: littleEndian))
                let fileoff = UInt64(readUInt32(from: data, at: cmdOffset + 32, littleEndian: littleEndian))
                let filesize = UInt64(readUInt32(from: data, at: cmdOffset + 36, littleEndian: littleEndian))
                let nsects = Int(readUInt32(from: data, at: cmdOffset + 48, littleEndian: littleEndian))

                if segName == "__DWARF" {
                    hasDWARFSegments = true
                }
                segments.append(SegmentRange(
                    name: segName,
                    vmAddress: vmaddr,
                    vmSize: vmsize,
                    fileOffset: fileoff,
                    fileSize: filesize
                ))

                let sectBase = cmdOffset + 56
                guard sectBase + nsects * 68 <= cmdOffset + cmdsize else {
                    throw WorkbenchError.machOParseFailure("Truncated section list in \(segName)")
                }
                for sIdx in 0..<nsects {
                    let sOff = sectBase + sIdx * 68
                    let sectName = readFixedCString(from: data, at: sOff, maxLength: 16)
                    let sectSegName = readFixedCString(from: data, at: sOff + 16, maxLength: 16)
                    let addr = UInt64(readUInt32(from: data, at: sOff + 32, littleEndian: littleEndian))
                    let size = UInt64(readUInt32(from: data, at: sOff + 36, littleEndian: littleEndian))
                    let offset = readUInt32(from: data, at: sOff + 40, littleEndian: littleEndian)
                    let align = readUInt32(from: data, at: sOff + 44, littleEndian: littleEndian)
                    let flags = readUInt32(from: data, at: sOff + 56, littleEndian: littleEndian)

                    sections.append(MachOSectionSummary(
                        segmentName: sectSegName.isEmpty ? segName : sectSegName,
                        sectionName: sectName,
                        vmAddress: addr,
                        size: size,
                        fileOffset: offset,
                        align: align,
                        flags: flags
                    ))
                }

            case UInt32(LC_ENCRYPTION_INFO), UInt32(LC_ENCRYPTION_INFO_64):
                if cmdsize >= 20 {
                    let cid = readUInt32(from: data, at: cmdOffset + 16, littleEndian: littleEndian)
                    cryptId = cid
                    if cid != 0 {
                        isEncrypted = true
                    }
                }

            case UInt32(LC_CODE_SIGNATURE):
                hasCodeSignature = true

            case UInt32(LC_UUID):
                if cmdsize >= 24 {
                    let uuidBytes = [UInt8](data[(cmdOffset + 8)..<(cmdOffset + 24)])
                    uuidString = formatUUID(uuidBytes)
                }

            case UInt32(LC_FUNCTION_STARTS):
                if cmdsize >= 16 {
                    functionStartsOffset = readUInt32(from: data, at: cmdOffset + 8, littleEndian: littleEndian)
                    functionStartsSize = readUInt32(from: data, at: cmdOffset + 12, littleEndian: littleEndian)
                }

            case UInt32(LC_SYMTAB):
                if cmdsize >= 24 {
                    let symoff = readUInt32(from: data, at: cmdOffset + 8, littleEndian: littleEndian)
                    let nsyms = readUInt32(from: data, at: cmdOffset + 12, littleEndian: littleEndian)
                    let stroff = readUInt32(from: data, at: cmdOffset + 16, littleEndian: littleEndian)
                    let strsize = readUInt32(from: data, at: cmdOffset + 20, littleEndian: littleEndian)
                    symtabInfo = (symoff, nsyms, stroff, strsize)
                }

            default:
                break
            }

            cmdOffset += cmdsize
        }

        // Parse __TEXT,__text size & instruction words
        var textSectionSize: UInt64 = 0
        var textInstructionWords: [UInt32] = []
        if let textSection = sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__text" }) {
            textSectionSize = textSection.size
            let secStart = base + Int(textSection.fileOffset)
            let secLen = Int(textSection.size)
            if textSection.fileOffset > 0, secStart >= base, secStart + secLen <= end {
                let wordCount = secLen / 4
                textInstructionWords.reserveCapacity(wordCount)
                for i in 0..<wordCount {
                    textInstructionWords.append(readUInt32(from: data, at: secStart + i * 4, littleEndian: littleEndian))
                }
            }
        }

        // Parse LC_FUNCTION_STARTS
        let textSegmentVMAddr = segments.first(where: { $0.name == "__TEXT" })?.vmAddress ?? 0
        let functionStarts = parseFunctionStarts(
            data: data,
            sliceBase: base,
            sliceEnd: end,
            dataOffset: functionStartsOffset,
            dataSize: functionStartsSize,
            baseVMAddress: textSegmentVMAddr
        )

        // Extract NUL-terminated string sections
        var stringLocations: [MachOStringLocation] = []
        var objcClasses: [String] = []
        var objcSelectors: [String] = []
        var cstrings: [String] = []

        if let clsSec = sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__objc_classname" }) {
            let locs = extractNullTerminatedStrings(
                from: data,
                sliceBase: base,
                sliceEnd: end,
                section: clsSec,
                kind: .objcClassName
            )
            stringLocations.append(contentsOf: locs)
            objcClasses = uniqueOrdered(locs.map(\.value))
        }

        let methSections = sections.filter {
            ($0.segmentName == "__TEXT" || $0.segmentName == "__RODATA") && $0.sectionName == "__objc_methname"
        }
        var collectedSelectors: [String] = []
        for methSec in methSections {
            let locs = extractNullTerminatedStrings(
                from: data,
                sliceBase: base,
                sliceEnd: end,
                section: methSec,
                kind: .objcMethodName
            )
            stringLocations.append(contentsOf: locs)
            collectedSelectors.append(contentsOf: locs.map(\.value))
        }
        objcSelectors = uniqueOrdered(collectedSelectors)

        if let cstrSec = sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__cstring" }) {
            let locs = extractNullTerminatedStrings(
                from: data,
                sliceBase: base,
                sliceEnd: end,
                section: cstrSec,
                kind: .cString
            )
            stringLocations.append(contentsOf: locs)
            cstrings = uniqueOrdered(locs.map(\.value))
        }

        // Resolve Swift 5 relative-pointer metadata (__swift5_types / __swift5_types2)
        let (swiftEntries, swiftNames, swiftStringLocs) = parseSwift5Types(
            data: data,
            sliceBase: base,
            sliceEnd: end,
            is64Bit: is64Bit,
            littleEndian: littleEndian,
            segments: segments,
            sections: sections
        )
        stringLocations.append(contentsOf: swiftStringLocs)

        // Extract __swift5_typeref & __swift5_reflstr readable symbolic strings
        let swiftTypeRefs = parseSwift5TypeRefs(
            data: data,
            sliceBase: base,
            sliceEnd: end,
            sections: sections
        )

        // Extract LC_SYMTAB defined & imported symbols
        let (importedSymbols, definedSymbols) = parseSymtab(
            data: data,
            sliceBase: base,
            sliceEnd: end,
            is64Bit: is64Bit,
            littleEndian: littleEndian,
            symtab: symtabInfo
        )

        // Parse __objc_classlist / __objc_catlist + defined ObjC method symbols to distinguish
        // selectors actually defined by this binary from external Apple SDK selectors called via objc_msgSend.
        let hasObjCClassList = sections.contains {
            ($0.segmentName == "__DATA_CONST" || $0.segmentName == "__DATA") &&
            ($0.sectionName == "__objc_classlist" || $0.sectionName == "__objc_catlist")
        }
        let userDefinedObjCSelectors = parseUserDefinedObjCSelectors(
            data: data,
            sliceBase: base,
            sliceEnd: end,
            is64Bit: is64Bit,
            littleEndian: littleEndian,
            textSegmentVMAddr: textSegmentVMAddr,
            segments: segments,
            sections: sections,
            knownSelectors: Set(objcSelectors),
            definedSymbols: definedSymbols
        )

        return MachOArchitectureSummary(
            cpuType: cpuType,
            cpuSubtype: cpuSubtype,
            archName: architectureName(cpuType: cpuType, cpuSubtype: cpuSubtype),
            is64Bit: is64Bit,
            sliceOffset: sliceOffset,
            sliceSize: sliceSize,
            isEncrypted: isEncrypted,
            cryptId: cryptId,
            hasCodeSignature: hasCodeSignature,
            uuid: uuidString,
            hasDWARFSegments: hasDWARFSegments,
            sections: sections,
            textSectionSize: textSectionSize,
            textInstructionWords: textInstructionWords,
            functionStarts: functionStarts,
            objcClasses: objcClasses,
            objcSelectors: objcSelectors,
            userDefinedObjCSelectors: userDefinedObjCSelectors,
            hasObjCClassListSection: hasObjCClassList,
            cstrings: cstrings,
            swiftTypeNames: swiftNames,
            swiftNominalTypeEntries: swiftEntries,
            swiftTypeRefs: swiftTypeRefs,
            importedSymbols: importedSymbols,
            definedSymbols: definedSymbols,
            stringLocations: stringLocations
        )
    }

    // MARK: - LC_FUNCTION_STARTS

    private static func parseFunctionStarts(
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        dataOffset: UInt32,
        dataSize: UInt32,
        baseVMAddress: UInt64
    ) -> [UInt64] {
        guard dataOffset > 0, dataSize > 0 else { return [] }
        let start = sliceBase + Int(dataOffset)
        let end = start + Int(dataSize)
        guard start >= sliceBase, end <= sliceEnd else { return [] }

        var starts: [UInt64] = []
        var pos = start
        var currentAddr = baseVMAddress

        while pos < end {
            var delta: UInt64 = 0
            var shift: UInt64 = 0
            var terminated = false

            while pos < end {
                let byte = data[pos]
                pos += 1
                if shift < 64 {
                    delta |= UInt64(byte & 0x7F) << shift
                }
                if (byte & 0x80) == 0 {
                    terminated = true
                    break
                }
                shift += 7
            }

            guard terminated, delta != 0 else {
                break
            }
            currentAddr &+= delta
            starts.append(currentAddr)
        }

        return starts
    }

    // MARK: - NUL-Terminated String Sections

    private static func extractNullTerminatedStrings(
        from data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        section: MachOSectionSummary,
        kind: MachOStringSectionKind
    ) -> [MachOStringLocation] {
        guard section.size > 0, section.fileOffset > 0 else { return [] }
        let secStart = sliceBase + Int(section.fileOffset)
        let secEnd = secStart + Int(section.size)
        guard secStart >= sliceBase, secEnd <= sliceEnd else { return [] }

        var results: [MachOStringLocation] = []
        var cursor = secStart
        while cursor < secEnd {
            if data[cursor] == 0 {
                cursor += 1
                continue
            }
            var nul = cursor
            while nul < secEnd && data[nul] != 0 {
                nul += 1
            }
            let len = nul - cursor
            if len > 0, nul < secEnd {
                let slice = data[cursor..<nul]
                if let str = String(data: slice, encoding: .utf8), !str.isEmpty {
                    let localOffset = UInt64(cursor - secStart)
                    results.append(MachOStringLocation(
                        kind: kind,
                        sectionKey: section.fullName,
                        fileOffset: UInt64(cursor),
                        vmAddress: section.vmAddress + localOffset,
                        byteLength: len,
                        value: str
                    ))
                }
            }
            cursor = nul + 1
        }
        return results
    }

    // MARK: - Swift 5 Relative Pointer Metadata

    private static func parseSwift5Types(
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        is64Bit: Bool,
        littleEndian: Bool,
        segments: [SegmentRange],
        sections: [MachOSectionSummary]
    ) -> ([SwiftTypeDescriptorEntry], [String], [MachOStringLocation]) {
        let swiftTypeSections = sections.filter {
            $0.segmentName == "__TEXT" && ($0.sectionName == "__swift5_types" || $0.sectionName == "__swift5_types2")
        }
        guard !swiftTypeSections.isEmpty else { return ([], [], []) }

        var entries: [SwiftTypeDescriptorEntry] = []
        var names: [String] = []
        var nameSet = Set<String>()
        var stringLocations: [MachOStringLocation] = []
        var seenOffsets = Set<UInt64>()

        for sec in swiftTypeSections {
            guard sec.fileOffset > 0, sec.size >= 4 else { continue }
            let secStart = sliceBase + Int(sec.fileOffset)
            let secEnd = secStart + Int(sec.size)
            guard secStart >= sliceBase, secEnd <= sliceEnd else { continue }

            var localOffset = 0
            while localOffset + 4 <= Int(sec.size) {
                let entryFileOffset = secStart + localOffset
                let entryVMAddr = sec.vmAddress + UInt64(localOffset)
                let rel32 = Int32(bitPattern: readUInt32(from: data, at: entryFileOffset, littleEndian: littleEndian))
                localOffset += 4

                guard rel32 != 0 else { continue }
                guard let descVMAddr = resolveRelativePointer(
                    baseVMAddr: entryVMAddr,
                    rel32: rel32,
                    indirectable: true,
                    is64Bit: is64Bit,
                    littleEndian: littleEndian,
                    data: data,
                    sliceBase: sliceBase,
                    sliceEnd: sliceEnd,
                    segments: segments
                ),
                let descFileOffset = mapVMAddressToFileOffset(
                    descVMAddr,
                    sliceBase: sliceBase,
                    sliceEnd: sliceEnd,
                    segments: segments
                ) else {
                    continue
                }

                guard descFileOffset + 12 <= sliceEnd else { continue }
                let flags = readUInt32(from: data, at: descFileOffset, littleEndian: littleEndian)
                let parentRel = Int32(bitPattern: readUInt32(from: data, at: descFileOffset + 4, littleEndian: littleEndian))
                let nameRel = Int32(bitPattern: readUInt32(from: data, at: descFileOffset + 8, littleEndian: littleEndian))

                let kind = flags & 0x1F
                // ContextDescriptorKind with Name field at +8:
                // 0 = Module, 3 = Protocol, 16 = Class, 17 = Struct, 18 = Enum
                let validKinds: Set<UInt32> = [0, 3, 16, 17, 18]
                guard validKinds.contains(kind), nameRel != 0 else { continue }

                let nameFieldVMAddr = descVMAddr &+ 8
                let nameVMAddrSigned = Int64(bitPattern: nameFieldVMAddr) &+ Int64(nameRel)
                guard nameVMAddrSigned > 0 else { continue }
                let nameVMAddr = UInt64(bitPattern: nameVMAddrSigned)

                guard let (nameStr, nameFileOff, nameSectionKey) = readCStringAtVMAddress(
                    nameVMAddr,
                    data: data,
                    sliceBase: sliceBase,
                    sliceEnd: sliceEnd,
                    segments: segments,
                    sections: sections
                ) else {
                    continue
                }

                let nameByteLen = nameStr.utf8.count
                if seenOffsets.insert(nameFileOff).inserted {
                    stringLocations.append(MachOStringLocation(
                        kind: kind == 0 ? .swiftModuleName : .swiftNominalName,
                        sectionKey: nameSectionKey,
                        fileOffset: nameFileOff,
                        vmAddress: nameVMAddr,
                        byteLength: nameByteLen,
                        value: nameStr
                    ))
                }
                if nameSet.insert(nameStr).inserted {
                    names.append(nameStr)
                }

                // Walk parent descriptors (up to depth 8) to capture enclosing nominal types and module name (e.g., OrchardProbe)
                var parentModuleName: String?
                var parentNameFileOff: UInt64?
                var parentNameByteLen: Int?
                var parentNameSectionKey: String?

                var curDescVMAddr = descVMAddr
                var curParentRel = parentRel
                for _ in 0..<8 {
                    guard curParentRel != 0 else { break }
                    let parentFieldVMAddr = curDescVMAddr &+ 4
                    guard let pVMAddr = resolveRelativePointer(
                        baseVMAddr: parentFieldVMAddr,
                        rel32: curParentRel,
                        indirectable: true,
                        is64Bit: is64Bit,
                        littleEndian: littleEndian,
                        data: data,
                        sliceBase: sliceBase,
                        sliceEnd: sliceEnd,
                        segments: segments
                    ),
                    let pFileOffset = mapVMAddressToFileOffset(
                        pVMAddr,
                        sliceBase: sliceBase,
                        sliceEnd: sliceEnd,
                        segments: segments
                    ),
                    pFileOffset + 12 <= sliceEnd else {
                        break
                    }

                    let pFlags = readUInt32(from: data, at: pFileOffset, littleEndian: littleEndian)
                    let pNextParentRel = Int32(bitPattern: readUInt32(from: data, at: pFileOffset + 4, littleEndian: littleEndian))
                    let pNameRel = Int32(bitPattern: readUInt32(from: data, at: pFileOffset + 8, littleEndian: littleEndian))
                    let pKind = pFlags & 0x1F

                    if validKinds.contains(pKind), pNameRel != 0 {
                        let pNameVMAddrSigned = Int64(bitPattern: pVMAddr &+ 8) &+ Int64(pNameRel)
                        if pNameVMAddrSigned > 0,
                           let (pName, pNameOff, pSecKey) = readCStringAtVMAddress(
                               UInt64(bitPattern: pNameVMAddrSigned),
                               data: data,
                               sliceBase: sliceBase,
                               sliceEnd: sliceEnd,
                               segments: segments,
                               sections: sections
                           ) {
                            let pLen = pName.utf8.count
                            if seenOffsets.insert(pNameOff).inserted {
                                stringLocations.append(MachOStringLocation(
                                    kind: pKind == 0 ? .swiftModuleName : .swiftNominalName,
                                    sectionKey: pSecKey,
                                    fileOffset: pNameOff,
                                    vmAddress: UInt64(bitPattern: pNameVMAddrSigned),
                                    byteLength: pLen,
                                    value: pName
                                ))
                            }
                            if nameSet.insert(pName).inserted {
                                names.append(pName)
                            }
                            if pKind == 0 && parentModuleName == nil {
                                parentModuleName = pName
                                parentNameFileOff = pNameOff
                                parentNameByteLen = pLen
                                parentNameSectionKey = pSecKey
                            }
                        }
                    }

                    curDescVMAddr = pVMAddr
                    curParentRel = pNextParentRel
                }

                entries.append(SwiftTypeDescriptorEntry(
                    swift5TypesFileOffset: UInt64(entryFileOffset),
                    descriptorFileOffset: UInt64(descFileOffset),
                    descriptorVMAddress: descVMAddr,
                    descriptorKind: kind,
                    name: nameStr,
                    nameFileOffset: nameFileOff,
                    nameByteLength: nameByteLen,
                    nameSectionKey: nameSectionKey,
                    parentModuleName: parentModuleName,
                    parentNameFileOffset: parentNameFileOff,
                    parentNameByteLength: parentNameByteLen,
                    parentNameSectionKey: parentNameSectionKey
                ))
            }
        }

        return (entries, names, stringLocations)
    }

    private static func resolveRelativePointer(
        baseVMAddr: UInt64,
        rel32: Int32,
        indirectable: Bool,
        is64Bit: Bool,
        littleEndian: Bool,
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        segments: [SegmentRange]
    ) -> UInt64? {
        if indirectable && (rel32 & 1) != 0 {
            let maskedRel = rel32 & ~1
            let ptrVMAddrSigned = Int64(bitPattern: baseVMAddr) &+ Int64(maskedRel)
            guard ptrVMAddrSigned > 0 else { return nil }
            let ptrVMAddr = UInt64(bitPattern: ptrVMAddrSigned)
            guard let ptrFileOff = mapVMAddressToFileOffset(
                ptrVMAddr,
                sliceBase: sliceBase,
                sliceEnd: sliceEnd,
                segments: segments
            ) else {
                return nil
            }
            let ptrSize = is64Bit ? 8 : 4
            guard ptrFileOff + ptrSize <= sliceEnd else { return nil }
            let loaded = is64Bit
                ? readUInt64(from: data, at: ptrFileOff, littleEndian: littleEndian)
                : UInt64(readUInt32(from: data, at: ptrFileOff, littleEndian: littleEndian))
            return loaded == 0 ? nil : loaded
        } else {
            let targetSigned = Int64(bitPattern: baseVMAddr) &+ Int64(rel32)
            guard targetSigned > 0 else { return nil }
            return UInt64(bitPattern: targetSigned)
        }
    }

    private static func mapVMAddressToFileOffset(
        _ vmAddress: UInt64,
        sliceBase: Int,
        sliceEnd: Int,
        segments: [SegmentRange]
    ) -> Int? {
        for seg in segments where seg.fileSize > 0 {
            let segEnd = seg.vmAddress &+ seg.fileSize
            if vmAddress >= seg.vmAddress && vmAddress < segEnd {
                let offsetInSeg = vmAddress - seg.vmAddress
                let fileOff = sliceBase + Int(seg.fileOffset + offsetInSeg)
                if fileOff >= sliceBase && fileOff < sliceEnd {
                    return fileOff
                }
            }
        }
        return nil
    }

    private static func readCStringAtVMAddress(
        _ vmAddress: UInt64,
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        segments: [SegmentRange],
        sections: [MachOSectionSummary]
    ) -> (String, UInt64, String)? {
        guard let fileOff = mapVMAddressToFileOffset(
            vmAddress,
            sliceBase: sliceBase,
            sliceEnd: sliceEnd,
            segments: segments
        ) else {
            return nil
        }

        // Verify the string resides in a readable section (e.g. __TEXT,__const or __TEXT,__cstring)
        let matchingSection = sections.first { sec in
            sec.size > 0 && vmAddress >= sec.vmAddress && vmAddress < (sec.vmAddress &+ sec.size)
        }
        guard let sec = matchingSection else { return nil }

        let maxLimit = min(sliceEnd, fileOff + 4096)
        var nul = fileOff
        while nul < maxLimit && data[nul] != 0 {
            nul += 1
        }
        guard nul > fileOff, nul < maxLimit else { return nil }
        guard let str = String(data: data[fileOff..<nul], encoding: .utf8), !str.isEmpty else {
            return nil
        }
        // Reject strings with ASCII control chars that indicate non-text binary data
        if str.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return nil
        }
        return (str, UInt64(fileOff), sec.fullName)
    }

    // MARK: - Swift5 TypeRef & Reflection Strings

    private static func parseSwift5TypeRefs(
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        sections: [MachOSectionSummary]
    ) -> [String] {
        let targetSections = sections.filter {
            $0.segmentName == "__TEXT" && ($0.sectionName == "__swift5_typeref" || $0.sectionName == "__swift5_reflstr")
        }
        var refs: [String] = []
        var seen = Set<String>()

        for sec in targetSections {
            guard sec.fileOffset > 0, sec.size > 0 else { continue }
            let start = sliceBase + Int(sec.fileOffset)
            let end = start + Int(sec.size)
            guard start >= sliceBase, end <= sliceEnd else { continue }

            var pos = start
            var currentASCII = [UInt8]()

            func flushToken() {
                if currentASCII.count >= 2, let s = String(bytes: currentASCII, encoding: .utf8), seen.insert(s).inserted {
                    refs.append(s)
                }
                currentASCII.removeAll(keepingCapacity: true)
            }

            while pos < end {
                let b = data[pos]
                if b == 0 {
                    flushToken()
                    pos += 1
                } else if b >= 0x01 && b <= 0x17 {
                    // Swift symbolic reference tag: skip tag + 4-byte relative ref (or 8-byte for 0x10..0x17)
                    flushToken()
                    let payloadBytes = (b >= 0x10) ? 8 : 4
                    pos += 1 + payloadBytes
                } else if b >= 0x20 && b < 0x7F {
                    currentASCII.append(b)
                    pos += 1
                } else {
                    flushToken()
                    pos += 1
                }
            }
            flushToken()
        }

        return refs
    }

    // MARK: - LC_SYMTAB

    private static func parseSymtab(
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        is64Bit: Bool,
        littleEndian: Bool,
        symtab: (symoff: UInt32, nsyms: UInt32, stroff: UInt32, strsize: UInt32)?
    ) -> ([String], [String]) {
        guard let symtab, symtab.nsyms > 0, symtab.strsize > 0 else {
            return ([], [])
        }
        let nlistSize = is64Bit ? 16 : 12
        let symTableStart = sliceBase + Int(symtab.symoff)
        let symTableEnd = symTableStart + Int(symtab.nsyms) * nlistSize
        let strTableStart = sliceBase + Int(symtab.stroff)
        let strTableEnd = strTableStart + Int(symtab.strsize)

        guard symTableStart >= sliceBase, symTableEnd <= sliceEnd,
              strTableStart >= sliceBase, strTableEnd <= sliceEnd else {
            return ([], [])
        }

        var imported: [String] = []
        var defined: [String] = []
        var seenImported = Set<String>()
        var seenDefined = Set<String>()

        for i in 0..<Int(symtab.nsyms) {
            let entryOff = symTableStart + i * nlistSize
            let nStrx = readUInt32(from: data, at: entryOff, littleEndian: littleEndian)
            let nType = data[entryOff + 4]

            // Skip STAB debug entries
            if (nType & UInt8(N_STAB)) != 0 {
                continue
            }

            let strStart = strTableStart + Int(nStrx)
            guard nStrx > 0, strStart >= strTableStart, strStart < strTableEnd else {
                continue
            }
            var nul = strStart
            while nul < strTableEnd && data[nul] != 0 {
                nul += 1
            }
            guard nul > strStart, let symName = String(data: data[strStart..<nul], encoding: .utf8), !symName.isEmpty else {
                continue
            }

            let symType = nType & UInt8(N_TYPE)
            if symType == UInt8(N_UNDF) {
                if seenImported.insert(symName).inserted {
                    imported.append(symName)
                }
            } else {
                if seenDefined.insert(symName).inserted {
                    defined.append(symName)
                }
            }
        }

        return (imported, defined)
    }

    // MARK: - User-Defined ObjC Selectors (__objc_classlist / __objc_catlist / symtab)

    private static func resolveObjCPointer(
        _ rawPtr: UInt64,
        textSegmentVMAddr: UInt64,
        sliceBase: Int,
        sliceEnd: Int,
        segments: [SegmentRange]
    ) -> (vmAddr: UInt64, fileOff: Int)? {
        guard rawPtr != 0 else { return nil }
        // 1. Direct masked 47-bit VM address
        let direct = rawPtr & 0x0000_7FFF_FFFF_FFFF
        if let off = mapVMAddressToFileOffset(direct, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments) {
            return (direct, off)
        }
        // 2. dyld chained fixup rebase pointer (bit 63 == 0 -> target offset in low 36 bits)
        if (rawPtr >> 63) == 0 {
            let targetOffset = rawPtr & 0x0000_000F_FFFF_FFFF
            if targetOffset > 0 {
                let candidateVM = textSegmentVMAddr &+ targetOffset
                if let off = mapVMAddressToFileOffset(candidateVM, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments) {
                    return (candidateVM, off)
                }
            }
        }
        // 3. arm64e authenticated chained pointer (target offset in low 32 bits)
        let low32 = rawPtr & 0xFFFF_FFFF
        if low32 > 0 {
            let candidateVM = textSegmentVMAddr &+ low32
            if let off = mapVMAddressToFileOffset(candidateVM, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments) {
                return (candidateVM, off)
            }
        }
        return nil
    }

    private static func parseUserDefinedObjCSelectors(
        data: Data,
        sliceBase: Int,
        sliceEnd: Int,
        is64Bit: Bool,
        littleEndian: Bool,
        textSegmentVMAddr: UInt64,
        segments: [SegmentRange],
        sections: [MachOSectionSummary],
        knownSelectors: Set<String>,
        definedSymbols: [String]
    ) -> [String] {
        var collected: [String] = []
        var seen = Set<String>()

        func record(_ selector: String) {
            let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            collected.append(trimmed)
        }

        // 1. Extract ObjC methods from defined LC_SYMTAB symbols: `-[ClassName sel:]` or `+[ClassName sel:]`
        for sym in definedSymbols {
            let s = sym.hasPrefix("_") ? String(sym.dropFirst()) : sym
            if (s.hasPrefix("-[") || s.hasPrefix("+[")), s.hasSuffix("]"),
               let spaceIdx = s.firstIndex(of: " ") {
                let selStart = s.index(after: spaceIdx)
                let selEnd = s.index(before: s.endIndex)
                if selStart < selEnd {
                    let sel = String(s[selStart..<selEnd])
                    if knownSelectors.isEmpty || knownSelectors.contains(sel) {
                        record(sel)
                    }
                }
            }
        }

        guard is64Bit else { return collected }

        func parseMethodList(atRawPointer rawPtr: UInt64) {
            guard let (listVM, listOff) = resolveObjCPointer(
                rawPtr,
                textSegmentVMAddr: textSegmentVMAddr,
                sliceBase: sliceBase,
                sliceEnd: sliceEnd,
                segments: segments
            ) else { return }
            guard listOff + 8 <= sliceEnd else { return }

            let entsizeAndFlags = readUInt32(from: data, at: listOff, littleEndian: littleEndian)
            let count = Int(readUInt32(from: data, at: listOff + 4, littleEndian: littleEndian))
            guard count > 0, count <= 50_000 else { return }

            let isRelative = (entsizeAndFlags & 0x8000_0000) != 0
            let isDirectSel = (entsizeAndFlags & 0x4000_0000) != 0
            let entrySize = Int(entsizeAndFlags & 0x0000_FFFF)
            let effectiveEntrySize = isRelative ? max(12, entrySize) : max(24, entrySize)

            for idx in 0..<count {
                let entryOff = listOff + 8 + idx * effectiveEntrySize
                guard entryOff + effectiveEntrySize <= sliceEnd else { break }
                if isRelative {
                    let nameRel = Int32(bitPattern: readUInt32(from: data, at: entryOff, littleEndian: littleEndian))
                    let entryVM = listVM &+ UInt64(8 + idx * effectiveEntrySize)
                    let targetSigned = Int64(bitPattern: entryVM) &+ Int64(nameRel)
                    guard targetSigned > 0 else { continue }
                    let targetVM = UInt64(bitPattern: targetSigned)
                    if isDirectSel {
                        if let (str, _, _) = readCStringAtVMAddress(targetVM, data: data, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments, sections: sections) {
                            record(str)
                        }
                    } else if let selRefOff = mapVMAddressToFileOffset(targetVM, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments),
                              selRefOff + 8 <= sliceEnd {
                        let selPtr = readUInt64(from: data, at: selRefOff, littleEndian: littleEndian)
                        if let (selVM, _) = resolveObjCPointer(selPtr, textSegmentVMAddr: textSegmentVMAddr, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments),
                           let (str, _, _) = readCStringAtVMAddress(selVM, data: data, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments, sections: sections) {
                            record(str)
                        } else if let (str, _, _) = readCStringAtVMAddress(targetVM, data: data, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments, sections: sections) {
                            record(str)
                        }
                    }
                } else {
                    let namePtr = readUInt64(from: data, at: entryOff, littleEndian: littleEndian)
                    if let (selVM, _) = resolveObjCPointer(namePtr, textSegmentVMAddr: textSegmentVMAddr, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments),
                       let (str, _, _) = readCStringAtVMAddress(selVM, data: data, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments, sections: sections) {
                        record(str)
                    }
                }
            }
        }

        func parsePropertyList(atRawPointer rawPtr: UInt64) {
            guard let (_, listOff) = resolveObjCPointer(
                rawPtr,
                textSegmentVMAddr: textSegmentVMAddr,
                sliceBase: sliceBase,
                sliceEnd: sliceEnd,
                segments: segments
            ) else { return }
            guard listOff + 8 <= sliceEnd else { return }
            let entSize = Int(readUInt32(from: data, at: listOff, littleEndian: littleEndian))
            let count = Int(readUInt32(from: data, at: listOff + 4, littleEndian: littleEndian))
            guard entSize >= 16, count > 0, count <= 50_000 else { return }
            for idx in 0..<count {
                let entryOff = listOff + 8 + idx * entSize
                guard entryOff + 16 <= sliceEnd else { break }
                let namePtr = readUInt64(from: data, at: entryOff, littleEndian: littleEndian)
                if let (nameVM, _) = resolveObjCPointer(namePtr, textSegmentVMAddr: textSegmentVMAddr, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments),
                   let (propName, _, _) = readCStringAtVMAddress(nameVM, data: data, sliceBase: sliceBase, sliceEnd: sliceEnd, segments: segments, sections: sections) {
                    if knownSelectors.contains(propName) {
                        record(propName)
                    }
                    if let first = propName.first, first.isASCII, first.isLetter {
                        let setter = "set" + first.uppercased() + propName.dropFirst() + ":"
                        if knownSelectors.contains(setter) {
                            record(setter)
                        }
                    }
                }
            }
        }

        func inspectClassRO(atRawBits rawBits: UInt64) {
            let maskedBits = rawBits & ~UInt64(0x7)
            guard let (_, roOff) = resolveObjCPointer(
                maskedBits,
                textSegmentVMAddr: textSegmentVMAddr,
                sliceBase: sliceBase,
                sliceEnd: sliceEnd,
                segments: segments
            ) else { return }
            guard roOff + 72 <= sliceEnd else { return }
            let baseMethodsPtr = readUInt64(from: data, at: roOff + 32, littleEndian: littleEndian)
            let basePropsPtr = readUInt64(from: data, at: roOff + 64, littleEndian: littleEndian)
            if baseMethodsPtr != 0 && baseMethodsPtr != textSegmentVMAddr {
                parseMethodList(atRawPointer: baseMethodsPtr)
            }
            if basePropsPtr != 0 && basePropsPtr != textSegmentVMAddr {
                parsePropertyList(atRawPointer: basePropsPtr)
            }
        }

        // 2. Parse __objc_classlist (instance methods + metaclass class methods + properties)
        let classListSections = sections.filter {
            ($0.segmentName == "__DATA_CONST" || $0.segmentName == "__DATA") && $0.sectionName == "__objc_classlist"
        }
        for sec in classListSections where sec.fileOffset > 0 && sec.size >= 8 {
            let secStart = sliceBase + Int(sec.fileOffset)
            let secEnd = secStart + Int(sec.size)
            guard secStart >= sliceBase, secEnd <= sliceEnd else { continue }
            var off = secStart
            while off + 8 <= secEnd {
                let clsPtr = readUInt64(from: data, at: off, littleEndian: littleEndian)
                off += 8
                guard let (_, clsOff) = resolveObjCPointer(
                    clsPtr,
                    textSegmentVMAddr: textSegmentVMAddr,
                    sliceBase: sliceBase,
                    sliceEnd: sliceEnd,
                    segments: segments
                ), clsOff + 40 <= sliceEnd else { continue }
                let isaPtr = readUInt64(from: data, at: clsOff, littleEndian: littleEndian)
                let dataBits = readUInt64(from: data, at: clsOff + 32, littleEndian: littleEndian)
                inspectClassRO(atRawBits: dataBits)
                // Follow isa to metaclass for class (+) methods
                if let (_, metaOff) = resolveObjCPointer(
                    isaPtr,
                    textSegmentVMAddr: textSegmentVMAddr,
                    sliceBase: sliceBase,
                    sliceEnd: sliceEnd,
                    segments: segments
                ), metaOff + 40 <= sliceEnd {
                    let metaBits = readUInt64(from: data, at: metaOff + 32, littleEndian: littleEndian)
                    inspectClassRO(atRawBits: metaBits)
                }
            }
        }

        // 3. Parse __objc_catlist (category instance + class methods + properties)
        let catListSections = sections.filter {
            ($0.segmentName == "__DATA_CONST" || $0.segmentName == "__DATA") && $0.sectionName == "__objc_catlist"
        }
        for sec in catListSections where sec.fileOffset > 0 && sec.size >= 8 {
            let secStart = sliceBase + Int(sec.fileOffset)
            let secEnd = secStart + Int(sec.size)
            guard secStart >= sliceBase, secEnd <= sliceEnd else { continue }
            var off = secStart
            while off + 8 <= secEnd {
                let catPtr = readUInt64(from: data, at: off, littleEndian: littleEndian)
                off += 8
                guard let (_, catOff) = resolveObjCPointer(
                    catPtr,
                    textSegmentVMAddr: textSegmentVMAddr,
                    sliceBase: sliceBase,
                    sliceEnd: sliceEnd,
                    segments: segments
                ), catOff + 48 <= sliceEnd else { continue }
                let instMethods = readUInt64(from: data, at: catOff + 16, littleEndian: littleEndian)
                let clsMethods = readUInt64(from: data, at: catOff + 24, littleEndian: littleEndian)
                let instProps = readUInt64(from: data, at: catOff + 40, littleEndian: littleEndian)
                if instMethods != 0 && instMethods != textSegmentVMAddr { parseMethodList(atRawPointer: instMethods) }
                if clsMethods != 0 && clsMethods != textSegmentVMAddr { parseMethodList(atRawPointer: clsMethods) }
                if instProps != 0 && instProps != textSegmentVMAddr { parsePropertyList(atRawPointer: instProps) }
            }
        }

        return collected
    }

    // MARK: - Low-level Helpers

    private static func readUInt32(from data: Data, at offset: Int, littleEndian: Bool) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        if littleEndian {
            return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
        } else {
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
    }

    private static func readUInt64(from data: Data, at offset: Int, littleEndian: Bool) -> UInt64 {
        let low = UInt64(readUInt32(from: data, at: offset, littleEndian: littleEndian))
        let high = UInt64(readUInt32(from: data, at: offset + 4, littleEndian: littleEndian))
        if littleEndian {
            return low | (high << 32)
        } else {
            return (low << 32) | high
        }
    }

    private static func readFixedCString(from data: Data, at offset: Int, maxLength: Int) -> String {
        let end = min(data.count, offset + maxLength)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(maxLength)
        for i in offset..<end {
            let b = data[i]
            if b == 0 { break }
            bytes.append(b)
        }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    private static func formatUUID(_ bytes: [UInt8]) -> String {
        guard bytes.count == 16 else { return "" }
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let p1 = hex.prefix(8)
        let p2 = hex.dropFirst(8).prefix(4)
        let p3 = hex.dropFirst(12).prefix(4)
        let p4 = hex.dropFirst(16).prefix(4)
        let p5 = hex.dropFirst(20).prefix(12)
        return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
    }

    private static func architectureName(cpuType: Int32, cpuSubtype: Int32) -> String {
        switch cpuType {
        case CPU_TYPE_ARM64:
            if (cpuSubtype & ~Int32(bitPattern: UInt32(CPU_SUBTYPE_MASK))) == CPU_SUBTYPE_ARM64E {
                return "arm64e"
            }
            return "arm64"
        case CPU_TYPE_ARM64_32:
            return "arm64_32"
        case CPU_TYPE_ARM:
            return "armv7"
        case CPU_TYPE_X86_64:
            return "x86_64"
        case CPU_TYPE_I386:
            return "i386"
        default:
            return "cpu_\(cpuType)"
        }
    }

    private static func uniqueOrdered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where seen.insert(value).inserted {
            result.append(value)
        }
        return result
    }
}
