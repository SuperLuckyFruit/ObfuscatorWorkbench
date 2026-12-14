import AppKit
import BuildExporter
import Foundation
import LanguageEngines
import Security
import WorkbenchModels

enum EnvironmentTool: String, CaseIterable, Sendable {
    case xcrun, altool, xcodebuild, clang, swiftc, libtool, dsymutil, devicectl, lipo, strip, ibtool, actool
    case iosSDK = "iOS SDK"
    case swiftDemangle = "swift-demangle"
    case ditto, unzip, codesign, security, assetutil, atos
    case node = "Node.js"
    case npm
    case jsCLI = "javascript-obfuscator"

    static let system: Set<Self> = [.xcrun, .ditto, .unzip, .codesign, .security, .assetutil, .atos]
    static let scripts: Set<Self> = [.node, .npm, .jsCLI]
    static let standalone: Set<Self> = [.clang, .swiftc, .libtool, .dsymutil, .lipo, .strip, .swiftDemangle]
    static let shims: Set<Self> = [.xcodebuild, .lipo, .libtool, .dsymutil, .strip, .ibtool]
}

/// A tool may serve multiple features. Only the requirements of the requested
/// operation can block it. Other groups provide independent diagnostics.
enum EnvironmentFeature: String, CaseIterable, Identifiable, Sendable {
    case direct, upload, inspection, build, source, sdk, signing, strip, device, integrity, crash, javascript
    var id: String { rawValue }
    var labelKey: String { "env.group." + rawValue }

    var tools: [EnvironmentTool] {
        switch self {
        case .direct: [.ditto, .unzip]
        case .upload: [.xcrun, .altool]
        case .inspection: [.ditto, .unzip, .lipo, .codesign]
        case .build: [.xcodebuild, .iosSDK, .dsymutil]
        case .source: [.xcrun, .clang, .swiftc, .iosSDK]
        case .sdk: [.xcrun, .xcodebuild, .iosSDK, .clang, .libtool]
        case .signing: [.codesign, .security, .ditto]
        case .strip: [.strip]
        case .device: [.xcrun, .devicectl]
        case .integrity: [.xcrun, .actool, .assetutil, .ibtool, .codesign]
        case .crash: [.atos, .xcrun, .swiftDemangle]
        case .javascript: [.node, .jsCLI]
        }
    }
}

struct EnvironmentReport: Equatable, Sendable {
    var available = Set<EnvironmentTool>()
    var developerDirectory: String?
    var xcodeVersion: String?
    var setupRequired = false
    var failedProbe = false
    var repairDirectory: String?
    var scriptComponent: ScriptComponent.Location?
    var commandLineToolsInstalled = false

    var offersCommandLineTools: Bool {
        !commandLineToolsInstalled && xcodeVersion == nil && repairDirectory == nil && !isCLT
            && !available.isSuperset(of: EnvironmentTool.standalone)
    }

    var isCLT: Bool { developerDirectory?.hasSuffix("/CommandLineTools") == true }
    var xcodeApp: URL? {
        guard let directory = developerDirectory, xcodeVersion != nil else { return nil }
        return URL(fileURLWithPath: directory).deletingLastPathComponent().deletingLastPathComponent()
    }

    func tools(for feature: EnvironmentFeature) -> [EnvironmentTool] {
        // Either unpacker is sufficient. npm is used for installation only.
        if feature == .inspection || feature == .direct {
            return feature.tools.filter {
                if $0 == .lipo { return available.contains($0) }
                return !canInspect || ($0 != .ditto && $0 != .unzip) || available.contains($0)
            }
        }
        if feature == .javascript && scriptComponent != nil { return [] }
        if feature == .javascript && !available.contains(.jsCLI) { return [.node, .npm, .jsCLI] }
        return feature.tools
    }

    func missing(_ feature: EnvironmentFeature) -> [EnvironmentTool] {
        tools(for: feature).filter { !available.contains($0) }
    }

    var featureOrder: [EnvironmentFeature] {
        let features = EnvironmentFeature.allCases
        return features.filter { !missing($0).isEmpty } + features.filter { missing($0).isEmpty }
    }

    var canInspect: Bool { available.contains(.ditto) || available.contains(.unzip) }
    var canUseAltool: Bool { !setupRequired && missing(.upload).isEmpty }
    var canUpload: Bool { canUseAltool && canInspect }
    var canBuild: Bool { !setupRequired && available.isSuperset(of: [.xcodebuild, .iosSDK]) }
    var needsXcode: Bool {
        setupRequired || EnvironmentTool.allCases.contains {
            !EnvironmentTool.system.contains($0) && !EnvironmentTool.scripts.contains($0) && !available.contains($0)
        }
    }

    var uploadIssueKey: String? {
        if !available.contains(.xcrun) { return "env.noXcrun" }
        if setupRequired { return "env.setup" }
        if !available.contains(.altool) {
            if failedProbe { return "env.checkFailed" }
            if isCLT { return "env.clt" }
            return xcodeVersion == nil ? "env.noXcode" : "env.noAltool"
        }
        if !canInspect { return "env.noUnpack" }
        return nil
    }
}

