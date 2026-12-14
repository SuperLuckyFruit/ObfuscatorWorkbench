import Foundation
import WorkbenchModels

public enum VocabRole: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case prefix = "prefix"
    case verb = "verb"
    case noun = "noun"
    case domain = "domain"
}

public struct VocabTokenRecord: Codable, Sendable, Equatable, Hashable {
    public var id: Int64?
    public var packName: String
    public var role: String
    public var token: String

    public init(
        id: Int64? = nil,
        packName: String,
        role: String,
        token: String
    ) {
        self.id = id
        self.packName = packName
        self.role = role
        self.token = token
    }

    public init(
        id: Int64? = nil,
        packName: String,
        role: VocabRole,
        token: String
    ) {
        self.id = id
        self.packName = packName
        self.role = role.rawValue
        self.token = token
    }
}

public struct AuditReportRecord: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var profileId: String?
    public var baselinePath: String
    public var targetPath: String
    public var diffScore: Double
    public var integrityPassed: Bool
    public var privacyWarnings: Int
    public var reportJsonPath: String
    public var reportHtmlPath: String?
    public var createdAt: Int64

    public init(
        id: String,
        profileId: String? = nil,
        baselinePath: String,
        targetPath: String,
        diffScore: Double,
        integrityPassed: Bool,
        privacyWarnings: Int,
        reportJsonPath: String,
        reportHtmlPath: String? = nil,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.profileId = profileId
        self.baselinePath = baselinePath
        self.targetPath = targetPath
        self.diffScore = diffScore
        self.integrityPassed = integrityPassed
        self.privacyWarnings = privacyWarnings
        self.reportJsonPath = reportJsonPath
        self.reportHtmlPath = reportHtmlPath
        self.createdAt = createdAt
    }

    public init(
        report: AuditReport,
        reportJsonPath: String,
        reportHtmlPath: String? = nil
    ) {
        self.id = report.id
        self.profileId = report.profileId
        self.baselinePath = report.baselinePath
        self.targetPath = report.targetPath
        self.diffScore = report.diffMetrics.overallDiffScore
        self.integrityPassed = report.integrityResult.overallPassed
        self.privacyWarnings = report.privacyResult.warningCount + report.privacyResult.criticalCount
        self.reportJsonPath = reportJsonPath
        self.reportHtmlPath = reportHtmlPath
        self.createdAt = report.createdAt
    }
}

public struct SnapshotFileEntry: Codable, Sendable, Equatable, Hashable {
    public var relativePath: String
    public var sha256: String
    public var sizeBytes: Int64
    public var posixPermissions: Int?

    public init(
        relativePath: String,
        sha256: String,
        sizeBytes: Int64,
        posixPermissions: Int? = nil
    ) {
        self.relativePath = relativePath
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.posixPermissions = posixPermissions
    }
}

public struct PortableProfileBundle: Codable, Sendable, Equatable, Hashable {
    public var schemaVersion: Int
    public var exportedAt: Int64
    public var profile: ObfuscationProfile
    public var whitelistRules: [WhitelistRule]
    public var symbolMappings: [SymbolMappingEntry]
    public var resourceMappings: [ResourceMappingEntry]
    public var vocabTokens: [VocabTokenRecord]

    public init(
        schemaVersion: Int = 1,
        exportedAt: Int64 = Int64(Date().timeIntervalSince1970),
        profile: ObfuscationProfile,
        whitelistRules: [WhitelistRule] = [],
        symbolMappings: [SymbolMappingEntry] = [],
        resourceMappings: [ResourceMappingEntry] = [],
        vocabTokens: [VocabTokenRecord] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.profile = profile
        self.whitelistRules = whitelistRules
        self.symbolMappings = symbolMappings
        self.resourceMappings = resourceMappings
        self.vocabTokens = vocabTokens
    }
}

public struct SnapshotManifest: Codable, Sendable, Equatable, Hashable {
    public var snapshotId: String
    public var projectId: String
    public var profileId: String
    public var sourcePath: String
    public var createdAt: Int64
    public var files: [SnapshotFileEntry]
    public var directories: [String]

    public init(
        snapshotId: String,
        projectId: String,
        profileId: String,
        sourcePath: String,
        createdAt: Int64,
        files: [SnapshotFileEntry],
        directories: [String]
    ) {
        self.snapshotId = snapshotId
        self.projectId = projectId
        self.profileId = profileId
        self.sourcePath = sourcePath
        self.createdAt = createdAt
        self.files = files
        self.directories = directories
    }
}

public extension VocabRole {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.prefix, .english): return "Prefix"
        case (.prefix, .simplifiedChinese): return "前缀词"
        case (.prefix, .traditionalChinese): return "前綴詞"
        case (.prefix, .japanese): return "接頭辞"
        case (.prefix, .korean): return "접두사"
        case (.prefix, .german): return "Präfix"
        case (.noun, .english): return "Noun"
        case (.noun, .simplifiedChinese): return "核心名词"
        case (.noun, .traditionalChinese): return "核心名詞"
        case (.noun, .japanese): return "名詞"
        case (.noun, .korean): return "명사"
        case (.noun, .german): return "Substantiv"
        case (.verb, .english): return "Verb"
        case (.verb, .simplifiedChinese): return "动作动词"
        case (.verb, .traditionalChinese): return "動詞"
        case (.verb, .japanese): return "動詞"
        case (.verb, .korean): return "동사"
        case (.verb, .german): return "Verb"
        case (.domain, .english): return "Domain"
        case (.domain, .simplifiedChinese): return "领域词"
        case (.domain, .traditionalChinese): return "領域用語"
        case (.domain, .japanese): return "ドメイン語"
        case (.domain, .korean): return "도메인"
        case (.domain, .german): return "Domäne"
        }
    }
}
