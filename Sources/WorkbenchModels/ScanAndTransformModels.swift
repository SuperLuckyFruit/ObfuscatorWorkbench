import Foundation

public struct SymbolCandidate: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var language: SymbolLanguage
    public var kind: SymbolKind
    public var originalName: String
    public var proposedName: String?
    public var riskFlags: [SymbolRiskFlag]
    public var excluded: Bool
    public var sourceFile: String?
    public var sourceLine: Int?
    public var referencedInFiles: [String]

    public init(
        id: String,
        language: SymbolLanguage,
        kind: SymbolKind,
        originalName: String,
        proposedName: String? = nil,
        riskFlags: [SymbolRiskFlag] = [],
        excluded: Bool = false,
        sourceFile: String? = nil,
        sourceLine: Int? = nil,
        referencedInFiles: [String] = []
    ) {
        self.id = id
        self.language = language
        self.kind = kind
        self.originalName = originalName
        self.proposedName = proposedName
        self.riskFlags = riskFlags
        self.excluded = excluded
        self.sourceFile = sourceFile
        self.sourceLine = sourceLine
        self.referencedInFiles = referencedInFiles
    }
}

public struct ScannedResource: Codable, Sendable, Equatable, Hashable {
    public var relativePath: String
    public var kind: ResourceKind
    public var sha256: String
    public var sizeBytes: Int64
    public var referencedBy: [String]

    public init(
        relativePath: String,
        kind: ResourceKind,
        sha256: String,
        sizeBytes: Int64,
        referencedBy: [String] = []
    ) {
        self.relativePath = relativePath
        self.kind = kind
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.referencedBy = referencedBy
    }
}

public struct SymbolMappingEntry: Codable, Sendable, Equatable, Hashable {
    public var id: Int64?
    public var profileId: String
    public var language: SymbolLanguage
    public var symbolKind: SymbolKind
    public var originalName: String
    public var obfuscatedName: String
    public var riskFlags: [SymbolRiskFlag]
    public var excluded: Bool
    public var sourceFile: String?
    public var sourceLine: Int64?

    public init(
        id: Int64? = nil,
        profileId: String,
        language: SymbolLanguage,
        symbolKind: SymbolKind,
        originalName: String,
        obfuscatedName: String,
        riskFlags: [SymbolRiskFlag] = [],
        excluded: Bool = false,
        sourceFile: String? = nil,
        sourceLine: Int64? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.language = language
        self.symbolKind = symbolKind
        self.originalName = originalName
        self.obfuscatedName = obfuscatedName
        self.riskFlags = riskFlags
        self.excluded = excluded
        self.sourceFile = sourceFile
        self.sourceLine = sourceLine
    }
}

public struct ResourceMappingEntry: Codable, Sendable, Equatable, Hashable {
    public var id: Int64?
    public var profileId: String
    public var resourceKind: ResourceKind
    public var originalPath: String
    public var obfuscatedPath: String
    public var originalSHA256: String?
    public var obfuscatedSHA256: String?

    public init(
        id: Int64? = nil,
        profileId: String,
        resourceKind: ResourceKind,
        originalPath: String,
        obfuscatedPath: String,
        originalSHA256: String? = nil,
        obfuscatedSHA256: String? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.resourceKind = resourceKind
        self.originalPath = originalPath
        self.obfuscatedPath = obfuscatedPath
        self.originalSHA256 = originalSHA256
        self.obfuscatedSHA256 = obfuscatedSHA256
    }
}

public struct SourceTransformPlan: Codable, Sendable, Equatable, Hashable {
    public var profile: ObfuscationProfile
    public var symbolMappings: [SymbolMappingEntry]
    public var resourceMappings: [ResourceMappingEntry]
    public var excludedPatterns: [WhitelistRule]
    public var options: ObfuscationOptions
    public var obfuscationSeed: String

    public init(
        profile: ObfuscationProfile,
        symbolMappings: [SymbolMappingEntry] = [],
        resourceMappings: [ResourceMappingEntry] = [],
        excludedPatterns: [WhitelistRule] = [],
        options: ObfuscationOptions? = nil,
        obfuscationSeed: String? = nil
    ) {
        self.profile = profile
        self.symbolMappings = symbolMappings
        self.resourceMappings = resourceMappings
        self.excludedPatterns = excludedPatterns
        self.options = options ?? profile.options
        self.obfuscationSeed = obfuscationSeed ?? profile.randomSeed
    }
}

public struct SourceTransformResult: Codable, Sendable, Equatable, Hashable {
    public var transformedFiles: [String]
    public var symbolMappingsApplied: [SymbolMappingEntry]
    public var codableTypesPatched: [String]
    public var bridgedSymbolsSynced: [String]
    public var warnings: [String]

    public init(
        transformedFiles: [String] = [],
        symbolMappingsApplied: [SymbolMappingEntry] = [],
        codableTypesPatched: [String] = [],
        bridgedSymbolsSynced: [String] = [],
        warnings: [String] = []
    ) {
        self.transformedFiles = transformedFiles
        self.symbolMappingsApplied = symbolMappingsApplied
        self.codableTypesPatched = codableTypesPatched
        self.bridgedSymbolsSynced = bridgedSymbolsSynced
        self.warnings = warnings
    }
}

public struct ScanResult: Codable, Sendable, Equatable, Hashable {
    public var inputPath: String
    public var projectKind: ProjectKind
    public var channel: ObfuscationChannel
    public var symbols: [SymbolCandidate]
    public var resources: [ScannedResource]
    public var highRiskWarnings: [String]
    public var detectedThirdPartySDKs: [String]

    public init(
        inputPath: String,
        projectKind: ProjectKind,
        channel: ObfuscationChannel,
        symbols: [SymbolCandidate] = [],
        resources: [ScannedResource] = [],
        highRiskWarnings: [String] = [],
        detectedThirdPartySDKs: [String] = []
    ) {
        self.inputPath = inputPath
        self.projectKind = projectKind
        self.channel = channel
        self.symbols = symbols
        self.resources = resources
        self.highRiskWarnings = highRiskWarnings
        self.detectedThirdPartySDKs = detectedThirdPartySDKs
    }
}
