import Foundation
import WorkbenchModels

public enum BuildLogStream: String, Codable, Sendable, Equatable, Hashable {
    case stdout
    case stderr
    case system
}

public enum BuildLogLevel: String, Codable, Sendable, Equatable, Hashable {
    case info
    case warning
    case error
}

public struct BuildLogLine: Codable, Sendable, Equatable, Hashable {
    public var text: String
    public var stream: BuildLogStream
    public var level: BuildLogLevel
    public var timestamp: TimeInterval
    public var stageId: String?
    public var pipeline: ExecutionPipelineKind?

    public var isError: Bool { level == .error }
    public var isWarning: Bool { level == .warning }

    private enum CodingKeys: String, CodingKey {
        case text
        case stream
        case level
        case timestamp
        case stageId
        case pipeline
    }

    public init(
        text: String,
        stream: BuildLogStream = .stdout,
        level: BuildLogLevel? = nil,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        stageId: String? = nil,
        pipeline: ExecutionPipelineKind? = nil
    ) {
        self.text = text
        self.stream = stream
        self.level = level ?? BuildLogParser.classify(text, stream: stream)
        self.timestamp = timestamp
        self.stageId = stageId
        self.pipeline = pipeline
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decode(String.self, forKey: .text)
        self.stream = try container.decode(BuildLogStream.self, forKey: .stream)
        self.level = try container.decode(BuildLogLevel.self, forKey: .level)
        self.timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        self.stageId = try container.decodeIfPresent(String.self, forKey: .stageId)
        self.pipeline = try container.decodeIfPresent(ExecutionPipelineKind.self, forKey: .pipeline)
    }
}

public enum XcodeProjectContainerKind: String, Codable, Sendable, Equatable, Hashable {
    case workspace
    case project
}

public struct XcodeProjectInfo: Codable, Sendable, Equatable, Hashable {
    public var rootPath: String
    public var containerPath: String
    public var containerKind: XcodeProjectContainerKind
    public var name: String
    public var schemes: [String]
    public var targets: [String]
    public var configurations: [String]

    public var defaultScheme: String? {
        schemes.first
    }

    public init(
        rootPath: String,
        containerPath: String,
        containerKind: XcodeProjectContainerKind,
        name: String,
        schemes: [String] = [],
        targets: [String] = [],
        configurations: [String] = []
    ) {
        self.rootPath = rootPath
        self.containerPath = containerPath
        self.containerKind = containerKind
        self.name = name
        self.schemes = schemes
        self.targets = targets
        self.configurations = configurations
    }
}

public enum BuildLogParser {
    private static let errorPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"(?:^|\s)(?:fatal\s+)?error:\s*"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #":\d+(?::\d+)?:\s*(?:fatal\s+)?error:"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"^(?:clang|swift|swiftc|ld|xcodebuild|codesign|actool|ibtool|dsymutil|ditto)(?:\[\d+:\d+\])?:\s*error:"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"^\*\*\s*(?:BUILD|ARCHIVE|EXPORT)\s+FAILED\s*\*\*$"#, options: [.caseInsensitive])
    ]

    private static let warningPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #":\d+(?::\d+)?:\s*warning:"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"(?:^|\s)warning:\s+"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"^(?:clang|swift|swiftc|ld|xcodebuild|codesign|actool|ibtool|appintentsmetadataprocessor)(?:\[\d+:\d+\])?:\s*warning:"#, options: [.caseInsensitive])
    ]

    public static func classify(_ rawLine: String, stream: BuildLogStream = .stdout) -> BuildLogLevel {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .info
        }

        // Ignore benign xcodebuild build setting echoes or command invocations like "-Werror" or "error_count"
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for regex in errorPatterns {
            if regex.firstMatch(in: trimmed, options: [], range: nsRange) != nil {
                return .error
            }
        }
        for regex in warningPatterns {
            if regex.firstMatch(in: trimmed, options: [], range: nsRange) != nil {
                return .warning
            }
        }
        return .info
    }

    public static func parse(
        _ rawLine: String,
        stream: BuildLogStream = .stdout,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        stageId: String? = nil,
        pipeline: ExecutionPipelineKind? = nil
    ) -> BuildLogLine {
        BuildLogLine(
            text: rawLine,
            stream: stream,
            level: classify(rawLine, stream: stream),
            timestamp: timestamp,
            stageId: stageId,
            pipeline: pipeline
        )
    }
}
