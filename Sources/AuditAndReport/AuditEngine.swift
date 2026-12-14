import Foundation
import ProfileStore
import WorkbenchModels

public struct AuditEngine: Sendable {
    public init() {}

    public func compare(
        baseline: URL,
        target: URL,
        options: AuditCompareOptions = AuditCompareOptions()
    ) async throws -> (metrics: DiffMetrics, residualRisks: [ResidualRiskItem]) {
        let baseInput = try AuditInputResolver.resolve(at: baseline)
        defer { baseInput.cleanup() }
        let targetInput = try AuditInputResolver.resolve(at: target)
        defer { targetInput.cleanup() }

        return try DiffAndRiskAnalyzer.compare(
            baseline: baseInput,
            target: targetInput,
            options: options
        )
    }

    public func verifyIntegrity(
        target: URL,
        baseline: URL? = nil
    ) async throws -> IntegrityGateResult {
        let targetInput = try AuditInputResolver.resolve(at: target)
        defer { targetInput.cleanup() }

        let baseInput = try baseline.map { try AuditInputResolver.resolve(at: $0) }
        defer { baseInput?.cleanup() }

        return try IntegrityGateVerifier.verifyIntegrity(
            target: targetInput,
            baseline: baseInput
        )
    }

    public func scanPrivacyAndCompliance(
        target: URL,
        tier: ComplianceTier = .appstoreCompliant,
        knownOldPrefixes: [String] = []
    ) async throws -> PrivacyAuditResult {
        let targetInput = try AuditInputResolver.resolve(at: target)
        defer { targetInput.cleanup() }

        return try PrivacyComplianceScanner.scan(
            target: targetInput,
            tier: tier,
            knownOldPrefixes: knownOldPrefixes
        )
    }

    public func runFullAudit(
        baseline: URL,
        target: URL,
        profileId: String? = nil,
        options: AuditCompareOptions = AuditCompareOptions(),
        database: ProfileDatabase? = nil
    ) async throws -> AuditReport {
        let baseInput = try AuditInputResolver.resolve(at: baseline)
        defer { baseInput.cleanup() }
        let targetInput = try AuditInputResolver.resolve(at: target)
        defer { targetInput.cleanup() }

        var effectiveOptions = options
        if effectiveOptions.knownOldPrefixes.isEmpty,
           let database,
           let profileId,
           !profileId.isEmpty,
           let mappings = try? database.listSymbolMappings(profileId: profileId, includeExcluded: false) {
            let unescapedOriginals = mappings
                .filter { $0.obfuscatedName != $0.originalName && $0.originalName.count >= 6 }
                .map(\.originalName)
            if !unescapedOriginals.isEmpty {
                effectiveOptions.knownOldPrefixes = Array(Set(unescapedOriginals)).sorted()
            }
        }

        let (metrics, residualRisks) = try DiffAndRiskAnalyzer.compare(
            baseline: baseInput,
            target: targetInput,
            options: effectiveOptions
        )
        let integrityResult = try IntegrityGateVerifier.verifyIntegrity(
            target: targetInput,
            baseline: baseInput
        )
        let privacyResult = try PrivacyComplianceScanner.scan(
            target: targetInput,
            tier: effectiveOptions.complianceTier,
            knownOldPrefixes: effectiveOptions.knownOldPrefixes
        )

        return AuditReport(
            id: "audit-\(UUID().uuidString.prefix(12).lowercased())",
            profileId: profileId,
            baselinePath: baseline.standardizedFileURL.path,
            targetPath: target.standardizedFileURL.path,
            diffMetrics: metrics,
            residualRisks: residualRisks,
            integrityResult: integrityResult,
            privacyResult: privacyResult
        )
    }

    public func symbolicate(
        crashLogURL: URL,
        profileId: String = "",
        dsymURL: URL? = nil,
        mappingJSONURL: URL? = nil,
        database: ProfileDatabase? = nil
    ) async throws -> SymbolicationResult {
        try CrashSymbolicator.symbolicate(
            crashLogURL: crashLogURL,
            profileId: profileId,
            dsymURL: dsymURL,
            mappingJSONURL: mappingJSONURL,
            database: database
        )
    }

    public func exportReport(
        report: AuditReport,
        htmlURL: URL?,
        jsonURL: URL?,
        csvURL: URL?,
        language: AppLanguage = .english
    ) throws {
        try ReportExporter.export(
            report: report,
            htmlURL: htmlURL,
            jsonURL: jsonURL,
            csvURL: csvURL,
            language: language
        )
    }
}
