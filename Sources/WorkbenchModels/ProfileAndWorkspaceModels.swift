import Foundation

public struct ProjectWorkspace: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var rootPath: String
    public var projectKind: ProjectKind
    public var createdAt: Int64
    public var updatedAt: Int64

    public init(
        id: String,
        name: String,
        rootPath: String,
        projectKind: ProjectKind,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970),
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.name = name
        self.rootPath = rootPath
        self.projectKind = projectKind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ObfuscationOptions: Codable, Sendable, Equatable, Hashable {
    public var renameClasses: Bool
    public var renameMethods: Bool
    public var renameProperties: Bool
    public var renameLocalVariables: Bool
    public var renameFilesAndDirectories: Bool
    public var regenerateProjectUUIDs: Bool
    public var encryptStrings: Bool
    public var functionSplitting: Bool
    public var controlFlowObfuscation: Bool
    public var antiDCEInjection: Bool
    public var antiDCEClassCount: Int
    public var stripComments: Bool
    public var stripDWARF: Bool
    public var mutateImages: Bool
    public var mutateMediaFiles: Bool
    public var imageMutationMode: ImageMutationMode
    public var lsbWatermarkText: String?
    public var pixelStdDev: Double
    public var obfuscateJS: Bool
    public var compressHTMLCSSJS: Bool
    public var syncCodableCodingKeys: Bool
    public var namingStrategy: NamingStrategy
    public var vocabularyPackName: String
    public var customPrefix: String
    public var syncReferencesInWhitelistedFiles: Bool
    public var obfuscateLocalizationKeys: Bool
    public var shuffleMethodOrder: Bool
    public var perturbUIColors: Bool
    public var preferExternalJSObfuscator: Bool
    public var encryptOfflineWebResources: Bool
    public var newProjectName: String?
    public var newBundleIdentifier: String?
    public var newDisplayName: String?
    public var newMarketingVersion: String?
    public var newBuildVersion: String?

    public init(
        renameClasses: Bool = true,
        renameMethods: Bool = true,
        renameProperties: Bool = true,
        renameLocalVariables: Bool = true,
        renameFilesAndDirectories: Bool = false,
        regenerateProjectUUIDs: Bool = true,
        encryptStrings: Bool = true,
        functionSplitting: Bool = false,
        controlFlowObfuscation: Bool = false,
        antiDCEInjection: Bool = true,
        antiDCEClassCount: Int = 2,
        stripComments: Bool = true,
        stripDWARF: Bool = false,
        mutateImages: Bool = true,
        mutateMediaFiles: Bool = true,
        imageMutationMode: ImageMutationMode = .containerMetadata,
        lsbWatermarkText: String? = nil,
        pixelStdDev: Double = 2.0,
        obfuscateJS: Bool = true,
        compressHTMLCSSJS: Bool = true,
        syncCodableCodingKeys: Bool = true,
        namingStrategy: NamingStrategy = .naturalVocabulary,
        vocabularyPackName: String = "builtin_default",
        customPrefix: String = "",
        syncReferencesInWhitelistedFiles: Bool = true,
        obfuscateLocalizationKeys: Bool = false,
        shuffleMethodOrder: Bool = false,
        perturbUIColors: Bool = false,
        preferExternalJSObfuscator: Bool = false,
        encryptOfflineWebResources: Bool = false,
        newProjectName: String? = nil,
        newBundleIdentifier: String? = nil,
        newDisplayName: String? = nil,
        newMarketingVersion: String? = nil,
        newBuildVersion: String? = nil
    ) {
        self.renameClasses = renameClasses
        self.renameMethods = renameMethods
        self.renameProperties = renameProperties
        self.renameLocalVariables = renameLocalVariables
        self.renameFilesAndDirectories = renameFilesAndDirectories
        self.regenerateProjectUUIDs = regenerateProjectUUIDs
        self.encryptStrings = encryptStrings
        self.functionSplitting = functionSplitting
        self.controlFlowObfuscation = controlFlowObfuscation
        self.antiDCEInjection = antiDCEInjection
        self.antiDCEClassCount = antiDCEClassCount
        self.stripComments = stripComments
        self.stripDWARF = stripDWARF
        self.mutateImages = mutateImages
        self.mutateMediaFiles = mutateMediaFiles
        self.imageMutationMode = imageMutationMode
        self.lsbWatermarkText = lsbWatermarkText
        self.pixelStdDev = pixelStdDev
        self.obfuscateJS = obfuscateJS
        self.compressHTMLCSSJS = compressHTMLCSSJS
        self.syncCodableCodingKeys = syncCodableCodingKeys
        self.namingStrategy = namingStrategy
        self.vocabularyPackName = vocabularyPackName
        self.customPrefix = customPrefix
        self.syncReferencesInWhitelistedFiles = syncReferencesInWhitelistedFiles
        self.obfuscateLocalizationKeys = obfuscateLocalizationKeys
        self.shuffleMethodOrder = shuffleMethodOrder
        self.perturbUIColors = perturbUIColors
        self.preferExternalJSObfuscator = preferExternalJSObfuscator
        self.encryptOfflineWebResources = encryptOfflineWebResources
        self.newProjectName = newProjectName
        self.newBundleIdentifier = newBundleIdentifier
        self.newDisplayName = newDisplayName
        self.newMarketingVersion = newMarketingVersion
        self.newBuildVersion = newBuildVersion
    }

    private enum CodingKeys: String, CodingKey {
        case renameClasses
        case renameMethods
        case renameProperties
        case renameLocalVariables
        case renameFilesAndDirectories
        case regenerateProjectUUIDs
        case encryptStrings
        case functionSplitting
        case controlFlowObfuscation
        case antiDCEInjection
        case antiDCEClassCount
        case stripComments
        case stripDWARF
        case mutateImages
        case mutateMediaFiles
        case imageMutationMode
        case lsbWatermarkText
        case pixelStdDev
        case obfuscateJS
        case compressHTMLCSSJS
        case syncCodableCodingKeys
        case namingStrategy
        case vocabularyPackName
        case customPrefix
        case syncReferencesInWhitelistedFiles
        case obfuscateLocalizationKeys
        case shuffleMethodOrder
        case perturbUIColors
        case preferExternalJSObfuscator
        case encryptOfflineWebResources
        case newProjectName
        case newBundleIdentifier
        case newDisplayName
        case newMarketingVersion
        case newBuildVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ObfuscationOptions()
        self.renameClasses = try container.decodeIfPresent(Bool.self, forKey: .renameClasses) ?? defaults.renameClasses
        self.renameMethods = try container.decodeIfPresent(Bool.self, forKey: .renameMethods) ?? defaults.renameMethods
        self.renameProperties = try container.decodeIfPresent(Bool.self, forKey: .renameProperties) ?? defaults.renameProperties
        self.renameLocalVariables = try container.decodeIfPresent(Bool.self, forKey: .renameLocalVariables) ?? defaults.renameLocalVariables
        self.renameFilesAndDirectories = try container.decodeIfPresent(Bool.self, forKey: .renameFilesAndDirectories) ?? defaults.renameFilesAndDirectories
        self.regenerateProjectUUIDs = try container.decodeIfPresent(Bool.self, forKey: .regenerateProjectUUIDs) ?? defaults.regenerateProjectUUIDs
        self.encryptStrings = try container.decodeIfPresent(Bool.self, forKey: .encryptStrings) ?? defaults.encryptStrings
        self.functionSplitting = try container.decodeIfPresent(Bool.self, forKey: .functionSplitting) ?? defaults.functionSplitting
        self.controlFlowObfuscation = try container.decodeIfPresent(Bool.self, forKey: .controlFlowObfuscation) ?? defaults.controlFlowObfuscation
        self.antiDCEInjection = try container.decodeIfPresent(Bool.self, forKey: .antiDCEInjection) ?? defaults.antiDCEInjection
        self.antiDCEClassCount = try container.decodeIfPresent(Int.self, forKey: .antiDCEClassCount) ?? defaults.antiDCEClassCount
        self.stripComments = try container.decodeIfPresent(Bool.self, forKey: .stripComments) ?? defaults.stripComments
        self.stripDWARF = try container.decodeIfPresent(Bool.self, forKey: .stripDWARF) ?? defaults.stripDWARF
        self.mutateImages = try container.decodeIfPresent(Bool.self, forKey: .mutateImages) ?? defaults.mutateImages
        self.mutateMediaFiles = try container.decodeIfPresent(Bool.self, forKey: .mutateMediaFiles) ?? defaults.mutateMediaFiles
        self.imageMutationMode = try container.decodeIfPresent(ImageMutationMode.self, forKey: .imageMutationMode) ?? defaults.imageMutationMode
        self.lsbWatermarkText = try container.decodeIfPresent(String.self, forKey: .lsbWatermarkText)
        self.pixelStdDev = try container.decodeIfPresent(Double.self, forKey: .pixelStdDev) ?? defaults.pixelStdDev
        self.obfuscateJS = try container.decodeIfPresent(Bool.self, forKey: .obfuscateJS) ?? defaults.obfuscateJS
        self.compressHTMLCSSJS = try container.decodeIfPresent(Bool.self, forKey: .compressHTMLCSSJS) ?? defaults.compressHTMLCSSJS
        self.syncCodableCodingKeys = try container.decodeIfPresent(Bool.self, forKey: .syncCodableCodingKeys) ?? defaults.syncCodableCodingKeys
        self.namingStrategy = try container.decodeIfPresent(NamingStrategy.self, forKey: .namingStrategy) ?? defaults.namingStrategy
        self.vocabularyPackName = try container.decodeIfPresent(String.self, forKey: .vocabularyPackName) ?? defaults.vocabularyPackName
        self.customPrefix = try container.decodeIfPresent(String.self, forKey: .customPrefix) ?? defaults.customPrefix
        self.syncReferencesInWhitelistedFiles = try container.decodeIfPresent(Bool.self, forKey: .syncReferencesInWhitelistedFiles) ?? defaults.syncReferencesInWhitelistedFiles
        self.obfuscateLocalizationKeys = try container.decodeIfPresent(Bool.self, forKey: .obfuscateLocalizationKeys) ?? defaults.obfuscateLocalizationKeys
        self.shuffleMethodOrder = try container.decodeIfPresent(Bool.self, forKey: .shuffleMethodOrder) ?? defaults.shuffleMethodOrder
        self.perturbUIColors = try container.decodeIfPresent(Bool.self, forKey: .perturbUIColors) ?? defaults.perturbUIColors
        self.preferExternalJSObfuscator = try container.decodeIfPresent(Bool.self, forKey: .preferExternalJSObfuscator) ?? defaults.preferExternalJSObfuscator
        self.encryptOfflineWebResources = try container.decodeIfPresent(Bool.self, forKey: .encryptOfflineWebResources) ?? defaults.encryptOfflineWebResources
        self.newProjectName = try container.decodeIfPresent(String.self, forKey: .newProjectName)
        self.newBundleIdentifier = try container.decodeIfPresent(String.self, forKey: .newBundleIdentifier)
        self.newDisplayName = try container.decodeIfPresent(String.self, forKey: .newDisplayName)
        self.newMarketingVersion = try container.decodeIfPresent(String.self, forKey: .newMarketingVersion)
        self.newBuildVersion = try container.decodeIfPresent(String.self, forKey: .newBuildVersion)
    }
}

