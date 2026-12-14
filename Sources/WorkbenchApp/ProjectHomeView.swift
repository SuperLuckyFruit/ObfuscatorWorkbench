import AppKit
import UniformTypeIdentifiers
import SwiftUI
import WorkbenchModels

extension WorkbenchViewModel {
    func showStandalone(_ pipeline: ExecutionPipelineKind) {
        guard !processingLocked else { return }
        selectedExecutionPipeline = pipeline
        selectedSection = .executeAndBuild
        jobPhase = .idle
        clearAlerts()
    }

    func changeOutputLocation() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.title = tr("desk.location")
        let current = projectIsIPA ? ipaOutputPath : sourceOutputDirectory
        let url = URL(fileURLWithPath: current)
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = url.lastPathComponent
        if projectIsIPA, let type = UTType(filenameExtension: "ipa") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let output = panel.url, let input = selectedProject?.rootPath else { return }
        clearAlerts()
        let destination = OutputPolicy.proposed(output.path, file: projectIsIPA)
        if let key = OutputPolicy.issue(input: input, destination: destination, ipa: projectIsIPA) {
            errorMessage = tr(key)
            return
        }
        if projectIsIPA { ipaOutputPath = destination } else { sourceOutputDirectory = destination }
    }

    var signatureHint: String {
        if !ipaP12CertificatePath.isEmpty {
            return tr("desk.certificate") + " · " + URL(fileURLWithPath: ipaP12CertificatePath).lastPathComponent
        }
        switch ipaSigningChoice {
        case .temporary: return tr("desk.temporary")
        case .unsigned: return tr("desk.unsigned")
        case .certificate:
            guard let identity = effectiveSigningIdentity else { return tr("desk.certRequired") }
            return tr("desk.certificate") + " · " + identity
        }
    }
}

struct ProjectHomeView: View {
    @Bindable var viewModel: WorkbenchViewModel
    var standalone = false
    @State private var showsBuildOptions = false

