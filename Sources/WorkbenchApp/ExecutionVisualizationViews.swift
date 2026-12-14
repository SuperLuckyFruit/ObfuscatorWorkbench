import SwiftUI
import WorkbenchModels

extension ExecutionPipelineKind {
    func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .sourceObfuscation: return L10n.tr("exec.tab.source", language)
        case .ipaObfuscation: return L10n.tr("exec.tab.ipa", language)
        case .xcodeBuildExport: return L10n.tr("exec.tab.build", language)
        case .appStoreUpload: return L10n.tr("exec.tab.upload", language)
        }
    }

    var systemImage: String {
        switch self {
        case .sourceObfuscation: return "chevron.left.forwardslash.chevron.right"
        case .ipaObfuscation: return "shippingbox.fill"
        case .xcodeBuildExport: return "hammer.fill"
        case .appStoreUpload: return "icloud.and.arrow.up.fill"
        }
    }
}

extension ExecutionStageStatus {
    func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .pending: return L10n.tr("exec.stageStatus.pending", language)
        case .running: return L10n.tr("exec.stageStatus.running", language)
        case .completed: return L10n.tr("exec.stageStatus.completed", language)
        case .skipped: return L10n.tr("exec.stageStatus.skipped", language)
        case .failed: return L10n.tr("exec.stageStatus.failed", language)
        }
    }

    var tone: StatusPill.Tone {
        switch self {
        case .pending: return .neutral
        case .running: return .accent
        case .completed: return .success
        case .skipped: return .info
        case .failed: return .danger
        }
    }
}

// MARK: - Duration Formatting

private func formatElapsedDuration(
    startedAt: TimeInterval?,
    endedAt: TimeInterval?,
    now: Date
) -> String {
    guard let startedAt else { return "0.0s" }
    let end = endedAt ?? now.timeIntervalSince1970
    let seconds = max(0, end - startedAt)
    if seconds >= 60 {
        let mins = Int(seconds) / 60
        let rem = Int(seconds) % 60
        return String(format: "%d:%02d", mins, rem)
    }
    return String(format: "%.1fs", seconds)
}

// MARK: - Execution Status Hero Banner

struct ExecutionStatusHeroBanner: View {
    let state: ExecutionPipelineState
    let language: AppLanguage

    private var telemetry: ExecutionTelemetrySnapshot {
        state.telemetry
    }

    private var activeStageTitle: String {
        if let activeId = telemetry.activeStageId,
            let stage = state.stages.first(where: { $0.id == activeId })
        {
            return L10n.tr(stage.titleKey, language)
        }
        if telemetry.succeeded == true {
            return L10n.tr("exec.status.completed", language)
        }
        if telemetry.succeeded == false {
            return L10n.tr("exec.status.failed", language)
        }
        return L10n.tr("exec.status.idle", language)
    }

    var body: some View {
        let progress = min(1, max(0, telemetry.overallProgress))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(activeStageTitle).font(.system(size: 16, weight: .medium))
                Spacer()
                elapsedClockPill
                if telemetry.startedAt != nil {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                }
            }
            if telemetry.startedAt == nil {
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: progress).progressViewStyle(.linear)
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var elapsedClockPill: some View {
        if telemetry.isRunning {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let formatted = formatElapsedDuration(
                    startedAt: telemetry.startedAt,
                    endedAt: nil,
                    now: context.date
                )
                StatusPill(
                    text: L10n.trf("exec.elapsedFormat", language, formatted),
                    systemImage: "clock",
                    tone: .info
                )
            }
        } else if let startedAt = telemetry.startedAt {
            let formatted = formatElapsedDuration(
                startedAt: startedAt,
                endedAt: telemetry.finishedAt,
                now: Date()
            )
            StatusPill(
                text: L10n.trf("exec.elapsedFormat", language, formatted),
                systemImage: "clock",
                tone: .neutral
            )
        }
    }
}

// MARK: - Interactive Multi-Stage Pipeline Timeline

