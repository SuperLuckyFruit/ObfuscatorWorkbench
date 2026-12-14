import AppKit
import ProfileStore
import SwiftUI
import WorkbenchModels

struct ProjectsAndProfilesView: View {
    @Bindable var viewModel: WorkbenchViewModel

    @State private var selectedTab: SubTab = .profileConfig
    @State private var advanced = false
    @State private var newWhitelistScope: WhitelistScope = .class
    @State private var newWhitelistPattern: String = ""
    @State private var newWhitelistWildcard: Bool = false
    @State private var newWhitelistNote: String = ""
    @State private var vocabPackNameInput: String = "custom_pack"
    @FocusState private var isWhitelistPatternFocused: Bool

    @State private var llvmEnabled: Bool = false
    @State private var isLLVMExpanded: Bool = false
    @State private var isRenovationExpanded: Bool = false
    @State private var llvmDylibPath: String = ""
    @State private var llvmOtherCFlags: String = ""
    @State private var llvmOtherCPPFlags: String = ""
    @State private var llvmOtherSwiftFlags: String = ""
    @State private var llvmMllvmFlags: String = ""

    enum SubTab: String, CaseIterable, Identifiable {
        case profileConfig = "Profile & LLVM Config"
        case snapshots = "Snapshots & Rollback"
        case whitelist = "Whitelist Rules"
        case vocabulary = "Vocabulary Packs"

        var id: String { rawValue }

