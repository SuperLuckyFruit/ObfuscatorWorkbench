import Foundation

public enum ExecutionPipelineKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case sourceObfuscation = "source_obfuscation"
    case ipaObfuscation = "ipa_obfuscation"
    case xcodeBuildExport = "xcode_build_export"
    case appStoreUpload = "app_store_upload"

    public static var buildAndObfuscationPipelines: [ExecutionPipelineKind] {
        [.sourceObfuscation, .ipaObfuscation, .xcodeBuildExport]
    }
}

public enum ExecutionStageStatus: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case pending
    case running
    case completed
    case skipped
    case failed
}

public enum ExecutionLogLevel: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case info
    case warning
    case error
    case success
    case stage
}

public struct ExecutionStageProgress: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var pipeline: ExecutionPipelineKind
    public var order: Int
    public var titleKey: String
    public var detailText: String
    public var visualAssetName: String
    public var status: ExecutionStageStatus
    public var progress: Double
    public var startedAt: TimeInterval?
    public var endedAt: TimeInterval?
    public var metricsSummary: String?

    public init(
        id: String,
        pipeline: ExecutionPipelineKind,
        order: Int,
        titleKey: String,
        detailText: String = "",
        visualAssetName: String,
        status: ExecutionStageStatus = .pending,
        progress: Double = 0.0,
        startedAt: TimeInterval? = nil,
        endedAt: TimeInterval? = nil,
        metricsSummary: String? = nil
    ) {
        self.id = id
        self.pipeline = pipeline
        self.order = order
        self.titleKey = titleKey
        self.detailText = detailText
        self.visualAssetName = visualAssetName
        self.status = status
        self.progress = progress
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.metricsSummary = metricsSummary
    }
}

public struct ExecutionTelemetrySnapshot: Codable, Sendable, Equatable, Hashable {
    public var pipeline: ExecutionPipelineKind
    public var overallProgress: Double
    public var isRunning: Bool
    public var succeeded: Bool?
    public var startedAt: TimeInterval?
    public var finishedAt: TimeInterval?
    public var filesProcessed: Int
    public var symbolsProcessed: Int
    public var resourcesProcessed: Int
    public var artifactsProduced: Int
    public var warningCount: Int
    public var errorCount: Int
    public var activeStageId: String?
    public var statusHeadline: String

    public init(
        pipeline: ExecutionPipelineKind,
        overallProgress: Double = 0.0,
        isRunning: Bool = false,
        succeeded: Bool? = nil,
        startedAt: TimeInterval? = nil,
        finishedAt: TimeInterval? = nil,
        filesProcessed: Int = 0,
        symbolsProcessed: Int = 0,
        resourcesProcessed: Int = 0,
        artifactsProduced: Int = 0,
        warningCount: Int = 0,
        errorCount: Int = 0,
        activeStageId: String? = nil,
        statusHeadline: String = ""
    ) {
        self.pipeline = pipeline
        self.overallProgress = overallProgress
        self.isRunning = isRunning
        self.succeeded = succeeded
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.filesProcessed = filesProcessed
        self.symbolsProcessed = symbolsProcessed
        self.resourcesProcessed = resourcesProcessed
        self.artifactsProduced = artifactsProduced
        self.warningCount = warningCount
        self.errorCount = errorCount
        self.activeStageId = activeStageId
        self.statusHeadline = statusHeadline
    }
}

public struct ExecutionProgressEvent: Codable, Sendable, Equatable, Hashable {
    public var pipeline: ExecutionPipelineKind
    public var stageId: String
    public var status: ExecutionStageStatus
    public var stageProgress: Double
    public var detailText: String?
    public var metricsSummary: String?
    public var filesProcessed: Int?
    public var symbolsProcessed: Int?
    public var resourcesProcessed: Int?
    public var artifactsProduced: Int?
    public var logMessage: String?
    public var logLevel: ExecutionLogLevel?
    public var timestamp: TimeInterval