public struct LLVMIRPassFlags: Codable, Sendable, Equatable, Hashable {
    public var controlFlowFlattening: Bool
    public var bogusControlFlow: Bool
    public var instructionSubstitution: Bool
    public var stringEncryption: Bool
    public var indirectBranch: Bool
    public var indirectCall: Bool
    public var indirectGlobalVariable: Bool
    public var antiClassDump: Bool
    public var antiDebug: Bool
    public var symbolObfuscation: Bool
    public var functionWrapper: Bool
    public var constantEncryption: Bool

    public init(
        controlFlowFlattening: Bool = false,
        bogusControlFlow: Bool = false,
        instructionSubstitution: Bool = false,
        stringEncryption: Bool = false,
        indirectBranch: Bool = false,
        indirectCall: Bool = false,
        indirectGlobalVariable: Bool = false,
        antiClassDump: Bool = false,
        antiDebug: Bool = false,
        symbolObfuscation: Bool = false,
        functionWrapper: Bool = false,
        constantEncryption: Bool = false
    ) {
        self.controlFlowFlattening = controlFlowFlattening
        self.bogusControlFlow = bogusControlFlow
        self.instructionSubstitution = instructionSubstitution
        self.stringEncryption = stringEncryption
        self.indirectBranch = indirectBranch
        self.indirectCall = indirectCall
        self.indirectGlobalVariable = indirectGlobalVariable
        self.antiClassDump = antiClassDump
        self.antiDebug = antiDebug
        self.symbolObfuscation = symbolObfuscation
        self.functionWrapper = functionWrapper
        self.constantEncryption = constantEncryption
    }

