import AppKit
import SwiftUI
import WorkbenchModels
import BuildExporter

struct ProcessingResultView: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var showStages = false

    private var job: WorkRequest { viewModel.lastJob ?? viewModel.mainRequest }
    private var isFinished: Bool { viewModel.jobPhase == .finished }
    private var title: String {
        switch viewModel.jobPhase {
        case .failed: return viewModel.tr("exec.status.failed")
        case .checking: return viewModel.tr("desk.checking")
        case .finished:
            if job.pipeline == .ipaObfuscation { return viewModel.tr("desk.ipaDone") }
            if job.pipeline == .xcodeBuildExport { return viewModel.tr("desk.buildDone") }
            if viewModel.editsOriginal { return viewModel.tr(job.includesBuild ? "desk.inPlaceDone" : "desk.originalDone") }
            return viewModel.tr(job.includesBuild ? "desk.bothDone" : "desk.copyDone")
        default: return viewModel.tr("exec.status.running")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.showTaskLog {
                VSplitView {
                    taskPane.frame(minHeight: 240)
                    TaskConsole(viewModel: viewModel).frame(minHeight: 140, idealHeight: 235)
                }
            } else {
                taskPane
            }
            Divider()
            HStack(spacing: 12) {
                Button {
                    viewModel.showTaskLog.toggle()
                } label: {
                    Label(viewModel.tr(viewModel.showTaskLog ? "exec.log.collapse" : "exec.logTitle"), systemImage: "terminal")
                }
                .buttonStyle(DeskButtonStyle(.quiet))
                Spacer(minLength: 0)
                if !viewModel.processingLocked {
                    Button(viewModel.tr("desk.back")) { viewModel.selectedSection = .projectsAndProfiles }
                    if !isFinished {
                        let build = viewModel.selectedExecutionPipeline == .xcodeBuildExport
                        Button(
                            viewModel.tr(
                                viewModel.failedDuringCheck ? "desk.check" : build ? "desk.buildFailureAction" : "desk.adjust")
                        ) {
                            if viewModel.failedDuringCheck, let target = viewModel.lastJobPaths.last {
                                viewModel.openLastOutputForChecking(target)
                            } else {
                                if build, job.pipeline == .sourceObfuscation, let copy = viewModel.lastJobPaths.first {
                                    // A retry after export failure must use the successful copy.
                                    viewModel.buildProjectPath = viewModel.copiedBuildInput(in: copy)
                                    viewModel.discoveredProjectInfo = nil
                                }
                                viewModel.showStandalone(viewModel.selectedExecutionPipeline)
                            }
                        }.buttonStyle(DeskButtonStyle(.primary))
                    } else if let last = viewModel.lastJobPaths.last, FileManager.default.fileExists(atPath: last) {
                        Button {
                            viewModel.revealInFinder(last)
                        } label: {
                            Label(viewModel.tr("projects.revealInFinder"), systemImage: "folder")
                        }.buttonStyle(DeskButtonStyle(.primary))
                    }
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
    }

    private var taskPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DeskHeader(title: title, subtitle: viewModel.selectedExecutionPipeline.localizedTitle(in: viewModel.appLanguage))
                if viewModel.jobPhase == .processing {
                    ExecutionStatusHeroBanner(state: viewModel.activeExecutionState, language: viewModel.appLanguage)
                } else if viewModel.jobPhase == .checking {
                    ProgressView().progressViewStyle(.linear)
                }
                if let message = viewModel.jobError {
                    let stage = viewModel.activeExecutionState.stages.first { $0.status == .failed }
                    if viewModel.failedDuringCheck {
                        Text(viewModel.tr("desk.check")).font(.headline)
                    } else if let stage {
                        Text(viewModel.tr(stage.titleKey)).font(.headline)
                    }
                    DeskNote(text: message, tone: .danger)
                    if let detail = viewModel.jobTechnicalDetail {
                        DisclosureGroup(viewModel.tr("desk.logDetails")) {
                            Text(detail).font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                        }
                    }
                }
                ForEach(viewModel.lastJobPaths, id: \.self) { path in
                    resultRow(path)
                }
                if let summary = viewModel.lastSourceSummary {
                    Text(viewModel.trf("desk.actual", summary.symbolsRenamed, summary.resourcesUpdated))
                        .font(.system(size: 13)).foregroundStyle(WorkbenchTheme.muted)
                }
                if let ipa = viewModel.lastIPAResult {
                    Text(
                        ipa.codesignApplied
                            ? (ipa.codesignIdentity == "-" ? viewModel.tr("desk.temporary") : viewModel.tr("desk.certificate"))
                            : viewModel.tr("desk.unsigned")
                    )
                    .font(.system(size: 13)).foregroundStyle(WorkbenchTheme.muted)
                }
                if let build = viewModel.lastBuildResult {
                    HStack {
                        Text(build.signingStatus.localizedTitle(in: viewModel.appLanguage)).foregroundStyle(WorkbenchTheme.muted)
                        if let path = build.dsymPath, FileManager.default.fileExists(atPath: path) {
                            Button(viewModel.tr("exec.revealDSYM")) { viewModel.revealInFinder(path) }
                                .buttonStyle(DeskButtonStyle(.link))
                        }
                    }
                }
                if let summary = viewModel.jobCheckSummary { DeskNote(text: summary) }
                DisclosureGroup(viewModel.tr("exec.timelineTitle"), isExpanded: $showStages) {
                    VStack(spacing: 10) {
                        if job.pipeline != viewModel.selectedExecutionPipeline, let previous = viewModel.executionStates[job.pipeline]
                        {
                            stages(previous)
                        }
                        stages(viewModel.activeExecutionState)
                        ExecutionTelemetryGridView(
                            telemetry: viewModel.activeExecutionState.telemetry, language: viewModel.appLanguage)
                    }.padding(.top, 12)
                }
                .font(.system(size: 14, weight: .medium))
            }
            .frame(maxWidth: 980, alignment: .leading).padding(30).frame(maxWidth: .infinity)
        }
    }

    private func stages(_ state: ExecutionPipelineState) -> some View {
        ExecutionStageTimelineView(
            state: state, selectedStageFilter: viewModel.logStageFilter,
            language: viewModel.appLanguage
        ) { id in
            viewModel.logStageFilter = viewModel.logStageFilter == id ? nil : id
            viewModel.showTaskLog = true
        }
    }

    private func resultRow(_ path: String) -> some View {
        let shortPath = (path as NSString).abbreviatingWithTildeInPath
        return DeskRow(title: URL(fileURLWithPath: path).lastPathComponent, detail: shortPath, isPath: true) {
            if FileManager.default.fileExists(atPath: path) {
                HStack(spacing: 8) {
                    Button {
                        viewModel.revealInFinder(path)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .accessibilityLabel(viewModel.tr("projects.revealInFinder"))
                    Button(viewModel.tr("desk.check")) { viewModel.openLastOutputForChecking(path) }
                    if viewModel.originalForComparison(with: path) != nil {
                        Button(viewModel.tr("desk.compareOriginal")) { Task { await viewModel.compareWithOriginal(path) } }
                    }
                    if path.lowercased().hasSuffix(".ipa") {
                        Button(viewModel.tr("section.ipaUpload")) { viewModel.navigateToUploadIPA(with: path) }
                    } else {
                        Button(viewModel.tr("desk.buildOnly")) {
                            viewModel.selectBuildInput(path)
                            viewModel.showStandalone(.xcodeBuildExport)
                        }
                    }
                }
                .controlSize(.small)
                .disabled(viewModel.processingLocked)
            } else {
                Text(viewModel.tr("desk.missing")).foregroundStyle(WorkbenchTheme.statusWarning)
            }
        }
    }
}

