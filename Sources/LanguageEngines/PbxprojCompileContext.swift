import Foundation

public struct PbxprojCompileContext: Sendable, Equatable {
    public var projectRoot: URL
    public var xcodeprojURL: URL?
    public var moduleName: String
    public var deploymentTarget: String
    public var bridgingHeader: URL?
    public var prefixHeader: URL?
    public var headerSearchPaths: [String]
    public var frameworkSearchPaths: [String]
    public var swiftCompilerFlags: [String]
    public var clangCompilerFlags: [String]
    public var staticSDKHeaders: Set<String>

    public init(
        projectRoot: URL,
        xcodeprojURL: URL? = nil,
        moduleName: String = "AppModule",
        deploymentTarget: String = "15.0",
        bridgingHeader: URL? = nil,
        prefixHeader: URL? = nil,
        headerSearchPaths: [String] = [],
        frameworkSearchPaths: [String] = [],
        swiftCompilerFlags: [String] = [],
        clangCompilerFlags: [String] = [],
        staticSDKHeaders: Set<String> = []
    ) {
        self.projectRoot = projectRoot
        self.xcodeprojURL = xcodeprojURL
        self.moduleName = moduleName
        self.deploymentTarget = deploymentTarget
        self.bridgingHeader = bridgingHeader
        self.prefixHeader = prefixHeader
        self.headerSearchPaths = headerSearchPaths
        self.frameworkSearchPaths = frameworkSearchPaths
        self.swiftCompilerFlags = swiftCompilerFlags
        self.clangCompilerFlags = clangCompilerFlags
        self.staticSDKHeaders = staticSDKHeaders
    }

    public static func discover(in projectRoot: URL) -> PbxprojCompileContext {
        let fm = FileManager.default
        let xcodeproj = findXcodeproj(in: projectRoot)
        var moduleName = xcodeproj?.deletingPathExtension().lastPathComponent ?? projectRoot.lastPathComponent
        var deploymentTarget = "15.0"
        var bridgingHeader: URL?
        var prefixHeader: URL?
        var headerPaths: [String] = []
        var frameworkPaths: [String] = []
        var staticSDKHeaders = Set<String>()

        if let xcodeproj {
            let pbxprojURL = xcodeproj.appendingPathComponent("project.pbxproj")
            if let data = try? Data(contentsOf: pbxprojURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
               let objects = plist["objects"] as? [String: [String: Any]] {
                for (_, obj) in objects {
                    let isa = obj["isa"] as? String
                    if isa == "XCBuildConfiguration", let settings = obj["buildSettings"] as? [String: Any] {
                        if let target = settings["IPHONEOS_DEPLOYMENT_TARGET"] as? String, !target.isEmpty {
                            deploymentTarget = target
                        }
                        if let mod = settings["PRODUCT_MODULE_NAME"] as? String, !mod.isEmpty, !mod.contains("$(") {
                            moduleName = mod
                        } else if let prod = settings["PRODUCT_NAME"] as? String, !prod.isEmpty, !prod.contains("$(") {
                            moduleName = prod
                        }
                        if bridgingHeader == nil, let raw = settings["SWIFT_OBJC_BRIDGING_HEADER"] as? String, !raw.isEmpty {
                            let resolved = resolveXcodeSettingPath(raw, projectRoot: projectRoot)
                            if fm.fileExists(atPath: resolved.path) {
                                bridgingHeader = resolved
                            }
                        }
                        if prefixHeader == nil, let raw = settings["GCC_PREFIX_HEADER"] as? String, !raw.isEmpty {
                            let resolved = resolveXcodeSettingPath(raw, projectRoot: projectRoot)
                            if fm.fileExists(atPath: resolved.path) {
                                prefixHeader = resolved
                            }
                        }
                        headerPaths.append(contentsOf: parseSearchPathSetting(settings["HEADER_SEARCH_PATHS"], projectRoot: projectRoot))
                        frameworkPaths.append(contentsOf: parseSearchPathSetting(settings["FRAMEWORK_SEARCH_PATHS"], projectRoot: projectRoot))
                    } else if isa == "PBXFileReference", let path = obj["path"] as? String {
                        if path.hasSuffix(".a") || path.hasSuffix(".framework") || path.hasSuffix(".xcframework") {
                            let base = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                            staticSDKHeaders.insert(base)
                        }
                    }
                }
            }
        }

        // Also scan filesystem for bridging headers or vendored frameworks/libraries
        let allFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot)
        for file in allFiles {
            let name = file.lastPathComponent
            if bridgingHeader == nil && name.hasSuffix("-Bridging-Header.h") {
                bridgingHeader = file
            }
            if prefixHeader == nil && name.hasSuffix(".pch") {
                prefixHeader = file
            }
        }

        // Add project root & subdirectories containing headers as fallback -I paths
        var uniqueHeaderPaths = OrderedUniqueStrings()
        uniqueHeaderPaths.append(projectRoot.path)
        for p in headerPaths {
            uniqueHeaderPaths.append(p)
        }
        for file in allFiles where file.pathExtension.lowercased() == "h" || file.pathExtension.lowercased() == "hpp" {
            uniqueHeaderPaths.append(file.deletingLastPathComponent().path)
        }

        var uniqueFrameworkPaths = OrderedUniqueStrings()
        for p in frameworkPaths {
            uniqueFrameworkPaths.append(p)
        }

        // Discover vendored .framework / .xcframework directories
        if let enumerator = fm.enumerator(at: projectRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            while let item = enumerator.nextObject() as? URL {
                let name = item.lastPathComponent
                if name.hasSuffix(".framework") || name.hasSuffix(".xcframework") {
                    uniqueFrameworkPaths.append(item.deletingLastPathComponent().path)
                    let base = item.deletingPathExtension().lastPathComponent
                    staticSDKHeaders.insert(base)
                    enumerator.skipDescendants()
                }
            }
        }

        let cleanModuleName = moduleName.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return PbxprojCompileContext(
            projectRoot: projectRoot,
            xcodeprojURL: xcodeproj,
            moduleName: cleanModuleName.isEmpty ? "AppModule" : cleanModuleName,
            deploymentTarget: deploymentTarget,
            bridgingHeader: bridgingHeader,
            prefixHeader: prefixHeader,
            headerSearchPaths: uniqueHeaderPaths.values,
            frameworkSearchPaths: uniqueFrameworkPaths.values,
            swiftCompilerFlags: [],
            clangCompilerFlags: [],
            staticSDKHeaders: staticSDKHeaders
        )
    }

