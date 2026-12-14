import Foundation

public struct MachOSectionSummary: Codable, Sendable, Equatable, Hashable {
    public var segmentName: String
    public var sectionName: String
    public var vmAddress: UInt64
    public var size: UInt64
    public var fileOffset: UInt32
    public var align: UInt32
    public var flags: UInt32

    public var fullName: String {
        "\(segmentName),\(sectionName)"
    }

    public init(
        segmentName: String,
        sectionName: String,
        vmAddress: UInt64,
        size: UInt64,
        fileOffset: UInt32,
        align: UInt32,
        flags: UInt32
    ) {
        self.segmentName = segmentName
        self.sectionName = sectionName
        self.vmAddress = vmAddress
        self.size = size
        self.fileOffset = fileOffset
        self.align = align
        self.flags = flags
    }
}

public enum MachOStringSectionKind: String, Codable, Sendable, Equatable, Hashable {
    case objcClassName = "objc_classname"
    case objcMethodName = "objc_methname"
    case cString = "cstring"
    case swiftNominalName = "swift_nominal_name"
    case swiftModuleName = "swift_module_name"
}

public struct MachOStringLocation: Codable, Sendable, Equatable, Hashable {
    public var kind: MachOStringSectionKind
    public var sectionKey: String
    public var fileOffset: UInt64
    public var vmAddress: UInt64
    public var byteLength: Int
    public var value: String

    public init(
        kind: MachOStringSectionKind,
        sectionKey: String,
        fileOffset: UInt64,
        vmAddress: UInt64,
        byteLength: Int,
        value: String
    ) {
        self.kind = kind
        self.sectionKey = sectionKey
        self.fileOffset = fileOffset
        self.vmAddress = vmAddress
        self.byteLength = byteLength
        self.value = value
    }
}

public struct SwiftTypeDescriptorEntry: Codable, Sendable, Equatable, Hashable {
    public var swift5TypesFileOffset: UInt64
    public var descriptorFileOffset: UInt64
    public var descriptorVMAddress: UInt64
    public var descriptorKind: UInt32
    public var name: String
    public var nameFileOffset: UInt64
    public var nameByteLength: Int
    public var nameSectionKey: String
    public var parentModuleName: String?
    public var parentNameFileOffset: UInt64?
    public var parentNameByteLength: Int?
    public var parentNameSectionKey: String?

    public init(
        swift5TypesFileOffset: UInt64,
        descriptorFileOffset: UInt64,
        descriptorVMAddress: UInt64,
        descriptorKind: UInt32,
        name: String,
        nameFileOffset: UInt64,
        nameByteLength: Int,
        nameSectionKey: String,
        parentModuleName: String? = nil,
        parentNameFileOffset: UInt64? = nil,
        parentNameByteLength: Int? = nil,
        parentNameSectionKey: String? = nil
    ) {
        self.swift5TypesFileOffset = swift5TypesFileOffset
        self.descriptorFileOffset = descriptorFileOffset
        self.descriptorVMAddress = descriptorVMAddress
        self.descriptorKind = descriptorKind
        self.name = name
        self.nameFileOffset = nameFileOffset
        self.nameByteLength = nameByteLength
        self.nameSectionKey = nameSectionKey
        self.parentModuleName = parentModuleName
        self.parentNameFileOffset = parentNameFileOffset
        self.parentNameByteLength = parentNameByteLength
        self.parentNameSectionKey = parentNameSectionKey
    }
}

public struct MachOArchitectureSummary: Codable, Sendable, Equatable, Hashable {
    public var cpuType: Int32
    public var cpuSubtype: Int32
    public var archName: String
    public var is64Bit: Bool
    public var sliceOffset: UInt64
    public var sliceSize: UInt64
    public var isEncrypted: Bool
    public var cryptId: UInt32
    public var hasCodeSignature: Bool
    public var uuid: String?
    public var hasDWARFSegments: Bool
    public var sections: [MachOSectionSummary]
    public var textSectionSize: UInt64
    public var textInstructionWords: [UInt32]
    public var functionStarts: [UInt64]
    public var objcClasses: [String]
    public var objcSelectors: [String]
    public var userDefinedObjCSelectors: [String]
    public var hasObjCClassListSection: Bool
    public var cstrings: [String]
    public var swiftTypeNames: [String]
    public var swiftNominalTypeEntries: [SwiftTypeDescriptorEntry]
    public var swiftTypeRefs: [String]
    public var importedSymbols: [String]
    public var definedSymbols: [String]
    public var stringLocations: [MachOStringLocation]