    public var enabledPassNames: [String] {
        var names: [String] = []
        if controlFlowFlattening { names.append("fla") }
        if bogusControlFlow { names.append("bcf") }
        if instructionSubstitution { names.append("sub") }
        if stringEncryption { names.append("sobf") }
        if indirectBranch { names.append("ibr") }
        if indirectCall { names.append("icall") }
        if indirectGlobalVariable { names.append("igv") }
        if antiClassDump { names.append("acd") }
        if antiDebug { names.append("adbg") }
        if symbolObfuscation { names.append("sym") }
        if functionWrapper { names.append("fw") }
        if constantEncryption { names.append("cenc") }
        return names
    }
}

public struct LLVMPassConfig: Codable, Sendable, Equatable, Hashable {
    public var dylibPath: String?
    public var otherCFlags: [String]
    public var otherCPlusPlusFlags: [String]
    public var otherSwiftFlags: [String]
    public var mllvmFlags: [String]
    public var enabled: Bool
    public var targetName: String?
    public var irPasses: LLVMIRPassFlags?

    public init(
        dylibPath: String? = nil,
        otherCFlags: [String] = [],
        otherCPlusPlusFlags: [String] = [],
        otherSwiftFlags: [String] = [],
        mllvmFlags: [String] = [],
        enabled: Bool = false,
        targetName: String? = nil,
        irPasses: LLVMIRPassFlags? = nil
    ) {
        self.dylibPath = dylibPath
        self.otherCFlags = otherCFlags
        self.otherCPlusPlusFlags = otherCPlusPlusFlags
        self.otherSwiftFlags = otherSwiftFlags
        self.mllvmFlags = mllvmFlags
        self.enabled = enabled
        self.targetName = targetName
        self.irPasses = irPasses
    }