    public init(
        pipeline: ExecutionPipelineKind,
        stageId: String,
        status: ExecutionStageStatus,
        stageProgress: Double,
        detailText: String? = nil,
        metricsSummary: String? = nil,
        filesProcessed: Int? = nil,
        symbolsProcessed: Int? = nil,
        resourcesProcessed: Int? = nil,
        artifactsProduced: Int? = nil,
        logMessage: String? = nil,
        logLevel: ExecutionLogLevel? = nil,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.pipeline = pipeline
        self.stageId = stageId
        self.status = status
        self.stageProgress = stageProgress
        self.detailText = detailText
        self.metricsSummary = metricsSummary
        self.filesProcessed = filesProcessed
        self.symbolsProcessed = symbolsProcessed
        self.resourcesProcessed = resourcesProcessed
        self.artifactsProduced = artifactsProduced
        self.logMessage = logMessage
        self.logLevel = logLevel
        self.timestamp = timestamp
    }
}

public struct ExecutionPipelineState: Codable, Sendable, Equatable, Hashable {
    public var pipeline: ExecutionPipelineKind
    public var stages: [ExecutionStageProgress]
    public var telemetry: ExecutionTelemetrySnapshot

    public init(
        pipeline: ExecutionPipelineKind,
        stages: [ExecutionStageProgress],
        telemetry: ExecutionTelemetrySnapshot
    ) {
        self.pipeline = pipeline
        self.stages = stages
        self.telemetry = telemetry
    }

    public static func initial(for pipeline: ExecutionPipelineKind) -> ExecutionPipelineState {
        let definitions: [(id: String, titleKey: String, asset: String)]
        switch pipeline {
        case .sourceObfuscation:
            definitions = [
                ("source.scan", "stage.source.scan", "stage_source_scan"),
                ("source.plan", "stage.source.plan", "stage_source_plan"),
                ("source.transform", "stage.source.transform", "stage_source_transform"),
                ("source.structure", "stage.source.structure", "stage_source_structure"),
                ("source.verify", "stage.source.verify", "stage_source_verify")
            ]
        case .ipaObfuscation:
            definitions = [
                ("ipa.unpack", "stage.ipa.unpack", "stage_ipa_unpack"),
                ("ipa.mapping", "stage.ipa.mapping", "stage_ipa_mapping"),
                ("ipa.macho", "stage.ipa.macho", "stage_ipa_macho"),
                ("ipa.resources", "stage.ipa.resources", "stage_ipa_resources"),
                ("ipa.codesign", "stage.ipa.codesign", "stage_ipa_codesign")
            ]
        case .xcodeBuildExport:
            definitions = [
                ("build.prepare", "stage.build.prepare", "stage_build_prepare"),
                ("build.archive", "stage.build.archive", "stage_build_archive"),
                ("build.export", "stage.build.export", "stage_build_export"),
                ("build.verify", "stage.build.verify", "stage_build_verify")
            ]
        case .appStoreUpload:
            definitions = [
                ("upload.inspect", "stage.upload.inspect", "stage_ipa_unpack"),
                ("upload.auth", "stage.upload.auth", "stage_build_prepare"),
                ("upload.transfer", "stage.upload.transfer", "stage_build_export"),
                ("upload.confirm", "stage.upload.confirm", "stage_build_verify")
            ]
        }

        let stages = definitions.enumerated().map { index, item in
            ExecutionStageProgress(
                id: item.id,
                pipeline: pipeline,
                order: index,
                titleKey: item.titleKey,
                detailText: "",
                visualAssetName: item.asset,
                status: .pending,
                progress: 0.0
            )
        }

        return ExecutionPipelineState(
            pipeline: pipeline,
            stages: stages,
            telemetry: ExecutionTelemetrySnapshot(pipeline: pipeline)
        )
    }

