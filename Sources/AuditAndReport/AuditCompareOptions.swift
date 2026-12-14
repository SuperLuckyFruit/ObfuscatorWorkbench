import Foundation
import BinaryIPAPipeline
import ProjectAndAssetSync
import WorkbenchModels

public struct AuditCompareOptions: Codable, Sendable, Equatable, Hashable {
    public var excludeThirdPartySDK: Bool
    public var knownOldPrefixes: [String]
    public var complianceTier: ComplianceTier
    public var language: AppLanguage

    public init(
        excludeThirdPartySDK: Bool = true,
        knownOldPrefixes: [String] = [],
        complianceTier: ComplianceTier = .appstoreCompliant,
        language: AppLanguage = .english
    ) {
        self.excludeThirdPartySDK = excludeThirdPartySDK
        self.knownOldPrefixes = knownOldPrefixes
        self.complianceTier = complianceTier
        self.language = language
    }
}

enum AuditInputKind: Sendable, Equatable {
    case ipa
    case appBundle
    case sourceDirectory
}

struct ResolvedAuditInput {
    let originalURL: URL
    let kind: AuditInputKind
    let rootURL: URL
    let appBundleURL: URL?
    let machOExecutables: [URL]
    let tempDirectoryURL: URL?

    func cleanup() {
        if let tempDirectoryURL {
            try? FileManager.default.removeItem(at: tempDirectoryURL)
        }
    }
}

enum AuditInputResolver {
    static func resolve(at url: URL) throws -> ResolvedAuditInput {
        let fm = FileManager.default
        let standardized = url.standardizedFileURL
        guard fm.fileExists(atPath: standardized.path) else {
            throw WorkbenchError.fileNotFound(standardized.path)
        }

        var isDir: ObjCBool = false
        fm.fileExists(atPath: standardized.path, isDirectory: &isDir)

        if !isDir.boolValue && standardized.pathExtension.lowercased() == "ipa" {
            let tempDir = fm.temporaryDirectory
                .appendingPathComponent("AuditUnpack-\(UUID().uuidString)", isDirectory: true)
            do {
                let ctx = try IPAPackageHelper.unpackIPA(at: standardized, to: tempDir)
                return ResolvedAuditInput(
                    originalURL: standardized,
                    kind: .ipa,
                    rootURL: ctx.appBundleURL,
                    appBundleURL: ctx.appBundleURL,
                    machOExecutables: ctx.machOExecutables,
                    tempDirectoryURL: tempDir
                )
            } catch {
                try? fm.removeItem(at: tempDir)
                throw error
            }
        }

        if isDir.boolValue && standardized.pathExtension.lowercased() == "app" {
            let machOs = discoverMachOExecutables(inAppBundle: standardized)
            return ResolvedAuditInput(
                originalURL: standardized,
                kind: .appBundle,
                rootURL: standardized,
                appBundleURL: standardized,
                machOExecutables: machOs,
                tempDirectoryURL: nil
            )
        }

        if isDir.boolValue {
            let rootDir: URL
            switch standardized.pathExtension.lowercased() {
            case "xcodeproj", "xcworkspace":
                rootDir = standardized.deletingLastPathComponent()
            default:
                rootDir = standardized
            }
            return ResolvedAuditInput(
                originalURL: standardized,
                kind: .sourceDirectory,
                rootURL: rootDir,
                appBundleURL: nil,
                machOExecutables: [],
                tempDirectoryURL: nil
            )
        }

        throw WorkbenchError.unsupportedFormat("Unsupported audit target at \(standardized.path)")
    }

    static func discoverMachOExecutables(inAppBundle appBundleURL: URL) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        var seen = Set<String>()

        let infoPlistURL = appBundleURL.appendingPathComponent("Info.plist", isDirectory: false)
        if fm.fileExists(atPath: infoPlistURL.path),
           let data = try? Data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let exeName = plist["CFBundleExecutable"] as? String,
           !exeName.isEmpty {
            let exeURL = appBundleURL.appendingPathComponent(exeName, isDirectory: false)
            if fm.fileExists(atPath: exeURL.path), MachOInspector.isMachO(at: exeURL) {
                if seen.insert(exeURL.standardizedFileURL.path).inserted {
                    results.append(exeURL)
                }
            }
        }

        if let enumerator = fm.enumerator(
            at: appBundleURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }
                guard vals?.isRegularFile == true else { continue }
                let ext = fileURL.pathExtension.lowercased()
                let isTopLevelExe = fileURL.deletingLastPathComponent().standardizedFileURL == appBundleURL.standardizedFileURL && ext.isEmpty
                let isFrameworkOrPlugin = fileURL.path.contains("/Frameworks/") || fileURL.path.contains("/PlugIns/")
                if (isTopLevelExe || ext == "dylib" || (isFrameworkOrPlugin && ext.isEmpty)),
                   MachOInspector.isMachO(at: fileURL) {
                    if seen.insert(fileURL.standardizedFileURL.path).inserted {
                        results.append(fileURL)
                    }
                }
            }
        }

        return results.sorted { $0.path < $1.path }
    }
}

struct AuditProcessOutput {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

enum AuditProcessRunner {
    static func run(_ executablePath: String, arguments: [String], currentDirectoryURL: URL? = nil) throws -> AuditProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        DeveloperToolchain.apply(to: process)
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return AuditProcessOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
