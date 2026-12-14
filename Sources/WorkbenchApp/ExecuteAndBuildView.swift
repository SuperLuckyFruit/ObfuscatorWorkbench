import AppKit
import BuildExporter
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchModels

struct ExecuteAndBuildView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var isSourceDropTargeted: Bool = false
    @State private var isIPADropTargeted: Bool = false
    @State private var isIPAMetadataExpanded: Bool = false
    @State private var isIPASigningExpanded: Bool = false

    var body: some View {
        if viewModel.jobPhase != .idle {
            ProcessingResultView(viewModel: viewModel)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    WorkbenchSegmentedTabStrip(
                        tabs: ExecutionPipelineKind.buildAndObfuscationPipelines, selection: $viewModel.selectedExecutionPipeline
                    ) {
                        $0.localizedTitle(in: viewModel.appLanguage)
                    }
                    Spacer(minLength: 0)
                    Button {
                        viewModel.selectedSection = .projectsAndProfiles
                    } label: {
                        Label(viewModel.tr("desk.back"), systemImage: "arrow.left")
                    }.buttonStyle(DeskButtonStyle(.quiet))
                }
                .padding(.horizontal, 24).padding(.vertical, 15)
                Divider()
                if viewModel.selectedExecutionPipeline == .sourceObfuscation {
                    ProjectHomeView(viewModel: viewModel, standalone: true)
                        .contentShape(Rectangle())
                        .onDrop(of: [.fileURL], isTargeted: $isSourceDropTargeted) { providers in
                            WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                                Task { await viewModel.openInput(url) }
                            }
                        }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if viewModel.selectedExecutionPipeline == .ipaObfuscation {
                                ipaObfuscationPanel
                            } else {
                                BuildSettingsPanel(viewModel: viewModel, includeInput: true)
                            }
                        }
                        .padding(22).frame(maxWidth: 1040)
                        .frame(maxWidth: .infinity)
                    }
                    Divider()
                    HStack(spacing: 12) {
                        let ipa = viewModel.selectedExecutionPipeline == .ipaObfuscation
                        if ipa {
                            Toggle(viewModel.tr("desk.inspect"), isOn: $viewModel.checkAfterProcessing)
                                .toggleStyle(.checkbox)
                            Text(viewModel.signatureHint).font(.system(size: 12)).lineLimit(2)
                                .foregroundStyle(WorkbenchTheme.muted)
                        } else {
                            Text(viewModel.tr("desk.buildNote")).font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
                        }
                        Spacer(minLength: 4)
                        let job = WorkRequest(
                            pipeline: viewModel.selectedExecutionPipeline, check: ipa && viewModel.checkAfterProcessing)
                        Button {
                            Task { await viewModel.execute(job) }
                        } label: {
                            Label(viewModel.tr(job.actionKey(inPlace: false)), systemImage: "arrow.right")
                        }
                        .buttonStyle(DeskButtonStyle(.primary))
                        .disabled(
                            ipa
                                ? viewModel.needsCertificate || viewModel.ipaInputPath.isEmpty
                                : viewModel.buildScheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.padding(18)
                }
            }
            .disabled(viewModel.processingLocked)
        }
    }

    private var ipaObfuscationPanel: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            WorkbenchCard(title: viewModel.tr("exec.ipaGroup"), systemImage: "shippingbox") {
                VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow {
                            Text(viewModel.tr("exec.inputIPA"))
                                .foregroundStyle(.secondary)
                            Text(viewModel.ipaInputPath.isEmpty ? viewModel.tr("upload.dropHint") : viewModel.ipaInputPath)
                                .lineLimit(1).truncationMode(.middle).help(viewModel.ipaInputPath)
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isIPADropTargeted ? WorkbenchTheme.output : WorkbenchTheme.subtleFill,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .onDrop(of: [.fileURL], isTargeted: $isIPADropTargeted) { providers in
                                    WorkbenchViewModel.handleFileDrop(providers: providers) { url in
                                        Task { await viewModel.addProject(at: url) }
                                    }
                                }
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(title: viewModel.tr("exec.inputIPA"), extensions: ["ipa"]) {
                                    Task { await viewModel.addProject(at: url) }
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("exec.outputIPA"))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/Output-obf.ipa", text: $viewModel.ipaOutputPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.saveAs")) {
                                if let url = MacPanels.saveFile(
                                    title: viewModel.tr("exec.outputIPA"), defaultName: "Obfuscated.ipa", extensionName: "ipa")
                                {
                                    viewModel.ipaOutputPath = OutputPolicy.proposed(url.path, file: true)
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("exec.signingMode")).foregroundStyle(.secondary)
                            WorkbenchSegmentedTabStrip(
                                tabs: [.temporary, .unsigned, .certificate], selection: $viewModel.ipaSigningChoice
                            ) { choice in
                                switch choice {
                                case .temporary: viewModel.tr("ipa.adhocIdentityOption")
                                case .unsigned: viewModel.tr("ipa.unsignedIdentityOption")
                                case .certificate: viewModel.tr("desk.certificate")
                                }
                            }
                            .gridCellColumns(2)
                            .onChange(of: viewModel.ipaSigningChoice) { _, mode in
                                if mode == .certificate { isIPASigningExpanded = true }
                            }
                        }
                        if viewModel.ipaSigningChoice == .certificate {
                            GridRow {
                                Text(viewModel.tr("exec.codesignIdentity")).foregroundStyle(.secondary)
                                TextField(viewModel.tr("desk.enterIdentity"), text: $viewModel.ipaCodesignIdentity)
                                    .textFieldStyle(DeskInputStyle())
                                    .disabled(!viewModel.ipaP12CertificatePath.isEmpty)
                                Menu(viewModel.tr("ipa.keychainIdentity")) {
                                    Button(viewModel.tr("ipa.refreshSigningEnv")) {
                                        Task { await viewModel.refreshSigningAndDeviceEnvironment() }
                                    }
                                    ForEach(viewModel.availableSigningIdentities) { identity in
                                        Button(identity.displayLabel) {
                                            viewModel.ipaP12CertificatePath = ""
                                            viewModel.ipaP12Password = ""
                                            viewModel.ipaCodesignIdentity = identity.commonName
                                        }
                                    }
                                }.fixedSize()
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("exec.mappingJSONOpt"))
                                .foregroundStyle(.secondary)
                            TextField("JSON", text: $viewModel.ipaMappingJSONPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(title: viewModel.tr("exec.mappingJSONOpt"), extensions: ["json"]) {
                                    viewModel.ipaMappingJSONPath = url.path
                                }
                            }
                        }
                        GridRow {
                            Text(viewModel.tr("exec.options"))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 10) {
                                LazyVGrid(
                                    columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                                    spacing: 10
                                ) {
                                    Toggle(viewModel.tr("opt.mutateImages"), isOn: $viewModel.ipaMutateImages)
                                    Toggle(viewModel.tr("opt.mutateMediaFiles"), isOn: $viewModel.ipaMutateMediaFiles)
                                    Toggle(viewModel.tr("opt.obfuscateJS"), isOn: $viewModel.ipaObfuscateJS)
                                    Toggle(viewModel.tr("opt.stripDWARF"), isOn: $viewModel.ipaStripDWARF)
                                }
                                if viewModel.ipaMutateImages {
                                    Picker(viewModel.tr("projects.imageMode"), selection: $viewModel.ipaImageMutationMode) {
                                        ForEach(ImageMutationMode.allCases, id: \.self) {
                                            Text($0.localizedTitle(in: viewModel.appLanguage)).tag($0)
                                        }
                                    }.frame(maxWidth: 470)
                                }
                            }
                            .gridCellColumns(2)
                        }
                    }
                }
            }

            // Optional IPA Bundle Info Override & Deep Web Resource Controls (Collapsed by default)
            WorkbenchCard(title: viewModel.tr("ipa.group.metadataAndWeb"), systemImage: "doc.badge.gearshape") {
                DisclosureGroup(isExpanded: $isIPAMetadataExpanded) {
                    VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
                        Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 8) {
                            GridRow {
                                Text(viewModel.tr("projects.newBundleID"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("com.example.resigned", text: $viewModel.ipaBundleIdOverride)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                                Text(viewModel.tr("projects.newDisplayName"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField(viewModel.tr("common.optionalLeaveBlank"), text: $viewModel.ipaDisplayNameOverride)
                                    .textFieldStyle(DeskInputStyle())
                            }
                            GridRow {
                                Text(viewModel.tr("ipa.shortVersion"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("1.0.0", text: $viewModel.ipaShortVersionOverride)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                                Text(viewModel.tr("ipa.buildVersion"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("1", text: $viewModel.ipaBuildVersionOverride)
                                    .textFieldStyle(DeskInputStyle())
                                    .font(.body.monospaced())
                            }
                        }

                        HStack(spacing: WorkbenchSpacing.lg) {
                            Toggle(viewModel.tr("opt.compressHTMLCSSJS"), isOn: $viewModel.ipaCompressHTMLCSSJS)
                            Toggle(viewModel.tr("ipa.renamePandoraResources"), isOn: $viewModel.ipaRenameResourcesAndPandoraWWW)
                            Toggle(viewModel.tr("opt.encryptOfflineWebResources"), isOn: $viewModel.ipaEncryptOfflineWebResources)
                            Toggle(viewModel.tr("opt.preferExternalJSObfuscator"), isOn: $viewModel.ipaPreferExternalJSObfuscator)
                        }
                    }
                    .padding(.top, WorkbenchSpacing.sm)
                } label: {
                    Text(viewModel.tr("ipa.metadataAndWebHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Optional Provisioning Profile / .p12 / Keychain Signing & USB Device Install (Collapsed by default)
            WorkbenchCard(
                title: viewModel.tr("ipa.group.signingAndInstall"),
                systemImage: "signature",
                headerAccessory: {
                    Button {
                        Task { await viewModel.refreshSigningAndDeviceEnvironment() }
                    } label: {
                        Label(viewModel.tr("ipa.refreshSigningEnv"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DeskButtonStyle())
                    .controlSize(.small)
                }
            ) {
                DisclosureGroup(isExpanded: $isIPASigningExpanded) {
                    Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                        GridRow {
                            Text(viewModel.tr("ipa.mobileprovision"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("/path/to/embedded.mobileprovision", text: $viewModel.ipaProvisioningProfilePath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                                .onSubmit { viewModel.inspectSelectedProvisioningProfile() }
                            HStack(spacing: WorkbenchSpacing.xs) {
                                Button(viewModel.tr("common.browse")) {
                                    if let url = MacPanels.chooseFile(
                                        title: viewModel.tr("ipa.mobileprovision"), extensions: ["mobileprovision"])
                                    {
                                        viewModel.ipaProvisioningProfilePath = url.path
                                        viewModel.inspectSelectedProvisioningProfile()
                                    }
                                }
                                if !viewModel.installedProvisioningProfiles.isEmpty {
                                    Menu(viewModel.tr("ipa.localProfiles")) {
                                        ForEach(viewModel.installedProvisioningProfiles) { mp in
                                            Button("\(mp.name) (\(mp.teamIdentifier ?? "-"))") {
                                                viewModel.ipaProvisioningProfilePath = mp.filePath
                                                viewModel.inspectedProvisioningProfile = mp
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        if let mp = viewModel.inspectedProvisioningProfile {
                            GridRow {
                                Text("")
                                HStack(spacing: WorkbenchSpacing.xs) {
                                    StatusPill(text: mp.name, tone: .info)
                                    if let team = mp.teamIdentifier {
                                        StatusPill(text: "Team: \(team)", tone: .purple, isMonospaced: true)
                                    }
                                    if let pat = mp.bundleIdentifierPattern {
                                        StatusPill(text: pat, tone: .accent, isMonospaced: true)
                                    }
                                }
                                .gridCellColumns(2)
                            }
                        }

                        if viewModel.ipaSigningChoice == .certificate {
                            GridRow {
                                Text(viewModel.tr("ipa.p12Cert"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: WorkbenchSpacing.xs) {
                                    TextField("/path/to/cert.p12", text: $viewModel.ipaP12CertificatePath)
                                        .textFieldStyle(DeskInputStyle())
                                        .font(.body.monospaced())
                                    SecureField(viewModel.tr("ipa.p12Password"), text: $viewModel.ipaP12Password)
                                        .textFieldStyle(DeskInputStyle())
                                        .frame(width: 140)
                                }
                                Button(viewModel.tr("common.browse")) {
                                    if let url = MacPanels.chooseFile(title: viewModel.tr("ipa.p12Cert"), extensions: ["p12"]) {
                                        viewModel.ipaP12CertificatePath = url.path
                                    }
                                }
                            }

                        }
                        GridRow {
                            Text(viewModel.tr("ipa.entitlementsPlist"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("Entitlements.plist", text: $viewModel.ipaEntitlementsPlistPath)
                                .textFieldStyle(DeskInputStyle())
                                .font(.body.monospaced())
                            Button(viewModel.tr("common.browse")) {
                                if let url = MacPanels.chooseFile(title: viewModel.tr("ipa.entitlementsPlist"), extensions: ["plist"])
                                {
                                    viewModel.ipaEntitlementsPlistPath = url.path
                                }
                            }
                        }

                        GridRow {
                            Text(viewModel.tr("ipa.connectedDevice"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("", selection: $viewModel.selectedDeviceIdentifier) {
                                if viewModel.connectedIOSDevices.isEmpty {
                                    Text(viewModel.tr("ipa.noDeviceConnected")).tag("")
                                } else {
                                    ForEach(viewModel.connectedIOSDevices) { dev in
                                        Text("\(dev.name) (\(dev.model) · iOS \(dev.osVersion))").tag(dev.id)
                                    }
                                }
                            }
                            .labelsHidden()
                            Button {
                                Task { await viewModel.installIPAOnSelectedDevice() }
                            } label: {
                                Label(viewModel.tr("ipa.installToDevice"), systemImage: "iphone.and.arrow.forward")
                            }
                            .buttonStyle(DeskButtonStyle())
                            .disabled(
                                viewModel.isBusy || viewModel.selectedDeviceIdentifier.isEmpty
                                    || !FileManager.default.fileExists(
                                        atPath: viewModel.lastIPAResult?.outputIPAPath ?? viewModel.ipaOutputPath)
                            )
                        }
                    }
                    .padding(.top, WorkbenchSpacing.sm)
                } label: {
                    Text(viewModel.tr("ipa.signingAndInstallHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

}

struct BuildSettingsPanel: View {
    @Bindable var viewModel: WorkbenchViewModel
    let includeInput: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: WorkbenchSpacing.md) {
            WorkbenchCard(title: viewModel.tr("exec.buildGroup"), systemImage: "hammer") {
                Grid(alignment: .leading, horizontalSpacing: WorkbenchSpacing.md, verticalSpacing: 10) {
                    if includeInput {
                        GridRow {
                            Text(viewModel.tr("exec.projectWorkspace"))
                                .foregroundStyle(.secondary)
                            TextField(
                                viewModel.tr("exec.projectWorkspace"),
                                text: Binding(
                                    get: { viewModel.buildProjectPath },
                                    set: { viewModel.selectBuildInput($0) }
                                )
                            )
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                            HStack(spacing: WorkbenchSpacing.sm) {
                                Button(viewModel.tr("common.browse")) {
                                    if let url = MacPanels.chooseProjectOrIPA(
                                        title: viewModel.tr("exec.projectWorkspace"), acceptsIPA: false)
                                    {
                                        viewModel.selectBuildInput(url.path)
                                        Task { await viewModel.discoverSchemesExplicitly() }
                                    }
                                }
                                Button(viewModel.tr("exec.discoverSchemes")) {
                                    Task { await viewModel.discoverSchemesExplicitly() }
                                }
                            }
                        }

                    }
                    GridRow {
                        Text(viewModel.tr("exec.scheme"))
                            .foregroundStyle(.secondary)
                        if let info = viewModel.discoveredProjectInfo, !info.schemes.isEmpty {
                            Picker("", selection: $viewModel.buildScheme) {
                                ForEach(info.schemes, id: \.self) { scheme in
                                    Text(scheme).tag(scheme)
                                }
                            }
                            .labelsHidden()
                        } else {
                            TextField("Scheme", text: $viewModel.buildScheme)
                                .textFieldStyle(DeskInputStyle())
                        }
                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("exec.config"))
                                .foregroundStyle(.secondary)
                            if let info = viewModel.discoveredProjectInfo, !info.configurations.isEmpty {
                                Picker("", selection: $viewModel.buildConfiguration) {
                                    ForEach(info.configurations, id: \.self) { cfg in
                                        Text(cfg).tag(cfg)
                                    }
                                }
                                .labelsHidden()
                                .frame(minWidth: 110)
                            } else {
                                TextField("Release", text: $viewModel.buildConfiguration)
                                    .textFieldStyle(DeskInputStyle())
                                    .frame(width: 110)
                            }
                        }
                    }

                    GridRow {
                        Text(viewModel.tr("exec.signingMode"))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $viewModel.buildSigningMode) {
                            ForEach(SigningMode.allCases, id: \.self) { mode in
                                Text(mode.localizedTitle(in: viewModel.appLanguage)).tag(mode)
                            }
                        }
                        .labelsHidden()

                        HStack(spacing: WorkbenchSpacing.sm) {
                            Text(viewModel.tr("exec.arch"))
                                .foregroundStyle(.secondary)
                            TextField("arm64", text: $viewModel.buildArchitecture)
                                .textFieldStyle(DeskInputStyle())
                                .frame(width: 84)
                        }
                    }

                    GridRow {
                        Text(viewModel.tr("exec.exportOutputDir"))
                            .foregroundStyle(.secondary)
                        TextField(viewModel.tr("exec.exportOutputDir"), text: $viewModel.buildOutputDirectory)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                        Button(viewModel.tr("common.browse")) {
                            if let dir = MacPanels.chooseDirectory(
                                title: viewModel.tr("exec.exportOutputDir"), prompt: viewModel.tr("common.select"))
                            {
                                let name =
                                    viewModel.buildOutputDirectory.isEmpty
                                    ? "ExportedBuild" : URL(fileURLWithPath: viewModel.buildOutputDirectory).lastPathComponent
                                viewModel.buildOutputDirectory = OutputPolicy.proposed(dir.appendingPathComponent(name).path)
                            }
                        }
                    }

                    GridRow {
                        Text(viewModel.tr("exec.exportOptionsPlist"))
                            .foregroundStyle(.secondary)
                        TextField("ExportOptions.plist", text: $viewModel.buildExportOptionsPlistPath)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                        Button(viewModel.tr("common.browse")) {
                            if let url = MacPanels.chooseFile(title: viewModel.tr("exec.exportOptionsPlist"), extensions: ["plist"]) {
                                viewModel.buildExportOptionsPlistPath = url.path
                            }
                        }
                    }

                    GridRow {
                        Text(viewModel.tr("exec.extraXCConfig"))
                            .foregroundStyle(.secondary)
                        TextField(".xcconfig", text: $viewModel.buildXCConfigPath)
                            .textFieldStyle(DeskInputStyle())
                            .font(.body.monospaced())
                        Button(viewModel.tr("common.browse")) {
                            if let url = MacPanels.chooseFile(title: viewModel.tr("exec.extraXCConfig"), extensions: ["xcconfig"]) {
                                viewModel.buildXCConfigPath = url.path
                            }
                        }
                    }
                }
                if viewModel.buildScheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    DeskNote(text: viewModel.tr("desk.scheme"), tone: .warning)
                }
            }
        }
    }
}