struct LogActions: View {
    @Bindable var viewModel: WorkbenchViewModel
    @State private var confirmClear = false

    var body: some View {
        HStack(spacing: 10) {
            WorkbenchSegmentedTabStrip(tabs: [false, true], selection: $viewModel.showsHistory) {
                viewModel.tr($0 ? "desk.history" : "desk.current")
            }
            .accessibilityLabel(viewModel.tr("desk.scope"))
            Text(viewModel.trf("exec.linesCountFormat", viewModel.filteredBuildLogs.count))
                .foregroundStyle(WorkbenchTheme.muted).font(.system(size: 12))
            Spacer(minLength: 4)
            RecessedSearchField(
                placeholder: viewModel.tr("exec.logSearchPlaceholder"), text: $viewModel.logSearchText, minWidth: 115, maxWidth: 245)
            Menu {
                Picker(viewModel.tr("desk.filter"), selection: $viewModel.logFilter) {
                    ForEach(LogFilterMode.allCases) { filter in Text(filter.localizedTitle(in: viewModel.appLanguage)).tag(filter) }
                }
                Picker(viewModel.tr("exec.log.allStages"), selection: $viewModel.logStageFilter) {
                    Text(viewModel.tr("exec.log.allStages")).tag(String?.none)
                    ForEach(ExecutionPipelineKind.allCases, id: \.self) { pipeline in
                        if let state = viewModel.executionStates[pipeline] {
                            ForEach(state.stages) { stage in
                                Text(pipeline.localizedTitle(in: viewModel.appLanguage) + " · " + viewModel.tr(stage.titleKey)).tag(
                                    Optional(stage.id))
                            }
                        }
                    }
                }
                Divider()
                Toggle(viewModel.tr("exec.log.timestamps"), isOn: $viewModel.showLogTimestamps)
                Toggle(viewModel.tr("exec.autoScroll"), isOn: $viewModel.autoScrollLogs)
                Button(viewModel.tr("review.resetFilters")) { viewModel.resetLogFilters() }
            } label: {
                Image(
                    systemName: viewModel.logStageFilter != nil || viewModel.logFilter != .all
                        ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(viewModel.tr("desk.filter"))
            Group {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(viewModel.consoleLogText, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .help(viewModel.tr("exec.copyLog")).accessibilityLabel(viewModel.tr("exec.copyLog"))
                Button {
                    viewModel.exportLogsToFile()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .help(viewModel.tr("exec.log.export")).accessibilityLabel(viewModel.tr("exec.log.export"))
                Button(viewModel.tr("common.clear")) { confirmClear = true }.disabled(viewModel.processingLocked)
            }
            .buttonStyle(DeskButtonStyle(.quiet, compact: true))
            .disabled(viewModel.filteredBuildLogs.isEmpty)
        }
        .alert(viewModel.trf("desk.clearLog", viewModel.filteredBuildLogs.count), isPresented: $confirmClear) {
            Button(viewModel.tr("common.cancel"), role: .cancel) {}
            Button(viewModel.tr("common.clear"), role: .destructive) { viewModel.clearBuildLogs() }
        }
    }
}

struct TaskConsole: View {
    @Bindable var viewModel: WorkbenchViewModel

    var body: some View {
        VStack(spacing: 0) {
            LogActions(viewModel: viewModel).padding(.horizontal, 14).padding(.vertical, 6)
                .background(WorkbenchTheme.cardHeaderSurface)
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
        }
    }
}
