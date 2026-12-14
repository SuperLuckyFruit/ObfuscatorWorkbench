import Foundation

public enum ResourceLocator: Sendable {
    private static let sentinelRelativePath = "DefaultVocabulary/prefixes.txt"

    public static func resourcesRootURL() throws -> URL {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let envPath = ProcessInfo.processInfo.environment["OBF_WORKBENCH_RESOURCES"], !envPath.isEmpty {
            let envURL = URL(fileURLWithPath: envPath, isDirectory: true)
            candidates.append(envURL)
            candidates.append(envURL.appendingPathComponent("Resources", isDirectory: true))
        }

        if let mainRes = Bundle.main.resourceURL {
            candidates.append(mainRes.appendingPathComponent("Resources", isDirectory: true))
            candidates.append(mainRes)
        }

        let mainBundleRoot = Bundle.main.bundleURL
        candidates.append(mainBundleRoot.appendingPathComponent("Resources", isDirectory: true))
        candidates.append(mainBundleRoot.appendingPathComponent("Contents/Resources/Resources", isDirectory: true))
        candidates.append(mainBundleRoot.appendingPathComponent("Contents/Resources", isDirectory: true))

        if let execURL = Bundle.main.executableURL {
            candidates.append(contentsOf: ancestorResourceCandidates(startingAt: execURL.deletingLastPathComponent()))
        }

        if let arg0 = CommandLine.arguments.first, !arg0.isEmpty {
            let argURL = URL(fileURLWithPath: arg0).standardizedFileURL
            candidates.append(contentsOf: ancestorResourceCandidates(startingAt: argURL.deletingLastPathComponent()))
        }

        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(contentsOf: ancestorResourceCandidates(startingAt: cwdURL))

        #if DEBUG
        // Only a developer checkout should ever be used as a fallback.
        let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        candidates.append(contentsOf: ancestorResourceCandidates(startingAt: sourceURL))
        #endif

        var seen = Set<String>()
        for candidate in candidates {
            let normalized = candidate.standardizedFileURL
            guard seen.insert(normalized.path).inserted else { continue }
            if isValidResourcesRoot(normalized, fileManager: fm) {
                return normalized
            }
        }

        throw WorkbenchError.fileNotFound("Resources root directory containing \(sentinelRelativePath)")
    }

    public static func defaultVocabularyURL(named fileName: String) throws -> URL {
        try url(forRelativePath: "DefaultVocabulary/\(fileName)")
    }

    public static func systemSymbolListURL(named fileName: String) throws -> URL {
        try url(forRelativePath: "SystemSymbolLists/\(fileName)")
    }

    public static func reportTemplateURL(named fileName: String = "audit_report_template.html") throws -> URL {
        try url(forRelativePath: "ReportTemplates/\(fileName)")
    }

    public static func visualAssetURL(named relativePath: String) throws -> URL {
        try url(forRelativePath: "VisualAssets/\(relativePath)")
    }

    public static func optionalVisualAssetURL(named relativePath: String) -> URL? {
        try? visualAssetURL(named: relativePath)
    }

    public static func appIconURL() throws -> URL {
        let fm = FileManager.default
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("ObfuscatorWorkbench.icns", isDirectory: false),
           fm.fileExists(atPath: bundled.path) {
            return bundled
        }
        let contentsBundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/ObfuscatorWorkbench.icns", isDirectory: false)
        if fm.fileExists(atPath: contentsBundled.path) {
            return contentsBundled
        }
        return try url(forRelativePath: "AppIcon/ObfuscatorWorkbench.icns")
    }

    public static func url(forRelativePath relativePath: String) throws -> URL {
        let root = try resourcesRootURL()
        let fileURL = root.appendingPathComponent(relativePath, isDirectory: false).standardizedFileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw WorkbenchError.fileNotFound(fileURL.path)
        }
        return fileURL
    }

    public static func defaultDatabaseURL() -> URL {
        if let envPath = ProcessInfo.processInfo.environment["OBF_WORKBENCH_DB"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            return URL(fileURLWithPath: envPath, isDirectory: false)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("ObfuscatorWorkbench", isDirectory: true)
            .appendingPathComponent("workbench.sqlite3", isDirectory: false)
    }

    /// Normalizes a user-supplied workspace path. If the path points directly to an `.xcodeproj`,
    /// `.xcworkspace`, or `project.pbxproj`, resolves to the enclosing workspace root directory so
    /// source scanning, cloning, obfuscation, and toolbox utilities operate on the full project tree.
    public static func resolveWorkspaceRoot(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        let ext = standardized.pathExtension.lowercased()
        if ext == "xcodeproj" || ext == "xcworkspace" {
            return standardized.deletingLastPathComponent().standardizedFileURL
        }
        if standardized.lastPathComponent == "project.pbxproj" {
            let parent = standardized.deletingLastPathComponent()
            if parent.pathExtension.lowercased() == "xcodeproj" {
                return parent.deletingLastPathComponent().standardizedFileURL
            }
            return parent.standardizedFileURL
        }
        return standardized
    }

    private static func ancestorResourceCandidates(startingAt directory: URL) -> [URL] {
        var results: [URL] = []
        var current = directory.standardizedFileURL
        for _ in 0..<10 {
            results.append(current.appendingPathComponent("Resources", isDirectory: true))
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
        return results
    }

    private static func isValidResourcesRoot(_ directory: URL, fileManager: FileManager) -> Bool {
        let sentinel = directory.appendingPathComponent(sentinelRelativePath, isDirectory: false)
        return fileManager.fileExists(atPath: sentinel.path)
    }
}
