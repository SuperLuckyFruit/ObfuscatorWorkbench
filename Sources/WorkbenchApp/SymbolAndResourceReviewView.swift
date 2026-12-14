import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchModels

private struct ResourceRowItem: Identifiable {
    let resource: ScannedResource
    var id: String { resource.relativePath }
}

private struct SavedMappingRowItem: Identifiable {
    let index: Int
    let entry: SymbolMappingEntry
    var id: String { "\(entry.id ?? Int64(index))-\(entry.language.rawValue)-\(entry.symbolKind.rawValue)-\(entry.originalName)" }
}

struct SymbolAndResourceReviewView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var reviewMode: ReviewMode = .symbols
    @State private var isDropTargeted: Bool = false

    enum ReviewMode: String, CaseIterable, Identifiable {
        case symbols = "Symbols"
        case resources = "Resources"
        case savedMappings = "Persisted Mappings"

        var id: String { rawValue }

        func localizedTitle(in lang: AppLanguage) -> String {
            switch self {
            case .symbols: return L10n.tr("review.tab.symbols", lang)
            case .resources: return L10n.tr("review.tab.resources", lang)
            case .savedMappings: return L10n.tr("review.tab.savedMappings", lang)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                DeskHeader(
                    title: viewModel.tr("section.symbolAndResourceReview"),
                    subtitle: viewModel.selectedProject.map { _ in viewModel.profileName(viewModel.selectedProfile) })
                Spacer()
                if viewModel.selectedProfile != nil {
                    Button(viewModel.tr("desk.settings")) { viewModel.openProfileEditor() }
                }
                Button {
                    viewModel.selectedSection = .projectsAndProfiles
                } label: {
                    Label(viewModel.tr("desk.back"), systemImage: "arrow.left")
                }
                .buttonStyle(DeskButtonStyle(.quiet))
            }
            if viewModel.scanResult != nil || !viewModel.savedMappings.isEmpty {
                HStack(spacing: 12) {
                    reviewModeStrip
                    Spacer(minLength: 4)
                    Button(viewModel.tr("review.rescan")) { Task { await viewModel.scanOrPromptProject() } }
                        .buttonStyle(DeskButtonStyle(compact: true))
                    exportMenu
                }
            }
            if viewModel.scanResult == nil && reviewMode != .savedMappings {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan,
                    title: viewModel.tr("review.noScanTitle"), subtitle: viewModel.tr("review.noScanDesc"),
                    actionTitle: viewModel.tr(viewModel.selectedProject == nil ? "review.chooseAndScan" : "review.scan"),
                    actionSystemImage: "magnifyingglass"
                ) {
                    Task { await viewModel.scanOrPromptProject() }
                }
            } else {
                if viewModel.showCodePreview && reviewMode != .savedMappings {
                    VSplitView {
                        leftTableArea.frame(minHeight: 176)
                        rightPreviewArea.frame(minHeight: 182, idealHeight: 270)
                    }
                } else {
                    leftTableArea
                }
                HStack(spacing: 12) {
                    Text(viewModel.tr("desk.previewNote")).font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
                    Spacer()
                    if reviewMode != .savedMappings && (!viewModel.previewTitle.isEmpty || !viewModel.previewText.isEmpty) {
                        Button(viewModel.tr(viewModel.showCodePreview ? "desk.hideDetails" : "desk.details")) {
                            viewModel.showCodePreview.toggle()
                        }.buttonStyle(DeskButtonStyle(.link))
                    }
                    Button(viewModel.tr("desk.continue")) {
                        viewModel.selectedSection = .projectsAndProfiles
                    }.buttonStyle(DeskButtonStyle(.primary))
                }
            }
        }
        .padding(24)
        .disabled(viewModel.processingLocked)
        .onChange(of: viewModel.selectedSymbolID) { _, id in viewModel.showCodePreview = id != nil }
        .onChange(of: viewModel.selectedResourcePath) { _, id in viewModel.showCodePreview = id != nil }
        .onChange(of: reviewMode) { _, _ in
            viewModel.showCodePreview = false
            viewModel.selectedSymbolID = nil
            viewModel.selectedResourcePath = nil
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isDropTargeted ? WorkbenchTheme.brandIndigo : .clear, lineWidth: 2))
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                Task { await viewModel.loadAndScanProject(at: url) }
            }
        }
    }

    private var reviewModeStrip: some View {
        WorkbenchSegmentedTabStrip(tabs: ReviewMode.allCases, selection: $reviewMode) { mode in
            mode.localizedTitle(in: viewModel.appLanguage)
        }
    }

    private var exportMenu: some View {
        Menu {
            Button(viewModel.tr("review.exportMappingsCSV")) {
                viewModel.exportActiveMappings(asCSV: true)
            }
            Button(viewModel.tr("review.exportMappingsJSON")) {
                viewModel.exportActiveMappings(asCSV: false)
            }
        } label: {
            Label(viewModel.tr("desk.exportMappings"), systemImage: "square.and.arrow.up")
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(viewModel.selectedProfile == nil)
    }

    @ViewBuilder
    private var leftTableArea: some View {
        switch reviewMode {
        case .symbols:
            symbolsTablePanel
        case .resources:
            resourcesTablePanel
        case .savedMappings:
            savedMappingsTablePanel
        }
    }

    private var symbolsTablePanel: some View {
        let symbols = viewModel.filteredSymbols
        let all = viewModel.scanResult?.symbols ?? []
        let candidates = all.filter { !$0.excluded && viewModel.proposedName(for: $0) != nil }
        let warnings = candidates.filter { !$0.riskFlags.isEmpty }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(viewModel.trf("desk.summary", candidates.count, all.count - candidates.count))
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                if let scan = viewModel.scanResult, !scan.highRiskWarnings.isEmpty || !scan.detectedThirdPartySDKs.isEmpty {
                    Menu {
                        ForEach(scan.highRiskWarnings, id: \.self) { Text($0) }
                        if !scan.detectedThirdPartySDKs.isEmpty {
                            Text("SDK · " + scan.detectedThirdPartySDKs.joined(separator: ", "))
                        }
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(viewModel.tr("desk.details"))
                }
                Text(viewModel.trf("review.warningsCountFormat", warnings))
                    .font(.system(size: 13)).foregroundStyle(warnings > 0 ? WorkbenchTheme.statusWarning : WorkbenchTheme.muted)
            }
            HStack(spacing: 12) {
                RecessedSearchField(
                    placeholder: viewModel.tr("review.searchSymbol"), text: $viewModel.symbolSearchText, minWidth: 132, maxWidth: nil)
                Toggle(viewModel.tr("review.riskyOnly"), isOn: $viewModel.onlyShowRiskySymbols).toggleStyle(.checkbox)
                Menu {
                    Picker(viewModel.tr("review.col.lang"), selection: $viewModel.symbolLanguageFilter) {
                        Text(viewModel.tr("review.allLanguages")).tag(Optional<SymbolLanguage>.none)
                        ForEach(SymbolLanguage.allCases, id: \.self) {
                            Text($0.localizedTitle(in: viewModel.appLanguage)).tag(Optional($0))
                        }
                    }
                    Picker(viewModel.tr("review.col.riskBadges"), selection: $viewModel.symbolRiskFilter) {
                        Text(viewModel.tr("review.allRisks")).tag(Optional<SymbolRiskFlag>.none)
                        ForEach(SymbolRiskFlag.allCases, id: \.self) {
                            Text($0.localizedTitle(in: viewModel.appLanguage)).tag(Optional($0))
                        }
                    }
                    Divider()
                    Button(viewModel.tr("review.resetFilters")) {
                        viewModel.symbolSearchText = ""
                        viewModel.symbolLanguageFilter = nil
                        viewModel.symbolRiskFilter = nil
                        viewModel.onlyShowRiskySymbols = false
                    }
                } label: {
                    Image(
                        systemName: viewModel.symbolLanguageFilter == nil && viewModel.symbolRiskFilter == nil
                            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(viewModel.tr("desk.filter"))
                Menu {
                    Button(viewModel.tr("review.batchIncludeVisible")) { viewModel.setExcludedForVisibleSymbols(false) }
                    Button(viewModel.tr("desk.exclude")) { viewModel.setExcludedForVisibleSymbols(true) }
                    Button(viewModel.tr("review.batchExcludeRisky")) { viewModel.setExcludedForVisibleSymbols(true, onlyRisky: true) }
                } label: {
                    Text(viewModel.trf("desk.filtered", symbols.count))
                }.disabled(symbols.isEmpty).fixedSize()
            }
            if symbols.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan, title: viewModel.tr("desk.empty"), subtitle: viewModel.tr("review.resetFilters"))
            } else {
                symbolTable(symbols)
            }
        }
    }

    private func symbolTable(_ symbols: [SymbolCandidate]) -> some View {
        Table(symbols, selection: $viewModel.selectedSymbolID) {
            TableColumn(viewModel.tr("review.col.obfuscate")) { sym in
                Toggle(
                    sym.originalName,
                    isOn: Binding(
                        get: { !sym.excluded && viewModel.proposedName(for: sym) != nil },
                        set: { _ in viewModel.toggleSymbolExcluded(sym) })
                )
                .labelsHidden().toggleStyle(.checkbox)
                .disabled((!sym.excluded && viewModel.proposedName(for: sym) == nil) || sym.riskFlags.contains(.plusLoadMethod))
            }
            .width(58)
            TableColumn(viewModel.tr("review.col.originalSymbol")) { sym in
                VStack(alignment: .leading, spacing: 3) {
                    Text(sym.originalName).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(
                        [
                            sym.language.localizedTitle(in: viewModel.appLanguage), sym.kind.localizedTitle(in: viewModel.appLanguage),
                            sym.sourceFile.map { ($0 as NSString).lastPathComponent }
                        ].compactMap { $0 }.joined(separator: " · ")
                    )
                    .font(.system(size: 11)).foregroundStyle(WorkbenchTheme.muted).lineLimit(1).truncationMode(.middle)
                }
                .padding(.vertical, 4)
                .help(sym.originalName + "\n" + (sym.sourceFile ?? ""))
            }
            .width(min: 150, ideal: 228)
            TableColumn(viewModel.tr("review.col.proposedMapped")) { sym in
                let name = sym.excluded ? nil : viewModel.proposedName(for: sym)
                Text(name ?? viewModel.tr("review.excluded"))
                    .lineLimit(1).truncationMode(.middle).help(name ?? sym.originalName)
                    .foregroundStyle(name == nil ? WorkbenchTheme.muted : WorkbenchTheme.brandIndigo)
            }
            .width(min: 150, ideal: 228)
            TableColumn(viewModel.tr("review.col.riskBadges")) { sym in
                if sym.excluded || viewModel.proposedName(for: sym) == nil {
                    Text(viewModel.tr(sym.excluded ? "desk.protected" : "desk.notSelected"))
                        .font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
                } else if let flag = sym.riskFlags.first {
                    Text(flag.localizedTitle(in: viewModel.appLanguage))
                        .lineLimit(2).foregroundStyle(WorkbenchTheme.statusWarning)
                        .help(sym.riskFlags.map { $0.localizedHelp(in: viewModel.appLanguage) }.joined(separator: "\n"))
                } else {
                    Text(viewModel.tr("review.safe")).foregroundStyle(WorkbenchTheme.muted)
                }
            }
            .width(min: 106, ideal: 138, max: 185)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 44)
    }

    private var resourcesTablePanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: WorkbenchSpacing.sm) {
                RecessedSearchField(
                    placeholder: viewModel.tr("review.filterResources"),
                    text: $viewModel.resourceSearchText,
                    minWidth: 160,
                    maxWidth: nil
                )

                Picker(viewModel.tr("review.col.kind"), selection: $viewModel.resourceKindFilter) {
                    Text(viewModel.tr("review.allKinds")).tag(Optional<ResourceKind>.none)
                    ForEach(ResourceKind.allCases, id: \.self) { kind in
                        Text(kind.localizedTitle(in: viewModel.appLanguage)).tag(Optional(kind))
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(minWidth: 135, maxWidth: 180)
            }
            .padding(WorkbenchSpacing.md)
            .background(WorkbenchTheme.cardHeaderSurface.opacity(0.6))

            Divider()

            let rows = viewModel.filteredResources.map(ResourceRowItem.init)
            if viewModel.scanResult == nil {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan,
                    title: viewModel.tr("review.noScanTitle"),
                    subtitle: viewModel.tr("review.noScanDesc"),
                    actionTitle: viewModel.selectedProject == nil
                        ? viewModel.tr("review.chooseAndScan") : viewModel.tr("review.emptyAction"),
                    actionSystemImage: viewModel.selectedProject == nil ? "folder.badge.plus" : "magnifyingglass.circle.fill"
                ) {
                    Task { await viewModel.scanOrPromptProject() }
                }
            } else if rows.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan,
                    title: viewModel.tr("review.noMatchingResources"),
                    subtitle: viewModel.tr("review.filterResources")
                )
            } else {
                Table(rows, selection: $viewModel.selectedResourcePath) {
                    TableColumn(viewModel.tr("review.col.include")) { row in
                        let excluded = viewModel.isResourceWhitelisted(row.resource.relativePath)
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { !excluded },
                                set: { _ in viewModel.toggleResourceWhitelisted(row.resource) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                    }
                    .width(64)

                    TableColumn(viewModel.tr("review.col.kind")) { row in
                        StatusPill(
                            text: row.resource.kind.localizedTitle(in: viewModel.appLanguage),
                            tone: .neutral
                        )
                    }
                    .width(min: 95, ideal: 110)

                    TableColumn(viewModel.tr("review.col.relativePath")) { row in
                        Text(row.resource.relativePath)
                            .font(.body.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    TableColumn(viewModel.tr("review.col.size")) { row in
                        Text(ByteCountFormatter.string(fromByteCount: row.resource.sizeBytes, countStyle: .file))
                            .font(.caption.monospacedDigit())
                    }
                    .width(84)

                    TableColumn(viewModel.tr("review.col.sha256")) { row in
                        Text(String(row.resource.sha256.prefix(12)))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .width(110)
                }
            }
        }
    }

    private var savedMappingsTablePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(viewModel.trf("review.savedMappingsTitleFormat", viewModel.savedMappings.count))
                    .font(.headline)
                Spacer()
            }
            .padding(WorkbenchSpacing.md)
            .background(WorkbenchTheme.cardHeaderSurface.opacity(0.6))

            Divider()

            if viewModel.savedMappings.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan,
                    title: viewModel.tr("review.noSavedMappingsTitle"),
                    subtitle: viewModel.tr("review.noSavedMappingsDesc"),
                    actionTitle: viewModel.selectedProject == nil
                        ? viewModel.tr("review.chooseAndScan") : viewModel.tr("review.emptyAction"),
                    actionSystemImage: viewModel.selectedProject == nil ? "folder.badge.plus" : "magnifyingglass.circle.fill"
                ) {
                    Task { await viewModel.scanOrPromptProject() }
                }
            } else {
                let rows = viewModel.savedMappings.enumerated().map { SavedMappingRowItem(index: $0.offset, entry: $0.element) }
                Table(rows) {
                    TableColumn(viewModel.tr("review.col.lang")) { row in
                        StatusPill(
                            text: row.entry.language.localizedTitle(in: viewModel.appLanguage),
                            tone: Self.languageTone(row.entry.language),
                            isMonospaced: true
                        )
                    }
                    .width(min: 84, ideal: 98)

                    TableColumn(viewModel.tr("review.col.kind")) { row in
                        Text(row.entry.symbolKind.localizedTitle(in: viewModel.appLanguage))
                            .font(.caption)
                    }
                    .width(min: 80, ideal: 95)

                    TableColumn(viewModel.tr("review.col.original")) { row in
                        Text(row.entry.originalName)
                            .font(.body.monospaced())
                    }

                    TableColumn(viewModel.tr("review.col.obfuscated")) { row in
                        Text(row.entry.obfuscatedName)
                            .font(.body.monospaced())
                            .foregroundStyle(WorkbenchTheme.brandIndigo)
                    }

                    TableColumn(viewModel.tr("review.col.excluded")) { row in
                        StatusPill(
                            text: row.entry.excluded ? viewModel.tr("common.yes") : viewModel.tr("common.no"),
                            tone: row.entry.excluded ? .warning : .neutral
                        )
                    }
                    .width(86)
                }
            }
        }
    }

    // MARK: - Right Preview Panel (ImHex / Xcode Jump-Bar Code Inspector)

    private var rightPreviewArea: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: WorkbenchSpacing.sm) {
                SectionIcon(
                    systemImage: viewModel.previewImage != nil ? "photo" : "chevron.left.forwardslash.chevron.right",
                    tint: WorkbenchTheme.brandIndigo,
                    size: 20
                )

                if let langHint = viewModel.previewLanguageHint, !langHint.isEmpty, viewModel.previewImage == nil {
                    StatusPill(text: langHint.uppercased(), tone: .info, isMonospaced: true)
                }

                Text(viewModel.previewTitle.isEmpty ? viewModel.tr("review.previewPlaceholder") : viewModel.previewTitle)
                    .font(.caption.monospaced().weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if viewModel.previewImage == nil && !viewModel.previewText.isEmpty {
                    WorkbenchSegmentedTabStrip(tabs: PreviewDisplayMode.allCases, selection: $viewModel.previewMode) { mode in
                        mode.localizedTitle(in: viewModel.appLanguage)
                    }

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.displayedPreviewText, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(viewModel.tr("review.copyCode"))
                }

                Button {
                    viewModel.showCodePreview = false
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(DeskButtonStyle(.quiet, compact: true))
                .accessibilityLabel(viewModel.tr("desk.hideDetails"))
                if let line = viewModel.previewHighlightedLine {
                    StatusPill(text: "L\(line)", tone: .accent, isMonospaced: true)
                }
            }
            .padding(.horizontal, WorkbenchSpacing.md)
            .padding(.vertical, 8)
            .background(WorkbenchTheme.cardHeaderSurface)

            Divider()

            if let image = viewModel.previewImage {
                let selectedRes = viewModel.scanResult?.resources.first(where: { $0.relativePath == viewModel.selectedResourcePath })
                VStack(spacing: WorkbenchSpacing.md) {
                    Spacer()
                    ZStack {
                        CheckerboardBackdrop(tileSize: 12)
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding(WorkbenchSpacing.lg)
                    }
                    .frame(maxWidth: 360, maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: WorkbenchRadius.card, style: .continuous)
                            .strokeBorder(WorkbenchTheme.strongBorder, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)

                    HStack(spacing: WorkbenchSpacing.sm) {
                        StatusPill(
                            text: "\(Int(image.size.width)) × \(Int(image.size.height)) px",
                            systemImage: "photo",
                            tone: .info,
                            isMonospaced: true
                        )
                        if let res = selectedRes {
                            StatusPill(
                                text: ByteCountFormatter.string(fromByteCount: res.sizeBytes, countStyle: .file),
                                tone: .neutral,
                                isMonospaced: true
                            )
                            StatusPill(
                                text: "SHA \(String(res.sha256.prefix(10)))",
                                tone: .purple,
                                isMonospaced: true
                            )
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(WorkbenchTheme.canvasBackground)
            } else if viewModel.previewText.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan,
                    title: viewModel.tr("review.previewPlaceholder"),
                    subtitle: viewModel.tr("review.noScanDesc")
                )
            } else if viewModel.previewMode == .split {
                VStack(spacing: 0) {
                    HSplitView {
                        VStack(spacing: 0) {
                            HStack {
                                StatusPill(
                                    text: viewModel.tr("review.previewOriginal"), tone: .neutral, isMonospaced: true, showDot: true)
                                Spacer()
                            }
                            .padding(.horizontal, WorkbenchSpacing.sm)
                            .padding(.vertical, 5)
                            .background(WorkbenchTheme.cardHeaderSurface)
                            Divider()
                            CodeTextViewer(
                                text: viewModel.previewText,
                                languageHint: viewModel.previewLanguageHint,
                                highlightedLine: viewModel.previewHighlightedLine
                            )
                        }
                        .frame(minWidth: 235, maxWidth: .infinity)
                        VStack(spacing: 0) {
                            HStack {
                                StatusPill(
                                    text: viewModel.tr("review.previewObfuscated"), tone: .accent, isMonospaced: true, showDot: true)
                                Spacer()
                            }
                            .padding(.horizontal, WorkbenchSpacing.sm)
                            .padding(.vertical, 5)
                            .background(WorkbenchTheme.cardHeaderSurface)
                            Divider()
                            CodeTextViewer(
                                text: viewModel.previewObfuscatedText.isEmpty
                                    ? viewModel.previewText : viewModel.previewObfuscatedText,
                                languageHint: viewModel.previewLanguageHint,
                                highlightedLine: viewModel.previewHighlightedLine
                            )
                        }
                        .frame(minWidth: 235, maxWidth: .infinity)
                    }
                    CodeInspectorFooterBar(
                        languageHint: viewModel.previewLanguageHint,
                        text: viewModel.previewObfuscatedText.isEmpty ? viewModel.previewText : viewModel.previewObfuscatedText,
                        highlightedLine: viewModel.previewHighlightedLine
                    )
                }
            } else {
                VStack(spacing: 0) {
                    CodeTextViewer(
                        text: viewModel.displayedPreviewText,
                        languageHint: viewModel.previewLanguageHint,
                        highlightedLine: viewModel.previewHighlightedLine
                    )
                    CodeInspectorFooterBar(
                        languageHint: viewModel.previewLanguageHint,
                        text: viewModel.displayedPreviewText,
                        highlightedLine: viewModel.previewHighlightedLine
                    )
                }
            }
        }
    }

    static func shortRiskLabel(_ flag: SymbolRiskFlag) -> String {
        switch flag {
        case .objcBridged: return "@objc"
        case .kvcOrReflection: return "KVC"
        case .codableProperty: return "Codable"
        case .plusLoadMethod: return "+load"
        case .ibOutletOrAction: return "IBOutlet"
        case .systemAPI: return "systemAPI"
        case .crossPlatformBridge: return "bridge"
        case .staticSDKPublicSymbol: return "staticSDK"
        }
    }

    static func riskTone(_ flag: SymbolRiskFlag) -> StatusPill.Tone {
        switch flag {
        case .plusLoadMethod, .kvcOrReflection, .systemAPI: return .danger
        case .objcBridged, .ibOutletOrAction, .crossPlatformBridge: return .warning
        case .codableProperty, .staticSDKPublicSymbol: return .accent
        }
    }

    static func riskColor(_ flag: SymbolRiskFlag) -> Color {
        switch flag {
        case .plusLoadMethod, .kvcOrReflection, .systemAPI: return WorkbenchTheme.statusDanger
        case .objcBridged, .ibOutletOrAction, .crossPlatformBridge: return WorkbenchTheme.statusWarning
        case .codableProperty, .staticSDKPublicSymbol: return WorkbenchTheme.brandIndigo
        }
    }

    static func languageTone(_ lang: SymbolLanguage) -> StatusPill.Tone {
        switch lang {
        case .swift: return .warning
        case .objc: return .accent
        case .cCpp: return .purple
        case .dart: return .info
        case .jsTs: return .success
        case .csharp: return .purple
        case .lua: return .info
        }
    }
}
