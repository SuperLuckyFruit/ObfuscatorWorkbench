import Foundation

public struct FileDiffEntry: Codable, Sendable, Equatable, Hashable {
    public var relativePath: String
    public var baselineSHA256: String?
    public var targetSHA256: String?
    public var changed: Bool
    public var status: String

    public init(
        relativePath: String,
        baselineSHA256: String? = nil,
        targetSHA256: String? = nil,
        changed: Bool,
        status: String
    ) {
        self.relativePath = relativePath
        self.baselineSHA256 = baselineSHA256
        self.targetSHA256 = targetSHA256
        self.changed = changed
        self.status = status
    }
}

public struct SymbolDiffEntry: Codable, Sendable, Equatable, Hashable {
    public var symbolName: String
    public var category: String // objc_class | objc_selector | swift_type | c_symbol | cstring
    public var status: String   // removed | added | unchanged
    public var location: String

    public init(
        symbolName: String,
        category: String,
        status: String,
        location: String
    ) {
        self.symbolName = symbolName
        self.category = category
        self.status = status
        self.location = location
    }
}

public struct DiffMetrics: Codable, Sendable, Equatable, Hashable {
    public var fileDiffScore: Double
    public var symbolDiffScore: Double
    public var cfgDiffScore: Double
    public var imageDiffScore: Double
    public var overallDiffScore: Double
    public var totalBaselineFiles: Int
    public var changedFilesCount: Int
    public var fileEntries: [FileDiffEntry]
    public var symbolEntries: [SymbolDiffEntry]
    public var matchedSymbolsCount: Int
    public var changedSymbolsCount: Int

    public init(
        fileDiffScore: Double,
        symbolDiffScore: Double,
        cfgDiffScore: Double,
        imageDiffScore: Double,
        overallDiffScore: Double,
        totalBaselineFiles: Int,
        changedFilesCount: Int,
        fileEntries: [FileDiffEntry] = [],
        symbolEntries: [SymbolDiffEntry] = [],
        matchedSymbolsCount: Int = 0,
        changedSymbolsCount: Int = 0
    ) {
        self.fileDiffScore = fileDiffScore
        self.symbolDiffScore = symbolDiffScore
        self.cfgDiffScore = cfgDiffScore
        self.imageDiffScore = imageDiffScore
        self.overallDiffScore = overallDiffScore
        self.totalBaselineFiles = totalBaselineFiles
        self.changedFilesCount = changedFilesCount
        self.fileEntries = fileEntries
        self.symbolEntries = symbolEntries
        self.matchedSymbolsCount = matchedSymbolsCount
        self.changedSymbolsCount = changedSymbolsCount
    }

    private enum CodingKeys: String, CodingKey {
        case fileDiffScore, symbolDiffScore, cfgDiffScore, imageDiffScore, overallDiffScore
        case totalBaselineFiles, changedFilesCount, fileEntries, symbolEntries
        case matchedSymbolsCount, changedSymbolsCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fileDiffScore = try c.decode(Double.self, forKey: .fileDiffScore)
        self.symbolDiffScore = try c.decode(Double.self, forKey: .symbolDiffScore)
        self.cfgDiffScore = try c.decode(Double.self, forKey: .cfgDiffScore)
        self.imageDiffScore = try c.decode(Double.self, forKey: .imageDiffScore)
        self.overallDiffScore = try c.decode(Double.self, forKey: .overallDiffScore)
        self.totalBaselineFiles = try c.decode(Int.self, forKey: .totalBaselineFiles)
        self.changedFilesCount = try c.decode(Int.self, forKey: .changedFilesCount)
        self.fileEntries = try c.decodeIfPresent([FileDiffEntry].self, forKey: .fileEntries) ?? []
        self.symbolEntries = try c.decodeIfPresent([SymbolDiffEntry].self, forKey: .symbolEntries) ?? []
        self.matchedSymbolsCount = try c.decodeIfPresent(Int.self, forKey: .matchedSymbolsCount) ?? 0
        self.changedSymbolsCount = try c.decodeIfPresent(Int.self, forKey: .changedSymbolsCount) ?? 0
    }
}

public struct ResidualRiskItem: Codable, Sendable, Equatable, Hashable {
    public var kind: String
    public var identifier: String
    public var location: String
    public var reason: String

    public init(
        kind: String,
        identifier: String,
        location: String,
        reason: String
    ) {
        self.kind = kind
        self.identifier = identifier
        self.location = location
        self.reason = reason
    }
}

public struct GateCheckResult: Codable, Sendable, Equatable, Hashable {
    public var gate: GateKind
    public var status: GateStatus
    public var summary: String
    public var failingArtifacts: [String]
    public var details: [String]

    public init(
        gate: GateKind,
        status: GateStatus,
        summary: String,
        failingArtifacts: [String] = [],
        details: [String] = []
    ) {
        self.gate = gate
        self.status = status
        self.summary = summary
        self.failingArtifacts = failingArtifacts
        self.details = details
    }
}

public struct IntegrityGateResult: Codable, Sendable, Equatable, Hashable {
    public var overallPassed: Bool
    public var signatureStatus: SignatureStatus
    public var gates: [GateCheckResult]

    public init(
        overallPassed: Bool,
        signatureStatus: SignatureStatus,
        gates: [GateCheckResult]
    ) {
        self.overallPassed = overallPassed
        self.signatureStatus = signatureStatus
        self.gates = gates
    }
}

public struct PrivacyFinding: Codable, Sendable, Equatable, Hashable {
    public var category: PrivacyCategory
    public var severity: PrivacySeverity
    public var identifier: String
    public var filePath: String
    public var message: String