    private static func findXcodeproj(in root: URL) -> URL? {
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            if let direct = children.first(where: { $0.pathExtension == "xcodeproj" }) {
                return direct
            }
            // Check 1 level deep (e.g. ios/Runner.xcodeproj)
            for child in children {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                    if let grandChildren = try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
                       let nested = grandChildren.first(where: { $0.pathExtension == "xcodeproj" }) {
                        return nested
                    }
                }
            }
        }
        return nil
    }

    private static func resolveXcodeSettingPath(_ raw: String, projectRoot: URL) -> URL {
        let expanded = raw
            .replacingOccurrences(of: "$(SRCROOT)", with: projectRoot.path)
            .replacingOccurrences(of: "${SRCROOT}", with: projectRoot.path)
            .replacingOccurrences(of: "$(PROJECT_DIR)", with: projectRoot.path)
            .replacingOccurrences(of: "${PROJECT_DIR}", with: projectRoot.path)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        return projectRoot.appendingPathComponent(expanded).standardizedFileURL
    }

    private static func parseSearchPathSetting(_ value: Any?, projectRoot: URL) -> [String] {
        var rawItems: [String] = []
        if let str = value as? String {
            rawItems.append(str)
        } else if let arr = value as? [String] {
            rawItems.append(contentsOf: arr)
        }
        return rawItems.compactMap { item in
            let trimmed = item.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            guard !trimmed.isEmpty,
                  trimmed != "$(inherited)",
                  trimmed != "${inherited}",
                  !trimmed.contains("$("),
                  !trimmed.contains("${") else {
                // Expand SRCROOT / PROJECT_DIR before rejecting unresolved variables
                let resolved = resolveXcodeSettingPath(trimmed, projectRoot: projectRoot)
                if !resolved.path.contains("$(") && !resolved.path.contains("${") && FileManager.default.fileExists(atPath: resolved.path) {
                    return resolved.path
                }
                return nil
            }
            let resolved = resolveXcodeSettingPath(trimmed, projectRoot: projectRoot)
            return FileManager.default.fileExists(atPath: resolved.path) ? resolved.path : nil
        }
    }
}

private struct OrderedUniqueStrings {
    private var seen = Set<String>()
    private(set) var values: [String] = []

    mutating func append(_ value: String) {
        let normalized = URL(fileURLWithPath: value).standardizedFileURL.path
        if seen.insert(normalized).inserted {
            values.append(normalized)
        }
    }
}
