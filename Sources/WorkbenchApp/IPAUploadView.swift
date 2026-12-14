import AppKit
import BuildExporter
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchModels

struct IPAUploadView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var isIPADropTargeted = false
    @State private var isP8DropTargeted = false
    @State private var showPlainPassword = false
    @State private var isAdvancedExpanded = false
    @State private var confirmTransfer = false
    @State private var confirmProviders = false
    @State private var moreInfo = false
    @State private var expandStages = false
    @State private var customConsoleBodyHeight: CGFloat? = nil
    @State private var dragStartConsoleBodyHeight: CGFloat? = nil
    @State private var isConsoleSplitterHovered = false

    private static let consoleHeaderHeight: CGFloat = 38
    private static let consoleSplitterHeight: CGFloat = 6
    private static let minTopScrollHeight: CGFloat = 300
    private static let minConsoleBodyHeight: CGFloat = 96

    private var hasUploadActivity: Bool {
        viewModel.uploadExecutionState.telemetry.isRunning
            || viewModel.uploadExecutionState.telemetry.startedAt != nil
    }

    private func maxConsoleBodyHeight(for totalHeight: CGFloat) -> CGFloat {
        max(
            Self.minConsoleBodyHeight,
            totalHeight - Self.minTopScrollHeight - Self.consoleHeaderHeight - Self.consoleSplitterHeight
        )
    }

    private func resolvedConsoleBodyHeight(for totalHeight: CGFloat) -> CGFloat {
        let maxHeight = maxConsoleBodyHeight(for: totalHeight)
        if let custom = customConsoleBodyHeight {
            return min(max(custom, Self.minConsoleBodyHeight), maxHeight)
        }
        let defaultHeight: CGFloat =
            hasUploadActivity
            ? min(155, max(Self.minConsoleBodyHeight, totalHeight * 0.20))
            : min(110, max(Self.minConsoleBodyHeight, totalHeight * 0.16))
        return min(defaultHeight, maxHeight)
    }

    var body: some View {
        GeometryReader { proxy in
            let totalHeight = proxy.size.height
            let consoleBodyHeight = resolvedConsoleBodyHeight(for: totalHeight)

            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: WorkbenchSpacing.lg) {
                        HStack(spacing: 12) {
                            DeskHeader(title: viewModel.tr("section.ipaUpload"), subtitle: viewModel.tr("desk.localInfo"))
                            Spacer(minLength: 0)
                            WorkbenchSegmentedTabStrip(tabs: IPAUploadBackend.allCases, selection: $viewModel.uploadBackend) { backend in
                                viewModel.tr(backend == .direct ? "direct.tab" : "direct.compatibility")
                            }
                            .fixedSize()
                            .disabled(viewModel.checkingUpload)
                            .accessibilityIdentifier("upload.backend")
                        }
                        UploadEnvironmentBar(viewModel: viewModel)
                        packageSelectionCard
                        if viewModel.checkingUpload {
                            ProgressView(viewModel.tr("upload.inspectNow")).controlSize(.small)
                        }
                        if viewModel.uploadIPAInspection != nil { authenticationCard }
                        if hasUploadActivity {
                            ExecutionStatusHeroBanner(
                                state: viewModel.uploadExecutionState,
                                language: viewModel.appLanguage
                            )

                            DisclosureGroup(viewModel.tr("exec.timelineTitle"), isExpanded: $expandStages) {
                                ExecutionStageTimelineView(
                                    state: viewModel.uploadExecutionState,
                                    selectedStageFilter: viewModel.logStageFilter,
                                    language: viewModel.appLanguage,
                                    onSelectStage: { stageId in
                                        viewModel.uploadLogCollapsed = false
                                        if viewModel.logStageFilter == stageId {
                                            viewModel.logStageFilter = nil
                                        } else {
                                            viewModel.logStageFilter = stageId
                                        }
                                    }
                                )
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 1028, alignment: .topLeading)
                    .frame(maxWidth: .infinity)
                    .disabled(viewModel.processingLocked)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                .background(WorkbenchTheme.cardSurface)
                if viewModel.uploadIPAInspection != nil {
                    Divider()
                    actionBar.padding(.horizontal, 22).padding(.vertical, 12)
                }
                if !viewModel.uploadLogCollapsed {
                    consoleResizeHandle(currentBodyHeight: consoleBodyHeight, totalHeight: totalHeight)
                } else {
                    Divider()
                }

                uploadConsolePane(bodyHeight: consoleBodyHeight)
            }
            .frame(width: proxy.size.width, height: totalHeight, alignment: .top)
        }
        .background(WorkbenchTheme.cardSurface)
        .task { await viewModel.environment.refresh() }
        .task(id: viewModel.pollingReceipt) { await viewModel.monitorReceipt() }
        .onChange(of: viewModel.uploadWaitForProcessing) { _, enabled in
            if !enabled { viewModel.pollingReceipt = nil }
        }
        .onChange(of: [viewModel.uploadAPIKeyID, viewModel.uploadAPIIssuerID, viewModel.uploadP8FilePath]) { _, _ in
            if viewModel.usesDirectUpload {
                viewModel.pollingReceipt = nil
                if viewModel.lastIPAUploadResult?.action == .checkAccess { viewModel.clearUploadReceipt() }
            }
        }
        .alert(viewModel.tr("desk.confirmUpload"), isPresented: $confirmTransfer, presenting: viewModel.uploadIPAInspection) { _ in
            Button(viewModel.tr("common.cancel"), role: .cancel) {}
            Button(viewModel.tr("upload.btn.upload")) { Task { await viewModel.runAppStoreUpload() } }
        } message: { info in
            Text(
                [
                    info.appDisplayName + " · " + info.bundleIdentifier, info.shortVersion + " (" + info.buildVersion + ")",
                    info.ipaPath, info.teamName ?? info.teamIdentifier ?? "",
                    viewModel.tr(viewModel.usesDirectUpload ? "direct.tab" : "direct.compatibility") + " · App Store Connect",
                    viewModel.tr("desk.uploadNote")
                ].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        .alert(viewModel.tr("upload.listProviders"), isPresented: $confirmProviders) {
            Button(viewModel.tr("common.cancel"), role: .cancel) {}
            Button(viewModel.tr("upload.listProviders")) {
                viewModel.uploadLogCollapsed = false
                Task { await viewModel.queryAppStoreProviders() }
            }
        } message: {
            Text(viewModel.tr("desk.connectApple"))
        }
        .onChange(of: viewModel.uploadIPAPath) { _, _ in
            viewModel.uploadLogCollapsed = true
            showPlainPassword = false
        }
        .onChange(of: viewModel.uploadExecutionState.telemetry.isRunning) { _, running in
            if running && viewModel.uploadLogCollapsed {
                withAnimation(.easeInOut(duration: 0.16)) {
                    viewModel.uploadLogCollapsed = false
                }
            }
        }
    }

    private func consoleResizeHandle(currentBodyHeight: CGFloat, totalHeight: CGFloat) -> some View {
        let maxHeight = maxConsoleBodyHeight(for: totalHeight)
        return ZStack {
            WorkbenchTheme.cardHeaderSurface
            VStack(spacing: 0) {
                Rectangle()
                    .fill(WorkbenchTheme.hairlineBorder)
                    .frame(height: 1)
                Spacer(minLength: 0)
            }
            Capsule()
                .fill(
                    (isConsoleSplitterHovered || dragStartConsoleBodyHeight != nil)
                        ? WorkbenchTheme.brandIndigo
                        : Color.secondary.opacity(0.35)
                )
                .frame(width: 36, height: 3)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.consoleSplitterHeight)
        .contentShape(Rectangle())
        .onHover { hovering in
            isConsoleSplitterHovered = hovering
            if hovering {
                NSCursor.resizeUpDown.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStartConsoleBodyHeight ?? currentBodyHeight
                    if dragStartConsoleBodyHeight == nil {
                        dragStartConsoleBodyHeight = start
                    }
                    let proposed = start - value.translation.height
                    customConsoleBodyHeight = min(max(proposed, Self.minConsoleBodyHeight), maxHeight)
                }
                .onEnded { _ in
                    dragStartConsoleBodyHeight = nil
                }
        )
        .onTapGesture(count: 2) {
            customConsoleBodyHeight = nil
        }
    }

    // MARK: - 1. IPA Selection & Local Package Inspection

    private var packageSelectionCard: some View {
        WorkbenchCard(
            title: viewModel.tr("upload.card.package"),
            systemImage: "shippingbox.fill",
            headerAccessory: {
                HStack(spacing: WorkbenchSpacing.sm) {
                    if viewModel.uploadCandidate != nil {
                        Button {
                            viewModel.autoFillUploadIPAFromLastRun()
                        } label: {
                            Label(viewModel.tr("upload.autoFillLastIPA"), systemImage: "wand.and.rays")
                        }
                        .buttonStyle(DeskButtonStyle())
                        .controlSize(.small)
                        .disabled(viewModel.isBusy)
                    }

                    Button {
                        Task { await viewModel.inspectUploadIPA() }
                    } label: {
                        Label(viewModel.tr("upload.inspectNow"), systemImage: "magnifyingglass")
                    }
                    .buttonStyle(DeskButtonStyle())
                    .controlSize(.small)
                    .disabled(viewModel.isBusy || viewModel.checkingUpload || viewModel.uploadIPAPath.isEmpty)
                }
            }
        ) {
            VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                HStack(spacing: WorkbenchSpacing.sm) {
                    Text(viewModel.tr("upload.ipaPathLabel"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)

                    TextField(viewModel.tr("upload.dropHint"), text: $viewModel.uploadIPAPath)
                        .textFieldStyle(DeskInputStyle())
                        .font(.body.monospaced())
                        .onSubmit {
                            Task { await viewModel.inspectUploadIPA() }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                                .strokeBorder(WorkbenchTheme.brandIndigo, lineWidth: isIPADropTargeted ? 1.5 : 0)
                        )
                        .onDrop(of: [.fileURL], isTargeted: $isIPADropTargeted) { providers in
                            WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                                guard !viewModel.processingLocked else { return }
                                viewModel.uploadIPAPath = url.path
                                Task { await viewModel.inspectUploadIPA() }
                            }
                        }

                    Button(viewModel.tr("upload.chooseIPA")) {
                        if let url = MacPanels.chooseFile(title: viewModel.tr("upload.chooseIPA"), extensions: ["ipa"]) {
                            viewModel.uploadIPAPath = url.path
                            Task { await viewModel.inspectUploadIPA() }
                        }
                    }
                    .buttonStyle(DeskButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                }

                if let info = viewModel.uploadIPAInspection {
                    Divider()
                    inspectionSummaryView(info)
                }
            }
        }
    }

    private func inspectionSummaryView(_ info: IPAPackageInspection) -> some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            HStack(spacing: WorkbenchSpacing.sm) {
                StatusPill(
                    text: info.isReadyForAppStoreUpload ? viewModel.tr("upload.readyBadge") : viewModel.tr("upload.cautionBadge"),
                    systemImage: info.isReadyForAppStoreUpload ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                    tone: info.isReadyForAppStoreUpload ? .success : .warning
                )
                StatusPill(
                    text: ByteCountFormatter.string(fromByteCount: info.fileSizeBytes, countStyle: .file),
                    systemImage: "doc.zipper",
                    tone: .info,
                    isMonospaced: true
                )
                if !info.architectures.isEmpty {
                    StatusPill(
                        text: info.architectures.joined(separator: ", "),
                        systemImage: "cpu",
                        tone: .neutral,
                        isMonospaced: true
                    )
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(info.appDisplayName).font(.system(size: 15, weight: .semibold))
                Text(info.shortVersion + " (" + info.buildVersion + ")").monospacedDigit()
                Text(info.bundleIdentifier).foregroundStyle(WorkbenchTheme.muted).textSelection(.enabled).lineLimit(1).truncationMode(
                    .middle)
                Spacer(minLength: 0)
                Button(viewModel.tr(moreInfo ? "desk.hideDetails" : "desk.details")) { moreInfo.toggle() }
                    .buttonStyle(DeskButtonStyle(.link, compact: true))
            }
            if moreInfo {
                Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.lg, verticalSpacing: WorkbenchSpacing.sm) {
                    GridRow {
                        infoCell(label: viewModel.tr("upload.info.appName"), value: info.appDisplayName)
                        infoCell(
                            label: viewModel.tr("upload.info.bundleId"),
                            value: info.bundleIdentifier.isEmpty ? "—" : info.bundleIdentifier, monospaced: true)
                    }
                    GridRow {
                        infoCell(
                            label: viewModel.tr("upload.info.version"),
                            value:
                                "\(info.shortVersion.isEmpty ? "—" : info.shortVersion) (\(info.buildVersion.isEmpty ? "—" : info.buildVersion))",
                            monospaced: true
                        )
                        infoCell(
                            label: viewModel.tr("upload.info.minOS"),
                            value: info.minimumOSVersion.isEmpty ? "—" : "iOS \(info.minimumOSVersion)", monospaced: true)
                    }
                    GridRow {
                        infoCell(label: viewModel.tr("upload.info.signing"), value: info.signingAuthority ?? "—")
                        infoCell(
                            label: viewModel.tr("upload.info.team"),
                            value: [info.teamName, info.teamIdentifier].compactMap { $0 }.filter { !$0.isEmpty }.joined(
                                separator: " · "
                            ).isEmpty
                                ? "—"
                                : [info.teamName, info.teamIdentifier].compactMap { $0 }.filter { !$0.isEmpty }.joined(
                                    separator: " · ")
                        )
                    }
                    GridRow {
                        infoCell(
                            label: viewModel.tr("upload.info.profile"),
                            value: info.hasEmbeddedMobileProvision
                                ? (info.provisioningProfileName
                                    ?? (info.isAppStoreDistributionProfile
                                        ? viewModel.tr("upload.info.appStoreProfile") : viewModel.tr("upload.info.nonAppStoreProfile")))
                                : viewModel.tr("upload.info.nonAppStoreProfile")
                        )
                        infoCell(
                            label: viewModel.tr("upload.info.appStorePlist"),
                            value: info.hasAppStoreInfoPlist ? viewModel.tr("upload.info.present") : viewModel.tr("upload.info.absent")
                        )
                    }
                }
                .padding(WorkbenchSpacing.md)
                .background(WorkbenchTheme.elevatedSurface.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))

            }

            if !info.readinessWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(info.readinessWarnings, id: \.self) { warn in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(WorkbenchTheme.statusWarning)
                                .padding(.top, 1)
                            Text(warn)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(WorkbenchSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WorkbenchTheme.statusWarning.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
            }
        }
    }

    private func infoCell(label: String, value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .callout.monospaced() : .callout.weight(.medium))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 2. Apple Developer Authentication

    private var authenticationCard: some View {
        WorkbenchCard(
            title: viewModel.tr("upload.card.auth"),
            systemImage: "person.badge.key.fill"
        ) {
            VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                if viewModel.usesDirectUpload {
                    apiKeyAuthForm
                    Text(viewModel.tr("direct.keyHint"))
                        .font(.callout).foregroundStyle(WorkbenchTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Toggle(viewModel.tr("direct.checkProgress"), isOn: $viewModel.uploadWaitForProcessing)
                        Spacer()
                        Button(viewModel.tr("direct.getKey")) {
                            viewModel.environment.open(URL(string: "https://appstoreconnect.apple.com/access/integrations/api")!)
                        }.buttonStyle(DeskButtonStyle(.link, compact: true))
                    }
                } else {
                    HStack(spacing: WorkbenchSpacing.md) {
                        Text(viewModel.tr("upload.authMode"))
                            .font(.callout).foregroundStyle(.secondary).fixedSize()
                        WorkbenchSegmentedTabStrip(tabs: IPAUploadAuthMode.allCases, selection: $viewModel.uploadAuthMode) { mode in
                            mode.localizedTitle(in: viewModel.appLanguage)
                        }
                    }
                    if viewModel.uploadAuthMode == .appleIDPassword { appleIDAuthForm }
                    else { apiKeyAuthForm }
                    Divider()
                    DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                        advancedTransferOptions.padding(.top, WorkbenchSpacing.sm)
                    } label: {
                        Text(viewModel.tr("upload.advancedTitle"))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var appleIDAuthForm: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.sm) {
            Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: WorkbenchSpacing.sm) {
                GridRow {
                    Text(viewModel.tr("upload.appleIDLabel"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    TextField("developer@example.com", text: $viewModel.uploadAppleID)
                        .textFieldStyle(DeskInputStyle())
                        .gridCellColumns(2)
                }

                GridRow {
                    Text("")
                    Toggle(viewModel.tr("upload.useKeychainToggle"), isOn: $viewModel.uploadUseKeychainItem)
                        .gridCellColumns(2)
                }

                if viewModel.uploadUseKeychainItem {
                    GridRow {
                        Text(viewModel.tr("upload.keychainItemLabel"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                        TextField("AC_PASSWORD", text: $viewModel.uploadKeychainItemName)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                            .gridCellColumns(2)
                    }
                } else {
                    GridRow {
                        Text(viewModel.tr("upload.appPasswordLabel"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                        HStack(spacing: WorkbenchSpacing.xs) {
                            if showPlainPassword {
                                TextField("xxxx-xxxx-xxxx-xxxx", text: $viewModel.uploadAppSpecificPassword)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            } else {
                                SecureField("xxxx-xxxx-xxxx-xxxx", text: $viewModel.uploadAppSpecificPassword)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            }
                            Button {
                                showPlainPassword.toggle()
                            } label: {
                                Image(systemName: showPlainPassword ? "eye.slash" : "eye")
                            }
                            .buttonStyle(DeskButtonStyle())
                            .controlSize(.small)
                        }
                        Button(viewModel.tr("upload.saveToKeychain")) {
                            Task { await viewModel.saveUploadPasswordToKeychain() }
                        }
                        .buttonStyle(DeskButtonStyle())
                        .controlSize(.small)
                        .disabled(viewModel.isBusy || !viewModel.environment.canUseAltool
                                  || viewModel.uploadAppleID.isEmpty || viewModel.uploadAppSpecificPassword.isEmpty)
                    }
                }
            }

            Text(viewModel.tr("upload.appPasswordHint"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var apiKeyAuthForm: some View {
        Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: WorkbenchSpacing.sm) {
            GridRow {
                Text(viewModel.tr("upload.apiKeyIDLabel"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                TextField("ABC123DEF4", text: $viewModel.uploadAPIKeyID)
                    .textFieldStyle(DeskInputStyle())
                    .font(.body.monospaced())
                    .gridCellColumns(2)
            }
            GridRow {
                Text(viewModel.tr("upload.apiIssuerIDLabel"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                TextField("57246542-96fe-1a63-e053-0824d011072a", text: $viewModel.uploadAPIIssuerID)
                    .textFieldStyle(DeskInputStyle())
                    .font(.body.monospaced())
                    .gridCellColumns(2)
            }
            GridRow {
                Text(viewModel.tr("upload.p8FileLabel"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                TextField("/path/to/AuthKey_ABC123DEF4.p8", text: $viewModel.uploadP8FilePath)
                    .textFieldStyle(DeskInputStyle())
                    .font(.body.monospaced())
                    .overlay(
                        RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                            .strokeBorder(WorkbenchTheme.brandIndigo, lineWidth: isP8DropTargeted ? 1.5 : 0)
                    )
                    .onDrop(of: [.fileURL], isTargeted: $isP8DropTargeted) { providers in
                        WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                            viewModel.chooseUploadKey(url)
                        }
                    }
                Button(viewModel.tr("common.browse")) {
                    if let url = MacPanels.chooseFile(title: viewModel.tr("upload.p8FileLabel"), extensions: ["p8"]) {
                        viewModel.chooseUploadKey(url)
                    }
                }
                .buttonStyle(DeskButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private var advancedTransferOptions: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.sm) {
            Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: WorkbenchSpacing.sm) {
                GridRow {
                    Text(viewModel.tr("upload.providerIDLabel"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    TextField(viewModel.tr("upload.providerIDLabel"), text: $viewModel.uploadProviderPublicID)
                        .textFieldStyle(DeskInputStyle())
                        .font(.body.monospaced())
                    Button(viewModel.tr("upload.listProviders")) {
                        confirmProviders = true
                    }
                    .buttonStyle(DeskButtonStyle())
                    .controlSize(.small)
                    .disabled(viewModel.isBusy || !viewModel.environment.canUseAltool)
                }

                GridRow {
                    Text(viewModel.tr("upload.transportLabel"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    Picker("", selection: $viewModel.uploadTransport) {
                        ForEach(IPAUploadTransport.allCases) { t in
                            Text(t.localizedTitle(in: viewModel.appLanguage)).tag(t)
                        }
                    }
                    .labelsHidden()
                    HStack(spacing: WorkbenchSpacing.xs) {
                        Text(viewModel.tr("upload.throttleLabel"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("100000", text: $viewModel.uploadThrottleKbpsText)
                            .textFieldStyle(DeskInputStyle())
                            .font(.caption.monospaced())
                            .frame(width: 90)
                    }
                }
            }

            HStack(spacing: WorkbenchSpacing.md) {
                Toggle(viewModel.tr("upload.waitForProcessing"), isOn: $viewModel.uploadWaitForProcessing)
                Spacer(minLength: 0)
                Button {
                    viewModel.openLocalProvisioningProfilesFolder()
                } label: {
                    Label(viewModel.tr("upload.openProfilesDir"), systemImage: "folder")
                }
                .buttonStyle(DeskButtonStyle())
                .controlSize(.small)
            }
        }
    }

    // MARK: - 3. Primary Action Bar

    private var actionBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if !viewModel.currentUploadReady {
                    Text(viewModel.tr(viewModel.environment.checking ? "env.checking" : "env.blocked"))
                        .foregroundStyle(WorkbenchTheme.muted)
                } else if let result = viewModel.lastIPAUploadResult {
                    Text(viewModel.tr(viewModel.uploadResultKey(result)))
                        .foregroundStyle(result.succeeded ? WorkbenchTheme.statusSuccess : WorkbenchTheme.statusDanger)
                    if let uuid = result.deliveryUUID {
                        Text(viewModel.trf("upload.result.deliveryUUID", uuid)).textSelection(.enabled)
                    }
                    if let speed = result.averageSpeedDescription { Text(viewModel.trf("upload.result.speed", speed)) }
                } else {
                    Text(viewModel.tr(viewModel.hasUploadCredentials ? "desk.uploadNote" :
                        viewModel.usesDirectUpload ? "direct.needKey" : "desk.needAuth"))
                        .foregroundStyle(WorkbenchTheme.muted)
                }
            }
            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if viewModel.pollingReceipt != nil {
                    Button(viewModel.tr("direct.stopWaiting")) { viewModel.pollingReceipt = nil }
                } else if viewModel.usesDirectUpload && viewModel.lastIPAUploadResult?.deliveryUUID != nil {
                    Button(viewModel.tr(viewModel.checkingReceipt ? "env.checking" : "direct.refreshStatus")) {
                        Task { await viewModel.refreshBuildStatus() }
                    }.accessibilityIdentifier("upload.refreshStatus").disabled(viewModel.checkingReceipt)
                } else {
                    Button(viewModel.tr(viewModel.uploadCheckKey)) {
                        Task { await viewModel.runAppStoreValidation() }
                    }.accessibilityIdentifier("upload.check")
                }
                if viewModel.pollingReceipt == nil {
                    Button(viewModel.tr("desk.confirmUpload")) { confirmTransfer = true }
                        .buttonStyle(DeskButtonStyle(.primary))
                        .disabled(viewModel.checkingReceipt)
                }
            }
            .fixedSize()
            .disabled(viewModel.processingLocked || viewModel.checkingUpload || !viewModel.hasUploadCredentials
                      || !viewModel.currentUploadReady)
        }
    }

    // MARK: - 4. Shared Streaming Console

    private func uploadConsolePane(bodyHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    viewModel.uploadLogCollapsed.toggle()
                } label: {
                    Label(viewModel.tr("exec.logTitle"), systemImage: viewModel.uploadLogCollapsed ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(DeskButtonStyle(.quiet, compact: true))
                .help(viewModel.tr(viewModel.uploadLogCollapsed ? "exec.log.expand" : "exec.log.collapse"))
                if viewModel.uploadLogCollapsed {
                    Spacer()
                    Text(viewModel.trf("exec.linesCountFormat", viewModel.filteredBuildLogs.count))
                        .font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
                } else {
                    LogActions(viewModel: viewModel)
                }
            }
            .padding(.horizontal, 16).frame(height: Self.consoleHeaderHeight)
            .background(WorkbenchTheme.cardHeaderSurface)
            if !viewModel.uploadLogCollapsed {
                Divider()
                ZStack {
                    CodeTextViewer(
                        text: viewModel.consoleLogText, languageHint: "log", highlightedLine: nil,
                        highlightLogLevels: true, autoScrollToEnd: viewModel.autoScrollLogs,
                        searchHighlightQuery: viewModel.logSearchText)
                    if viewModel.filteredBuildLogs.isEmpty {
                        Text(viewModel.tr("exec.log.emptyHint")).foregroundStyle(WorkbenchTheme.muted).allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: bodyHeight).clipped()
            }
        }.background(WorkbenchTheme.cardSurface).clipped()
    }
}
