import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchModels

struct MainContentView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @Binding var appearanceMode: AppAppearanceMode
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveringDrop = false
    @State private var removing: ProjectWorkspace?
    @State private var showPreferences = false
    private let pages: [WorkbenchSection] = [.projectsAndProfiles, .auditAndIntegrity, .ipaUpload, .toolbox]

    init(viewModel: WorkbenchViewModel, appearanceMode: Binding<AppAppearanceMode> = .constant(.system)) {
        self.viewModel = viewModel
        self._appearanceMode = appearanceMode
    }

    private var currentPage: WorkbenchSection {
        pages.contains(viewModel.selectedSection) ? viewModel.selectedSection : .projectsAndProfiles
    }

    private var sectionTitle: String {
        currentPage.localizedTitle(in: viewModel.appLanguage)
    }

    var body: some View {
        @Bindable var tools = viewModel.environment
        GeometryReader { proxy in
            HStack(spacing: 0) {
                sidebar
                    .frame(width: proxy.size.width < 1200 ? 206 : 228)
                VStack(spacing: 0) {
                    header
                    VStack(spacing: 0) {
                        if !viewModel.showProfileEditor && !viewModel.showNewProfileSheet && viewModel.runningJob == nil {
                            DeskFeedback(viewModel: viewModel)
                            EnvironmentNotice(viewModel: viewModel)
                        }
                        detailContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .background(WorkbenchTheme.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16).strokeBorder(
                            hoveringDrop ? WorkbenchTheme.brandIndigo : WorkbenchTheme.hairlineBorder, lineWidth: hoveringDrop ? 2 : 1)
                    )
                    .padding([.bottom, .trailing], 8)
                }
            }
            .disabled(viewModel.showProfileEditor)
            .accessibilityHidden(viewModel.showProfileEditor)
            .overlay(alignment: .trailing) {
                if viewModel.showProfileEditor {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.18).contentShape(Rectangle()).onTapGesture {}
                        ProjectsAndProfilesView(viewModel: viewModel)
                            .frame(width: min(proxy.size.width - 60, 860))
                            .background(WorkbenchTheme.cardSurface)
                            .overlay(alignment: .leading) {
                                WorkbenchTheme.hairlineBorder
                                    .frame(width: 1)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                            .accessibilityAddTraits(.isModal)
                    }
                }
            }
            .background(WorkbenchTheme.canvasBackground)
        }
        .font(.system(size: 14))
        .foregroundStyle(WorkbenchTheme.ink)
        .tint(WorkbenchTheme.brandIndigo)
        .buttonStyle(DeskButtonStyle())
        .task {
            if viewModel.selectedSection != .ipaUpload && tools.report == nil { await tools.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !viewModel.processingLocked, !viewModel.checkingUpload else { return }
            Task { await tools.refresh() }
        }
        .sheet(isPresented: $tools.showDetails) { EnvironmentDetails(viewModel: viewModel) }
        .sheet(isPresented: $viewModel.showNewProfileSheet) {
            NewProfilePanel(viewModel: viewModel)
        }
        .alert(
            viewModel.tr("projects.removeHelp"),
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing
        ) { project in
            Button(viewModel.tr("common.cancel"), role: .cancel) {}
            Button(viewModel.tr("desk.remove"), role: .destructive) { viewModel.deleteProject(project) }
        } message: { project in
            Text(project.name + "\n" + viewModel.tr("desk.removeNote"))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                (WorkbenchImageCatalog.image(for: .appLogo) ?? Image(systemName: WorkbenchAsset.appLogo.sfSymbolFallback))
                    .renderingMode(.template)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 26, height: 26).frame(width: 29)
                    .foregroundStyle(WorkbenchTheme.brandIndigo)
                    .accessibilityHidden(true)
                Text(viewModel.tr("desk.title")).font(.system(size: 15, weight: .semibold)).lineLimit(2)
            }
            .padding(.leading, 9).frame(height: 56)
            .padding(.bottom, 14)
            ForEach(pages) { section in
                DeskNavRow(
                    name: section.localizedTitle(in: viewModel.appLanguage),
                    icon: icon(for: section), selected: section == currentPage
                ) {
                    viewModel.selectedSection = section
                }
                .disabled(viewModel.processingLocked)
            }
            if !viewModel.projects.isEmpty {
                Text(viewModel.tr("desk.recent"))
                    .font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
                    .padding(.leading, 12).padding(.top, 23).padding(.bottom, 6)
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(viewModel.projects) { project in
                            DeskNavRow(
                                name: project.name,
                                icon: project.projectKind == .ipaOnly ? "shippingbox" : "folder",
                                selected: project.id == viewModel.selectedProjectId && currentPage == .projectsAndProfiles,
                                recent: true
                            ) {
                                viewModel.openProject(project.id)
                            }
                            .help(project.rootPath)
                            .contextMenu {
                                Button(viewModel.tr("projects.revealInFinder")) { viewModel.revealInFinder(project.rootPath) }
                                Divider()
                                Button(viewModel.tr("projects.removeHelp"), role: .destructive) { removing = project }
                            }
                        }
                    }
                }
                .disabled(viewModel.processingLocked)
            }
            Spacer(minLength: 10)
            DeskNavRow(name: viewModel.tr("env.title"), icon: "stethoscope", selected: viewModel.environment.showDetails) {
                viewModel.environment.showDetails = true
            }
            .disabled(viewModel.processingLocked || viewModel.checkingUpload)
            VStack(spacing: 3) {
                if showPreferences {
                    appearanceOptions
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                            showPreferences = false
                        }
                }
                DeskNavRow(name: viewModel.tr("desk.appearance"), icon: "slider.horizontal.3", selected: showPreferences) {
                    showPreferences.toggle()
                }
            }
            .background {
                if showPreferences {
                    PreferencesClickBoundary { showPreferences = false }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $hoveringDrop, perform: dropProject)
    }

    private var appearanceOptions: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(AppAppearanceMode.allCases) { mode in
                let selected = appearanceMode == mode
                Button {
                    appearanceMode = mode
                    showPreferences = false
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: mode.systemImage).frame(width: 17)
                        Text(mode.localizedTitle(in: viewModel.appLanguage))
                        Spacer(minLength: 2)
                        if selected { Image(systemName: "checkmark").fontWeight(.semibold) }
                    }
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? WorkbenchTheme.brandIndigo : WorkbenchTheme.ink)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(selected ? WorkbenchTheme.output : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Divider().padding(.vertical, 5)
            HStack(spacing: 6) {
                Text(viewModel.tr("menu.language")).foregroundStyle(WorkbenchTheme.muted)
                Spacer(minLength: 0)
                Menu {
                    ForEach(AppLanguage.allCases) { lang in
                        Button {
                            viewModel.appLanguage = lang
                            showPreferences = false
                        } label: {
                            if lang == viewModel.appLanguage {
                                Label(lang.endonym, systemImage: "checkmark")
                            } else {
                                Text(lang.endonym)
                            }
                        }
                    }
                } label: {
                    Text(viewModel.appLanguage.endonym)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel(viewModel.tr("menu.language"))
                .accessibilityValue(viewModel.appLanguage.endonym)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10).frame(height: 30)
        }
        .padding(6)
        .background(WorkbenchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(WorkbenchTheme.hairlineBorder))
        .padding(.bottom, 5)
    }

    private func icon(for section: WorkbenchSection) -> String {
        switch section {
        case .projectsAndProfiles: return "square.3.layers.3d"
        case .auditAndIntegrity: return "checkmark.shield"
        case .ipaUpload: return "square.and.arrow.up"
        case .toolbox: return "briefcase"
        default: return section.systemImage
        }
    }

    private func dropProject(_ providers: [NSItemProvider]) -> Bool {
        guard !viewModel.processingLocked, !viewModel.showProfileEditor else { return false }
        return WorkbenchViewModel.handleFileDrop(providers: providers) { url in
            Task { await viewModel.openInput(url) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(sectionTitle).foregroundStyle(WorkbenchTheme.muted)
            if currentPage == .projectsAndProfiles {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(WorkbenchTheme.muted)
                Text(
                    viewModel.selectedSection == .projectsAndProfiles
                        ? viewModel.tr(
                            viewModel.selectedProject == nil
                                ? "desk.open" : viewModel.projectIsIPA ? "desk.ipaInfo" : "desk.sourceInfo")
                        : viewModel.selectedProject?.name ?? viewModel.selectedSection.localizedTitle(in: viewModel.appLanguage)
                )
                .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
            }
            Spacer(minLength: 4)
            if viewModel.isBusy && viewModel.runningJob == nil {
                ProgressView().controlSize(.small)
                Text(viewModel.busyMessage).lineLimit(1).foregroundStyle(WorkbenchTheme.muted)
            }
            if currentPage == .projectsAndProfiles && !viewModel.processingLocked {
                if viewModel.selectedProject != nil {
                    Button {
                        Task { await viewModel.promptAndAddProject() }
                    } label: {
                        Label(viewModel.tr("desk.switch"), systemImage: "folder")
                    }
                    .buttonStyle(DeskButtonStyle(.quiet))
                }
                Menu {
                    Button(viewModel.tr("desk.buildOnly")) {
                        viewModel.showStandalone(.xcodeBuildExport)
                    }
                    Button(viewModel.tr("section.executeAndBuild")) {
                        viewModel.showStandalone(viewModel.projectIsIPA ? .ipaObfuscation : .sourceObfuscation)
                    }
                    if let project = viewModel.selectedProject {
                        Divider()
                        Button(viewModel.tr("projects.redetectStack")) { viewModel.redetectSelectedProjectKind() }
                        Button(viewModel.tr("projects.revealInFinder")) { viewModel.revealInFinder(project.rootPath) }
                        Button(viewModel.tr("projects.removeHelp"), role: .destructive) { removing = project }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(viewModel.tr("desk.more")).help(viewModel.tr("desk.more"))
            }
            let target = appearanceMode.toggleTarget(system: colorScheme)
            let hint = viewModel.tr(target == .dark ? "desk.useDark" : "desk.useLight")
            Button {
                appearanceMode = target
            } label: {
                Image(systemName: target.systemImage).frame(width: 18)
            }
            .buttonStyle(DeskButtonStyle(.quiet, compact: true))
            .accessibilityLabel(hint)
            .accessibilityValue(appearanceMode.localizedTitle(in: viewModel.appLanguage))
            .help(hint)
        }
        .font(.system(size: 13))
        .padding(.leading, 12).padding(.trailing, 16).frame(height: 52)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.selectedSection {
        case .projectsAndProfiles:
            ProjectHomeView(viewModel: viewModel)
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $hoveringDrop, perform: dropProject)
        case .symbolAndResourceReview:
            SymbolAndResourceReviewView(viewModel: viewModel)
        case .executeAndBuild:
            ExecuteAndBuildView(viewModel: viewModel)
        case .auditAndIntegrity:
            AuditAndIntegrityView(viewModel: viewModel)
        case .ipaUpload:
            IPAUploadView(viewModel: viewModel)
        case .toolbox:
            ToolboxView(viewModel: viewModel)
        }
    }

}

/// Observe only while the panel is visible. The original click must still reach
/// the control under the pointer, including native text views and table rows.
struct PreferencesClickBoundary: NSViewRepresentable {
    let dismiss: () -> Void

    final class BoundaryView: NSView {
        var monitor: Any?
    }

    func makeNSView(context: Context) -> BoundaryView {
        let view = BoundaryView()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak view] event in
            guard let view, let window = view.window, event.window === window else { return event }
            let inside = view.bounds.contains(view.convert(event.locationInWindow, from: nil))
            if !inside || event.type == .rightMouseDown || event.type == .otherMouseDown {
                dismiss()
            } else if event.type == .leftMouseUp {
                // Let buttons commit first. A click in the panel's empty padding
                // has no button action of its own, but should still dismiss it.
                DispatchQueue.main.async { [weak view] in
                    if view?.window != nil { dismiss() }
                }
            }
            return event
        }
        return view
    }

    func updateNSView(_ view: BoundaryView, context: Context) {}

    static func dismantleNSView(_ view: BoundaryView, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        view.monitor = nil
    }
}