        func localizedTitle(in lang: AppLanguage) -> String {
            switch self {
            case .profileConfig: return L10n.tr("projects.tab.profileConfig", lang)
            case .snapshots: return L10n.tr("projects.tab.snapshots", lang)
            case .whitelist: return L10n.tr("projects.tab.whitelist", lang)
            case .vocabulary: return L10n.tr("projects.tab.vocabulary", lang)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DeskHeader(title: viewModel.tr("desk.settings"), subtitle: viewModel.profileName(viewModel.selectedProfile))
                Spacer()
                Button {
                    viewModel.cancelProfileEditor()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(DeskButtonStyle(.quiet))
                .accessibilityLabel(viewModel.tr("common.dismiss"))
                .disabled(viewModel.processingLocked)
            }
            .padding(.horizontal, 24).padding(.top, 20)
            WorkbenchSegmentedTabStrip(
                tabs: viewModel.projectIsIPA ? [.profileConfig, .whitelist] : SubTab.allCases, selection: $selectedTab
            ) {
                $0.localizedTitle(in: viewModel.appLanguage)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            DeskFeedback(viewModel: viewModel)
            Divider()
            Group {
                switch selectedTab {
                case .profileConfig: profileConfigView
                case .snapshots: snapshotsView
                case .whitelist: whitelistView
                case .vocabulary: vocabularyView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .disabled(viewModel.processingLocked)
            Divider()
            HStack(spacing: 12) {
                if viewModel.isBusy { ProgressView().controlSize(.small) }
                Text(
                    viewModel.tr(
                        selectedTab == .profileConfig ? "desk.draft" : selectedTab == .vocabulary ? "desk.vocabHint" : "desk.immediate"
                    )
                )
                .foregroundStyle(WorkbenchTheme.muted).font(.system(size: 12))
                Spacer(minLength: 8)
                Button(viewModel.tr("common.cancel")) { viewModel.cancelProfileEditor() }
                    .keyboardShortcut(.cancelAction)
                Button(viewModel.tr("desk.apply")) {
                    applyLLVMFieldsToEditingProfile()
                    viewModel.commitProfileDraft()
                }
                .buttonStyle(DeskButtonStyle(.primary))
            }
            .disabled(viewModel.processingLocked)
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .onAppear { syncLLVMFieldsFromProfile() }
    }

    // MARK: - SubTab 1: Profile & LLVM Config

    @ViewBuilder
    private var profileConfigView: some View {
        if let profile = viewModel.profileDraft {
            ScrollView {
                VStack(alignment: .leading, spacing: WorkbenchSpacing.lg) {
                    HStack {
                        Text(viewModel.tr("preset.sectionTitle")).font(.headline)
                        Spacer()
                        if !ProfilePreset.allCases.contains(where: { $0.matches(profile) }) {
                            Text(viewModel.tr("desk.custom")).font(.callout).foregroundStyle(WorkbenchTheme.muted)
                        }
                    }
                    ForEach(ProfilePreset.allCases.filter { ($0 == .ipaQuick) == viewModel.projectIsIPA }) { preset in
                        presetButton(preset, profile: profile)
                    }
                    if profile.workspaceMode == .inplaceWithSnapshot, !viewModel.projectIsIPA {
                        DeskNote(text: viewModel.tr("desk.modifyNote"), tone: .warning)
                    }
                    DisclosureGroup(isExpanded: $advanced) {
                        if viewModel.projectIsIPA {
                            ipaProfileOptions(profile)
                        } else {
                            advancedOptions(profile)
                        }
                    } label: {
                        Text(viewModel.tr("desk.advanced")).font(.system(size: 14, weight: .medium))
                    }
                    .padding(.vertical, 5)
                }
                .padding(24)
            }
        }
    }

    private func ipaProfileOptions(_ profile: ObfuscationProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskRow(title: viewModel.tr("sheet.profileName")) {
                TextField(
                    viewModel.tr("sheet.profileName"),
                    text: Binding(
                        get: { profile.name }, set: { viewModel.profileDraft?.name = $0 }
                    )
                ).textFieldStyle(DeskInputStyle()).frame(width: 330)
            }
            DeskRow(title: viewModel.tr("sheet.randomSeed"), detail: viewModel.tr("desk.seedHint")) {
                TextField(
                    viewModel.tr("sheet.randomSeed"),
                    text: Binding(
                        get: { profile.randomSeed }, set: { viewModel.profileDraft?.randomSeed = $0 }
                    )
                ).textFieldStyle(DeskInputStyle()).frame(width: 245)
                Button(viewModel.tr("sheet.randomize")) { viewModel.randomizeEditingSeed() }
            }
            Toggle(viewModel.tr("opt.obfuscateJS"), isOn: optBinding(\.obfuscateJS))
            Toggle(viewModel.tr("opt.mutateMediaFiles"), isOn: optBinding(\.mutateMediaFiles))
            Toggle(viewModel.tr("opt.mutateImages"), isOn: optBinding(\.mutateImages))
            if profile.options.mutateImages { imageControls(profile: profile) }
        }.padding(.vertical, 12)
    }

    private func advancedOptions(_ profile: ObfuscationProfile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Identity & Mode Card (Clean 2-Column InspectorFieldBox Grid)
            WorkbenchCard(title: viewModel.tr("projects.group.identity"), systemImage: "person.badge.key") {
                VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 210), spacing: WorkbenchSpacing.md),
                            GridItem(.flexible(minimum: 210), spacing: WorkbenchSpacing.md)
                        ],
                        spacing: WorkbenchSpacing.md
                    ) {
                        InspectorFieldBox(label: viewModel.tr("sheet.profileName"), systemImage: "tag") {
                            TextField(
                                viewModel.tr("sheet.profileName"),
                                text: Binding(
                                    get: { profile.name },
                                    set: { viewModel.profileDraft?.name = $0 }
                                )
                            )
                            .textFieldStyle(DeskInputStyle())
                        }

                        InspectorFieldBox(label: viewModel.tr("sheet.workspaceMode"), systemImage: "folder.badge.gearshape") {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { profile.workspaceMode },
                                    set: {
                                        viewModel.profileDraft?.workspaceMode = $0
                                    }
                                )
                            ) {
                                ForEach(WorkspaceMode.allCases, id: \.self) {
                                    Text($0.localizedTitle(in: viewModel.appLanguage)).tag($0)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        InspectorFieldBox(label: viewModel.tr("sheet.complianceTier"), systemImage: "checkmark.shield") {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { profile.complianceTier },
                                    set: {
                                        viewModel.profileDraft?.complianceTier = $0
                                    }
                                )
                            ) {
                                ForEach(ComplianceTier.allCases, id: \.self) {
                                    Text($0.localizedTitle(in: viewModel.appLanguage)).tag($0)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        InspectorFieldBox(label: viewModel.tr("projects.runtimeProtection"), systemImage: "lock.shield") {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { profile.runtimeMode },
                                    set: {
                                        viewModel.profileDraft?.runtimeMode = $0
                                    }
                                )
                            ) {
                                ForEach(RuntimeProtectionMode.allCases, id: \.self) {
                                    Text($0.localizedTitle(in: viewModel.appLanguage)).tag($0)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        InspectorFieldBox(label: viewModel.tr("sheet.randomSeed"), systemImage: "key.fill") {
                            HStack(spacing: WorkbenchSpacing.xs) {
                                TextField(
                                    viewModel.tr("sheet.randomSeed"),
                                    text: Binding(
                                        get: { profile.randomSeed },
                                        set: { viewModel.profileDraft?.randomSeed = $0 }
                                    )
                                )
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())

                                Button {
                                    viewModel.randomizeEditingSeed()
                                } label: {
                                    Image(systemName: "die.face.5")
                                }
                                .buttonStyle(DeskButtonStyle())
                                .controlSize(.small)
                                .help(viewModel.tr("projects.newSeed"))
                            }
                            .help(viewModel.tr("desk.seedHint"))
                        }
                    }

                    FeatureToggleTile(
                        title: viewModel.tr("projects.reuseFixedMapping"),
                        isOn: Binding(
                            get: { profile.reuseFixedMapping },
                            set: {
                                viewModel.profileDraft?.reuseFixedMapping = $0
                            }
                        ),
                        tint: WorkbenchTheme.telemetryCyan
                    )
                }
            }

            // Naming & Vocabulary Card
            WorkbenchCard(title: viewModel.tr("projects.group.naming"), systemImage: "textformat.abc") {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(minimum: 180), spacing: WorkbenchSpacing.md),
                        GridItem(.flexible(minimum: 180), spacing: WorkbenchSpacing.md),
                        GridItem(.flexible(minimum: 150), spacing: WorkbenchSpacing.md)
                    ],
                    spacing: WorkbenchSpacing.md
                ) {
                    InspectorFieldBox(label: viewModel.tr("projects.namingStrategy"), systemImage: "wand.and.rays") {
                        Picker(
                            "",
                            selection: Binding(
                                get: { profile.options.namingStrategy },
                                set: {
                                    viewModel.profileDraft?.options.namingStrategy = $0
                                }
                            )
                        ) {
                            ForEach(NamingStrategy.allCases, id: \.self) {
                                Text($0.localizedTitle(in: viewModel.appLanguage)).tag($0)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    InspectorFieldBox(label: viewModel.tr("projects.vocabPack"), systemImage: "books.vertical") {
                        Picker(
                            "",
                            selection: Binding(
                                get: { profile.options.vocabularyPackName },
                                set: {
                                    viewModel.profileDraft?.options.vocabularyPackName = $0
                                }
                            )
                        ) {
                            ForEach(viewModel.vocabPacks.isEmpty ? ["builtin_default"] : viewModel.vocabPacks, id: \.self) { pack in
                                Text(pack).tag(pack)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    InspectorFieldBox(label: viewModel.tr("projects.customPrefix"), systemImage: "chevron.right") {
                        TextField(
                            "MDW",
                            text: Binding(
                                get: { profile.options.customPrefix },
                                set: { viewModel.profileDraft?.options.customPrefix = $0 }
                            )
                        )
                        .textFieldStyle(DeskInputStyle())
                        .font(.body.monospaced())
                    }
                }
            }

            // 3 Semantic Option Groups (ImHex Illuminated Feature Matrix)
            let symEnabledCount = [
                profile.options.renameClasses,
                profile.options.renameMethods,
                profile.options.renameProperties,
                profile.options.renameLocalVariables,
                profile.options.syncCodableCodingKeys,
                profile.options.syncReferencesInWhitelistedFiles,
                profile.options.obfuscateLocalizationKeys
            ].filter { $0 }.count
            let structEnabledCount = [
                profile.options.encryptStrings,
                profile.options.functionSplitting,
                profile.options.shuffleMethodOrder,
                profile.options.controlFlowObfuscation,
                profile.options.antiDCEInjection,
                profile.options.perturbUIColors,
                profile.options.stripComments,
                profile.options.stripDWARF
            ].filter { $0 }.count
            let resEnabledCount = [
                profile.options.renameFilesAndDirectories,
                profile.options.regenerateProjectUUIDs,
                profile.options.mutateImages,
                profile.options.mutateMediaFiles,
                profile.options.obfuscateJS,
                profile.options.compressHTMLCSSJS,
                profile.options.preferExternalJSObfuscator,
                profile.options.encryptOfflineWebResources
            ].filter { $0 }.count

            WorkbenchCard(
                title: viewModel.tr("projects.group.options"),
                systemImage: "slider.horizontal.3",
                headerAccessory: {
                    HStack(spacing: WorkbenchSpacing.sm) {
                        Button(viewModel.tr("opt.selectRecommended")) {
                            viewModel.applyPreset(.appStore43)
                        }
                        .buttonStyle(DeskButtonStyle())
                        .controlSize(.small)
                        Button(viewModel.tr("opt.selectAll")) {
                            setAllOptions(enabled: true)
                        }
                        .buttonStyle(DeskButtonStyle())
                        .controlSize(.small)
                    }
                }
            ) {
                VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                    optionGroupSection(
                        title: viewModel.tr("opt.group.symbols"),
                        systemImage: "chevron.left.forwardslash.chevron.right",
                        tint: WorkbenchTheme.brandIndigo,
                        activeCount: symEnabledCount,
                        totalCount: 7
                    ) {
                        FeatureToggleTile(
                            title: viewModel.tr("opt.renameClasses"), isOn: optBinding(\.renameClasses),
                            tint: WorkbenchTheme.brandIndigo)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.renameMethods"), isOn: optBinding(\.renameMethods),
                            tint: WorkbenchTheme.brandIndigo)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.renameProperties"), isOn: optBinding(\.renameProperties),
                            tint: WorkbenchTheme.brandIndigo)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.renameLocalVariables"), isOn: optBinding(\.renameLocalVariables),
                            tint: WorkbenchTheme.brandIndigo)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.syncCodableCodingKeys"), isOn: optBinding(\.syncCodableCodingKeys),
                            tint: WorkbenchTheme.brandIndigo)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.syncWhitelistedRefs"), isOn: optBinding(\.syncReferencesInWhitelistedFiles),
                            tint: WorkbenchTheme.brandIndigo)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.obfuscateLocalizationKeys"), isOn: optBinding(\.obfuscateLocalizationKeys),
                            tint: WorkbenchTheme.brandIndigo)
                    }

