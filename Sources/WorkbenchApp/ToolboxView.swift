import AppKit
import ProjectAndAssetSync
import SwiftUI
import WorkbenchModels

struct ToolboxView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var search = ""
    @State private var stringSection = 0
    @State private var fileSection = 0

    private var selectedTool: ToolTab {
        ToolTab(rawValue: viewModel.selectedToolboxTabRaw) ?? .prefixReplacer
    }

    private var selectedToolBinding: Binding<ToolTab> {
        Binding(
            get: { ToolTab(rawValue: viewModel.selectedToolboxTabRaw) ?? .prefixReplacer },
            set: { viewModel.selectedToolboxTabRaw = $0.rawValue }
        )
    }

    // Tool 1: Batch Prefix Replacer
    @State private var prefixProjectPath: String = ""
    @State private var oldPrefix: String = ""
    @State private var newPrefix: String = ""
    @State private var renamePrefixFiles: Bool = true
    @State private var prefixResult: PrefixReplaceResult?

    // Tool 2: Unused & Duplicate Scanner
    @State private var cleanupProjectPath: String = ""
    @State private var cleanupReport: ResourceCleanupReport?
    @State private var selectedUnusedPaths: Set<String> = []

    // Tool 3: Manual String Cipher & Standalone Junk Files
    @State private var manualPlaintext: String = "https://api.example.com/v1/session"
    @State private var manualSeed: String = "manual-seed"
    @State private var stringSnippets: EncryptedStringSnippets?
    @State private var snippetLanguageTab: String = "Swift"
    @State private var decryptInputSnippet: String = ""
    @State private var decryptXorKeyText: String = ""
    @State private var decryptedPlaintext: String?
    @State private var decryptErrorText: String?
    @State private var lastDecryptedSignature: String?
    @State private var junkOutputDir: String = ""
    @State private var junkLanguage: SymbolLanguage = .swift
    @State private var junkFileCount: Int = 3
    @State private var junkClassPrefix: String = "MDW"
    @State private var generatedJunkFiles: [String] = []

    // Tool 4: DFA Sensitive Word Scanner
    @State private var dfaProjectPath: String = ""
    @State private var dfaKeywordsText: String = DeveloperToolboxService.defaultSensitiveKeywords.joined(separator: ", ")
    @State private var dfaReplaceText: String = ""
    @State private var dfaScanResult: SensitiveWordScanResult?

    // Tool 5: Batch Image & File Crypto
    @State private var imageInputPath: String = ""
    @State private var imageOutputDir: String = ""
    @State private var imageScaleFactor: Double = 1.0
    @State private var imageTintStrength: Double = 0.0
    @State private var imageOutputFormat: String = "png"
    @State private var batchImageResult: BatchImageProcessResult?
    @State private var cryptoInputPath: String = ""
    @State private var cryptoOutputPath: String = ""
    @State private var cryptoPassphrase: String = ""
    @State private var cryptoStatusText: String?

    enum ToolTab: String, CaseIterable, Identifiable {
        case prefixReplacer
        case unusedScanner
        case stringAndJunk
        case sensitiveDFA
        case imageAndCrypto

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .prefixReplacer: return "textformat.abc"
            case .unusedScanner: return "doc.on.doc"
            case .stringAndJunk: return "text.quote"
            case .sensitiveDFA: return "text.magnifyingglass"
            case .imageAndCrypto: return "photo"
            }
        }

        var searchKeys: [String] {
            switch self {
            case .prefixReplacer: return ["toolbox.oldPrefix", "toolbox.renamePrefixFiles"]
            case .unusedScanner: return ["toolbox.unusedResults", "toolbox.unusedSection"]
            case .stringAndJunk: return ["toolbox.stringCipherTitle", "toolbox.stringDecryptTitle", "toolbox.junkGeneratorTitle"]
            case .sensitiveDFA: return ["toolbox.replaceWith", "toolbox.sanitizeReplace"]
            case .imageAndCrypto: return ["toolbox.imageBatchTitle", "toolbox.fileCryptoTitle"]
            }
        }

        func title(in lang: AppLanguage) -> String {
            switch self {
            case .prefixReplacer: return L10n.tr("toolbox.tab.prefix", lang)
            case .unusedScanner: return L10n.tr("toolbox.tab.unused", lang)
            case .stringAndJunk: return L10n.tr("toolbox.tab.stringJunk", lang)
            case .sensitiveDFA: return L10n.tr("toolbox.tab.dfa", lang)
            case .imageAndCrypto: return L10n.tr("toolbox.tab.imageCrypto", lang)
            }
        }
    }

    private var matches: [ToolTab] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return ToolTab.allCases.filter { tool in
            query.isEmpty || tool.title(in: viewModel.appLanguage).localizedCaseInsensitiveContains(query)
                || tool.searchKeys.contains { viewModel.tr($0).localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                DeskHeader(title: viewModel.tr("section.toolbox"))
                Spacer()
                RecessedSearchField(placeholder: viewModel.tr("desk.searchTools"), text: $search, maxWidth: 300)
            }
            if matches.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySymbolScan, title: viewModel.tr("desk.empty"),
                    subtitle: viewModel.tr("review.resetFilters"),
                    actionTitle: viewModel.tr("common.clear"), actionSystemImage: "xmark"
                ) { search = "" }
            } else {
                GeometryReader { proxy in
                    if proxy.size.width >= 1040 {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 4) {
                                ForEach(matches) { tool in
                                    DeskNavRow(
                                        name: tool.title(in: viewModel.appLanguage), icon: tool.icon, selected: selectedTool == tool
                                    ) {
                                        selectedToolBinding.wrappedValue = tool
                                    }
                                }
                            }.frame(width: 220)
                            Divider()
                            toolContent
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            WorkbenchSegmentedTabStrip(tabs: matches, selection: selectedToolBinding) {
                                $0.title(in: viewModel.appLanguage)
                            }
                            toolContent
                        }
                    }
                }
            }
        }
        .padding(24)
        .onChange(of: search) { _, query in
            guard let match = matches.first else { return }
            if !matches.contains(selectedTool) { selectedToolBinding.wrappedValue = match }
            if !query.isEmpty,
                let index = selectedTool.searchKeys.firstIndex(where: { viewModel.tr($0).localizedCaseInsensitiveContains(query) })
            {
                if selectedTool == .stringAndJunk { stringSection = index }
                if selectedTool == .imageAndCrypto { fileSection = index }
            }
        }
        .onChange(of: cleanupProjectPath) { _, _ in
            cleanupReport = nil; selectedUnusedPaths = []
        }
        .onChange(of: prefixProjectPath) { _, _ in prefixResult = nil }
        .onChange(of: oldPrefix) { _, _ in prefixResult = nil }
        .onChange(of: newPrefix) { _, _ in prefixResult = nil }
        .onChange(of: renamePrefixFiles) { _, _ in prefixResult = nil }
        .onChange(of: dfaProjectPath) { _, _ in dfaScanResult = nil }
        .onChange(of: dfaKeywordsText) { _, _ in dfaScanResult = nil }
        .onChange(of: selectedTool) { _, _ in viewModel.clearAlerts() }
        .onAppear {
            syncDefaultProjectPath()
            if stringSnippets == nil {
                stringSnippets = DeveloperToolboxService.generateEncryptedStringSnippets(
                    plaintext: manualPlaintext,
                    seed: manualSeed
                )
            }
        }
        .onChange(of: viewModel.selectedProjectId) { _, _ in
            syncDefaultProjectPath()
        }
    }

    private func syncDefaultProjectPath() {
        guard !viewModel.projectIsIPA, let root = viewModel.selectedProject?.rootPath, !root.isEmpty else { return }
        if prefixProjectPath.isEmpty { prefixProjectPath = root }
        if cleanupProjectPath.isEmpty { cleanupProjectPath = root }
        if dfaProjectPath.isEmpty { dfaProjectPath = root }
    }

    private var toolContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch selectedTool {
                case .prefixReplacer: prefixReplacerPanel
                case .unusedScanner: unusedScannerPanel
                case .stringAndJunk:
                    Picker("", selection: $stringSection) {
                        Text(viewModel.tr("desk.stringEncrypt")).tag(0)
                        Text(viewModel.tr("desk.stringDecrypt")).tag(1)
                        Text(viewModel.tr("toolbox.generateFiles")).tag(2)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    stringAndJunkPanel
                case .sensitiveDFA: sensitiveDFAPanel
                case .imageAndCrypto:
                    Picker("", selection: $fileSection) {
                        Text(viewModel.tr("desk.imageTool")).tag(0)
                        Text(viewModel.tr("desk.cryptoTool")).tag(1)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    imageAndCryptoPanel
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 2)
        }.id(selectedTool)
    }

    private func confirmWrite(_ title: String, paths: [String]) -> Bool {
        guard !paths.isEmpty, paths.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = viewModel.tr(title)
        alert.informativeText = viewModel.tr("desk.writeNote")
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: min(190, 40 + 20 * paths.count)))
        let list = NSTextView(frame: area.bounds)
        list.isEditable = false
        list.isVerticallyResizable = true
        list.textContainerInset = NSSize(width: 6, height: 6)
        list.string = paths.joined(separator: "\n")
        area.hasVerticalScroller = true
        area.documentView = list
        alert.accessoryView = area
        alert.addButton(withTitle: viewModel.tr("common.cancel"))
        alert.addButton(withTitle: viewModel.tr(title))
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: - Tool 1: Batch Prefix Replacer

    private var prefixReplacerPanel: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            WorkbenchCard(title: viewModel.tr("toolbox.tab.prefix"), systemImage: "textformat.abc") {
                Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                    GridRow {
                        Text(viewModel.tr("toolbox.projectDir"))
                            .foregroundStyle(.secondary)
                        TextField("/path/to/Project", text: $prefixProjectPath)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                        Button(viewModel.tr("common.browse")) {
                            if let dir = MacPanels.chooseDirectory(
                                title: viewModel.tr("toolbox.projectDir"), prompt: viewModel.tr("common.select"))
                            {
                                prefixProjectPath = dir.path
                            }
                        }
                    }
                    GridRow {
                        Text(viewModel.tr("toolbox.oldPrefix"))
                            .foregroundStyle(.secondary)
                        HStack(spacing: WorkbenchSpacing.md) {
                            TextField("WHC", text: $oldPrefix)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Text("→")
                                .foregroundStyle(.secondary)
                            TextField("MDW", text: $newPrefix)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                        }
                        Toggle(viewModel.tr("toolbox.renamePrefixFiles"), isOn: $renamePrefixFiles)
                    }
                }

                HStack(spacing: WorkbenchSpacing.sm) {
                    Button {
                        runPrefixReplace(dryRun: true)
                    } label: {
                        Label(viewModel.tr("toolbox.previewChanges"), systemImage: "eye")
                    }
                    .buttonStyle(DeskButtonStyle())
                    .disabled(prefixProjectPath.isEmpty || oldPrefix.isEmpty || newPrefix.isEmpty)

                    Button {
                        runPrefixReplace(dryRun: false)
                    } label: {
                        Label(viewModel.tr("toolbox.applyReplace"), systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(DeskButtonStyle(.primary))
                    .disabled(prefixProjectPath.isEmpty || oldPrefix.isEmpty || newPrefix.isEmpty)

                    Spacer()
                }
                .padding(.top, WorkbenchSpacing.sm)
            }

            if let res = prefixResult {
                WorkbenchCard(title: viewModel.tr("toolbox.resultSummary"), systemImage: "list.bullet.rectangle") {
                    HStack(spacing: WorkbenchSpacing.sm) {
                        StatusPill(
                            text: res.dryRun ? viewModel.tr("toolbox.dryRunBadge") : viewModel.tr("toolbox.appliedBadge"),
                            tone: res.dryRun ? .info : .success
                        )
                        StatusPill(text: "\(res.totalReplacements) hits", tone: .accent, isMonospaced: true)
                        StatusPill(text: "\(res.modifiedFilesCount) files", tone: .neutral, isMonospaced: true)
                        StatusPill(text: "\(res.renamedFilesCount) renamed", tone: .purple, isMonospaced: true)
                    }
                    .padding(.bottom, WorkbenchSpacing.xs)

                    ForEach(res.items.prefix(40)) { item in
                        HStack {
                            Text(item.relativePath)
                                .font(.caption.monospaced())
                            if let renamed = item.renamedRelativePath {
                                Text("→ \(renamed)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(WorkbenchTheme.statusSuccess)
                            }
                            Spacer()
                            StatusPill(text: "\(item.replacementCount)", tone: .accent, isMonospaced: true)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func runPrefixReplace(dryRun: Bool) {
        if !dryRun {
            runPrefixReplace(dryRun: true)
            guard viewModel.errorMessage == nil, let preview = prefixResult, preview.dryRun,
                confirmWrite(
                    "toolbox.applyReplace",
                    paths: [prefixProjectPath, oldPrefix + " → " + newPrefix] + preview.items.map(\.relativePath))
            else { return }
        }
        do {
            prefixResult = try DeveloperToolboxService.replacePrefix(
                in: URL(fileURLWithPath: prefixProjectPath),
                oldPrefix: oldPrefix,
                newPrefix: newPrefix,
                renameFiles: renamePrefixFiles,
                dryRun: dryRun
            )
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    // MARK: - Tool 2: Unused Resource & Duplicate Scanner

    private var unusedScannerPanel: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            WorkbenchCard(title: viewModel.tr("toolbox.tab.unused"), systemImage: "trash.slash") {
                HStack(spacing: WorkbenchSpacing.sm) {
                    Text(viewModel.tr("toolbox.projectDir"))
                        .foregroundStyle(.secondary)
                    TextField("/path/to/Project", text: $cleanupProjectPath)
                        .textFieldStyle(DeskInputStyle())
                        .font(.body.monospaced())
                    Button(viewModel.tr("common.browse")) {
                        if let dir = MacPanels.chooseDirectory(
                            title: viewModel.tr("toolbox.projectDir"), prompt: viewModel.tr("common.select"))
                        {
                            cleanupProjectPath = dir.path
                        }
                    }
                    Button {
                        runUnusedScan()
                    } label: {
                        Label(viewModel.tr("toolbox.scanNow"), systemImage: "magnifyingglass")
                    }
                    .buttonStyle(DeskButtonStyle(.primary))
                    .disabled(cleanupProjectPath.isEmpty)
                }
            }

            if let report = cleanupReport {
                WorkbenchCard(
                    title: viewModel.tr("toolbox.unusedResults"),
                    systemImage: "photo.stack",
                    headerAccessory: {
                        HStack(spacing: WorkbenchSpacing.sm) {
                            StatusPill(
                                text: "\(report.unusedResources.count) unused",
                                tone: report.unusedResources.isEmpty ? .success : .warning, isMonospaced: true)
                            StatusPill(
                                text: "\(report.duplicateGroups.count) dup groups",
                                tone: report.duplicateGroups.isEmpty ? .success : .info, isMonospaced: true)
                            StatusPill(
                                text: ByteCountFormatter.string(fromByteCount: report.totalReclaimableBytes, countStyle: .file),
                                tone: .accent, isMonospaced: true)
                            if !selectedUnusedPaths.isEmpty {
                                Button(viewModel.tr("toolbox.deleteSelected")) {
                                    deleteSelectedUnused()
                                }
                                .buttonStyle(DeskButtonStyle())
                                .tint(.red)
                                .controlSize(.small)
                            }
                        }
                    }
                ) {
                    if report.unusedResources.isEmpty && report.duplicateGroups.isEmpty {
                        Text(viewModel.tr("toolbox.cleanNoUnused"))
                            .font(.callout)
                            .foregroundStyle(WorkbenchTheme.statusSuccess)
                    } else {
                        if !report.unusedResources.isEmpty {
                            Text(viewModel.tr("toolbox.unusedSection"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(report.unusedResources.prefix(50)) { item in
                                HStack {
                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: { selectedUnusedPaths.contains(item.relativePath) },
                                            set: { on in
                                                if on {
                                                    selectedUnusedPaths.insert(item.relativePath)
                                                } else {
                                                    selectedUnusedPaths.remove(item.relativePath)
                                                }
                                            }
                                        )
                                    )
                                    .labelsHidden()
                                    Text(item.relativePath)
                                        .font(.caption.monospaced())
                                    Spacer()
                                    StatusPill(text: item.kind, tone: .neutral)
                                    Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if !report.duplicateGroups.isEmpty {
                            Divider().padding(.vertical, 6)
                            Text(viewModel.tr("toolbox.duplicateSection"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(report.duplicateGroups.prefix(30)) { grp in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        StatusPill(text: grp.reason, tone: .info)
                                        Text(grp.key)
                                            .font(.caption.monospaced().weight(.semibold))
                                    }
                                    Text(grp.relativePaths.joined(separator: "  ·  "))
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
        }
    }

    private func runUnusedScan() {
        do {
            cleanupReport = try DeveloperToolboxService.scanUnusedAndDuplicates(in: URL(fileURLWithPath: cleanupProjectPath))
            selectedUnusedPaths.removeAll()
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func deleteSelectedUnused() {
        guard !selectedUnusedPaths.isEmpty,
            confirmWrite("toolbox.deleteSelected", paths: [cleanupProjectPath] + selectedUnusedPaths.sorted())
        else { return }
        do {
            _ = try DeveloperToolboxService.removeItems(Array(selectedUnusedPaths), in: URL(fileURLWithPath: cleanupProjectPath))
            selectedUnusedPaths.removeAll()
            runUnusedScan()
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    // MARK: - Tool 3: Manual String Cipher & Standalone Junk Files

    private var stringAndJunkPanel: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            if stringSection == 0 {
                WorkbenchCard(
                    title: viewModel.tr("toolbox.stringCipherTitle"),
                    systemImage: "key.fill",
                    headerAccessory: {
                        if let snippets = stringSnippets {
                            StatusPill(
                                text: String(format: "XOR 0x%02X (%d)", snippets.xorKey, snippets.xorKey),
                                tone: .accent,
                                isMonospaced: true
                            )
                        }
                    }
                ) {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow {
                            Text(viewModel.tr("toolbox.plaintext"))
                                .foregroundStyle(.secondary)
                            TextField(viewModel.tr("toolbox.plaintext"), text: $manualPlaintext)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                        }
                        GridRow {
                            Text(viewModel.tr("sheet.randomSeed"))
                                .foregroundStyle(.secondary)
                            HStack {
                                TextField(viewModel.tr("sheet.randomSeed"), text: $manualSeed)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                                Button {
                                    stringSnippets = DeveloperToolboxService.generateEncryptedStringSnippets(
                                        plaintext: manualPlaintext,
                                        seed: manualSeed
                                    )
                                } label: {
                                    Label(viewModel.tr("toolbox.generateCipher"), systemImage: "lock.fill")
                                }
                                .buttonStyle(DeskButtonStyle(.primary))
                            }
                        }
                    }

                    if let snippets = stringSnippets {
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Picker("", selection: $snippetLanguageTab) {
                                Text("Swift").tag("Swift")
                                Text("ObjC").tag("ObjC")
                                Text("C++").tag("C++")
                                Text("Dart").tag("Dart")
                                Text("JS").tag("JS")
                                Text("C#").tag("C#")
                                Text("Lua").tag("Lua")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 420)

                            Spacer(minLength: WorkbenchSpacing.sm)

                            Button {
                                fillDecryptorFromGenerated(snippets)
                            } label: {
                                Label(viewModel.tr("toolbox.fillDecryptor"), systemImage: "arrow.down.doc")
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)

                            Button(viewModel.tr("common.copy")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(activeSnippetCode(snippets), forType: .string)
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)
                        }
                        .padding(.top, WorkbenchSpacing.sm)

                        CodeTextViewer(
                            text: activeSnippetCode(snippets),
                            languageHint: snippetLanguageTab.lowercased()
                        )
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                                .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
                        )

                        HStack(spacing: WorkbenchSpacing.xs) {
                            StatusPill(
                                text: "✓",
                                tone: .success,
                                isMonospaced: true
                            )
                            Text(snippets.verifiedRoundTrip)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 2)
                    }
                }

            } else if stringSection == 1 {
                WorkbenchCard(
                    title: viewModel.tr("toolbox.stringDecryptTitle"),
                    systemImage: "lock.open.fill",
                    headerAccessory: {
                        if !decryptInputSnippet.isEmpty || !decryptXorKeyText.isEmpty || decryptedPlaintext != nil
                            || decryptErrorText != nil
                        {
                            Button(viewModel.tr("common.clear")) {
                                decryptInputSnippet = ""
                                decryptXorKeyText = ""
                                decryptedPlaintext = nil
                                decryptErrorText = nil
                                lastDecryptedSignature = nil
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)
                        }
                    }
                ) {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow(alignment: .top) {
                            Text(viewModel.tr("toolbox.decryptSnippetLabel"))
                                .foregroundStyle(.secondary)
                                .padding(.top, 6)
                            ZStack(alignment: .topLeading) {
                                TextEditor(text: $decryptInputSnippet)
                                    .font(.system(.caption, design: .monospaced))
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .frame(height: 104)
                                    .background(WorkbenchTheme.codeBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                                            .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
                                    )
                                if decryptInputSnippet.isEmpty {
                                    Text(viewModel.tr("toolbox.decryptSnippetPlaceholder"))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 9)
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("toolbox.xorKeyLabel"))
                                .foregroundStyle(.secondary)
                            HStack(spacing: WorkbenchSpacing.sm) {
                                TextField(viewModel.tr("toolbox.xorKeyPlaceholder"), text: $decryptXorKeyText)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                                    .frame(maxWidth: 240)
                                    .onSubmit {
                                        if !decryptInputSnippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            && !decryptXorKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        {
                                            runStringDecrypt()
                                        }
                                    }

                                Button {
                                    runStringDecrypt()
                                } label: {
                                    Label(viewModel.tr("toolbox.decryptStringBtn"), systemImage: "lock.open.fill")
                                }
                                .buttonStyle(DeskButtonStyle(.primary))
                                .disabled(
                                    decryptInputSnippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        || decryptXorKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                )

                                Spacer()
                            }
                        }
                    }

                    if let err = decryptErrorText {
                        HStack(spacing: WorkbenchSpacing.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(WorkbenchTheme.statusDanger)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(WorkbenchTheme.statusDanger)
                                .textSelection(.enabled)
                        }
                        .padding(.top, WorkbenchSpacing.xs)
                    }

                    if let plain = decryptedPlaintext {
                        HStack(alignment: .top, spacing: WorkbenchSpacing.sm) {
                            StatusPill(
                                text: viewModel.tr("toolbox.decryptedResultLabel"),
                                systemImage: "checkmark.circle.fill",
                                tone: .success
                            )
                            Text(plain)
                                .font(.body.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button(viewModel.tr("common.copy")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(plain, forType: .string)
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)
                        }
                        .padding(WorkbenchSpacing.sm)
                        .background(WorkbenchTheme.codeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                                .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
                        )
                        .padding(.top, WorkbenchSpacing.xs)
                    }
                }
                .onChange(of: decryptInputSnippet) { _, newValue in
                    if decryptXorKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        let detectedKey = DeveloperToolboxService.extractXORKey(from: newValue)
                    {
                        decryptXorKeyText = String(format: "0x%02X", detectedKey)
                    }
                    invalidateStaleDecryptOutput()
                }
                .onChange(of: decryptXorKeyText) { _, _ in
                    invalidateStaleDecryptOutput()
                }

            } else {
                WorkbenchCard(title: viewModel.tr("toolbox.junkGeneratorTitle"), systemImage: "doc.badge.plus") {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow {
                            Text(viewModel.tr("toolbox.outputDir"))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/GeneratedFiles", text: $junkOutputDir)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let dir = MacPanels.chooseDirectory(
                                    title: viewModel.tr("toolbox.outputDir"), prompt: viewModel.tr("common.select"))
                                {
                                    junkOutputDir = dir.path
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("toolbox.junkParams"))
                                .foregroundStyle(.secondary)
                            HStack(spacing: WorkbenchSpacing.md) {
                                Picker("", selection: $junkLanguage) {
                                    Text("Swift").tag(SymbolLanguage.swift)
                                    Text("Objective-C").tag(SymbolLanguage.objc)
                                }
                                .labelsHidden()
                                .frame(width: 130)

                                Stepper("\(viewModel.tr("toolbox.fileCount")): \(junkFileCount)", value: $junkFileCount, in: 1...30)

                                TextField("MDW", text: $junkClassPrefix)
                                    .textFieldStyle(DeskInputStyle())
                                    .frame(width: 80)
                            }
                            Button {
                                do {
                                    guard
                                        confirmWrite(
                                            "toolbox.generateFiles",
                                            paths: [junkOutputDir, viewModel.tr("toolbox.fileCount") + " · " + String(junkFileCount)])
                                    else { return }
                                    generatedJunkFiles = try DeveloperToolboxService.generateStandaloneJunkFiles(
                                        in: URL(fileURLWithPath: junkOutputDir),
                                        language: junkLanguage,
                                        fileCount: junkFileCount,
                                        classPrefix: junkClassPrefix.isEmpty ? "MDW" : junkClassPrefix,
                                        seed: manualSeed
                                    )
                                    viewModel.errorMessage = nil
                                } catch {
                                    viewModel.errorMessage = error.localizedDescription
                                }
                            } label: {
                                Label(viewModel.tr("toolbox.generateFiles"), systemImage: "sparkles")
                            }
                            .buttonStyle(DeskButtonStyle(.primary))
                            .disabled(junkOutputDir.isEmpty)
                        }
                    }

                    if !generatedJunkFiles.isEmpty {
                        HStack {
                            StatusPill(text: "\(generatedJunkFiles.count) files generated", tone: .success)
                            Button(viewModel.tr("exec.revealOutput")) {
                                viewModel.revealInFinder(junkOutputDir)
                            }
                            .controlSize(.small)
                        }
                        .padding(.top, WorkbenchSpacing.xs)
                    }
                }
            }
        }
    }

    private func activeSnippetCode(_ s: EncryptedStringSnippets) -> String {
        switch snippetLanguageTab {
        case "ObjC": return s.objcSnippet
        case "C++": return s.cCppSnippet
        case "Dart": return s.dartSnippet
        case "JS": return s.jsSnippet
        case "C#": return s.csharpSnippet
        case "Lua": return s.luaSnippet
        default: return s.swiftSnippet
        }
    }

    private func fillDecryptorFromGenerated(_ snippets: EncryptedStringSnippets) {
        decryptInputSnippet = activeSnippetCode(snippets)
        decryptXorKeyText = String(format: "0x%02X", snippets.xorKey)
        runStringDecrypt()
    }

    private var currentDecryptSignature: String {
        "\(decryptInputSnippet)\u{0}\(decryptXorKeyText)"
    }

    private func invalidateStaleDecryptOutput() {
        guard lastDecryptedSignature != currentDecryptSignature else { return }
        decryptedPlaintext = nil
        decryptErrorText = nil
        lastDecryptedSignature = nil
    }

    private func runStringDecrypt() {
        let signature = currentDecryptSignature
        guard let key = DeveloperToolboxService.parseXORKey(decryptXorKeyText) else {
            decryptedPlaintext = nil
            decryptErrorText = viewModel.tr("toolbox.invalidXorKey")
            lastDecryptedSignature = signature
            return
        }
        do {
            decryptedPlaintext = try DeveloperToolboxService.decryptByteArraySnippet(
                decryptInputSnippet,
                xorKey: key
            )
            decryptErrorText = nil
            lastDecryptedSignature = signature
        } catch {
            decryptedPlaintext = nil
            decryptErrorText = error.localizedDescription
            lastDecryptedSignature = signature
        }
    }

    // MARK: - Tool 4: DFA Sensitive Word Scanner

    private var sensitiveDFAPanel: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            WorkbenchCard(title: viewModel.tr("toolbox.tab.dfa"), systemImage: "text.magnifyingglass") {
                Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                    GridRow {
                        Text(viewModel.tr("toolbox.projectDir"))
                            .foregroundStyle(.secondary)
                        TextField("/path/to/Project", text: $dfaProjectPath)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                        Button(viewModel.tr("common.browse")) {
                            if let dir = MacPanels.chooseDirectory(
                                title: viewModel.tr("toolbox.projectDir"), prompt: viewModel.tr("common.select"))
                            {
                                dfaProjectPath = dir.path
                            }
                        }
                    }
                    GridRow {
                        Text(viewModel.tr("toolbox.keywords"))
                            .foregroundStyle(.secondary)
                        TextField("keyword1, keyword2, ...", text: $dfaKeywordsText)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                            .gridCellColumns(2)
                    }
                    GridRow {
                        Text(viewModel.tr("toolbox.replaceWith"))
                            .foregroundStyle(.secondary)
                        TextField(viewModel.tr("toolbox.replacePlaceholder"), text: $dfaReplaceText)
                            .textFieldStyle(DeskInputStyle())
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Button {
                                runDFAScan(applyReplace: false)
                            } label: {
                                Label(viewModel.tr("toolbox.scanNow"), systemImage: "magnifyingglass")
                            }
                            .buttonStyle(DeskButtonStyle(.primary))
                            .disabled(dfaProjectPath.isEmpty)

                            Button {
                                runDFAScan(applyReplace: true)
                            } label: {
                                Label(viewModel.tr("toolbox.sanitizeReplace"), systemImage: "wand.and.rays")
                            }
                            .buttonStyle(DeskButtonStyle())
                            .disabled(dfaProjectPath.isEmpty || dfaReplaceText.isEmpty)
                        }
                    }
                }
            }

            if let res = dfaScanResult {
                WorkbenchCard(title: viewModel.tr("toolbox.resultSummary"), systemImage: "exclamationmark.bubble") {
                    HStack(spacing: WorkbenchSpacing.sm) {
                        StatusPill(text: "\(res.scannedFilesCount) files", tone: .neutral, isMonospaced: true)
                        StatusPill(text: "\(res.hits.count) hits", tone: res.hits.isEmpty ? .success : .warning, isMonospaced: true)
                        if res.replacedCount > 0 {
                            StatusPill(text: "\(res.replacedCount) replaced", tone: .success, isMonospaced: true)
                        }
                    }
                    .padding(.bottom, WorkbenchSpacing.xs)

                    ForEach(res.hits.prefix(60)) { hit in
                        HStack(alignment: .top, spacing: WorkbenchSpacing.sm) {
                            StatusPill(text: hit.keyword, tone: .warning, isMonospaced: true)
                            Text("\(hit.relativePath):\(hit.line)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text(hit.lineExcerpt)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func runDFAScan(applyReplace: Bool) {
        let keywords =
            dfaKeywordsText
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if applyReplace {
            runDFAScan(applyReplace: false)
            guard viewModel.errorMessage == nil, let result = dfaScanResult,
                confirmWrite(
                    "toolbox.sanitizeReplace", paths: [dfaProjectPath, dfaReplaceText] + Set(result.hits.map(\.relativePath)).sorted())
            else { return }
        }
        do {
            dfaScanResult = try DeveloperToolboxService.scanSensitiveWords(
                in: URL(fileURLWithPath: dfaProjectPath),
                keywords: keywords,
                replaceWith: applyReplace ? dfaReplaceText : nil
            )
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    // MARK: - Tool 5: Batch Image & File AES-GCM Crypto

    private var imageAndCryptoPanel: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            if fileSection == 0 {
                WorkbenchCard(title: viewModel.tr("toolbox.imageBatchTitle"), systemImage: "photo.on.rectangle.angled") {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow {
                            Text(viewModel.tr("toolbox.inputPath"))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/Images", text: $imageInputPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let dir = MacPanels.chooseDirectory(
                                    title: viewModel.tr("toolbox.inputPath"), prompt: viewModel.tr("common.select"))
                                {
                                    imageInputPath = dir.path
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("toolbox.outputDir"))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/OutputImages", text: $imageOutputDir)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let dir = MacPanels.chooseDirectory(
                                    title: viewModel.tr("toolbox.outputDir"), prompt: viewModel.tr("common.select"))
                                {
                                    imageOutputDir = dir.path
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("toolbox.imageParams"))
                                .foregroundStyle(.secondary)
                            HStack(spacing: WorkbenchSpacing.md) {
                                Text(String(format: "%.2fx", imageScaleFactor))
                                    .font(.caption.monospaced())
                                Slider(value: $imageScaleFactor, in: 0.25...2.0, step: 0.25)
                                    .frame(width: 110)

                                Text(String(format: "Tint %.0f%%", imageTintStrength * 100))
                                    .font(.caption.monospaced())
                                Slider(value: $imageTintStrength, in: 0.0...0.5, step: 0.05)
                                    .frame(width: 100)

                                Picker("", selection: $imageOutputFormat) {
                                    Text("PNG").tag("png")
                                    Text("JPEG").tag("jpg")
                                    Text("TIFF").tag("tiff")
                                }
                                .labelsHidden()
                                .frame(width: 85)
                            }
                            Button {
                                do {
                                    guard confirmWrite("toolbox.processImages", paths: [imageInputPath + " → " + imageOutputDir])
                                    else { return }
                                    batchImageResult = try DeveloperToolboxService.processImages(
                                        in: URL(fileURLWithPath: imageInputPath),
                                        outputDir: URL(fileURLWithPath: imageOutputDir),
                                        scaleFactor: imageScaleFactor,
                                        tintRed: 0.25,
                                        tintGreen: 0.45,
                                        tintBlue: 0.85,
                                        tintStrength: imageTintStrength,
                                        outputFormat: imageOutputFormat
                                    )
                                    viewModel.errorMessage = nil
                                } catch {
                                    viewModel.errorMessage = error.localizedDescription
                                }
                            } label: {
                                Label(viewModel.tr("toolbox.processImages"), systemImage: "wand.and.stars")
                            }
                            .buttonStyle(DeskButtonStyle(.primary))
                            .disabled(imageInputPath.isEmpty || imageOutputDir.isEmpty)
                        }
                    }

                    if let imgRes = batchImageResult {
                        HStack {
                            StatusPill(text: "\(imgRes.processedFiles.count) processed", tone: .success, isMonospaced: true)
                            if !imgRes.skippedFiles.isEmpty {
                                StatusPill(text: "\(imgRes.skippedFiles.count) skipped", tone: .warning, isMonospaced: true)
                            }
                            Button(viewModel.tr("exec.revealOutput")) {
                                viewModel.revealInFinder(imgRes.outputDirectory)
                            }
                            .controlSize(.small)
                        }
                        .padding(.top, WorkbenchSpacing.xs)
                    }
                }

            } else {
                WorkbenchCard(title: viewModel.tr("toolbox.fileCryptoTitle"), systemImage: "lock.doc.fill") {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow {
                            Text(viewModel.tr("toolbox.inputFile"))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/asset.json", text: $cryptoInputPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(title: viewModel.tr("toolbox.inputFile"), extensions: []) {
                                    cryptoInputPath = url.path
                                    if cryptoOutputPath.isEmpty {
                                        cryptoOutputPath = url.path + ".owgcm"
                                    }
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("toolbox.outputFile"))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/asset.owgcm", text: $cryptoOutputPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.saveAs")) {
                                if let url = MacPanels.saveFile(
                                    title: viewModel.tr("toolbox.outputFile"), defaultName: "output.owgcm", extensionName: "owgcm")
                                {
                                    cryptoOutputPath = url.path
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("toolbox.passphrase"))
                                .foregroundStyle(.secondary)
                            SecureField(viewModel.tr("toolbox.passphrasePlaceholder"), text: $cryptoPassphrase)
                                .textFieldStyle(DeskInputStyle())
                            HStack(spacing: WorkbenchSpacing.sm) {
                                Button(viewModel.tr("toolbox.encryptBtn")) {
                                    runFileCrypto(decrypt: false)
                                }
                                .buttonStyle(DeskButtonStyle(.primary))
                                .disabled(cryptoInputPath.isEmpty || cryptoOutputPath.isEmpty || cryptoPassphrase.isEmpty)

                                Button(viewModel.tr("toolbox.decryptBtn")) {
                                    runFileCrypto(decrypt: true)
                                }
                                .buttonStyle(DeskButtonStyle())
                                .disabled(cryptoInputPath.isEmpty || cryptoOutputPath.isEmpty || cryptoPassphrase.isEmpty)
                            }
                        }
                    }

                    if let status = cryptoStatusText {
                        StatusPill(text: status, systemImage: "checkmark.circle.fill", tone: .success)
                            .padding(.top, WorkbenchSpacing.xs)
                    }
                }
            }
        }
    }

    private func runFileCrypto(decrypt: Bool) {
        guard !OutputPolicy.overlaps(cryptoInputPath, cryptoOutputPath) else {
            viewModel.errorMessage = viewModel.tr("desk.overlap"); return
        }
        guard confirmWrite(decrypt ? "toolbox.decryptBtn" : "toolbox.encryptBtn", paths: [cryptoInputPath + " → " + cryptoOutputPath])
        else { return }
        do {
            try DeveloperToolboxService.encryptOrDecryptFile(
                inputURL: URL(fileURLWithPath: cryptoInputPath),
                outputURL: URL(fileURLWithPath: cryptoOutputPath),
                passphrase: cryptoPassphrase,
                decrypt: decrypt
            )
            cryptoStatusText = decrypt ? viewModel.tr("toolbox.decryptSuccess") : viewModel.tr("toolbox.encryptSuccess")
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }
}
