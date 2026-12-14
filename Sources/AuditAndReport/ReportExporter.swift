import Foundation
import WorkbenchModels

public enum ReportExporter {
    public static func export(
        report: AuditReport,
        htmlURL: URL?,
        jsonURL: URL?,
        csvURL: URL?,
        language: AppLanguage = .english
    ) throws {
        let fm = FileManager.default

        if let jsonURL {
            try fm.createDirectory(at: jsonURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            try data.write(to: jsonURL, options: [.atomic])
        }

        if let htmlURL {
            try fm.createDirectory(at: htmlURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let html = try renderHTML(report: report, language: language)
            try Data(html.utf8).write(to: htmlURL, options: [.atomic])
        }

        if let csvURL {
            try fm.createDirectory(at: csvURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let csv = renderCSV(report: report)
            try Data(csv.utf8).write(to: csvURL, options: [.atomic])
        }
    }

    public static func renderHTML(report: AuditReport, language: AppLanguage = .english) throws -> String {
        let templateURL = try ResourceLocator.reportTemplateURL(named: "audit_report_template.html")
        var html = try String(contentsOf: templateURL, encoding: .utf8)

        let createdDate = Date(timeIntervalSince1970: TimeInterval(report.createdAt))
        let formatter = ISO8601DateFormatter()
        let createdAtStr = formatter.string(from: createdDate)

        let integrityBadge: String
        if report.integrityResult.overallPassed {
            integrityBadge = #"<span class="badge badge-passed">\#(escapeHTML(L10n.tr("report.allGatesPassed", language)))</span>"#
        } else {
            integrityBadge = #"<span class="badge badge-failed">\#(escapeHTML(L10n.tr("report.integrityFailed", language)))</span>"#
        }

        let m = report.diffMetrics
        let filesChangedSummary = L10n.trf("report.summary.filesChanged", language, m.changedFilesCount, m.totalBaselineFiles)
        let symbolsChangedSummary = L10n.trf("report.summary.symbolsChanged", language, m.changedSymbolsCount, m.matchedSymbolsCount)
        let privacySummary = L10n.trf("report.summary.privacyCount", language, report.privacyResult.criticalCount, report.privacyResult.warningCount)

        let replacements: [(String, String)] = [
            ("{{HTML_LANG}}", escapeHTML(language.htmlLangAttribute)),
            ("{{REPORT_TITLE}}", escapeHTML(L10n.tr("report.title", language))),
            ("{{META_REPORT_ID}}", escapeHTML(L10n.tr("report.meta.reportId", language))),
            ("{{META_GENERATED}}", escapeHTML(L10n.tr("report.meta.generated", language))),
            ("{{META_BASELINE}}", escapeHTML(L10n.tr("report.meta.baseline", language))),
            ("{{META_TARGET}}", escapeHTML(L10n.tr("report.meta.target", language))),
            ("{{KPI_OVERALL}}", escapeHTML(L10n.tr("report.kpi.overall", language))),
            ("{{KPI_OVERALL_SUB}}", escapeHTML(L10n.tr("report.scaleSub", language))),
            ("{{KPI_FILE_TREE}}", escapeHTML(L10n.tr("report.kpi.fileTree", language))),
            ("{{KPI_SYMBOL}}", escapeHTML(L10n.tr("report.kpi.symbol", language))),
            ("{{KPI_CFG}}", escapeHTML(L10n.tr("report.kpi.cfg", language))),
            ("{{KPI_CFG_SUB}}", escapeHTML(L10n.tr("report.cfgSub", language))),
            ("{{KPI_IMAGE}}", escapeHTML(L10n.tr("report.kpi.image", language))),
            ("{{KPI_IMAGE_SUB}}", escapeHTML(L10n.tr("report.imgSub", language))),
            ("{{SECTION_BREAKDOWN}}", escapeHTML(L10n.tr("report.section.breakdown", language))),
            ("{{SECTION_GATES}}", escapeHTML(L10n.tr("report.section.gates", language))),
            ("{{SECTION_SIGNATURE}}", escapeHTML(L10n.tr("report.section.signature", language))),
            ("{{SECTION_PRIVACY}}", escapeHTML(L10n.tr("report.section.privacy", language))),
            ("{{SECTION_RESIDUAL}}", escapeHTML(L10n.tr("report.section.residual", language))),
            ("{{SYMBOL_DIFF_HEADING}}", escapeHTML(L10n.tr("report.symbolDiffHeading", language))),
            ("{{FILE_DIFF_HEADING}}", escapeHTML(L10n.tr("report.fileDiffHeading", language))),
            ("{{COL_GATE}}", escapeHTML(L10n.tr("report.col.gate", language))),
            ("{{COL_STATUS}}", escapeHTML(L10n.tr("report.col.status", language))),
            ("{{COL_SUMMARY}}", escapeHTML(L10n.tr("report.col.summary", language))),
            ("{{COL_DETAILS}}", escapeHTML(L10n.tr("report.col.details", language))),
            ("{{COL_SEVERITY}}", escapeHTML(L10n.tr("report.col.severity", language))),
            ("{{COL_CATEGORY}}", escapeHTML(L10n.tr("report.col.category", language))),
            ("{{COL_IDENTIFIER}}", escapeHTML(L10n.tr("report.col.identifier", language))),
            ("{{COL_FILE}}", escapeHTML(L10n.tr("report.col.file", language))),
            ("{{COL_MESSAGE}}", escapeHTML(L10n.tr("report.col.message", language))),
            ("{{COL_KIND}}", escapeHTML(L10n.tr("report.col.kind", language))),
            ("{{COL_LOCATION}}", escapeHTML(L10n.tr("report.col.location", language))),
            ("{{COL_REASON}}", escapeHTML(L10n.tr("report.col.reason", language))),
            ("{{COL_BASELINE_SYMBOL}}", escapeHTML(L10n.tr("report.col.baselineSymbol", language))),
            ("{{COL_TARGET_SYMBOL}}", escapeHTML(L10n.tr("report.col.targetSymbol", language))),
            ("{{COL_RELATIVE_PATH}}", escapeHTML(L10n.tr("report.col.relativePath", language))),
            ("{{COL_BASELINE_HASH}}", escapeHTML(L10n.tr("report.col.baselineHash", language))),
            ("{{COL_TARGET_HASH}}", escapeHTML(L10n.tr("report.col.targetHash", language))),
            ("{{REPORT_FOOTER}}", escapeHTML(L10n.tr("report.footer", language))),
            ("{{REPORT_ID}}", escapeHTML(report.id)),
            ("{{CREATED_AT}}", escapeHTML(createdAtStr)),
            ("{{BASELINE_PATH}}", escapeHTML(report.baselinePath)),
            ("{{TARGET_PATH}}", escapeHTML(report.targetPath)),
            ("{{INTEGRITY_BADGE}}", integrityBadge),
            ("{{DIFF_SCORE}}", String(format: "%.2f", m.overallDiffScore)),
            ("{{FILE_DIFF_PCT}}", String(format: "%.1f%%", m.fileDiffScore * 100.0)),
            ("{{CHANGED_FILES_SUMMARY}}", escapeHTML(filesChangedSummary)),
            ("{{SYMBOL_DIFF_PCT}}", String(format: "%.1f%%", m.symbolDiffScore * 100.0)),
            ("{{CHANGED_SYMBOLS_SUMMARY}}", escapeHTML(symbolsChangedSummary)),
            ("{{CFG_DIFF_PCT}}", String(format: "%.1f%%", m.cfgDiffScore * 100.0)),
            ("{{IMAGE_DIFF_PCT}}", String(format: "%.1f%%", m.imageDiffScore * 100.0)),
            ("{{DIFF_CHART_SVG}}", renderSVGChart(metrics: m, language: language)),
            ("{{SIGNATURE_STATUS}}", escapeHTML(report.integrityResult.signatureStatus.localizedTitle(in: language))),
            ("{{GATES_ROWS}}", renderGatesRows(report.integrityResult.gates, language: language)),
            ("{{PRIVACY_SUMMARY}}", escapeHTML(privacySummary)),
            ("{{PRIVACY_ROWS}}", renderPrivacyRows(report.privacyResult.findings, language: language)),
            ("{{RESIDUAL_RISKS_ROWS}}", renderResidualRiskRows(report.residualRisks, language: language)),
            ("{{SYMBOL_DIFF_ROWS}}", renderSymbolDiffRows(m.symbolEntries, language: language)),
            ("{{FILE_DIFF_ROWS}}", renderFileDiffRows(m.fileEntries, language: language))
        ]

        for (placeholder, value) in replacements {
            html = html.replacingOccurrences(of: placeholder, with: value)
        }
        return html
    }

    private static func renderSVGChart(metrics: DiffMetrics, language: AppLanguage) -> String {
        let bars: [(label: String, score: Double, color: String)] = [
            (L10n.tr("report.kpi.fileTree", language), metrics.fileDiffScore, "#3b82f6"),
            (L10n.tr("report.kpi.symbol", language), metrics.symbolDiffScore, "#10b981"),
            (L10n.tr("report.kpi.cfg", language), metrics.cfgDiffScore, "#f59e0b"),
            (L10n.tr("report.kpi.image", language), metrics.imageDiffScore, "#8b5cf6")
        ]

        var svg = #"<svg viewBox="0 0 680 190" width="100%" height="190" role="img" aria-label="\#(escapeHTML(L10n.tr("report.section.breakdown", language)))" xmlns="http://www.w3.org/2000/svg">"#
        let barLeft = 195.0
        let maxWidth = 400.0

        for (idx, bar) in bars.enumerated() {
            let y = 18.0 + Double(idx) * 42.0
            let clamped = min(1.0, max(0.0, bar.score))
            let barW = max(2.0, clamped * maxWidth)
            let pctStr = String(format: "%.1f%%", clamped * 100.0)
            svg += """
            <text x="8" y="\(y + 18)" fill="currentColor" font-size="13" font-family="-apple-system, sans-serif">\(escapeHTML(bar.label))</text>
            <rect x="\(barLeft)" y="\(y + 4)" width="\(maxWidth)" height="20" rx="6" fill="rgba(148,163,184,0.18)" />
            <rect x="\(barLeft)" y="\(y + 4)" width="\(String(format: "%.1f", barW))" height="20" rx="6" fill="\(bar.color)" />
            <text x="\(barLeft + maxWidth + 12)" y="\(y + 18)" fill="currentColor" font-size="13" font-family="ui-monospace, monospace">\(pctStr)</text>
            """
        }
        svg += "</svg>"
        return svg
    }

    private static func renderGatesRows(_ gates: [GateCheckResult], language: AppLanguage) -> String {
        guard !gates.isEmpty else {
            return #"<tr><td colspan="4">\#(escapeHTML(L10n.tr("report.empty.gates", language)))</td></tr>"#
        }
        return gates.map { gate in
            let badgeClass: String
            switch gate.status {
            case .passed: badgeClass = "badge-passed"
            case .failed: badgeClass = "badge-failed"
            case .notApplicable: badgeClass = "badge-na"
            }
            let combinedDetails = (gate.failingArtifacts.map { "Artifact: \($0)" } + gate.details)
                .map { "<div>\(escapeHTML($0))</div>" }
                .joined()
            return """
            <tr>
              <td><code>\(escapeHTML(gate.gate.localizedTitle(in: language)))</code></td>
              <td><span class="badge \(badgeClass)">\(escapeHTML(gate.status.localizedTitle(in: language)))</span></td>
              <td>\(escapeHTML(gate.summary))</td>
              <td>\(combinedDetails.isEmpty ? "—" : combinedDetails)</td>
            </tr>
            """
        }.joined(separator: "\n")
    }

    private static func renderPrivacyRows(_ findings: [PrivacyFinding], language: AppLanguage) -> String {
        guard !findings.isEmpty else {
            return #"<tr><td colspan="5">\#(escapeHTML(L10n.tr("report.empty.privacy", language)))</td></tr>"#
        }
        return findings.map { finding in
            let badgeClass: String
            switch finding.severity {
            case .critical: badgeClass = "badge-failed"
            case .warning: badgeClass = "badge-warning"
            case .info: badgeClass = "badge-na"
            }
            return """
            <tr>
              <td><span class="badge \(badgeClass)">\(escapeHTML(finding.severity.localizedTitle(in: language)))</span></td>
              <td><code>\(escapeHTML(finding.category.localizedTitle(in: language)))</code></td>
              <td><code>\(escapeHTML(finding.identifier))</code></td>
              <td><code>\(escapeHTML(finding.filePath))</code></td>
              <td>\(escapeHTML(finding.message))</td>
            </tr>
            """
        }.joined(separator: "\n")
    }

    private static func renderResidualRiskRows(_ risks: [ResidualRiskItem], language: AppLanguage) -> String {
        guard !risks.isEmpty else {
            return #"<tr><td colspan="4">\#(escapeHTML(L10n.tr("report.empty.residual", language)))</td></tr>"#
        }
        return risks.map { risk in
            """
            <tr>
              <td><code>\(escapeHTML(risk.kind))</code></td>
              <td><code>\(escapeHTML(risk.identifier))</code></td>
              <td><code>\(escapeHTML(risk.location))</code></td>
              <td>\(escapeHTML(risk.reason))</td>
            </tr>
            """
        }.joined(separator: "\n")
    }

    private static func renderSymbolDiffRows(_ entries: [SymbolDiffEntry], language: AppLanguage) -> String {
        guard !entries.isEmpty else {
            return #"<tr><td colspan="4">\#(escapeHTML(L10n.tr("report.empty.symbols", language)))</td></tr>"#
        }
        let limit = 500
        let slice = entries.prefix(limit)
        var rows = slice.map { entry in
            let badgeClass = entry.status == "unchanged" ? "badge-warning" : "badge-passed"
            return """
            <tr>
              <td><code>\(escapeHTML(entry.category))</code></td>
              <td><code>\(escapeHTML(entry.symbolName))</code></td>
              <td><code>\(escapeHTML(entry.location.isEmpty ? "—" : entry.location))</code></td>
              <td><span class="badge \(badgeClass)">\(escapeHTML(entry.status))</span></td>
            </tr>
            """
        }
        if entries.count > limit {
            let note = L10n.trf("report.summary.symbolsTruncated", language, limit, entries.count)
            rows.append(#"<tr><td colspan="4" class="meta">\#(escapeHTML(note))</td></tr>"#)
        }
        return rows.joined(separator: "\n")
    }

    private static func renderFileDiffRows(_ entries: [FileDiffEntry], language: AppLanguage) -> String {
        guard !entries.isEmpty else {
            return #"<tr><td colspan="4">\#(escapeHTML(L10n.tr("report.empty.files", language)))</td></tr>"#
        }
        return entries.map { entry in
            let badgeClass = entry.changed ? "badge-warning" : "badge-passed"
            return """
            <tr>
              <td><code>\(escapeHTML(entry.relativePath))</code></td>
              <td><span class="badge \(badgeClass)">\(escapeHTML(entry.status))</span></td>
              <td><code>\(escapeHTML(entry.baselineSHA256 ?? "—"))</code></td>
              <td><code>\(escapeHTML(entry.targetSHA256 ?? "—"))</code></td>
            </tr>
            """
        }.joined(separator: "\n")
    }

    public static func renderCSV(report: AuditReport) -> String {
        var lines: [String] = ["section,identifier,status,baseline_value,target_value,detail"]

        for entry in report.diffMetrics.symbolEntries {
            lines.append(csvRow([
                "symbol_diff",
                entry.symbolName,
                entry.status,
                entry.category,
                entry.location,
                entry.status == "unchanged" ? "unchanged" : "changed"
            ]))
        }

        for entry in report.diffMetrics.fileEntries {
            lines.append(csvRow([
                "file_diff",
                entry.relativePath,
                entry.status,
                entry.baselineSHA256 ?? "",
                entry.targetSHA256 ?? "",
                entry.changed ? "changed" : "unchanged"
            ]))
        }

        for gate in report.integrityResult.gates {
            lines.append(csvRow([
                "integrity_gate",
                gate.gate.rawValue,
                gate.status.rawValue,
                "",
                report.integrityResult.signatureStatus.rawValue,
                gate.summary
            ]))
        }

        for risk in report.residualRisks {
            lines.append(csvRow([
                "residual_risk",
                risk.identifier,
                risk.kind,
                risk.location,
                "",
                risk.reason
            ]))
        }

        for finding in report.privacyResult.findings {
            lines.append(csvRow([
                "privacy_finding",
                finding.identifier,
                finding.severity.rawValue,
                finding.category.rawValue,
                finding.filePath,
                finding.message
            ]))
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func csvRow(_ fields: [String]) -> String {
        fields.map { field in
            if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return field
        }.joined(separator: ",")
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