enum EnvironmentProbe {
    /// No IPA, credentials, device, keychain or network access is needed for discovery.
    static func scan(directory override: String?) async -> EnvironmentReport {
        let fm = FileManager.default
        var report = EnvironmentReport()
        report.scriptComponent = ScriptComponent.location
        report.commandLineToolsInstalled = fm.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/clang")
        for tool in EnvironmentTool.system where fm.isExecutableFile(atPath: "/usr/bin/" + tool.rawValue) {
            report.available.insert(tool)
        }
        for tool in EnvironmentTool.scripts {
            let name = tool == .node ? "node" : tool.rawValue
            if DeveloperToolchain.scriptExecutable(name) != nil { report.available.insert(tool) }
        }

        let selected = await ProcessRunner.probe("/usr/bin/xcode-select", ["-p"], directory: nil)
        let system = selected?.status == 0 ? selected?.text : nil
        let directory = override ?? system
        report.developerDirectory = directory
        // Do not invoke developer-tool stubs on a fresh Mac. macOS may otherwise
        // prompt for the standalone Command Line Tools that don't include altool.
        if let directory, directory.hasPrefix("/"), fm.fileExists(atPath: directory) {
            if report.isCLT {
                for tool in EnvironmentTool.standalone where fm.isExecutableFile(atPath: directory + "/usr/bin/" + tool.rawValue)
                    && (!EnvironmentTool.shims.contains(tool) || fm.isExecutableFile(atPath: "/usr/bin/" + tool.rawValue)) {
                    report.available.insert(tool)
                }
            } else if let version = xcodeVersion(at: directory) {
                report.xcodeVersion = version
                if report.available.contains(.xcrun) {
                    await inspectXcode(at: directory, report: &report)
                }
            }
        }
        if report.needsXcode, report.available.contains(.xcrun) {
            report.repairDirectory = alternateXcode(excluding: directory, system: system)
        }
        return report
    }

    private static func inspectXcode(at directory: String, report: inout EnvironmentReport) async {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: directory + "/usr/bin/xcodebuild"),
           fm.isExecutableFile(atPath: "/usr/bin/xcodebuild") {
            let result = await ProcessRunner.probe("/usr/bin/xcodebuild", ["-checkFirstLaunchStatus"], directory: directory)
            if let result, result.status != 0 {
                report.setupRequired = true
                return
            }
            if result == nil { report.failedProbe = true }
            else { report.available.insert(.xcodebuild) }
        }

        // A system shim such as /usr/bin/lipo alone doesn't prove that the
        // selected Xcode provides the tool. Check what xcrun actually resolves.
        let lookup = EnvironmentTool.allCases.filter {
            !EnvironmentTool.system.contains($0) && !EnvironmentTool.scripts.contains($0) && $0 != .xcodebuild
        }
        await withTaskGroup(of: (EnvironmentTool, Bool, Bool).self) { group in
            for tool in lookup {
                group.addTask {
                    let fm = FileManager.default
                    let args = tool == .iosSDK ? ["--sdk", "iphoneos", "--show-sdk-path"] : ["--find", tool.rawValue]
                    guard let result = await ProcessRunner.probe("/usr/bin/xcrun", args, directory: directory) else {
                        return (tool, false, true)
                    }
                    guard result.status == 0, result.text.hasPrefix("/") else { return (tool, false, false) }
                    if tool == .iosSDK {
                        var isDirectory: ObjCBool = false
                        let exists = fm.fileExists(atPath: result.text, isDirectory: &isDirectory)
                        return (tool, exists && isDirectory.boolValue, false)
                    }
                    if EnvironmentTool.shims.contains(tool), !fm.isExecutableFile(atPath: "/usr/bin/" + tool.rawValue) {
                        return (tool, false, false)
                    }
                    if tool == .altool {
                        let contents = URL(fileURLWithPath: directory).resolvingSymlinksInPath().deletingLastPathComponent()
                        let resolved = URL(fileURLWithPath: result.text).resolvingSymlinksInPath()
                        guard resolved.path.hasPrefix(contents.path + "/") else { return (tool, false, false) }
                    }
                    return (tool, fm.isExecutableFile(atPath: result.text), false)
                }
            }
            for await (tool, available, failed) in group {
                if available { report.available.insert(tool) }
                if failed && tool == .altool { report.failedProbe = true }
            }
        }
    }

    static func xcodeVersion(at directory: String) -> String? {
        guard directory.hasSuffix(".app/Contents/Developer") else { return nil }
        let plist = URL(fileURLWithPath: directory).deletingLastPathComponent().appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "com.apple.dt.Xcode" else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }

    /// Only suggest an installation here. Never run a newly discovered app
    /// until the user chooses repair and we verify the app's signature.
    private static func alternateXcode(excluding current: String?, system: String?) -> String? {
        let registered = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "com.apple.dt.Xcode")
        let standard = URL(fileURLWithPath: "/Applications/Xcode.app")
        let candidates = [system].compactMap { $0 } + ([standard] + registered).map {
            $0.appendingPathComponent("Contents/Developer").resolvingSymlinksInPath().path
        }
        return candidates.first { path in
            path != current && xcodeVersion(at: path) != nil
                && FileManager.default.isExecutableFile(atPath: path + "/usr/bin/altool")
                && FileManager.default.isExecutableFile(atPath: path + "/usr/bin/xcodebuild")
        }
    }

    static func isAppleXcode(directory: String) -> Bool {
        guard xcodeVersion(at: directory) != nil else { return false }
        let url = URL(fileURLWithPath: directory).deletingLastPathComponent().deletingLastPathComponent()
        var code: SecStaticCode?
        var requirement: SecRequirement?
        // Direct Apple software signatures use "anchor apple". The other two
        // branches match Xcode's Mac App Store and Developer ID requirements.
        // Keep the signed identifier mandatory for every distribution channel.
        let rule = #"""
            identifier "com.apple.dt.Xcode" and (
                anchor apple or
                (anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists) or
                (anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists
                    and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
                    and certificate leaf[subject.OU] = "59GAB85EFG")
            )
            """#
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return false
        }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess
    }
}