                    optionGroupSection(
                        title: viewModel.tr("opt.group.structure"),
                        systemImage: "lock.shield",
                        tint: WorkbenchTheme.accentPurple,
                        activeCount: structEnabledCount,
                        totalCount: 8
                    ) {
                        FeatureToggleTile(
                            title: viewModel.tr("opt.encryptStrings"), isOn: optBinding(\.encryptStrings),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.functionSplitting"), isOn: optBinding(\.functionSplitting),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.shuffleMethodOrder"), isOn: optBinding(\.shuffleMethodOrder),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.controlFlowObfuscation"), isOn: optBinding(\.controlFlowObfuscation),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.antiDCEInjection"), isOn: optBinding(\.antiDCEInjection),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.perturbUIColors"), isOn: optBinding(\.perturbUIColors),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.stripComments"), isOn: optBinding(\.stripComments),
                            tint: WorkbenchTheme.accentPurple)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.stripDWARF"), isOn: optBinding(\.stripDWARF), tint: WorkbenchTheme.accentPurple)
                    }

                    optionGroupSection(
                        title: viewModel.tr("opt.group.resources"),
                        systemImage: "photo.on.rectangle.angled",
                        tint: WorkbenchTheme.telemetryCyan,
                        activeCount: resEnabledCount,
                        totalCount: 8
                    ) {
                        FeatureToggleTile(
                            title: viewModel.tr("opt.renameFilesAndDirectories"), isOn: optBinding(\.renameFilesAndDirectories),
                            tint: WorkbenchTheme.telemetryCyan)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.regenerateProjectUUIDs"), isOn: optBinding(\.regenerateProjectUUIDs),
                            tint: WorkbenchTheme.telemetryCyan)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.mutateImages"), isOn: optBinding(\.mutateImages),
                            tint: WorkbenchTheme.telemetryCyan)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.mutateMediaFiles"), isOn: optBinding(\.mutateMediaFiles),
                            tint: WorkbenchTheme.telemetryCyan)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.obfuscateJS"), isOn: optBinding(\.obfuscateJS), tint: WorkbenchTheme.telemetryCyan
                        )
                        FeatureToggleTile(
                            title: viewModel.tr("opt.compressHTMLCSSJS"), isOn: optBinding(\.compressHTMLCSSJS),
                            tint: WorkbenchTheme.telemetryCyan)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.preferExternalJSObfuscator"), isOn: optBinding(\.preferExternalJSObfuscator),
                            tint: WorkbenchTheme.telemetryCyan)
                        FeatureToggleTile(
                            title: viewModel.tr("opt.encryptOfflineWebResources"), isOn: optBinding(\.encryptOfflineWebResources),
                            tint: WorkbenchTheme.telemetryCyan)
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: WorkbenchSpacing.lg) {
                            antiDCEAndImageControls(profile: profile)
                        }
                        VStack(alignment: .leading, spacing: WorkbenchSpacing.sm) {
                            antiDCEAndImageControls(profile: profile)
                        }
                    }
                    .padding(.top, 4)
                }
            }

            // Project & Bundle Metadata Renovation Card (Collapsed by default)
            WorkbenchCard(
                title: viewModel.tr("projects.group.renovation"),
                systemImage: "app.badge"
            ) {
                DisclosureGroup(isExpanded: $isRenovationExpanded) {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.lg, verticalSpacing: WorkbenchSpacing.sm) {
                        GridRow {
                            Text(viewModel.tr("projects.newProjectName"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField(viewModel.tr("common.optionalLeaveBlank"), text: optStringBinding(\.newProjectName))
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())

                            Text(viewModel.tr("projects.newBundleID"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("com.example.variant", text: optStringBinding(\.newBundleIdentifier))
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                        }
                        GridRow {
                            Text(viewModel.tr("projects.newDisplayName"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField(viewModel.tr("common.optionalLeaveBlank"), text: optStringBinding(\.newDisplayName))
                                .textFieldStyle(DeskInputStyle())

                            Text(viewModel.tr("projects.newVersionBuild"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            HStack(spacing: WorkbenchSpacing.xs) {
                                TextField("1.0.0", text: optStringBinding(\.newMarketingVersion))
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                                TextField("1", text: optStringBinding(\.newBuildVersion))
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                                    .frame(width: 72)
                            }
                        }
                    }
                    .padding(.top, WorkbenchSpacing.sm)
                } label: {
                    Text(viewModel.tr("projects.renovationHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // LLVM Pass Config Card (Collapsed by default unless enabled)
            WorkbenchCard(
                title: viewModel.tr("projects.group.llvm"),
                systemImage: "cpu",
                accentTone: llvmEnabled ? .purple : nil,
                headerAccessory: {
                    Toggle(viewModel.tr("projects.enableLLVM"), isOn: $llvmEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: llvmEnabled) { _, enabled in
                            if enabled { isLLVMExpanded = true }
                        }
                }
            ) {
                DisclosureGroup(isExpanded: $isLLVMExpanded) {
                    VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("projects.passPlugin"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                            TextField("/path/to/ObfuscatorPass.dylib", text: $llvmDylibPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(title: viewModel.tr("projects.passPlugin"), extensions: ["dylib"]) {
                                    llvmDylibPath = url.path
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: WorkbenchSpacing.sm) {
                            GridRow {
                                llvmFlagTag("OTHER_CFLAGS")
                                TextField("-mllvm -fla, ...", text: $llvmOtherCFlags)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            }
                            GridRow {
                                llvmFlagTag("OTHER_CPLUSPLUSFLAGS")
                                TextField("-mllvm -sub, ...", text: $llvmOtherCPPFlags)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            }
                            GridRow {
                                llvmFlagTag("OTHER_SWIFT_FLAGS")
                                TextField("-Xllvm ..., ...", text: $llvmOtherSwiftFlags)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            }
                            GridRow {
                                llvmFlagTag("-mllvm")
                                TextField("-fla, -bcf, -sobf", text: $llvmMllvmFlags)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            }
                        }
                        .padding(WorkbenchSpacing.md)
                        .background(WorkbenchTheme.codeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                                .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
                        )
                    }
                    .padding(.top, WorkbenchSpacing.sm)
                    .opacity(llvmEnabled ? 1.0 : 0.55)
                } label: {
                    Text(viewModel.tr("projects.llvmHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        }
        .padding(.top, 14)
    }

    private func presetButton(_ preset: ProfilePreset, profile: ObfuscationProfile) -> some View {
        let selected = preset.matches(profile)
        return Button {
            viewModel.applyPreset(preset)
        } label: {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(selected ? WorkbenchTheme.brandIndigo : WorkbenchTheme.strongBorder)
                VStack(alignment: .leading, spacing: 5) {
                    Text(preset.title(in: viewModel.appLanguage)).font(.system(size: 14, weight: .semibold))
                    Text(preset.subtitle(in: viewModel.appLanguage)).font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(WorkbenchTheme.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(15)
            .background(selected ? WorkbenchTheme.output : WorkbenchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? WorkbenchTheme.brandIndigo : WorkbenchTheme.hairlineBorder)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func antiDCEAndImageControls(profile: ObfuscationProfile) -> some View {
        Stepper(
            viewModel.trf("projects.antiDCECountFormat", profile.options.antiDCEClassCount),
            value: Binding(
                get: { profile.options.antiDCEClassCount },
                set: {
                    viewModel.profileDraft?.options.antiDCEClassCount = max(0, min(50, $0))
                }
            ), in: 0...50
        )
        .fixedSize(horizontal: true, vertical: false)

        imageControls(profile: profile)
    }

    @ViewBuilder
    private func imageControls(profile: ObfuscationProfile) -> some View {
        Picker(viewModel.tr("projects.imageMode"), selection: optBinding(\.imageMutationMode)) {
            ForEach(ImageMutationMode.allCases, id: \.self) { mode in
                Text(mode.localizedTitle(in: viewModel.appLanguage)).tag(mode)
            }
        }
        .frame(minWidth: 220, maxWidth: 320)

        if profile.options.imageMutationMode == .lsbWatermark {
            TextField(
                viewModel.tr("projects.watermarkText"),
                text: Binding(
                    get: { profile.options.lsbWatermarkText ?? "" },
                    set: { viewModel.profileDraft?.options.lsbWatermarkText = $0.isEmpty ? nil : $0 }
                )
            )
            .textFieldStyle(DeskInputStyle())
            .frame(minWidth: 140, maxWidth: 240)
        } else if profile.options.imageMutationMode == .pixelPerturbation {
            Stepper(
                viewModel.trf("projects.pixelStdDevFormat", profile.options.pixelStdDev),
                value: Binding(
                    get: { profile.options.pixelStdDev },
                    set: {
                        viewModel.profileDraft?.options.pixelStdDev = $0
                    }
                ), in: 0.5...8.0, step: 0.5
            )
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func optionGroupSection<Content: View>(
        title: String,
        systemImage: String,
        tint: Color = WorkbenchTheme.brandIndigo,
        activeCount: Int = 0,
        totalCount: Int = 0,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.sm) {
            HStack(spacing: 7) {
                SectionIcon(systemImage: systemImage, tint: tint, size: 20)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if totalCount > 0 {
                    StatusPill(
                        text: "\(activeCount) / \(totalCount)",
                        tone: activeCount == totalCount ? .success : (activeCount > 0 ? .accent : .neutral),
                        isMonospaced: true
                    )
                }
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 215), alignment: .leading)],
                spacing: 8
            ) {
                content()
            }
        }
        .padding(WorkbenchSpacing.md)
        .background(WorkbenchTheme.elevatedSurface.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control + 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WorkbenchRadius.control + 2, style: .continuous)
                .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
        )
    }

    private func llvmFlagTag(_ name: String) -> some View {
        Text(name)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(WorkbenchTheme.accentPurple)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(WorkbenchTheme.accentPurple.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - SubTab 2: Snapshots & Rollback

    private var snapshotsView: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            HStack(spacing: WorkbenchSpacing.md) {
                Text(viewModel.tr("snapshots.title"))
                    .font(.title3.weight(.semibold))
                if !viewModel.snapshots.isEmpty {
                    StatusPill(text: "\(viewModel.snapshots.count)", tone: .accent)
                }
                Spacer()
                Button {
                    Task { await viewModel.createManualSnapshot() }
                } label: {
                    Label(viewModel.tr("snapshots.createNow"), systemImage: "camera.aperture")
                }
                .buttonStyle(DeskButtonStyle())
                .disabled(viewModel.isBusy)
            }

            if viewModel.snapshots.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySnapshotsWhitelist,
                    title: viewModel.tr("snapshots.emptyTitle"),
                    subtitle: viewModel.tr("snapshots.emptyDesc"),
                    actionTitle: viewModel.tr("snapshots.emptyAction"),
                    actionSystemImage: "camera.aperture"
                ) {
                    Task { await viewModel.createManualSnapshot() }
                }
            } else {
                WorkbenchCard(title: viewModel.tr("snapshots.title"), systemImage: "clock.arrow.circlepath") {
                    Table(viewModel.snapshots) {
                        TableColumn(viewModel.tr("snapshots.col.id")) { snap in
                            Text(snap.id)
                                .font(.body.monospaced())
                        }
                        .width(min: 180, ideal: 240)

                        TableColumn(viewModel.tr("snapshots.col.created")) { snap in
                            Text(
                                Date(timeIntervalSince1970: TimeInterval(snap.createdAt)).formatted(
                                    date: .abbreviated, time: .shortened)
                            )
                            .font(.callout.monospacedDigit())
                        }
                        .width(min: 140, ideal: 170)

                        TableColumn(viewModel.tr("snapshots.col.sha256")) { snap in
                            Text(snap.manifestSHA256)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        TableColumn(viewModel.tr("snapshots.col.action")) { snap in
                            Button(viewModel.tr("snapshots.rollback")) {
                                let alert = NSAlert()
                                alert.alertStyle = .warning
                                alert.messageText = viewModel.tr("snapshots.rollback")
                                alert.informativeText =
                                    viewModel.tr("desk.restoreNote") + "\n" + (viewModel.selectedProject?.rootPath ?? "")
                                alert.addButton(withTitle: viewModel.tr("common.cancel"))
                                alert.addButton(withTitle: viewModel.tr("snapshots.rollback"))
                                if alert.runModal() == .alertSecondButtonReturn {
                                    Task { await viewModel.rollbackSnapshot(snap) }
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)
                            .disabled(viewModel.isBusy)
                        }
                        .width(min: 120, ideal: 140)
                    }
                    .frame(minHeight: 170)
                }
            }
        }
        .padding(WorkbenchSpacing.lg)
    }

    // MARK: - SubTab 3: Whitelist Rules

    private var whitelistView: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            WorkbenchCard(title: viewModel.tr("whitelist.addGroup"), systemImage: "line.3.horizontal.decrease.circle") {
                Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: WorkbenchSpacing.sm) {
                    GridRow {
                        Picker(viewModel.tr("whitelist.scope"), selection: $newWhitelistScope) {
                            ForEach(WhitelistScope.allCases, id: \.self) { scope in
                                Text(scope.localizedTitle(in: viewModel.appLanguage)).tag(scope)
                            }
                        }
                        .frame(minWidth: 160, maxWidth: 210)

                        TextField(viewModel.tr("whitelist.patternPlaceholder"), text: $newWhitelistPattern)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                            .focused($isWhitelistPatternFocused)
                            .onSubmit { submitWhitelistRule() }

                        Toggle(viewModel.tr("whitelist.wildcard"), isOn: $newWhitelistWildcard)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    GridRow {
                        TextField(viewModel.tr("whitelist.notePlaceholder"), text: $newWhitelistNote)
                            .textFieldStyle(DeskInputStyle())
                            .gridCellColumns(2)
                            .onSubmit { submitWhitelistRule() }

                        HStack {
                            Spacer()
                            Button {
                                submitWhitelistRule()
                            } label: {
                                Label(viewModel.tr("whitelist.addRule"), systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(DeskButtonStyle())
                            .disabled(newWhitelistPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }

            if viewModel.whitelistRules.isEmpty {
                WorkbenchEmptyStateView(
                    asset: .emptySnapshotsWhitelist,
                    title: viewModel.tr("whitelist.emptyTitle"),
                    subtitle: viewModel.tr("whitelist.emptyDesc"),
                    actionTitle: viewModel.tr("whitelist.emptyAction"),
                    actionSystemImage: "plus.circle"
                ) {
                    isWhitelistPatternFocused = true
                }
            } else {
                WorkbenchCard(
                    title: viewModel.tr("projects.tab.whitelist"),
                    systemImage: "checklist",
                    headerAccessory: {
                        StatusPill(text: "\(viewModel.whitelistRules.count)", tone: .accent, isMonospaced: true)
                    }
                ) {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(viewModel.whitelistRules, id: \.self) { rule in
                                HStack(spacing: WorkbenchSpacing.sm) {
                                    StatusPill(
                                        text: rule.scope.localizedTitle(in: viewModel.appLanguage),
                                        tone: whitelistScopeTone(rule.scope),
                                        isMonospaced: true
                                    )
                                    Text(rule.pattern)
                                        .font(.body.monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if rule.isWildcard {
                                        StatusPill(text: "*", tone: .warning, isMonospaced: true)
                                    }
                                    if let note = rule.note, !note.isEmpty {
                                        Text("— \(note)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    Spacer()
                                    Button {
                                        viewModel.deleteWhitelistRule(rule)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(WorkbenchTheme.statusDanger)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(WorkbenchTheme.codeBackground)
                                .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                                        .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
                                )
                            }
                        }
                    }
                    .frame(minHeight: 140)
                }
            }
        }
        .padding(WorkbenchSpacing.lg)
    }

    // MARK: - SubTab 4: Vocabulary Packs

    private var vocabularyView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WorkbenchSpacing.lg) {
                WorkbenchCard(title: viewModel.tr("vocab.extractGroup"), systemImage: "books.vertical") {
                    HStack(spacing: WorkbenchSpacing.md) {
                        Text(viewModel.tr("vocab.targetPackName"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        TextField("custom_pack", text: $vocabPackNameInput)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                            .frame(minWidth: 180, maxWidth: 260)
                        Button {
                            Task { await viewModel.promptAndExtractVocabulary(packName: vocabPackNameInput) }
                        } label: {
                            Label(viewModel.tr("vocab.chooseAndExtract"), systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(DeskButtonStyle())
                        .disabled(viewModel.isBusy)
                        Spacer()
                    }
                }

                WorkbenchCard(
                    title: viewModel.tr("vocab.availableGroup"),
                    systemImage: "tray.full",
                    headerAccessory: {
                        StatusPill(text: "\(viewModel.vocabPacks.count)", tone: .accent, isMonospaced: true)
                    }
                ) {
                    VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                        WorkbenchFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(viewModel.vocabPacks, id: \.self) { pack in
                                StatusPill(text: pack, systemImage: "books.vertical.fill", tone: .info, isMonospaced: true)
                            }
                        }

                        // ImHex Stacked Token Distribution Bar
                        let totalTokens = max(1, VocabRole.allCases.reduce(0) { $0 + (viewModel.vocabTokensSummary[$1] ?? 0) })
                        GeometryReader { proxy in
                            HStack(spacing: 2) {
                                ForEach(VocabRole.allCases, id: \.self) { role in
                                    let count = viewModel.vocabTokensSummary[role] ?? 0
                                    if count > 0 {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(vocabTone(for: role).foreground)
                                            .frame(width: max(6, proxy.size.width * CGFloat(count) / CGFloat(totalTokens)))
                                    }
                                }
                            }
                        }
                        .frame(height: 6)
                        .padding(3)
                        .background(WorkbenchTheme.codeBackground)
                        .clipShape(Capsule())

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 155), spacing: WorkbenchSpacing.md)],
                            spacing: WorkbenchSpacing.md
                        ) {
                            ForEach(VocabRole.allCases, id: \.self) { role in
                                MetricTileCard(
                                    title: role.localizedTitle(in: viewModel.appLanguage),
                                    value: "\(viewModel.vocabTokensSummary[role] ?? 0)",
                                    systemImage: vocabIcon(for: role),
                                    tone: vocabTone(for: role)
                                )
                            }
                        }
                    }
                }
            }
            .padding(WorkbenchSpacing.lg)
        }
    }

    // MARK: - Helpers

    private func vocabIcon(for role: VocabRole) -> String {
        switch role {
        case .prefix: return "tag"
        case .domain: return "building.columns"
        case .noun: return "cube"
        case .verb: return "bolt"
        }
    }

    private func vocabTone(for role: VocabRole) -> StatusPill.Tone {
        switch role {
        case .prefix: return .accent
        case .domain: return .info
        case .noun: return .success
        case .verb: return .purple
        }
    }

    private func whitelistScopeTone(_ scope: WhitelistScope) -> StatusPill.Tone {
        switch scope {
        case .class: return .accent
        case .method: return .info
        case .property: return .purple
        case .file: return .warning
        case .dir: return .warning
        case .string: return .neutral
        case .resource: return .success
        }
    }

    private func submitWhitelistRule() {
        let trimmed = newWhitelistPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.addWhitelistRule(
            scope: newWhitelistScope,
            pattern: trimmed,
            isWildcard: newWhitelistWildcard,
            note: newWhitelistNote
        )
        newWhitelistPattern = ""
        newWhitelistNote = ""
    }

    private func setAllOptions(enabled: Bool) {
        viewModel.profileDraft?.options.renameClasses = enabled
        viewModel.profileDraft?.options.renameMethods = enabled
        viewModel.profileDraft?.options.renameProperties = enabled
        viewModel.profileDraft?.options.renameLocalVariables = enabled
        viewModel.profileDraft?.options.renameFilesAndDirectories = enabled
        viewModel.profileDraft?.options.regenerateProjectUUIDs = enabled
        viewModel.profileDraft?.options.encryptStrings = enabled
        viewModel.profileDraft?.options.functionSplitting = enabled
        viewModel.profileDraft?.options.controlFlowObfuscation = enabled
        viewModel.profileDraft?.options.antiDCEInjection = enabled
        viewModel.profileDraft?.options.stripComments = enabled
        viewModel.profileDraft?.options.stripDWARF = enabled
        viewModel.profileDraft?.options.obfuscateJS = enabled
        viewModel.profileDraft?.options.compressHTMLCSSJS = enabled
        viewModel.profileDraft?.options.syncCodableCodingKeys = enabled
        viewModel.profileDraft?.options.mutateImages = enabled
    }

    private func optBinding<T>(_ keyPath: WritableKeyPath<ObfuscationOptions, T>) -> Binding<T> {
        Binding(
            get: { viewModel.profileDraft?.options[keyPath: keyPath] ?? ObfuscationOptions()[keyPath: keyPath] },
            set: {
                viewModel.profileDraft?.options[keyPath: keyPath] = $0
            }
        )
    }

    private func optStringBinding(_ keyPath: WritableKeyPath<ObfuscationOptions, String?>) -> Binding<String> {
        Binding(
            get: { viewModel.profileDraft?.options[keyPath: keyPath] ?? "" },
            set: { newVal in
                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                viewModel.profileDraft?.options[keyPath: keyPath] = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    private func syncLLVMFieldsFromProfile() {
        let cfg = viewModel.profileDraft?.llvmPassConfig
        llvmEnabled = cfg?.enabled ?? false
        llvmDylibPath = cfg?.dylibPath ?? ""
        llvmOtherCFlags = cfg?.otherCFlags.joined(separator: " ") ?? ""
        llvmOtherCPPFlags = cfg?.otherCPlusPlusFlags.joined(separator: " ") ?? ""
        llvmOtherSwiftFlags = cfg?.otherSwiftFlags.joined(separator: " ") ?? ""
        llvmMllvmFlags = cfg?.mllvmFlags.joined(separator: " ") ?? ""
    }

    private func applyLLVMFieldsToEditingProfile() {
        let original = viewModel.profileDraft?.llvmPassConfig
        guard
            llvmEnabled != (original?.enabled ?? false)
                || llvmDylibPath != (original?.dylibPath ?? "")
                || llvmOtherCFlags != (original?.otherCFlags.joined(separator: " ") ?? "")
                || llvmOtherCPPFlags != (original?.otherCPlusPlusFlags.joined(separator: " ") ?? "")
                || llvmOtherSwiftFlags != (original?.otherSwiftFlags.joined(separator: " ") ?? "")
                || llvmMllvmFlags != (original?.mllvmFlags.joined(separator: " ") ?? "")
        else { return }
        func splitFlags(_ raw: String) -> [String] {
            raw.split(whereSeparator: { $0 == "," || $0.isWhitespace })
                .map(String.init)
                .filter { !$0.isEmpty }
        }
        let dylib = llvmDylibPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = LLVMPassConfig(
            dylibPath: dylib.isEmpty ? nil : dylib,
            otherCFlags: splitFlags(llvmOtherCFlags),
            otherCPlusPlusFlags: splitFlags(llvmOtherCPPFlags),
            otherSwiftFlags: splitFlags(llvmOtherSwiftFlags),
            mllvmFlags: splitFlags(llvmMllvmFlags),
            enabled: llvmEnabled
        )
        viewModel.profileDraft?.llvmPassConfig = config
    }
}