struct NewProfilePanel: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            DeskHeader(title: viewModel.tr("sheet.createVariantProfile"), subtitle: viewModel.selectedProject?.name)
            DeskFeedback(viewModel: viewModel)
            VStack(alignment: .leading, spacing: 8) {
                Text(viewModel.tr("sheet.profileName")).font(.headline)
                TextField(viewModel.tr("sheet.profileName"), text: $viewModel.newProfileName)
                    .textFieldStyle(DeskInputStyle())
            }
            if let preset = viewModel.newPreset {
                if !viewModel.projectIsIPA {
                    WorkbenchSegmentedTabStrip(
                        tabs: ProfilePreset.allCases.filter { $0 != .ipaQuick },
                        selection: Binding(get: { preset }, set: viewModel.selectNewPreset)
                    ) { $0.title(in: viewModel.appLanguage) }
                }
                Text(preset.subtitle(in: viewModel.appLanguage))
                    .font(.system(size: 13)).foregroundStyle(WorkbenchTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(viewModel.tr("desk.advanced"), isExpanded: $expanded) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                    if !viewModel.projectIsIPA {
                        GridRow {
                            Text(viewModel.tr("sheet.workspaceMode"))
                            Picker(viewModel.tr("sheet.workspaceMode"), selection: $viewModel.newProfileMode) {
                                ForEach(WorkspaceMode.allCases, id: \.self) { mode in
                                    Text(mode.localizedTitle(in: viewModel.appLanguage)).tag(mode)
                                }
                            }.labelsHidden()
                        }
                        GridRow {
                            Text(viewModel.tr("sheet.complianceTier"))
                            Picker(viewModel.tr("sheet.complianceTier"), selection: $viewModel.newProfileTier) {
                                ForEach(ComplianceTier.allCases, id: \.self) { tier in
                                    Text(tier.localizedTitle(in: viewModel.appLanguage)).tag(tier)
                                }
                            }.labelsHidden()
                        }
                        GridRow {
                            Text(viewModel.tr("sheet.runtimeMode"))
                            Picker(viewModel.tr("sheet.runtimeMode"), selection: $viewModel.newProfileRuntime) {
                                ForEach(RuntimeProtectionMode.allCases, id: \.self) { mode in
                                    Text(mode.localizedTitle(in: viewModel.appLanguage)).tag(mode)
                                }
                            }.labelsHidden()
                        }
                    }
                    GridRow {
                        Text(viewModel.tr("sheet.randomSeed"))
                        HStack {
                            TextField(viewModel.tr("sheet.randomSeed"), text: $viewModel.newProfileSeed)
                                .textFieldStyle(DeskInputStyle())
                            Button(viewModel.tr("sheet.randomize")) {
                                viewModel.newProfileSeed = String(UUID().uuidString.prefix(8)).lowercased()
                            }
                        }
                    }
                }
                .padding(.top, 12)
            }
            if viewModel.newProfileMode == .inplaceWithSnapshot {
                DeskNote(text: viewModel.tr("desk.modifyNote"), tone: .warning)
            }
            Divider()
            HStack {
                Spacer()
                Button(viewModel.tr("common.cancel")) {
                    viewModel.showNewProfileSheet = false
                    viewModel.clearAlerts()
                }.keyboardShortcut(.cancelAction)
                Button(viewModel.tr("sheet.createProfile")) { viewModel.createProfileFromSheet() }
                    .keyboardShortcut(.defaultAction).buttonStyle(DeskButtonStyle(.primary))
            }
        }
        .font(.system(size: 14))
        .padding(26).frame(width: 570)
        .buttonStyle(DeskButtonStyle())
        .foregroundStyle(WorkbenchTheme.ink)
        .background(WorkbenchTheme.cardSurface)
        .tint(WorkbenchTheme.brandIndigo)
    }
}