    public init(
        category: PrivacyCategory,
        severity: PrivacySeverity,
        identifier: String,
        filePath: String,
        message: String
    ) {
        self.category = category
        self.severity = severity
        self.identifier = identifier
        self.filePath = filePath
        self.message = message
    }
}

public struct PrivacyAuditResult: Codable, Sendable, Equatable, Hashable {
    public var warningCount: Int
    public var criticalCount: Int
    public var findings: [PrivacyFinding]
    public var detectedThirdPartySDKs: [String]
    public var checkedUsageDescriptions: [String]
    public var checkedRequiredReasonAPIs: [String]

    public init(
        warningCount: Int = 0,
        criticalCount: Int = 0,
        findings: [PrivacyFinding] = [],
        detectedThirdPartySDKs: [String] = [],
        checkedUsageDescriptions: [String] = [],
        checkedRequiredReasonAPIs: [String] = []
    ) {
        self.warningCount = warningCount
        self.criticalCount = criticalCount
        self.findings = findings
        self.detectedThirdPartySDKs = detectedThirdPartySDKs
        self.checkedUsageDescriptions = checkedUsageDescriptions
        self.checkedRequiredReasonAPIs = checkedRequiredReasonAPIs
    }
}

public struct AuditReport: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var profileId: String?
    public var baselinePath: String
    public var targetPath: String
    public var diffMetrics: DiffMetrics
    public var residualRisks: [ResidualRiskItem]
    public var integrityResult: IntegrityGateResult
    public var privacyResult: PrivacyAuditResult
    public var createdAt: Int64

    public init(
        id: String,
        profileId: String? = nil,
        baselinePath: String,
        targetPath: String,
        diffMetrics: DiffMetrics,
        residualRisks: [ResidualRiskItem] = [],
        integrityResult: IntegrityGateResult,
        privacyResult: PrivacyAuditResult,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.profileId = profileId
        self.baselinePath = baselinePath
        self.targetPath = targetPath
        self.diffMetrics = diffMetrics
        self.residualRisks = residualRisks
        self.integrityResult = integrityResult
        self.privacyResult = privacyResult
        self.createdAt = createdAt
    }
}

public struct BuildExportOptions: Codable, Sendable, Equatable, Hashable {
    public var projectPath: String
    public var scheme: String
    public var configuration: String
    public var outputDirectory: String
    public var signingMode: SigningMode
    public var exportOptionsPlistPath: String?
    public var xcconfigPath: String?
    public var architecture: String

    public init(
        projectPath: String,
        scheme: String,
        configuration: String = "Release",
        outputDirectory: String,
        signingMode: SigningMode = .automatic,
        exportOptionsPlistPath: String? = nil,
        xcconfigPath: String? = nil,
        architecture: String = "arm64"
    ) {
        self.projectPath = projectPath
        self.scheme = scheme
        self.configuration = configuration
        self.outputDirectory = outputDirectory
        self.signingMode = signingMode
        self.exportOptionsPlistPath = exportOptionsPlistPath
        self.xcconfigPath = xcconfigPath
        self.architecture = architecture
    }
}

public struct BuildExportResult: Codable, Sendable, Equatable, Hashable {
    public var succeeded: Bool
    public var ipaPath: String?
    public var dsymPath: String?
    public var archivePath: String?
    public var appBundlePath: String?
    public var signingStatus: SignatureStatus
    public var warnings: [String]
    public var errors: [String]

    public init(
        succeeded: Bool,
        ipaPath: String? = nil,
        dsymPath: String? = nil,
        archivePath: String? = nil,
        appBundlePath: String? = nil,
        signingStatus: SignatureStatus = .unsigned,
        warnings: [String] = [],
        errors: [String] = []
    ) {
        self.succeeded = succeeded
        self.ipaPath = ipaPath
        self.dsymPath = dsymPath
        self.archivePath = archivePath
        self.appBundlePath = appBundlePath
        self.signingStatus = signingStatus
        self.warnings = warnings
        self.errors = errors
    }
}

public struct StackFrameResult: Codable, Sendable, Equatable, Hashable {
    public var rawLine: String
    public var frameIndex: Int?
    public var binaryName: String?
    public var address: String?
    public var obfuscatedSymbol: String?
    public var restoredSymbol: String?
    public var originalFile: String?
    public var originalLine: Int?

    public init(
        rawLine: String,
        frameIndex: Int? = nil,
        binaryName: String? = nil,
        address: String? = nil,
        obfuscatedSymbol: String? = nil,
        restoredSymbol: String? = nil,
        originalFile: String? = nil,
        originalLine: Int? = nil
    ) {
        self.rawLine = rawLine
        self.frameIndex = frameIndex
        self.binaryName = binaryName
        self.address = address
        self.obfuscatedSymbol = obfuscatedSymbol
        self.restoredSymbol = restoredSymbol
        self.originalFile = originalFile
        self.originalLine = originalLine
    }
}

public struct SymbolicationResult: Codable, Sendable, Equatable, Hashable {
    public var crashFilePath: String
    public var profileId: String
    public var binaryUUID: String?
    public var frames: [StackFrameResult]
    public var restoredText: String

    public init(
        crashFilePath: String,
        profileId: String,
        binaryUUID: String? = nil,
        frames: [StackFrameResult] = [],
        restoredText: String = ""
    ) {
        self.crashFilePath = crashFilePath
        self.profileId = profileId
        self.binaryUUID = binaryUUID
        self.frames = frames
        self.restoredText = restoredText
    }
}