    var body: some View {
        if let project = viewModel.selectedProject, !standalone || !viewModel.projectIsIPA {
            GeometryReader { proxy in
                let compact = proxy.size.height < 720
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        DeskHeader(title: project.name, subtitle: project.projectKind.localizedTitle(in: viewModel.appLanguage))
                            .padding(.bottom, compact ? 17 : 26)
                        pathPair(project)
                        if viewModel.editsOriginal {
                            DeskNote(text: viewModel.tr("desk.modifyNote"), tone: .warning).padding(.top, 12)
                        }
                        Text(viewModel.tr("preset.sectionTitle"))
                            .font(.system(size: 16, weight: .semibold))
                            .padding(.top, compact ? 18 : 28)
                            .padding(.bottom, 2)
                        profileRow
                        if viewModel.projectIsIPA {
                            DeskRow(title: viewModel.tr("exec.signingMode"), detail: viewModel.signatureHint) {
                                Button(viewModel.tr("desk.ipaSettings")) { viewModel.showStandalone(.ipaObfuscation) }
                                    .buttonStyle(DeskButtonStyle(.link))
                            }
                        } else {
                            buildRow
                            if standalone && !viewModel.editsOriginal {
                                DeskRow(title: viewModel.tr("exec.cloneOutputDir")) {
                                    TextField(viewModel.tr("desk.location"), text: $viewModel.sourceOutputDirectory)
                                        .textFieldStyle(DeskInputStyle()).frame(maxWidth: 480)
                                }
                            }
                        }
                        DeskRow(title: viewModel.tr("desk.inspect"), detail: viewModel.tr("desk.inspectHint")) {
                            Toggle(viewModel.tr("desk.inspect"), isOn: $viewModel.checkAfterProcessing)
                                .labelsHidden().toggleStyle(DeskSwitch())
                        }
                        actionRow.padding(.top, compact ? 17 : 22)
                    }
                    .frame(maxWidth: 980, alignment: .leading)
                    .padding(compact ? 26 : 39)
                    .frame(maxWidth: .infinity)
                }
            }
            .disabled(viewModel.processingLocked)
        } else {
            VStack(spacing: 15) {
                Image(systemName: "folder.badge.plus").font(.system(size: 42, weight: .light))
                    .foregroundStyle(WorkbenchTheme.brandIndigo).accessibilityHidden(true)
                Text(viewModel.tr("desk.drop")).font(.system(size: 24, weight: .semibold))
                Text(viewModel.tr("desk.support")).foregroundStyle(WorkbenchTheme.muted).multilineTextAlignment(.center)
                Button(viewModel.tr("desk.open")) { Task { await viewModel.promptAndAddProject() } }
                    .buttonStyle(DeskButtonStyle(.primary)).padding(.top, 9)
                Button(viewModel.tr("projects.importProfile")) { viewModel.importProfileBundle() }
                    .buttonStyle(DeskButtonStyle(.link))
            }
            .padding(52)
            .frame(maxWidth: 660)
            .background(WorkbenchTheme.subtleFill.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14).strokeBorder(
                    WorkbenchTheme.strongBorder, style: StrokeStyle(lineWidth: 1.3, dash: [7, 6]))
            )
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func pathPair(_ project: ProjectWorkspace) -> some View {
        let ipa = viewModel.projectIsIPA
        let original = project.rootPath
        let target = viewModel.editsOriginal ? original : (ipa ? viewModel.ipaOutputPath : viewModel.sourceOutputDirectory)
        return HStack(spacing: 0) {
            pathColumn(viewModel.tr(ipa ? "desk.originalIPA" : "desk.source"), path: original, output: false)
            Image(systemName: "arrow.right").foregroundStyle(WorkbenchTheme.brandIndigo)
                .font(.system(size: 19, weight: .light)).padding(.trailing, 15)
            pathColumn(
                viewModel.tr(ipa ? "desk.newIPA" : viewModel.editsOriginal ? "desk.modify" : "desk.copy"),
                path: target, output: true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(WorkbenchTheme.hairlineBorder))
    }

    private func pathColumn(_ title: String, path: String, output: Bool) -> some View {
        let color =
            output ? (viewModel.editsOriginal ? WorkbenchTheme.statusWarning : WorkbenchTheme.brandIndigo) : WorkbenchTheme.muted
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Label(title, systemImage: viewModel.projectIsIPA ? "shippingbox" : "folder")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(color)
                Spacer(minLength: 0)
                if output && !viewModel.editsOriginal {
                    Button(viewModel.tr("desk.location")) { viewModel.changeOutputLocation() }
                        .buttonStyle(DeskButtonStyle(compact: true))
                }
            }
            .frame(minHeight: 28)
            Text(path.isEmpty ? "—" : URL(fileURLWithPath: path).lastPathComponent)
                .font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text((path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(WorkbenchTheme.muted).font(.system(size: 12))
                .textSelection(.enabled)
        }
        .help(path)
        .contextMenu {
            Button(viewModel.tr("common.copy")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(output ? (viewModel.editsOriginal ? color.opacity(0.08) : WorkbenchTheme.output) : WorkbenchTheme.cardSurface)
    }

    private var profileHint: String {
        guard let p = viewModel.selectedProfile else { return viewModel.tr("sheet.createVariantProfile") }
        if (p.channel == .ipa) != viewModel.projectIsIPA { return viewModel.tr("desk.mismatch") }
        if let result = viewModel.scanResult {
            let renamed = result.symbols.filter { !$0.excluded && viewModel.proposedName(for: $0) != nil }.count
            return viewModel.trf("desk.summary", renamed, result.symbols.count - renamed)
        }
        if viewModel.projectIsIPA { return viewModel.tr("desk.ipaDefaults") }
        return viewModel.tr(p.options.renameFilesAndDirectories ? "desk.renameOn" : "desk.renameOff")
    }

    private var profileRow: some View {
        DeskRow(title: viewModel.profileName(viewModel.selectedProfile), detail: profileHint) {
            HStack(spacing: 12) {
                if viewModel.profiles.count > 1 {
                    Menu {
                        ForEach(viewModel.profiles) { profile in
                            Button {
                                viewModel.selectedProfileId = profile.id
                            } label: {
                                if profile.id == viewModel.selectedProfileId {
                                    Label(viewModel.profileName(profile), systemImage: "checkmark")
                                } else {
                                    Text(viewModel.profileName(profile))
                                }
                            }
                        }
                    } label: {
                        Text(viewModel.tr("desk.switchProfile"))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                if viewModel.selectedProfile != nil {
                    Button {
                        viewModel.openProfileEditor()
                    } label: {
                        Label(viewModel.tr("desk.settings"), systemImage: "slider.horizontal.3")
                    }
                } else {
                    Button(viewModel.tr("sheet.createProfile")) { viewModel.prepareNewProfile() }
                }
                Menu {
                    Button(viewModel.tr("sheet.createVariantProfile")) { viewModel.prepareNewProfile() }
                    Button(viewModel.tr("common.clone")) { viewModel.duplicateSelectedProfile() }
                        .disabled(viewModel.selectedProfile == nil)
                    Divider()
                    Button(viewModel.tr("projects.importProfile")) { viewModel.importProfileBundle() }
                    Button(viewModel.tr("projects.exportProfile")) { viewModel.exportActiveProfileBundle() }
                        .disabled(viewModel.selectedProfile == nil)
                    if let profile = viewModel.selectedProfile {
                        Divider()
                        Button(viewModel.tr("desk.removeProfile"), role: .destructive) {
                            let alert = NSAlert()
                            alert.messageText = viewModel.tr("desk.removeProfile")
                            alert.informativeText = viewModel.profileName(profile)
                            alert.addButton(withTitle: viewModel.tr("common.cancel"))
                            alert.addButton(withTitle: viewModel.tr("desk.remove"))
                            if alert.runModal() == .alertSecondButtonReturn { viewModel.deleteProfile(profile) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(viewModel.tr("desk.more")).help(viewModel.tr("desk.more"))
            }
        }
    }

    private var buildRow: some View {
        VStack(spacing: 0) {
            DeskRow(title: viewModel.tr("desk.export"), detail: viewModel.tr("desk.exportHint")) {
                Toggle(viewModel.tr("desk.export"), isOn: $viewModel.alsoExportIPA)
                    .labelsHidden().toggleStyle(DeskSwitch())
                    .onChange(of: viewModel.alsoExportIPA && viewModel.environment.report?.canBuild == true,
                              initial: true) { _, enabled in
                        guard enabled else { return }
                        viewModel.restoreSourceBuildInput()
                        if viewModel.buildScheme.isEmpty {
                            Task { await viewModel.discoverXcodeSchemes() }
                        }
                    }
            }
            if viewModel.alsoExportIPA {
                HStack(spacing: 10) {
                    Text(viewModel.tr("exec.scheme"))
                    if let info = viewModel.discoveredProjectInfo, !info.schemes.isEmpty {
                        Picker(viewModel.tr("exec.scheme"), selection: $viewModel.buildScheme) {
                            ForEach(info.schemes, id: \.self) { Text($0) }
                        }.labelsHidden().frame(maxWidth: 230)
                    } else {
                        TextField("Scheme", text: $viewModel.buildScheme).textFieldStyle(DeskInputStyle()).frame(maxWidth: 230)
                    }
                    Spacer()
                    Text(viewModel.buildSigningMode.localizedTitle(in: viewModel.appLanguage)).foregroundStyle(WorkbenchTheme.muted)
                    Button(viewModel.tr("exec.buildGroup")) { showsBuildOptions = true }
                        .buttonStyle(DeskButtonStyle(.link))
                        .popover(isPresented: $showsBuildOptions, arrowEdge: .trailing) {
                            VStack(alignment: .trailing, spacing: 14) {
                                BuildSettingsPanel(viewModel: viewModel, includeInput: false)
                                Button(viewModel.tr("desk.done")) { showsBuildOptions = false }
                                    .buttonStyle(DeskButtonStyle(.primary)).keyboardShortcut(.defaultAction)
                            }
                            .padding(16).frame(width: 710)
                        }
                }
                .padding(.top, 8)
                HStack {
                    Text(viewModel.tr("exec.exportOutputDir"))
                    Text(viewModel.buildOutputDirectory).lineLimit(1).truncationMode(.middle)
                        .help(viewModel.buildOutputDirectory)
                    Spacer()
                }
                .font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted).padding(.top, 5)
                if viewModel.buildScheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(viewModel.tr("desk.scheme")).font(.system(size: 12)).foregroundStyle(WorkbenchTheme.statusWarning)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }
        }
    }

    private var actionRow: some View {
        let job = viewModel.mainRequest
        return HStack(spacing: 12) {
            Label(
                viewModel.tr(viewModel.projectIsIPA ? "desk.keepIPA" : viewModel.editsOriginal ? "desk.modifyNote" : "desk.keep"),
                systemImage: viewModel.editsOriginal ? "exclamationmark.triangle" : "checkmark.shield"
            )
            .font(.system(size: 13))
            .foregroundStyle(viewModel.editsOriginal ? WorkbenchTheme.statusWarning : WorkbenchTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                viewModel.selectedSection = .symbolAndResourceReview
                if viewModel.scanResult == nil { Task { await viewModel.scanActiveProject() } }
            } label: {
                Label(viewModel.tr("section.symbolAndResourceReview"), systemImage: "eye")
            }
            Button {
                Task { await viewModel.execute(job) }
            } label: {
                Label(viewModel.tr(job.actionKey(inPlace: viewModel.editsOriginal)), systemImage: "arrow.right")
            }
            .buttonStyle(DeskButtonStyle(viewModel.editsOriginal ? .danger : .primary))
            .disabled(
                viewModel.selectedProfile == nil || (viewModel.projectIsIPA && viewModel.needsCertificate)
                    || (job.includesBuild && viewModel.buildScheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }
}