struct ExecutionStageTimelineView: View {
    let state: ExecutionPipelineState
    let selectedStageFilter: String?
    let language: AppLanguage
    let onSelectStage: (String) -> Void

    private var completedCount: Int {
        state.stages.filter { $0.status == .completed || $0.status == .skipped }.count
    }

    private var activeFilterStageTitle: String? {
        guard let selectedStageFilter,
            let stage = state.stages.first(where: { $0.id == selectedStageFilter })
        else {
            return nil
        }
        return L10n.tr(stage.titleKey, language)
    }

    var body: some View {
        WorkbenchCard(
            title: L10n.tr("exec.timelineTitle", language),
            systemImage: "point.3.connected.trianglepath.dotted",
            headerAccessory: {
                HStack(spacing: WorkbenchSpacing.sm) {
                    if let stageTitle = activeFilterStageTitle {
                        Button {
                            if let selectedStageFilter {
                                onSelectStage(selectedStageFilter)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                StatusPill(
                                    text: L10n.trf("exec.log.stageFilterFormat", language, stageTitle),
                                    systemImage: "line.3.horizontal.decrease.circle.fill",
                                    tone: .accent
                                )
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    StatusPill(
                        text: "\(completedCount) / \(state.stages.count)",
                        systemImage: "checklist",
                        tone: completedCount == state.stages.count && state.telemetry.succeeded == true ? .success : .neutral
                    )
                }
            }
        ) {
            VStack(spacing: 0) {
                ForEach(state.stages) { stage in
                    Button {
                        onSelectStage(stage.id)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selectedStageFilter == stage.id ? "line.3.horizontal.decrease.circle.fill" : "circle")
                                .foregroundStyle(stage.status.tone.foreground)
                            Text(L10n.tr(stage.titleKey, language)).font(.system(size: 13, weight: .medium))
                            Spacer()
                            if let startedAt = stage.startedAt {
                                Text(formatElapsedDuration(startedAt: startedAt, endedAt: stage.endedAt, now: Date()))
                                    .monospacedDigit().foregroundStyle(WorkbenchTheme.muted)
                            }
                            Text(stage.status.localizedTitle(in: language)).foregroundStyle(stage.status.tone.foreground)
                        }.frame(minHeight: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(stage.detailText)
                }
            }
        }
    }
}

struct ExecutionTelemetryGridView: View {
    let telemetry: ExecutionTelemetrySnapshot
    let language: AppLanguage

    private var diagnosticsTone: StatusPill.Tone {
        if telemetry.errorCount > 0 { return .danger }
        if telemetry.warningCount > 0 { return .warning }
        return .neutral
    }

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 170), spacing: WorkbenchSpacing.md)],
            spacing: WorkbenchSpacing.md
        ) {
            MetricTileCard(
                title: L10n.tr("exec.metric.files", language),
                value: "\(telemetry.filesProcessed)",
                systemImage: "doc.on.doc.fill",
                tone: .accent
            )

            MetricTileCard(
                title: L10n.tr("exec.metric.symbols", language),
                value: "\(telemetry.symbolsProcessed)",
                systemImage: "chevron.left.forwardslash.chevron.right",
                tone: .info
            )

            MetricTileCard(
                title: L10n.tr("exec.metric.resources", language),
                value: "\(telemetry.resourcesProcessed)",
                systemImage: "photo.stack.fill",
                tone: .accent
            )

            MetricTileCard(
                title: L10n.tr("exec.metric.artifacts", language),
                value: "\(telemetry.artifactsProduced)",
                systemImage: "shippingbox.fill",
                tone: .success
            )

            MetricTileCard(
                title: L10n.tr("exec.metric.diagnostics", language),
                value: "\(telemetry.warningCount + telemetry.errorCount)",
                subtitle:
                    "\(L10n.trf("exec.warningsCountFormat", language, telemetry.warningCount)) · \(L10n.trf("exec.errorsCountFormat", language, telemetry.errorCount))",
                systemImage: "exclamationmark.triangle.fill",
                tone: diagnosticsTone
            )
        }
    }
}