    private enum CodingKeys: String, CodingKey {
        case dylibPath
        case otherCFlags
        case otherCPlusPlusFlags
        case otherSwiftFlags
        case mllvmFlags
        case enabled
        case targetName
        case irPasses
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dylibPath = try c.decodeIfPresent(String.self, forKey: .dylibPath)
        self.otherCFlags = try c.decodeIfPresent([String].self, forKey: .otherCFlags) ?? []
        self.otherCPlusPlusFlags = try c.decodeIfPresent([String].self, forKey: .otherCPlusPlusFlags) ?? []
        self.otherSwiftFlags = try c.decodeIfPresent([String].self, forKey: .otherSwiftFlags) ?? []
        self.mllvmFlags = try c.decodeIfPresent([String].self, forKey: .mllvmFlags) ?? []
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.targetName = try c.decodeIfPresent(String.self, forKey: .targetName)
        self.irPasses = try c.decodeIfPresent(LLVMIRPassFlags.self, forKey: .irPasses)
    }
}

public struct ObfuscationProfile: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var projectId: String
    public var name: String
    public var channel: ObfuscationChannel
    public var workspaceMode: WorkspaceMode
    public var complianceTier: ComplianceTier
    public var runtimeMode: RuntimeProtectionMode
    public var randomSeed: String
    public var reuseFixedMapping: Bool
    public var llvmPassConfig: LLVMPassConfig?
    public var options: ObfuscationOptions
    public var createdAt: Int64

    public init(
        id: String,
        projectId: String,
        name: String,
        channel: ObfuscationChannel = .source,
        workspaceMode: WorkspaceMode = .clone,
        complianceTier: ComplianceTier = .appstoreCompliant,
        runtimeMode: RuntimeProtectionMode = .polymorphicInline,
        randomSeed: String = UUID().uuidString,
        reuseFixedMapping: Bool = true,
        llvmPassConfig: LLVMPassConfig? = nil,
        options: ObfuscationOptions = ObfuscationOptions(),
        createdAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.projectId = projectId
        self.name = name
        self.channel = channel
        self.workspaceMode = workspaceMode
        self.complianceTier = complianceTier
        self.runtimeMode = runtimeMode
        self.randomSeed = randomSeed
        self.reuseFixedMapping = reuseFixedMapping
        self.llvmPassConfig = llvmPassConfig
        self.options = options
        self.createdAt = createdAt
    }
}

public struct SnapshotRecord: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var projectId: String
    public var profileId: String
    public var backupPath: String
    public var manifestSHA256: String
    public var createdAt: Int64

    public init(
        id: String,
        projectId: String,
        profileId: String,
        backupPath: String,
        manifestSHA256: String,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.projectId = projectId
        self.profileId = profileId
        self.backupPath = backupPath
        self.manifestSHA256 = manifestSHA256
        self.createdAt = createdAt
    }
}

public struct WhitelistRule: Codable, Sendable, Equatable, Hashable {
    public var id: Int64?
    public var profileId: String
    public var scope: WhitelistScope
    public var pattern: String
    public var isWildcard: Bool
    public var note: String?

    public init(
        id: Int64? = nil,
        profileId: String,
        scope: WhitelistScope,
        pattern: String,
        isWildcard: Bool = false,
        note: String? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.scope = scope
        self.pattern = pattern
        self.isWildcard = isWildcard
        self.note = note
    }
}