    public init(
        cpuType: Int32,
        cpuSubtype: Int32,
        archName: String,
        is64Bit: Bool,
        sliceOffset: UInt64,
        sliceSize: UInt64,
        isEncrypted: Bool,
        cryptId: UInt32,
        hasCodeSignature: Bool,
        uuid: String?,
        hasDWARFSegments: Bool,
        sections: [MachOSectionSummary],
        textSectionSize: UInt64,
        textInstructionWords: [UInt32],
        functionStarts: [UInt64],
        objcClasses: [String],
        objcSelectors: [String],
        userDefinedObjCSelectors: [String] = [],
        hasObjCClassListSection: Bool = false,
        cstrings: [String],
        swiftTypeNames: [String],
        swiftNominalTypeEntries: [SwiftTypeDescriptorEntry],
        swiftTypeRefs: [String],
        importedSymbols: [String],
        definedSymbols: [String],
        stringLocations: [MachOStringLocation]
    ) {
        self.cpuType = cpuType
        self.cpuSubtype = cpuSubtype
        self.archName = archName
        self.is64Bit = is64Bit
        self.sliceOffset = sliceOffset
        self.sliceSize = sliceSize
        self.isEncrypted = isEncrypted
        self.cryptId = cryptId
        self.hasCodeSignature = hasCodeSignature
        self.uuid = uuid
        self.hasDWARFSegments = hasDWARFSegments
        self.sections = sections
        self.textSectionSize = textSectionSize
        self.textInstructionWords = textInstructionWords
        self.functionStarts = functionStarts
        self.objcClasses = objcClasses
        self.objcSelectors = objcSelectors
        self.userDefinedObjCSelectors = userDefinedObjCSelectors
        self.hasObjCClassListSection = hasObjCClassListSection
        self.cstrings = cstrings
        self.swiftTypeNames = swiftTypeNames
        self.swiftNominalTypeEntries = swiftNominalTypeEntries
        self.swiftTypeRefs = swiftTypeRefs
        self.importedSymbols = importedSymbols
        self.definedSymbols = definedSymbols
        self.stringLocations = stringLocations
    }
}

public struct MachOInspectionResult: Codable, Sendable, Equatable, Hashable {
    public var filePath: String
    public var isFat: Bool
    public var architectures: [MachOArchitectureSummary]

    public init(filePath: String, isFat: Bool, architectures: [MachOArchitectureSummary]) {
        self.filePath = filePath
        self.isFat = isFat
        self.architectures = architectures
    }

    public var primaryArchitecture: MachOArchitectureSummary? {
        architectures.first(where: { $0.archName == "arm64" })
            ?? architectures.first(where: { $0.archName == "arm64e" })
            ?? architectures.first
    }

    public var isEncrypted: Bool {
        architectures.contains(where: \.isEncrypted)
    }

    public var hasCodeSignature: Bool {
        architectures.contains(where: \.hasCodeSignature)
    }

    public var allObjCClasses: [String] {
        uniqueOrdered(architectures.flatMap(\.objcClasses))
    }

    public var allObjCSelectors: [String] {
        uniqueOrdered(architectures.flatMap(\.objcSelectors))
    }

    public var allUserDefinedObjCSelectors: [String] {
        uniqueOrdered(architectures.flatMap(\.userDefinedObjCSelectors))
    }

    public var hasObjCClassListSection: Bool {
        architectures.contains(where: \.hasObjCClassListSection)
    }

    public var allCStrings: [String] {
        uniqueOrdered(architectures.flatMap(\.cstrings))
    }

    public var allSwiftTypeNames: [String] {
        uniqueOrdered(architectures.flatMap(\.swiftTypeNames))
    }

    public var allDefinedSymbols: [String] {
        uniqueOrdered(architectures.flatMap(\.definedSymbols))
    }

    public var allImportedSymbols: [String] {
        uniqueOrdered(architectures.flatMap(\.importedSymbols))
    }

    private func uniqueOrdered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where seen.insert(value).inserted {
            result.append(value)
        }
        return result
    }
}

public struct MachOPatchRequest: Codable, Sendable, Equatable, Hashable {
    public var symbolMappings: [String: String]
    public var patchObjCClasses: Bool
    public var patchObjCSelectors: Bool
    public var patchSwiftTypeNames: Bool
    public var patchCStrings: Bool
    public var syncObjCGetterSetterPairs: Bool
    public var stripDWARF: Bool

    public init(
        symbolMappings: [String: String],
        patchObjCClasses: Bool = true,
        patchObjCSelectors: Bool = true,
        patchSwiftTypeNames: Bool = true,
        patchCStrings: Bool = true,
        syncObjCGetterSetterPairs: Bool = true,
        stripDWARF: Bool = false
    ) {
        self.symbolMappings = symbolMappings
        self.patchObjCClasses = patchObjCClasses
        self.patchObjCSelectors = patchObjCSelectors
        self.patchSwiftTypeNames = patchSwiftTypeNames
        self.patchCStrings = patchCStrings
        self.syncObjCGetterSetterPairs = syncObjCGetterSetterPairs
        self.stripDWARF = stripDWARF
    }
}

public struct MachOPatchResult: Codable, Sendable, Equatable, Hashable {
    public var binaryPath: String
    public var appliedMappings: [String: String]
    public var patchedLocationsCount: Int
    public var patchedOffsets: [UInt64]
    public var strippedDWARF: Bool

    public init(
        binaryPath: String,
        appliedMappings: [String: String],
        patchedLocationsCount: Int,
        patchedOffsets: [UInt64],
        strippedDWARF: Bool
    ) {
        self.binaryPath = binaryPath
        self.appliedMappings = appliedMappings
        self.patchedLocationsCount = patchedLocationsCount
        self.patchedOffsets = patchedOffsets
        self.strippedDWARF = strippedDWARF
    }
}
