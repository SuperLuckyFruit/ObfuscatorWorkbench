import AppKit
import Charts
import ProfileStore
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchModels

private struct DiffDimensionBar: Identifiable {
    let id: String
    let label: String
    let weightLabel: String
    let score: Double
    let color: Color
}

private struct FileDiffRowItem: Identifiable {
    let entry: FileDiffEntry
    var id: String { entry.relativePath }
}

private struct SymbolDiffRowItem: Identifiable {
    let index: Int
    let entry: SymbolDiffEntry
    var id: String { "\(index)-\(entry.category)-\(entry.symbolName)-\(entry.status)" }
}

private struct PrivacyFindingRowItem: Identifiable {
    let index: Int
    let finding: PrivacyFinding
    var id: String { "\(index)-\(finding.category.rawValue)-\(finding.identifier)-\(finding.filePath)" }
}

private struct ResidualRiskRowItem: Identifiable {
    let index: Int
    let risk: ResidualRiskItem
    var id: String { "\(index)-\(risk.kind)-\(risk.identifier)-\(risk.location)" }
}

private struct StackFrameRowItem: Identifiable {
    let index: Int
    let frame: StackFrameResult
    var id: String { "\(index)-\(frame.address ?? "")-\(frame.rawLine)" }
}

struct AuditAndIntegrityView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var selectedAuditTab: AuditSubTab = .integrityGates
    @State private var diffMatrixMode: DiffMatrixMode = .files
    @State private var isDropTargeted: Bool = false
    @State private var isBaselineDropTargeted: Bool = false
    @State private var isTargetDropTargeted: Bool = false

    enum DiffMatrixMode: String, CaseIterable, Identifiable {
        case files
        case symbols
        var id: String { rawValue }
        func localizedTitle(in lang: AppLanguage) -> String {
            switch self {
            case .files: return L10n.tr("audit.matrix.files", lang)
            case .symbols: return L10n.tr("audit.matrix.symbols", lang)
            }
        }
    }

    enum AuditSubTab: String, CaseIterable, Identifiable {
        case diffDashboard = "DiffScore & Files"
        case integrityGates = "4 Integrity Gates"
        case privacyFindings = "Privacy & Private API"
        case residualRisks = "Residual Risks"
        case symbolicator = "Crash / IPS Symbolicator"

        var id: String { rawValue }

        func localizedTitle(in lang: AppLanguage) -> String {
            switch self {
            case .diffDashboard: return L10n.tr("audit.tab.diff", lang)
            case .integrityGates: return L10n.tr("audit.tab.gates", lang)
            case .privacyFindings: return L10n.tr("audit.tab.privacy", lang)
            case .residualRisks: return L10n.tr("audit.tab.residual", lang)
            case .symbolicator: return L10n.tr("audit.tab.symbolicator", lang)
            }
        }
    }

    private var isComparison: Bool { viewModel.checkMode == .compare }
    private var hasResults: Bool {
        isComparison
            ? viewModel.currentAuditReport != nil
            : viewModel.standaloneIntegrityResult != nil || viewModel.standalonePrivacyResult != nil
    }

    private var resultTabs: [AuditSubTab] {
        var tabs: [AuditSubTab] = []
        if viewModel.standaloneIntegrityResult != nil { tabs.append(.integrityGates) }
        if viewModel.standalonePrivacyResult != nil { tabs.append(.privacyFindings) }
        if isComparison && viewModel.currentAuditReport != nil { tabs += [.diffDashboard, .residualRisks] }
        return tabs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskHeader(title: viewModel.tr("section.auditAndIntegrity"))
                Spacer()
                WorkbenchSegmentedTabStrip(tabs: CheckMode.allCases, selection: $viewModel.checkMode) {
                    viewModel.tr("desk." + $0.rawValue)
                }
            }
            if viewModel.checkMode == .crash {
                symbolicatorView
            } else {
                if isComparison { inputRow(baseline: true) }
                inputRow(baseline: false)
                controls
                if hasResults {
                    HStack(spacing: 8) {
                        let failed = viewModel.standaloneIntegrityResult?.overallPassed == false
                        let warnings = viewModel.standalonePrivacyResult?.findings.isEmpty == false
                        Image(systemName: failed || warnings ? "exclamationmark.triangle" : "checkmark.circle")
                            .foregroundStyle(
                                failed
                                    ? WorkbenchTheme.statusDanger
                                    : warnings ? WorkbenchTheme.statusWarning : WorkbenchTheme.statusSuccess)
                        Text(viewModel.checkSummary).font(.system(size: 13, weight: .medium))
                        Spacer()
                        WorkbenchSegmentedTabStrip(tabs: resultTabs, selection: $selectedAuditTab) {
                            $0.localizedTitle(in: viewModel.appLanguage)
                        }
                    }
                    .padding(.top, 4)
                    contentArea.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Divider()
                    Label(viewModel.tr(isComparison ? "desk.compareHint" : "desk.singleHint"), systemImage: "info.circle")
                        .foregroundStyle(WorkbenchTheme.muted).font(.system(size: 13))
                    Spacer()
                }
            }
        }
        .padding(24)
        .disabled(viewModel.isBusy)
        .onChange(of: viewModel.checkMode) { _, mode in
            selectedAuditTab = .integrityGates
            if !viewModel.isBusy { viewModel.clearAlerts() }
        }
        .onChange(of: resultTabs, initial: true) { _, tabs in
            if !tabs.contains(selectedAuditTab) { selectedAuditTab = tabs.first ?? .integrityGates }
        }
    }

    private func inputRow(baseline: Bool) -> some View {
        let key = baseline ? "audit.baseline" : isComparison ? "audit.target" : "desk.target"
        let path = Binding<String>(
            get: { baseline ? viewModel.auditBaselinePath : viewModel.auditTargetPath },
            set: { value in
                viewModel.checkInputsAreManual = true
                if baseline { viewModel.auditBaselinePath = value } else { viewModel.auditTargetPath = value }
                viewModel.clearAlerts()
            }
        )
        return HStack(spacing: 12) {
            Text(viewModel.tr(key)).font(.system(size: 13, weight: .medium)).frame(width: 120, alignment: .leading)
            TextField(viewModel.tr("desk.inputHint"), text: path)
                .textFieldStyle(DeskInputStyle())
                .help(path.wrappedValue)
            Button(viewModel.tr("common.browse")) {
                if let url = MacPanels.chooseAuditInput(title: viewModel.tr(key)) { path.wrappedValue = url.path }
            }
        }
        .background((baseline ? isBaselineDropTargeted : isTargetDropTargeted) ? WorkbenchTheme.output : .clear)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: baseline ? $isBaselineDropTargeted : $isTargetDropTargeted) { providers in
            WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                if !viewModel.isBusy { path.wrappedValue = url.path }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if isComparison {
                Button {
                    viewModel.swapAuditPaths()
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .help(viewModel.tr("audit.swapPaths")).accessibilityLabel(viewModel.tr("audit.swapPaths"))
            }
            if !viewModel.lastJobPaths.isEmpty {
                Button(viewModel.tr("audit.autoFillLastRun")) { viewModel.autoFillAuditPathsFromLastRun() }
                    .buttonStyle(DeskButtonStyle(.link))
            }
            if viewModel.checkInputsAreManual {
                Text(viewModel.tr("desk.manual")).font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
            }
            Menu {
                if isComparison {
                    Toggle(viewModel.tr("audit.excludeSDK"), isOn: $viewModel.auditExcludeThirdPartySDK)
                }
                Picker(viewModel.tr("sheet.complianceTier"), selection: $viewModel.auditComplianceTier) {
                    ForEach(ComplianceTier.allCases, id: \.self) { tier in
                        Text(tier.localizedTitle(in: viewModel.appLanguage)).tag(tier)
                    }
                }
                Divider()
                Button(viewModel.tr("audit.verifyIntegrity")) {
                    viewModel.checkMode = .single
                    selectedAuditTab = .integrityGates
                    Task { await viewModel.verifyTargetIntegrityOnly() }
                }
                Button(viewModel.tr("audit.scanPrivacyOnly")) {
                    viewModel.checkMode = .single
                    selectedAuditTab = .privacyFindings
                    Task { await viewModel.scanTargetPrivacyOnly() }
                }
                if viewModel.auditTargetPath.lowercased().hasSuffix(".ipa") {
                    Divider()
                    Button(viewModel.tr("audit.uploadTargetIPA")) {
                        viewModel.navigateToUploadIPA(with: viewModel.auditTargetPath)
                    }
                }
                if !viewModel.savedAuditRecords.isEmpty {
                    Divider()
                    Menu(viewModel.tr("desk.history")) {
                        ForEach(viewModel.savedAuditRecords) { record in
                            let name = URL(fileURLWithPath: record.targetPath).lastPathComponent
                            let date = Date(timeIntervalSince1970: TimeInterval(record.createdAt))
                            Button(name + " · " + date.formatted(date: .abbreviated, time: .shortened)) {
                                viewModel.revealInFinder(record.reportJsonPath)
                            }.disabled(!FileManager.default.fileExists(atPath: record.reportJsonPath))
                        }
                    }
                }
            } label: {
                Text(viewModel.tr("desk.more"))
            }.fixedSize().menuStyle(.borderlessButton)
            Spacer()
            if viewModel.currentAuditReport != nil && isComparison {
                Menu {
                    Button(viewModel.tr("audit.openHTMLInBrowser")) { viewModel.openCurrentAuditHTMLInBrowser() }
                    Button(viewModel.tr("audit.exportHTML")) { viewModel.exportCurrentReport(format: .html) }
                    Button(viewModel.tr("audit.exportJSON")) { viewModel.exportCurrentReport(format: .json) }
                    Button(viewModel.tr("audit.exportCSV")) { viewModel.exportCurrentReport(format: .csv) }
                    Button(viewModel.tr("audit.exportAll")) { viewModel.exportAllReportFormatsToDirectory() }
                } label: {
                    Text(viewModel.tr("audit.exportReport"))
                }.fixedSize()
            }
            Button(viewModel.tr(isComparison ? "audit.runFullAudit" : "desk.runSingle")) {
                Task {
                    if isComparison { await viewModel.runFullAudit() } else { await viewModel.runSingleCheck() }
                    if viewModel.standaloneIntegrityResult?.overallPassed == false {
                        selectedAuditTab = .integrityGates
                    } else if viewModel.standalonePrivacyResult?.findings.isEmpty == false {
                        selectedAuditTab = .privacyFindings
                    } else {
                        selectedAuditTab = .integrityGates
                    }
                }
            }
            .buttonStyle(DeskButtonStyle(.primary))
            .disabled(viewModel.auditTargetPath.isEmpty || (isComparison && viewModel.auditBaselinePath.isEmpty))
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        switch selectedAuditTab {
        case .diffDashboard:
            diffDashboardView
        case .integrityGates:
            integrityGatesView
        case .privacyFindings:
            privacyFindingsView
        case .residualRisks:
            residualRisksView
        case .symbolicator:
            symbolicatorView
        }
    }

    // MARK: - 1. DiffScore Dashboard (Swift Charts)

    @ViewBuilder
    private var diffDashboardView: some View {
        if let report = viewModel.currentAuditReport {
            let m = report.diffMetrics
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: WorkbenchSpacing.lg) {
                        WorkbenchCard(title: viewModel.tr("audit.overallDiffScore"), systemImage: "chart.bar") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(String(format: "%.1f / 100", m.overallDiffScore))
                                    .font(.system(size: 25, weight: .semibold)).monospacedDigit()
                                Text(
                                    viewModel.trf(
                                        "audit.filesSymbolsSummaryFormat", m.changedFilesCount, m.totalBaselineFiles,
                                        m.changedSymbolsCount, m.matchedSymbolsCount)
                                )
                                .font(.system(size: 13))
                                Text(viewModel.tr("desk.diffHint")).foregroundStyle(WorkbenchTheme.muted).font(.system(size: 12))
                            }
                            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
                        }
                        .frame(width: 290)
                        WorkbenchCard(title: viewModel.tr("audit.breakdown4d"), systemImage: "chart.bar.xaxis") {
                            let bars = [
                                DiffDimensionBar(
                                    id: "file", label: viewModel.tr("audit.dim.file"), weightLabel: "0.25", score: m.fileDiffScore,
                                    color: WorkbenchTheme.brandIndigo),
                                DiffDimensionBar(
                                    id: "sym", label: viewModel.tr("audit.dim.sym"), weightLabel: "0.35", score: m.symbolDiffScore,
                                    color: WorkbenchTheme.statusSuccess),
                                DiffDimensionBar(
                                    id: "cfg", label: viewModel.tr("audit.dim.cfg"), weightLabel: "0.25", score: m.cfgDiffScore,
                                    color: WorkbenchTheme.accentPurple),
                                DiffDimensionBar(
                                    id: "img", label: viewModel.tr("audit.dim.img"), weightLabel: "0.15", score: m.imageDiffScore,
                                    color: WorkbenchTheme.telemetryCyan)
                            ]
                            Chart(bars) { bar in
                                BarMark(
                                    x: .value("Score (%)", bar.score * 100.0),
                                    y: .value("Dimension", bar.label)
                                )
                                .foregroundStyle(bar.color)
                                .cornerRadius(5)
                                .annotation(position: .trailing) {
                                    Text(String(format: "%.1f%%", bar.score * 100.0))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(bar.color)
                                }
                            }
                            .chartXScale(domain: 0...116)
                            .chartXAxis {
                                AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                                        .foregroundStyle(WorkbenchTheme.hairlineBorder)
                                    AxisValueLabel {
                                        if let num = value.as(Int.self) {
                                            Text("\(num)%")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                            }
                            .frame(height: 130)
                        }
                    }
                    .padding(WorkbenchSpacing.lg)

                    Divider()

                    HStack(spacing: WorkbenchSpacing.md) {
                        WorkbenchSegmentedTabStrip(tabs: DiffMatrixMode.allCases, selection: $diffMatrixMode) { mode in
                            mode.localizedTitle(in: viewModel.appLanguage)
                        }

                        Spacer()

                        RecessedSearchField(
                            placeholder: viewModel.tr("audit.searchTablePlaceholder"),
                            text: $viewModel.auditSearchText,
                            minWidth: 200,
                            maxWidth: 280
                        )
                    }
                    .padding(.horizontal, WorkbenchSpacing.lg)
                    .padding(.vertical, 9)
                    .background(WorkbenchTheme.cardHeaderSurface.opacity(0.6))

                    let query = viewModel.auditSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if diffMatrixMode == .files {
                        let filteredFiles =
                            query.isEmpty
                            ? m.fileEntries
                            : m.fileEntries.filter {
                                $0.relativePath.localizedCaseInsensitiveContains(query)
                                    || $0.status.localizedCaseInsensitiveContains(query)
                            }
                        let fileRows = filteredFiles.map(FileDiffRowItem.init)
                        Table(fileRows) {
                            TableColumn(viewModel.tr("report.col.status")) { row in
                                StatusPill(
                                    text: localizedDiffStatus(row.entry.status),
                                    tone: row.entry.changed ? .warning : .success
                                )
                            }
                            .width(min: 95, ideal: 110)

                            TableColumn(viewModel.tr("report.col.relativePath")) { row in
                                Text(row.entry.relativePath)
                                    .font(.body.monospaced())
                            }

                            TableColumn(viewModel.tr("report.col.baselineHash")) { row in
                                Text(row.entry.baselineSHA256.map { String($0.prefix(16)) } ?? "—")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .width(155)

                            TableColumn(viewModel.tr("report.col.targetHash")) { row in
                                Text(row.entry.targetSHA256.map { String($0.prefix(16)) } ?? "—")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(row.entry.changed ? WorkbenchTheme.telemetryCyan : Color.secondary.opacity(0.6))
                            }
                            .width(155)
                        }
                        .frame(minHeight: 280, idealHeight: 360, maxHeight: 420)
                    } else {
                        let filteredSyms =
                            query.isEmpty
                            ? m.symbolEntries
                            : m.symbolEntries.filter {
                                $0.symbolName.localizedCaseInsensitiveContains(query)
                                    || $0.category.localizedCaseInsensitiveContains(query)
                                    || $0.location.localizedCaseInsensitiveContains(query)
                                    || $0.status.localizedCaseInsensitiveContains(query)
                            }
                        let symRows = filteredSyms.prefix(1000).enumerated().map {
                            SymbolDiffRowItem(index: $0.offset, entry: $0.element)
                        }
                        Table(symRows) {
                            TableColumn(viewModel.tr("report.col.category")) { row in
                                Text(row.entry.category)
                                    .font(.caption.monospaced())
                            }
                            .width(120)

                            TableColumn(viewModel.tr("report.col.identifier")) { row in
                                Text(row.entry.symbolName)
                                    .font(.body.monospaced())
                            }

                            TableColumn(viewModel.tr("report.col.location")) { row in
                                Text(row.entry.location.isEmpty ? "—" : row.entry.location)
                                    .font(.body.monospaced())
                                    .foregroundStyle(.secondary)
                            }

                            TableColumn(viewModel.tr("report.col.status")) { row in
                                let changed = row.entry.status != "unchanged"
                                StatusPill(
                                    text: localizedDiffStatus(row.entry.status),
                                    tone: changed ? .success : .warning
                                )
                            }
                            .width(min: 105, ideal: 120)
                        }
                        .frame(minHeight: 280, idealHeight: 360, maxHeight: 420)
                    }
                }
            }
        } else {
            WorkbenchEmptyStateView(
                asset: .emptyAuditReport,
                title: viewModel.tr("audit.noReportTitle"),
                subtitle: viewModel.tr("audit.noReportDesc"),
                actionTitle: viewModel.tr("audit.emptyAction"),
                actionSystemImage: "play.circle.fill"
            ) {
                Task { await viewModel.runFullAudit() }
            }
        }
    }

    private func localizedDiffStatus(_ raw: String) -> String {
        switch raw.lowercased() {
        case "modified": return viewModel.tr("audit.diffStatus.modified")
        case "added": return viewModel.tr("audit.diffStatus.added")
        case "removed": return viewModel.tr("audit.diffStatus.removed")
        case "unchanged": return viewModel.tr("audit.diffStatus.unchanged")
        case "changed": return viewModel.tr("audit.diffStatus.changed")
        default: return raw
        }
    }

    // MARK: - 2. 4 Integrity Gate Cards

    @ViewBuilder
    private var integrityGatesView: some View {
        let integrity = viewModel.standaloneIntegrityResult ?? viewModel.currentAuditReport?.integrityResult
        if let integrity {
            ScrollView {
                VStack(alignment: .leading, spacing: WorkbenchSpacing.lg) {
                    HStack(spacing: 10) {
                        Text(viewModel.tr(integrity.overallPassed ? "audit.integrityPassed" : "audit.integrityFailed"))
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                        Text(
                            viewModel.hasUnbuiltSource
                                ? viewModel.tr("desk.unsignedSource")
                                : viewModel.trf(
                                    "audit.signatureFormat", integrity.signatureStatus.localizedTitle(in: viewModel.appLanguage))
                        )
                        .foregroundStyle(WorkbenchTheme.muted).font(.system(size: 13))
                    }
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 300), spacing: WorkbenchSpacing.lg),
                            GridItem(.flexible(minimum: 300), spacing: WorkbenchSpacing.lg)
                        ],
                        spacing: WorkbenchSpacing.lg
                    ) {
                        ForEach(integrity.gates, id: \.gate) { gate in
                            gateCard(gate)
                        }
                    }
                }
                .padding(WorkbenchSpacing.lg)
            }
        } else {
            WorkbenchEmptyStateView(
                asset: .emptyAuditReport,
                title: viewModel.tr("audit.noIntegrityTitle"),
                subtitle: viewModel.tr("audit.noIntegrityDesc"),
                actionTitle: viewModel.tr("audit.verifyIntegrity"),
                actionSystemImage: "checkmark.shield"
            ) {
                Task { await viewModel.verifyTargetIntegrityOnly() }
            }
        }
    }

    private func gateCard(_ gate: GateCheckResult) -> some View {
        let tone: StatusPill.Tone
        let icon: String
        let status = viewModel.displayStatus(for: gate)
        let unbuilt = gate.gate == .packageAndSignature && viewModel.hasUnbuiltSource && gate.status == .passed
        switch status {
        case .passed:
            tone = .success
            icon = "checkmark.circle.fill"
        case .failed:
            tone = .danger
            icon = "xmark.circle.fill"
        case .notApplicable:
            tone = .neutral
            icon = "minus.circle"
        }

        return WorkbenchCard(
            title: gate.gate.localizedTitle(in: viewModel.appLanguage),
            systemImage: icon,
            accentTone: tone,
            headerAccessory: {
                StatusPill(
                    text: unbuilt ? viewModel.tr("desk.notChecked") : status.localizedTitle(in: viewModel.appLanguage), tone: tone,
                    showDot: true)
            }
        ) {
            VStack(alignment: .leading, spacing: WorkbenchSpacing.sm) {
                if unbuilt {
                    Text(viewModel.tr("desk.noPackage")).font(.callout).foregroundStyle(WorkbenchTheme.muted)
                } else {
                    DisclosureGroup(viewModel.tr("desk.details")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(gate.summary).font(.callout)
                            ForEach(Array(gate.details.enumerated()), id: \.offset) { _, detail in
                                Text(detail).font(.system(size: 12, design: .monospaced)).foregroundStyle(WorkbenchTheme.muted)
                            }
                        }
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    }
                }

                if !gate.failingArtifacts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(viewModel.tr("audit.failingArtifacts"))
                            .font(.caption.bold())
                            .foregroundStyle(WorkbenchTheme.statusDanger)
                        ForEach(gate.failingArtifacts, id: \.self) { art in
                            Text("• \(art)")
                                .font(.caption.monospaced())
                                .foregroundStyle(WorkbenchTheme.statusDanger)
                        }
                    }
                    .padding(WorkbenchSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WorkbenchTheme.statusDanger.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                            .strokeBorder(WorkbenchTheme.statusDanger.opacity(0.25), lineWidth: 1)
                    )
                }

            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 3. Privacy & Private-API Findings

    @ViewBuilder
    private var privacyFindingsView: some View {
        if let privacy = viewModel.standalonePrivacyResult ?? viewModel.currentAuditReport?.privacyResult {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: WorkbenchSpacing.md) {
                    StatusPill(
                        text: viewModel.trf("audit.criticalCountFormat", privacy.criticalCount),
                        systemImage: "exclamationmark.octagon.fill",
                        tone: privacy.criticalCount > 0 ? .danger : .neutral
                    )
                    StatusPill(
                        text: viewModel.trf("audit.warningsCountFormat", privacy.warningCount),
                        systemImage: "exclamationmark.triangle.fill",
                        tone: privacy.warningCount > 0 ? .warning : .neutral
                    )
                    if !privacy.detectedThirdPartySDKs.isEmpty {
                        Text(viewModel.trf("audit.thirdPartySDKsFormat", privacy.detectedThirdPartySDKs.joined(separator: ", ")))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer()
                    RecessedSearchField(
                        placeholder: viewModel.tr("audit.searchTablePlaceholder"),
                        text: $viewModel.auditSearchText,
                        minWidth: 190,
                        maxWidth: 260
                    )
                }
                .padding(.horizontal, WorkbenchSpacing.lg)
                .padding(.vertical, 10)
                .background(WorkbenchTheme.cardHeaderSurface.opacity(0.6))

                Divider()

                let query = viewModel.auditSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
                let filteredFindings =
                    query.isEmpty
                    ? privacy.findings
                    : privacy.findings.filter {
                        $0.identifier.localizedCaseInsensitiveContains(query)
                            || $0.filePath.localizedCaseInsensitiveContains(query)
                            || $0.message.localizedCaseInsensitiveContains(query)
                    }

                if filteredFindings.isEmpty {
                    WorkbenchEmptyStateView(
                        asset: .emptyAuditReport,
                        title: viewModel.tr("audit.privacyZero"),
                        subtitle: viewModel.tr("report.empty.privacy")
                    )
                } else {
                    let rows = filteredFindings.enumerated().map { PrivacyFindingRowItem(index: $0.offset, finding: $0.element) }
                    Table(rows) {
                        TableColumn(viewModel.tr("report.col.severity")) { row in
                            let tone: StatusPill.Tone =
                                row.finding.severity == .critical ? .danger : (row.finding.severity == .warning ? .warning : .accent)
                            StatusPill(text: row.finding.severity.localizedTitle(in: viewModel.appLanguage), tone: tone)
                        }
                        .width(min: 90, ideal: 105)

                        TableColumn(viewModel.tr("report.col.category")) { row in
                            Text(row.finding.category.localizedTitle(in: viewModel.appLanguage))
                                .font(.caption.monospaced())
                        }
                        .width(min: 140, ideal: 165)

                        TableColumn(viewModel.tr("report.col.identifier")) { row in
                            Text(row.finding.identifier)
                                .font(.body.monospaced())
                        }
                        .width(min: 140, ideal: 185)

                        TableColumn(viewModel.tr("report.col.file")) { row in
                            Text(row.finding.filePath)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 140, ideal: 200)

                        TableColumn(viewModel.tr("report.col.message")) { row in
                            Text(row.finding.message)
                                .font(.callout)
                        }
                    }
                }
            }
        } else {
            WorkbenchEmptyStateView(
                asset: .emptyAuditReport,
                title: viewModel.tr("audit.privacyRunHint"),
                subtitle: viewModel.tr("audit.noReportDesc"),
                actionTitle: viewModel.tr("audit.scanPrivacyOnly"),
                actionSystemImage: "hand.raised"
            ) {
                Task { await viewModel.scanTargetPrivacyOnly() }
            }
        }
    }

    // MARK: - 4. Un-obfuscated Residual Risks + Add to Next Round

    @ViewBuilder
    private var residualRisksView: some View {
        if let risks = viewModel.currentAuditReport?.residualRisks {
            let query = viewModel.auditSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let filteredRisks =
                query.isEmpty
                ? risks
                : risks.filter {
                    $0.identifier.localizedCaseInsensitiveContains(query)
                        || $0.location.localizedCaseInsensitiveContains(query)
                        || $0.kind.localizedCaseInsensitiveContains(query)
                        || $0.reason.localizedCaseInsensitiveContains(query)
                }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: WorkbenchSpacing.md) {
                    Text(viewModel.trf("audit.residualHeaderFormat", filteredRisks.count))
                        .font(.headline)
                    Spacer()
                    RecessedSearchField(
                        placeholder: viewModel.tr("audit.searchTablePlaceholder"),
                        text: $viewModel.auditSearchText,
                        minWidth: 190,
                        maxWidth: 250
                    )
                    if !filteredRisks.isEmpty {
                        Button(viewModel.tr("audit.residualAddAll")) {
                            for risk in filteredRisks {
                                viewModel.addResidualRiskToNextRound(risk)
                            }
                        }
                        .buttonStyle(DeskButtonStyle(.primary))
                        .controlSize(.small)
                        .disabled(viewModel.selectedProfile == nil)
                    }
                }
                .padding(.horizontal, WorkbenchSpacing.lg)
                .padding(.vertical, 10)
                .background(WorkbenchTheme.cardHeaderSurface.opacity(0.6))

                Divider()

                if filteredRisks.isEmpty {
                    WorkbenchEmptyStateView(
                        asset: .emptyAuditReport,
                        title: viewModel.tr("audit.residualZero"),
                        subtitle: viewModel.tr("report.empty.residual")
                    )
                } else {
                    let rows = filteredRisks.enumerated().map { ResidualRiskRowItem(index: $0.offset, risk: $0.element) }
                    Table(rows) {
                        TableColumn(viewModel.tr("report.col.kind")) { row in
                            StatusPill(text: row.risk.kind, tone: .neutral)
                        }
                        .width(min: 80, ideal: 95)

                        TableColumn(viewModel.tr("report.col.identifier")) { row in
                            Text(row.risk.identifier)
                                .font(.body.monospaced())
                        }
                        .width(min: 150, ideal: 210)

                        TableColumn(viewModel.tr("report.col.location")) { row in
                            Text(row.risk.location)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 130, ideal: 180)

                        TableColumn(viewModel.tr("report.col.reason")) { row in
                            Text(row.risk.reason)
                                .font(.callout)
                        }

                        TableColumn(viewModel.tr("audit.col.actions")) { row in
                            let queued = viewModel.nextRoundQueuedIdentifiers.contains(row.risk.identifier)
                            HStack(spacing: 6) {
                                Button(queued ? viewModel.tr("audit.residualQueued") : viewModel.tr("audit.residualAddOne")) {
                                    viewModel.addResidualRiskToNextRound(row.risk)
                                }
                                .buttonStyle(DeskButtonStyle(.primary))
                                .controlSize(.small)
                                .disabled(viewModel.selectedProfile == nil)

                                Button(viewModel.tr("audit.residualWhitelist")) {
                                    viewModel.whitelistResidualRisk(row.risk)
                                }
                                .buttonStyle(DeskButtonStyle())
                                .controlSize(.small)
                                .disabled(viewModel.selectedProfile == nil)
                            }
                        }
                        .width(min: 220, ideal: 250)
                    }
                }
            }
        } else {
            WorkbenchEmptyStateView(
                asset: .emptyAuditReport,
                title: viewModel.tr("audit.residualRunHint"),
                subtitle: viewModel.tr("audit.noReportDesc"),
                actionTitle: viewModel.tr("audit.emptyAction"),
                actionSystemImage: "play.circle.fill"
            ) {
                Task { await viewModel.runFullAudit() }
            }
        }
    }

    // MARK: - 5. Crash / IPS Symbolicator

    private var symbolicatorView: some View {
        VStack(spacing: 0) {
            VStack(spacing: WorkbenchSpacing.md) {
                VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(WorkbenchTheme.brandIndigo)
                            Text(viewModel.tr("audit.sym.dropHint"))
                                .font(.callout.weight(.semibold))
                        }
                        HStack(spacing: WorkbenchSpacing.sm) {
                            TextField(".crash / .ips", text: $viewModel.crashLogPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("audit.sym.browseCrash")) {
                                if let url = MacPanels.chooseFile(
                                    title: viewModel.tr("audit.sym.browseCrash"), extensions: ["crash", "ips", "txt", "log"])
                                {
                                    viewModel.crashLogPath = url.path
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                        }
                    }
                    .padding(WorkbenchSpacing.md)
                    .background(isDropTargeted ? WorkbenchTheme.brandIndigo.opacity(0.12) : WorkbenchTheme.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: WorkbenchRadius.card, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? WorkbenchTheme.brandIndigo : WorkbenchTheme.strongBorder,
                                style: StrokeStyle(lineWidth: 1.4, dash: [6, 4])
                            )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.card, style: .continuous))
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                            let ext = url.pathExtension.lowercased()
                            if ext == "json" {
                                viewModel.symbolicationMappingJSONPath = url.path
                            } else if ext == "dsym" {
                                viewModel.dsymPath = url.path
                            } else {
                                viewModel.crashLogPath = url.path
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: WorkbenchSpacing.sm) {
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("audit.sym.mappingJSONOpt"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("mappings.json", text: $viewModel.symbolicationMappingJSONPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(
                                    title: viewModel.tr("audit.sym.mappingJSONOpt"), extensions: ["json"])
                                {
                                    viewModel.symbolicationMappingJSONPath = url.path
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                        }

                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("audit.sym.dsymOpt"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField(".dSYM", text: $viewModel.dsymPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(title: viewModel.tr("audit.sym.dsymOpt"), extensions: ["dSYM"]) {
                                    viewModel.dsymPath = url.path
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                        }

                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("audit.sym.profile"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("", selection: $viewModel.symbolicationProfileId) {
                                Text(viewModel.tr("audit.sym.noProfile")).tag("")
                                ForEach(viewModel.profiles) { prof in
                                    Text(viewModel.profileName(prof)).tag(prof.id)
                                }
                            }
                            .labelsHidden()

                            Button {
                                Task { await viewModel.runSymbolication() }
                            } label: {
                                Label(viewModel.tr("audit.sym.symbolicate"), systemImage: "wand.and.stars")
                            }
                            .buttonStyle(DeskButtonStyle(.primary))
                            .disabled(viewModel.isBusy)
                        }
                    }
                    .frame(minWidth: 400)
                }
            }
            .padding(WorkbenchSpacing.lg)
            .background(WorkbenchTheme.cardHeaderSurface)

            Divider()

            if let sym = viewModel.symbolicationResult {
                HSplitView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.trf("audit.sym.restoredFramesFormat", sym.frames.count))
                                .font(.headline)
                            if let uuid = sym.binaryUUID {
                                StatusPill(text: "UUID: \(uuid)", tone: .neutral)
                            }
                            Spacer()
                        }
                        .padding(WorkbenchSpacing.md)
                        .background(WorkbenchTheme.cardHeaderSurface)
                        Divider()

                        let rows = sym.frames.enumerated().map { StackFrameRowItem(index: $0.offset, frame: $0.element) }
                        Table(rows) {
                            TableColumn("#") { row in
                                Text(row.frame.frameIndex.map { String(format: "%02d", $0) } ?? "—")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(WorkbenchTheme.telemetryCyan)
                            }
                            .width(38)

                            TableColumn(viewModel.tr("audit.sym.col.binary")) { row in
                                Text(row.frame.binaryName ?? "—")
                                    .font(.caption.monospaced())
                            }
                            .width(115)

                            TableColumn(viewModel.tr("audit.sym.col.obfuscated")) { row in
                                Text(row.frame.obfuscatedSymbol ?? "—")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }

                            TableColumn(viewModel.tr("audit.sym.col.restored")) { row in
                                Text(row.frame.restoredSymbol ?? "—")
                                    .font(.body.monospaced())
                                    .foregroundStyle(WorkbenchTheme.brandIndigo)
                            }

                            TableColumn(viewModel.tr("audit.sym.col.location")) { row in
                                if let f = row.frame.originalFile {
                                    let loc = row.frame.originalLine.map { "\(f):\($0)" } ?? f
                                    Text(loc)
                                        .font(.caption.monospaced())
                                } else {
                                    Text("—").foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .frame(minWidth: 340)

                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("audit.sym.restoredTrace"))
                                .font(.headline)
                            Spacer()
                            Button(viewModel.tr("common.copy")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(sym.restoredText, forType: .string)
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)

                            Button(viewModel.tr("audit.sym.saveTxt")) {
                                if let saveURL = MacPanels.saveFile(
                                    title: viewModel.tr("audit.sym.saveTxt"), defaultName: "symbolicated.crash.txt",
                                    extensionName: "txt")
                                {
                                    try? sym.restoredText.write(to: saveURL, atomically: true, encoding: .utf8)
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)
                        }
                        .padding(WorkbenchSpacing.md)
                        .background(WorkbenchTheme.cardHeaderSurface)
                        Divider()

                        CodeTextViewer(
                            text: sym.restoredText,
                            languageHint: "log",
                            highlightedLine: nil
                        )
                        CodeInspectorFooterBar(
                            languageHint: "crash",
                            text: sym.restoredText,
                            highlightedLine: nil
                        )
                    }
                    .frame(minWidth: 320)
                }
            } else {
                Text(viewModel.tr("audit.sym.readyDesc")).font(.system(size: 13))
                    .foregroundStyle(WorkbenchTheme.muted)
                    .padding(.top, 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}