    public mutating func apply(_ event: ExecutionProgressEvent) {
        guard event.pipeline == pipeline else { return }

        let clampedProgress = min(1.0, max(0.0, event.stageProgress))

        if let idx = stages.firstIndex(where: { $0.id == event.stageId }) {
            stages[idx].status = event.status
            switch event.status {
            case .completed, .skipped:
                stages[idx].progress = 1.0
                if stages[idx].startedAt == nil {
                    stages[idx].startedAt = event.timestamp
                }
                stages[idx].endedAt = event.timestamp
            case .failed:
                stages[idx].progress = clampedProgress
                if stages[idx].startedAt == nil {
                    stages[idx].startedAt = event.timestamp
                }
                stages[idx].endedAt = event.timestamp
            case .running:
                stages[idx].progress = clampedProgress
                if stages[idx].startedAt == nil {
                    stages[idx].startedAt = event.timestamp
                }
                stages[idx].endedAt = nil
            case .pending:
                stages[idx].progress = clampedProgress
                stages[idx].startedAt = nil
                stages[idx].endedAt = nil
            }

            if let detail = event.detailText {
                stages[idx].detailText = detail
            }
            if let summary = event.metricsSummary {
                stages[idx].metricsSummary = summary
            }
        }

        if event.status != .pending, telemetry.startedAt == nil {
            telemetry.startedAt = event.timestamp
        }

        if let files = event.filesProcessed {
            telemetry.filesProcessed = max(telemetry.filesProcessed, files)
        }
        if let symbols = event.symbolsProcessed {
            telemetry.symbolsProcessed = max(telemetry.symbolsProcessed, symbols)
        }
        if let resources = event.resourcesProcessed {
            telemetry.resourcesProcessed = max(telemetry.resourcesProcessed, resources)
        }
        if let artifacts = event.artifactsProduced {
            telemetry.artifactsProduced = max(telemetry.artifactsProduced, artifacts)
        }

        if let level = event.logLevel {
            switch level {
            case .warning:
                telemetry.warningCount += 1
            case .error:
                telemetry.errorCount += 1
            case .info, .success, .stage:
                break
            }
        }

        if let detail = event.detailText, !detail.isEmpty {
            telemetry.statusHeadline = detail
        } else if let logMessage = event.logMessage, !logMessage.isEmpty {
            telemetry.statusHeadline = logMessage
        }

        let effectiveSum = stages.reduce(0.0) { partial, stage in
            switch stage.status {
            case .completed, .skipped:
                return partial + 1.0
            case .pending:
                return partial + 0.0
            case .running, .failed:
                return partial + min(1.0, max(0.0, stage.progress))
            }
        }
        telemetry.overallProgress = stages.isEmpty ? 0.0 : min(1.0, max(0.0, effectiveSum / Double(stages.count)))

        let hasFailedStage = stages.contains { $0.status == .failed }
        let allTerminal = !stages.isEmpty && stages.allSatisfy { $0.status == .completed || $0.status == .skipped }
        let runningStage = stages.first { $0.status == .running }

        if hasFailedStage {
            telemetry.isRunning = false
            telemetry.succeeded = false
            telemetry.finishedAt = event.timestamp
            telemetry.activeStageId = stages.last(where: { $0.status == .failed })?.id ?? event.stageId
        } else if allTerminal {
            telemetry.isRunning = false
            telemetry.succeeded = true
            telemetry.finishedAt = telemetry.finishedAt ?? event.timestamp
            telemetry.activeStageId = nil
        } else if let runningStage {
            telemetry.isRunning = true
            telemetry.succeeded = nil
            telemetry.finishedAt = nil
            telemetry.activeStageId = runningStage.id
        } else if stages.contains(where: { $0.status != .pending }) {
            telemetry.isRunning = true
            telemetry.succeeded = nil
            telemetry.finishedAt = nil
            telemetry.activeStageId = event.stageId
        } else {
            telemetry.isRunning = false
            telemetry.succeeded = nil
            telemetry.finishedAt = nil
            telemetry.activeStageId = nil
        }
    }
}
