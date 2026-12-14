import Foundation
import ProfileStore
import WorkbenchModels

public struct PbxprojBuildInfo: Codable, Sendable, Equatable, Hashable {
    public var projectName: String
    public var bridgingHeaders: [String]
    public var swiftObjcBridgingHeader: String?
    public var clangEnableObjcWeak: Bool
    public var generateInfoPlistFile: Bool
    public var infoPlistFiles: [String]
    public var gccPrefixHeaders: [String]
    public var headerSearchPaths: [String]
    public var frameworkSearchPaths: [String]
    public var sourceFileRelativePaths: [String]
    public var resourceFileRelativePaths: [String]
    public var allFileRelativePaths: [String]
    public var targetNames: [String]
    public var schemes: [String]

    public init(
        projectName: String,
        bridgingHeaders: [String] = [],
        swiftObjcBridgingHeader: String? = nil,
        clangEnableObjcWeak: Bool = true,
        generateInfoPlistFile: Bool = false,
        infoPlistFiles: [String] = [],
        gccPrefixHeaders: [String] = [],
        headerSearchPaths: [String] = [],
        frameworkSearchPaths: [String] = [],
        sourceFileRelativePaths: [String] = [],
        resourceFileRelativePaths: [String] = [],
        allFileRelativePaths: [String] = [],
        targetNames: [String] = [],
        schemes: [String] = []
    ) {
        self.projectName = projectName
        self.bridgingHeaders = bridgingHeaders
        self.swiftObjcBridgingHeader = swiftObjcBridgingHeader
        self.clangEnableObjcWeak = clangEnableObjcWeak
        self.generateInfoPlistFile = generateInfoPlistFile
        self.infoPlistFiles = infoPlistFiles
        self.gccPrefixHeaders = gccPrefixHeaders
        self.headerSearchPaths = headerSearchPaths
        self.frameworkSearchPaths = frameworkSearchPaths
        self.sourceFileRelativePaths = sourceFileRelativePaths
        self.resourceFileRelativePaths = resourceFileRelativePaths
        self.allFileRelativePaths = allFileRelativePaths
        self.targetNames = targetNames
        self.schemes = schemes
    }
}

public struct PbxprojSynchronizer: Sendable {
    public init() {}

    // MARK: - Path & Plist Helpers

    public static func resolvePbxprojURL(_ url: URL) throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw WorkbenchError.fileNotFound(url.path)
        }
        if isDir.boolValue {
            if url.pathExtension == "xcodeproj" {
                let pbx = url.appendingPathComponent("project.pbxproj", isDirectory: false)
                guard fm.fileExists(atPath: pbx.path) else {
                    throw WorkbenchError.fileNotFound(pbx.path)
                }
                return pbx
            }
            // Search direct children for *.xcodeproj
            let contents = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            if let xcodeproj = contents.first(where: { $0.pathExtension == "xcodeproj" }) {
                let pbx = xcodeproj.appendingPathComponent("project.pbxproj", isDirectory: false)
                if fm.fileExists(atPath: pbx.path) {
                    return pbx
                }
            }
            throw WorkbenchError.fileNotFound("No project.pbxproj found at \(url.path)")
        }
        return url
    }

    private static func xcodeprojURL(for pbxprojURL: URL) -> URL? {
        let parent = pbxprojURL.deletingLastPathComponent()
        return parent.pathExtension == "xcodeproj" ? parent : nil
    }

    private static func loadPlist(from pbxprojURL: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: pbxprojURL)
        let raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = raw as? [String: Any] else {
            throw WorkbenchError.unsupportedFormat("Invalid pbxproj root structure at \(pbxprojURL.path)")
        }
        return dict
    }

    private static func writePlist(_ dict: [String: Any], to pbxprojURL: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: pbxprojURL, options: [.atomic])
    }

    // MARK: - Extract Build Info

    public static func extractBuildInfo(from projectOrPbxprojURL: URL) throws -> PbxprojBuildInfo {
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        let plist = try loadPlist(from: pbxprojURL)
        guard let objects = plist["objects"] as? [String: [String: Any]],
              let rootObjectID = plist["rootObject"] as? String,
              let rootProject = objects[rootObjectID] else {
            throw WorkbenchError.unsupportedFormat("Malformed objects/rootObject in \(pbxprojURL.path)")
        }

        let xcodeproj = xcodeprojURL(for: pbxprojURL)
        let projectName = xcodeproj?.deletingPathExtension().lastPathComponent ?? pbxprojURL.deletingLastPathComponent().lastPathComponent

        var filePathMap: [String: String] = [:]
        var fileGroupPrefixMap: [String: String] = [:]
        if let mainGroupID = rootProject["mainGroup"] as? String {
            collectFilePaths(
                groupID: mainGroupID,
                currentPrefix: "",
                objects: objects,
                result: &filePathMap,
                groupPrefixes: &fileGroupPrefixMap
            )
        }
        // Include any PBXFileReference not reached from mainGroup
        for (objID, obj) in objects where (obj["isa"] as? String) == "PBXFileReference" {
            if filePathMap[objID] == nil, let path = obj["path"] as? String {
                let sourceTree = obj["sourceTree"] as? String ?? "<group>"
                if sourceTree == "<group>" || sourceTree == "SOURCE_ROOT" {
                    filePathMap[objID] = path
                }
            }
        }

        var targetNames: [String] = []
        var sourcePaths: [String] = []
        var resourcePaths: [String] = []
        var seenSources = Set<String>()
        var seenResources = Set<String>()

        var targetConfigLists: [String] = []
        if let targetIDs = rootProject["targets"] as? [String] {
            for targetID in targetIDs {
                guard let target = objects[targetID] else { continue }
                if let name = target["name"] as? String {
                    targetNames.append(name)
                }
                if let cfgListID = target["buildConfigurationList"] as? String {
                    targetConfigLists.append(cfgListID)
                }
                if let phaseIDs = target["buildPhases"] as? [String] {
                    for phaseID in phaseIDs {
                        guard let phase = objects[phaseID],
                              let isa = phase["isa"] as? String,
                              let buildFileIDs = phase["files"] as? [String] else { continue }
                        if isa == "PBXSourcesBuildPhase" {
                            for bfID in buildFileIDs {
                                if let bf = objects[bfID],
                                   let fileRefID = bf["fileRef"] as? String,
                                   let path = filePathMap[fileRefID],
                                   seenSources.insert(path).inserted {
                                    sourcePaths.append(path)
                                }
                            }
                        } else if isa == "PBXResourcesBuildPhase" {
                            for bfID in buildFileIDs {
                                if let bf = objects[bfID],
                                   let fileRefID = bf["fileRef"] as? String,
                                   let path = filePathMap[fileRefID],
                                   seenResources.insert(path).inserted {
                                    resourcePaths.append(path)
                                }
                            }
                        }
                    }
                }
            }
        }

        var projectConfigLists: [String] = []
        if let rootCfgListID = rootProject["buildConfigurationList"] as? String {
            projectConfigLists.append(rootCfgListID)
        }

        var bridgingHeaders: [String] = []
        var infoPlistFiles: [String] = []
        var gccPrefixHeaders: [String] = []
        var headerSearchPaths: [String] = []
        var frameworkSearchPaths: [String] = []
        var generateInfoPlist = false

        var projectObjcWeak: Bool?
        var targetObjcWeakValues: [Bool] = []

        func readBuildSettings(from configListIDs: [String], isTarget: Bool) {
            for listID in configListIDs {
                guard let listObj = objects[listID],
                      let cfgIDs = listObj["buildConfigurations"] as? [String] else { continue }
                for cfgID in cfgIDs {
                    guard let cfg = objects[cfgID],
                          let settings = cfg["buildSettings"] as? [String: Any] else { continue }

                    if let bh = settings["SWIFT_OBJC_BRIDGING_HEADER"] as? String, !bh.isEmpty, !bridgingHeaders.contains(bh) {
                        bridgingHeaders.append(bh)
                    }
                    if let ip = settings["INFOPLIST_FILE"] as? String, !ip.isEmpty, !infoPlistFiles.contains(ip) {
                        infoPlistFiles.append(ip)
                    }
                    if let gen = settings["GENERATE_INFOPLIST_FILE"] as? String, gen.uppercased() == "YES" {
                        generateInfoPlist = true
                    }
                    if let pch = settings["GCC_PREFIX_HEADER"] as? String, !pch.isEmpty, !gccPrefixHeaders.contains(pch) {
                        gccPrefixHeaders.append(pch)
                    }
                    for hsp in stringList(from: settings["HEADER_SEARCH_PATHS"]) where !headerSearchPaths.contains(hsp) {
                        headerSearchPaths.append(hsp)
                    }
                    for fsp in stringList(from: settings["FRAMEWORK_SEARCH_PATHS"]) where !frameworkSearchPaths.contains(fsp) {
                        frameworkSearchPaths.append(fsp)
                    }
                    if let weakStr = settings["CLANG_ENABLE_OBJC_WEAK"] as? String {
                        let weakBool = weakStr.uppercased() == "YES"
                        if isTarget {
                            targetObjcWeakValues.append(weakBool)
                        } else {
                            if projectObjcWeak == nil {
                                projectObjcWeak = weakBool
                            } else if !weakBool {
                                projectObjcWeak = false
                            }
                        }
                    }
                }
            }
        }

        readBuildSettings(from: projectConfigLists, isTarget: false)
        readBuildSettings(from: targetConfigLists, isTarget: true)

        let clangEnableObjcWeak: Bool
        if !targetObjcWeakValues.isEmpty {
            // Conservative: if any target configuration explicitly sets NO, report false so callers avoid __weak.
            clangEnableObjcWeak = !targetObjcWeakValues.contains(false)
        } else if let projectObjcWeak {
            clangEnableObjcWeak = projectObjcWeak
        } else {
            clangEnableObjcWeak = true
        }

        var schemes: [String] = []
        if let xcodeproj {
            schemes = discoverSchemes(in: xcodeproj)
        }

        let allFiles = Array(Set(filePathMap.values)).sorted()

        return PbxprojBuildInfo(
            projectName: projectName,
            bridgingHeaders: bridgingHeaders,
            swiftObjcBridgingHeader: bridgingHeaders.first,
            clangEnableObjcWeak: clangEnableObjcWeak,
            generateInfoPlistFile: generateInfoPlist,
            infoPlistFiles: infoPlistFiles,
            gccPrefixHeaders: gccPrefixHeaders,
            headerSearchPaths: headerSearchPaths,
            frameworkSearchPaths: frameworkSearchPaths,
            sourceFileRelativePaths: sourcePaths,
            resourceFileRelativePaths: resourcePaths,
            allFileRelativePaths: allFiles,
            targetNames: targetNames,
            schemes: schemes
        )
    }

    private static func collectFilePaths(
        groupID: String,
        currentPrefix: String,
        objects: [String: [String: Any]],
        result: inout [String: String]
    ) {
        var ignoredPrefixes: [String: String] = [:]
        collectFilePaths(
            groupID: groupID,
            currentPrefix: currentPrefix,
            objects: objects,
            result: &result,
            groupPrefixes: &ignoredPrefixes
        )
    }

    private static func collectFilePaths(
        groupID: String,
        currentPrefix: String,
        objects: [String: [String: Any]],
        result: inout [String: String],
        groupPrefixes: inout [String: String]
    ) {
        guard let obj = objects[groupID], let isa = obj["isa"] as? String else { return }
        let sourceTree = obj["sourceTree"] as? String ?? "<group>"
        let itemPath = obj["path"] as? String

        let effectivePath: String
        if let itemPath, !itemPath.isEmpty {
            if sourceTree == "SOURCE_ROOT" || sourceTree == "<absolute>" {
                effectivePath = itemPath
            } else if sourceTree == "<group>" {
                effectivePath = currentPrefix.isEmpty ? itemPath : "\(currentPrefix)/\(itemPath)"
            } else {
                effectivePath = itemPath
            }
        } else {
            effectivePath = currentPrefix
        }

        if isa == "PBXFileReference" {
            if sourceTree == "<group>" || sourceTree == "SOURCE_ROOT" {
                if !effectivePath.isEmpty {
                    result[groupID] = effectivePath
                    groupPrefixes[groupID] = (sourceTree == "<group>") ? currentPrefix : ""
                }
            }
            return
        }

        if let children = obj["children"] as? [String] {
            for childID in children {
                collectFilePaths(
                    groupID: childID,
                    currentPrefix: effectivePath,
                    objects: objects,
                    result: &result,
                    groupPrefixes: &groupPrefixes
                )
            }
        }
    }

    private static func stringList(from value: Any?) -> [String] {
        if let str = value as? String {
            return str.isEmpty ? [] : [str]
        }
        if let arr = value as? [String] {
            return arr.filter { !$0.isEmpty }
        }
        return []
    }

    private static func discoverSchemes(in xcodeprojURL: URL) -> [String] {
        let fm = FileManager.default
        var found: [String] = []
        let sharedDir = xcodeprojURL.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        if let items = try? fm.contentsOfDirectory(at: sharedDir, includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "xcscheme" {
                let name = item.deletingPathExtension().lastPathComponent
                if !found.contains(name) { found.append(name) }
            }
        }
        let userDataDir = xcodeprojURL.appendingPathComponent("xcuserdata", isDirectory: true)
        if let users = try? fm.contentsOfDirectory(at: userDataDir, includingPropertiesForKeys: nil) {
            for userDir in users {
                let schemesDir = userDir.appendingPathComponent("xcschemes", isDirectory: true)
                if let items = try? fm.contentsOfDirectory(at: schemesDir, includingPropertiesForKeys: nil) {
                    for item in items where item.pathExtension == "xcscheme" {
                        let name = item.deletingPathExtension().lastPathComponent
                        if !found.contains(name) { found.append(name) }
                    }
                }
            }
        }
        return found.sorted()
    }

    // MARK: - Deterministic UUID Regeneration

    @discardableResult
    public static func regenerateUUIDs(in projectOrPbxprojURL: URL, seed: String) throws -> [String: String] {
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        var plist = try loadPlist(from: pbxprojURL)
        guard let objects = plist["objects"] as? [String: Any] else {
            throw WorkbenchError.unsupportedFormat("Missing objects dictionary in \(pbxprojURL.path)")
        }

        var prng = SeededPRNG(seed: "\(seed)::pbxproj-uuid")
        let sortedOldIDs = objects.keys.filter { is24HexUUID($0) }.sorted()

        var uuidMap: [String: String] = [:]
        var usedNewIDs = Set<String>()
        for oldID in sortedOldIDs {
            var candidate: String
            repeat {
                candidate = generate24HexUUID(prng: &prng)
            } while !usedNewIDs.insert(candidate).inserted || objects[candidate] != nil
            uuidMap[oldID] = candidate
        }

        var newObjects: [String: Any] = [:]
        newObjects.reserveCapacity(objects.count)
        for (key, value) in objects {
            let newKey = uuidMap[key] ?? key
            newObjects[newKey] = replaceUUIDsRecursively(in: value, uuidMap: uuidMap)
        }
        plist["objects"] = newObjects
        if let rootObj = plist["rootObject"] as? String, let mapped = uuidMap[rootObj] {
            plist["rootObject"] = mapped
        }

        try writePlist(plist, to: pbxprojURL)

        // Synchronize BlueprintIdentifier references inside .xcscheme XML files.
        if let xcodeproj = xcodeprojURL(for: pbxprojURL) {
            try updateSchemes(in: xcodeproj, uuidMap: uuidMap, targetRenames: [:])
        }

        return uuidMap
    }

    private static func replaceUUIDsRecursively(in value: Any, uuidMap: [String: String]) -> Any {
        if let str = value as? String {
            return uuidMap[str] ?? str
        }
        if let arr = value as? [Any] {
            return arr.map { replaceUUIDsRecursively(in: $0, uuidMap: uuidMap) }
        }
        if let dict = value as? [String: Any] {
            var updated: [String: Any] = [:]
            updated.reserveCapacity(dict.count)
            for (k, v) in dict {
                let mappedKey = uuidMap[k] ?? k
                updated[mappedKey] = replaceUUIDsRecursively(in: v, uuidMap: uuidMap)
            }
            return updated
        }
        return value
    }

    public static func is24HexUUID(_ value: String) -> Bool {
        guard value.count == 24 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) ||
            (scalar.value >= 65 && scalar.value <= 70) ||
            (scalar.value >= 97 && scalar.value <= 102)
        }
    }

    private static func generate24HexUUID(prng: inout SeededPRNG) -> String {
        let w0 = prng.next()
        let w1 = prng.next()
        return String(format: "%016llX%08X", w0, UInt32(truncatingIfNeeded: w1))
    }

    private static func generateUniqueUUID(existing: Set<String>, prng: inout SeededPRNG) -> String {
        var candidate: String
        repeat {
            candidate = generate24HexUUID(prng: &prng)
        } while existing.contains(candidate)
        return candidate
    }

    // MARK: - File Reference Renaming

    @discardableResult
    public static func renameFileReferences(
        in projectOrPbxprojURL: URL,
        renames: [String: String]
    ) throws -> Int {
        guard !renames.isEmpty else { return 0 }
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        var plist = try loadPlist(from: pbxprojURL)
        guard var objects = plist["objects"] as? [String: [String: Any]],
              let rootObjectID = plist["rootObject"] as? String,
              let rootProject = objects[rootObjectID] else {
            throw WorkbenchError.unsupportedFormat("Malformed objects in \(pbxprojURL.path)")
        }

        var filePathMap: [String: String] = [:]
        var fileGroupPrefixMap: [String: String] = [:]
        if let mainGroupID = rootProject["mainGroup"] as? String {
            collectFilePaths(
                groupID: mainGroupID,
                currentPrefix: "",
                objects: objects,
                result: &filePathMap,
                groupPrefixes: &fileGroupPrefixMap
            )
        }

        var updatedCount = 0
        for (objID, var obj) in objects {
            let isa = obj["isa"] as? String
            if isa == "PBXFileReference" {
                let currentPath = obj["path"] as? String
                let currentName = obj["name"] as? String
                let resolvedRel = filePathMap[objID]
                let groupPrefix = fileGroupPrefixMap[objID] ?? ""

                var matchedReplacement: String?
                if let resolvedRel, let rep = renames[resolvedRel] {
                    matchedReplacement = rep
                } else if let currentPath, let rep = renames[currentPath] {
                    matchedReplacement = rep
                } else if let currentName, let rep = renames[currentName] {
                    matchedReplacement = rep
                } else if let currentPath {
                    let baseName = (currentPath as NSString).lastPathComponent
                    if let rep = renames[baseName] {
                        let parent = (currentPath as NSString).deletingLastPathComponent
                        if parent.isEmpty || parent == "." {
                            matchedReplacement = rep
                        } else {
                            let newBase = (rep as NSString).lastPathComponent
                            matchedReplacement = "\(parent)/\(newBase)"
                        }
                    }
                }

                if let replacement = matchedReplacement {
                    // When the file reference sits inside a PBXGroup that already contributes `groupPrefix`,
                    // keep `obj["path"]` relative to that group prefix instead of duplicating it.
                    let relativeToGroup: String
                    if !groupPrefix.isEmpty {
                        let prefixWithSlash = "\(groupPrefix)/"
                        if replacement.hasPrefix(prefixWithSlash) {
                            relativeToGroup = String(replacement.dropFirst(prefixWithSlash.count))
                        } else {
                            relativeToGroup = replacement
                        }
                    } else {
                        relativeToGroup = replacement
                    }

                    if let oldPath = currentPath {
                        let oldDir = (oldPath as NSString).deletingLastPathComponent
                        let newDir = (relativeToGroup as NSString).deletingLastPathComponent
                        let newBase = (relativeToGroup as NSString).lastPathComponent
                        if relativeToGroup.contains("/") {
                            if !groupPrefix.isEmpty && newDir == oldDir {
                                obj["path"] = oldDir.isEmpty || oldDir == "." ? newBase : "\(oldDir)/\(newBase)"
                            } else {
                                obj["path"] = relativeToGroup
                            }
                        } else if oldDir.isEmpty || oldDir == "." {
                            obj["path"] = relativeToGroup
                        } else {
                            obj["path"] = "\(oldDir)/\(newBase)"
                        }
                    } else {
                        obj["path"] = relativeToGroup
                    }
                    if currentName != nil {
                        obj["name"] = (relativeToGroup as NSString).lastPathComponent
                    }
                    objects[objID] = obj
                    updatedCount += 1
                }
            } else if isa == "XCBuildConfiguration", var settings = obj["buildSettings"] as? [String: Any] {
                var settingsChanged = false
                for key in ["SWIFT_OBJC_BRIDGING_HEADER", "INFOPLIST_FILE", "GCC_PREFIX_HEADER"] {
                    if let val = settings[key] as? String {
                        if let rep = renames[val] {
                            settings[key] = rep
                            settingsChanged = true
                        } else {
                            let base = (val as NSString).lastPathComponent
                            if let rep = renames[base] {
                                let dir = (val as NSString).deletingLastPathComponent
                                let newBase = (rep as NSString).lastPathComponent
                                settings[key] = (dir.isEmpty || dir == ".") ? newBase : "\(dir)/\(newBase)"
                                settingsChanged = true
                            }
                        }
                    }
                }
                if settingsChanged {
                    obj["buildSettings"] = settings
                    objects[objID] = obj
                }
            }
        }

        plist["objects"] = objects
        try writePlist(plist, to: pbxprojURL)
        return updatedCount
    }

    // MARK: - Add Source / Resource / Framework / XCConfig

    @discardableResult
    public static func addSourceFiles(
        _ relativePaths: [String],
        to projectOrPbxprojURL: URL,
        targetName: String? = nil,
        seed: String = "add-sources"
    ) throws -> [String] {
        try addFiles(relativePaths, kind: .source, to: projectOrPbxprojURL, targetName: targetName, seed: seed)
    }

    @discardableResult
    public static func addResourceFiles(
        _ relativePaths: [String],
        to projectOrPbxprojURL: URL,
        targetName: String? = nil,
        seed: String = "add-resources"
    ) throws -> [String] {
        try addFiles(relativePaths, kind: .resource, to: projectOrPbxprojURL, targetName: targetName, seed: seed)
    }

    private enum AddFileKind {
        case source
        case resource
    }

    private static func addFiles(
        _ relativePaths: [String],
        kind: AddFileKind,
        to projectOrPbxprojURL: URL,
        targetName: String?,
        seed: String
    ) throws -> [String] {
        guard !relativePaths.isEmpty else { return [] }
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        var plist = try loadPlist(from: pbxprojURL)
        guard var objects = plist["objects"] as? [String: [String: Any]],
              let rootObjectID = plist["rootObject"] as? String,
              let rootProject = objects[rootObjectID],
              let mainGroupID = rootProject["mainGroup"] as? String else {
            throw WorkbenchError.unsupportedFormat("Malformed objects/mainGroup in \(pbxprojURL.path)")
        }

        var existingPaths: [String: String] = [:]
        collectFilePaths(groupID: mainGroupID, currentPrefix: "", objects: objects, result: &existingPaths)
        let pathToFileRefID = Dictionary(uniqueKeysWithValues: existingPaths.map { ($0.value, $0.key) })

        let targetIDs = resolveTargetIDs(rootProject: rootProject, objects: objects, targetName: targetName)
        guard !targetIDs.isEmpty else {
            throw WorkbenchError.unsupportedFormat("No matching target found in \(pbxprojURL.path)")
        }

        var prng = SeededPRNG(seed: seed)
        var usedIDs = Set(objects.keys)
        var addedFileRefIDs: [String] = []

        for relPath in relativePaths {
            let normalized = relPath.replacingOccurrences(of: "\\", with: "/")
            let fileRefID: String
            if let existingID = pathToFileRefID[normalized] {
                fileRefID = existingID
            } else {
                fileRefID = generateUniqueUUID(existing: usedIDs, prng: &prng)
                usedIDs.insert(fileRefID)

                let (parentGroupID, localPath) = resolveInsertGroupAndLocalPath(
                    for: normalized,
                    mainGroupID: mainGroupID,
                    objects: objects
                )
                var fileRef: [String: Any] = [
                    "isa": "PBXFileReference",
                    "includeInIndex": "1",
                    "path": localPath,
                    "sourceTree": "<group>"
                ]
                if let fileType = inferLastKnownFileType(for: normalized) {
                    fileRef["lastKnownFileType"] = fileType
                }
                objects[fileRefID] = fileRef

                if var group = objects[parentGroupID] {
                    var children = group["children"] as? [String] ?? []
                    if !children.contains(fileRefID) {
                        children.append(fileRefID)
                    }
                    group["children"] = children
                    objects[parentGroupID] = group
                }
            }
            addedFileRefIDs.append(fileRefID)

            let ext = URL(fileURLWithPath: normalized).pathExtension.lowercased()
            let shouldAddBuildFile = (kind == .resource) || !["h", "hh", "hpp", "hxx"].contains(ext)
            guard shouldAddBuildFile else { continue }

            let phaseISA = (kind == .source) ? "PBXSourcesBuildPhase" : "PBXResourcesBuildPhase"
            for targetID in targetIDs {
                let phaseID = ensureBuildPhase(
                    isa: phaseISA,
                    forTargetID: targetID,
                    objects: &objects,
                    usedIDs: &usedIDs,
                    prng: &prng
                )
                guard var phase = objects[phaseID] else { continue }
                var phaseFiles = phase["files"] as? [String] ?? []
                let alreadyInPhase = phaseFiles.contains { bfID in
                    (objects[bfID]?["fileRef"] as? String) == fileRefID
                }
                if !alreadyInPhase {
                    let bfID = generateUniqueUUID(existing: usedIDs, prng: &prng)
                    usedIDs.insert(bfID)
                    objects[bfID] = [
                        "isa": "PBXBuildFile",
                        "fileRef": fileRefID
                    ]
                    phaseFiles.append(bfID)
                    phase["files"] = phaseFiles
                    objects[phaseID] = phase
                }
            }
        }

        plist["objects"] = objects
        try writePlist(plist, to: pbxprojURL)
        return addedFileRefIDs
    }

    public static func addFrameworkXCFramework(
        _ xcframeworkRelativePath: String,
        to projectOrPbxprojURL: URL,
        targetName: String? = nil,
        seed: String = "add-xcframework"
    ) throws {
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        var plist = try loadPlist(from: pbxprojURL)
        guard var objects = plist["objects"] as? [String: [String: Any]],
              let rootObjectID = plist["rootObject"] as? String,
              let rootProject = objects[rootObjectID],
              let mainGroupID = rootProject["mainGroup"] as? String else {
            throw WorkbenchError.unsupportedFormat("Malformed objects/mainGroup in \(pbxprojURL.path)")
        }

        let normalized = xcframeworkRelativePath.replacingOccurrences(of: "\\", with: "/")
        let name = (normalized as NSString).lastPathComponent
        let targetIDs = resolveTargetIDs(rootProject: rootProject, objects: objects, targetName: targetName)
        guard !targetIDs.isEmpty else {
            throw WorkbenchError.unsupportedFormat("No matching target found in \(pbxprojURL.path)")
        }

        var prng = SeededPRNG(seed: seed)
        var usedIDs = Set(objects.keys)

        // Reuse existing PBXFileReference if already registered.
        let fileRefID: String
        if let existing = objects.first(where: {
            ($0.value["isa"] as? String) == "PBXFileReference" &&
            (($0.value["path"] as? String) == normalized || ($0.value["name"] as? String) == name)
        })?.key {
            fileRefID = existing
        } else {
            fileRefID = generateUniqueUUID(existing: usedIDs, prng: &prng)
            usedIDs.insert(fileRefID)
            objects[fileRefID] = [
                "isa": "PBXFileReference",
                "lastKnownFileType": "wrapper.xcframework",
                "name": name,
                "path": normalized,
                "sourceTree": "<group>"
            ]
            // Prefer Frameworks group if it has no conflicting path, else mainGroup.
            let insertGroupID = findGroupNamed("Frameworks", in: mainGroupID, objects: objects) ?? mainGroupID
            if var grp = objects[insertGroupID] {
                var children = grp["children"] as? [String] ?? []
                children.append(fileRefID)
                grp["children"] = children
                objects[insertGroupID] = grp
            }
        }

        let parentDir = (normalized as NSString).deletingLastPathComponent
        let searchEntry: String
        if parentDir.isEmpty || parentDir == "." {
            searchEntry = "$(PROJECT_DIR)"
        } else {
            searchEntry = "$(PROJECT_DIR)/\(parentDir)"
        }

        for targetID in targetIDs {
            let phaseID = ensureBuildPhase(
                isa: "PBXFrameworksBuildPhase",
                forTargetID: targetID,
                objects: &objects,
                usedIDs: &usedIDs,
                prng: &prng
            )
            if var phase = objects[phaseID] {
                var phaseFiles = phase["files"] as? [String] ?? []
                let exists = phaseFiles.contains { (objects[$0]?["fileRef"] as? String) == fileRefID }
                if !exists {
                    let bfID = generateUniqueUUID(existing: usedIDs, prng: &prng)
                    usedIDs.insert(bfID)
                    objects[bfID] = [
                        "isa": "PBXBuildFile",
                        "fileRef": fileRefID
                    ]
                    phaseFiles.append(bfID)
                    phase["files"] = phaseFiles
                    objects[phaseID] = phase
                }
            }

            if let cfgListID = objects[targetID]?["buildConfigurationList"] as? String,
               let cfgIDs = objects[cfgListID]?["buildConfigurations"] as? [String] {
                for cfgID in cfgIDs {
                    guard var cfg = objects[cfgID] else { continue }
                    var settings = cfg["buildSettings"] as? [String: Any] ?? [:]
                    var paths = stringList(from: settings["FRAMEWORK_SEARCH_PATHS"])
                    if paths.isEmpty {
                        paths.append("$(inherited)")
                    }
                    if !paths.contains(searchEntry) {
                        paths.append(searchEntry)
                    }
                    settings["FRAMEWORK_SEARCH_PATHS"] = paths
                    cfg["buildSettings"] = settings
                    objects[cfgID] = cfg
                }
            }
        }

        plist["objects"] = objects
        try writePlist(plist, to: pbxprojURL)
    }

    public static func attachXCConfig(
        _ xcconfigRelativePath: String,
        to projectOrPbxprojURL: URL,
        targetName: String? = nil,
        configurationName: String? = nil,
        seed: String = "add-xcconfig"
    ) throws {
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        var plist = try loadPlist(from: pbxprojURL)
        guard var objects = plist["objects"] as? [String: [String: Any]],
              let rootObjectID = plist["rootObject"] as? String,
              let rootProject = objects[rootObjectID],
              let mainGroupID = rootProject["mainGroup"] as? String else {
            throw WorkbenchError.unsupportedFormat("Malformed objects/mainGroup in \(pbxprojURL.path)")
        }

        let normalized = xcconfigRelativePath.replacingOccurrences(of: "\\", with: "/")
        let name = (normalized as NSString).lastPathComponent
        var prng = SeededPRNG(seed: seed)
        var usedIDs = Set(objects.keys)

        let fileRefID: String
        if let existing = objects.first(where: {
            ($0.value["isa"] as? String) == "PBXFileReference" &&
            ($0.value["path"] as? String) == normalized
        })?.key {
            fileRefID = existing
        } else {
            fileRefID = generateUniqueUUID(existing: usedIDs, prng: &prng)
            usedIDs.insert(fileRefID)
            objects[fileRefID] = [
                "isa": "PBXFileReference",
                "lastKnownFileType": "text.xcconfig",
                "name": name,
                "path": normalized,
                "sourceTree": "<group>"
            ]
            if var grp = objects[mainGroupID] {
                var children = grp["children"] as? [String] ?? []
                children.append(fileRefID)
                grp["children"] = children
                objects[mainGroupID] = grp
            }
        }

        let targetIDs = resolveTargetIDs(rootProject: rootProject, objects: objects, targetName: targetName)
        for targetID in targetIDs {
            guard let cfgListID = objects[targetID]?["buildConfigurationList"] as? String,
                  let cfgIDs = objects[cfgListID]?["buildConfigurations"] as? [String] else { continue }
            for cfgID in cfgIDs {
                guard var cfg = objects[cfgID] else { continue }
                if let configurationName, (cfg["name"] as? String) != configurationName {
                    continue
                }
                cfg["baseConfigurationReference"] = fileRefID
                objects[cfgID] = cfg
            }
        }

        plist["objects"] = objects
        try writePlist(plist, to: pbxprojURL)
    }

    // MARK: - Project / Target / Group Renames

    public static func renameProjectAndTargets(
        in projectOrPbxprojURL: URL,
        projectRename: String? = nil,
        targetRenames: [String: String] = [:],
        groupRenames: [String: String] = [:]
    ) throws {
        let pbxprojURL = try resolvePbxprojURL(projectOrPbxprojURL)
        var plist = try loadPlist(from: pbxprojURL)
        guard var objects = plist["objects"] as? [String: [String: Any]],
              let rootObjectID = plist["rootObject"] as? String,
              var rootProject = objects[rootObjectID] else {
            throw WorkbenchError.unsupportedFormat("Malformed objects/rootObject in \(pbxprojURL.path)")
        }

        var effectiveTargetRenames = targetRenames
        if let projectRename, !projectRename.isEmpty {
            let oldProjName = xcodeprojURL(for: pbxprojURL)?.deletingPathExtension().lastPathComponent
            if let oldProjName, effectiveTargetRenames[oldProjName] == nil {
                // Keep explicit targetRenames authoritative; also rename matching target if same name? Only if targetRenames is empty.
                if targetRenames.isEmpty {
                    effectiveTargetRenames[oldProjName] = projectRename
                }
            }
            if var attributes = rootProject["attributes"] as? [String: Any] {
                attributes["BuildIndependentTargetsInParallel"] = attributes["BuildIndependentTargetsInParallel"] ?? "1"
                rootProject["attributes"] = attributes
            }
            objects[rootObjectID] = rootProject
        }

        for (objID, var obj) in objects {
            let isa = obj["isa"] as? String
            if isa == "PBXNativeTarget" || isa == "PBXAggregateTarget" || isa == "PBXLegacyTarget" {
                if let oldName = obj["name"] as? String, let newName = effectiveTargetRenames[oldName] {
                    obj["name"] = newName
                    obj["productName"] = newName
                    if let prodRefID = obj["productReference"] as? String, var prodRef = objects[prodRefID] {
                        if let oldProdPath = prodRef["path"] as? String {
                            let ext = URL(fileURLWithPath: oldProdPath).pathExtension
                            prodRef["path"] = ext.isEmpty ? newName : "\(newName).\(ext)"
                            objects[prodRefID] = prodRef
                        }
                    }
                    objects[objID] = obj
                }
            } else if isa == "PBXTargetDependency" {
                if let oldName = obj["name"] as? String, let newName = effectiveTargetRenames[oldName] {
                    obj["name"] = newName
                    objects[objID] = obj
                }
            } else if isa == "PBXContainerItemProxy" {
                if let oldInfo = obj["remoteInfo"] as? String, let newName = effectiveTargetRenames[oldInfo] {
                    obj["remoteInfo"] = newName
                    objects[objID] = obj
                }
            } else if isa == "XCBuildConfiguration" {
                if var settings = obj["buildSettings"] as? [String: Any] {
                    var cfgChanged = false
                    if let oldTestTarget = settings["TEST_TARGET_NAME"] as? String,
                       let newTestTarget = effectiveTargetRenames[oldTestTarget] {
                        settings["TEST_TARGET_NAME"] = newTestTarget
                        cfgChanged = true
                    }
                    if var testHost = settings["TEST_HOST"] as? String {
                        for (oldName, newName) in effectiveTargetRenames {
                            let iosHost = "/\(oldName).app/\(oldName)"
                            if testHost.contains(iosHost) {
                                testHost = testHost.replacingOccurrences(of: iosHost, with: "/\(newName).app/\(newName)")
                                cfgChanged = true
                            }
                            let macHost = "/\(oldName).app/Contents/MacOS/\(oldName)"
                            if testHost.contains(macHost) {
                                testHost = testHost.replacingOccurrences(of: macHost, with: "/\(newName).app/Contents/MacOS/\(newName)")
                                cfgChanged = true
                            }
                        }
                        if cfgChanged {
                            settings["TEST_HOST"] = testHost
                        }
                    }
                    if cfgChanged {
                        obj["buildSettings"] = settings
                        objects[objID] = obj
                    }
                }
            } else if isa == "PBXGroup" || isa == "PBXVariantGroup" {
                if let oldName = obj["name"] as? String, let newName = groupRenames[oldName] {
                    obj["name"] = newName
                    if let oldPath = obj["path"] as? String, oldPath == oldName {
                        obj["path"] = newName
                    }
                    objects[objID] = obj
                } else if let oldPath = obj["path"] as? String, let newName = groupRenames[oldPath] {
                    obj["path"] = newName
                    objects[objID] = obj
                }
            }
        }

        plist["objects"] = objects
        try writePlist(plist, to: pbxprojURL)

        if let xcodeproj = xcodeprojURL(for: pbxprojURL) {
            let oldProjName = xcodeproj.deletingPathExtension().lastPathComponent
            let sanitizedProjectRename = projectRename?.trimmingCharacters(in: .whitespacesAndNewlines)
            let projectRenamePair: (old: String, new: String)? = {
                if let newName = sanitizedProjectRename, !newName.isEmpty, newName != oldProjName {
                    return (oldProjName, newName)
                }
                return nil
            }()

            if !effectiveTargetRenames.isEmpty || projectRenamePair != nil {
                try updateSchemes(
                    in: xcodeproj,
                    uuidMap: [:],
                    targetRenames: effectiveTargetRenames,
                    projectRename: projectRenamePair
                )
            }

            if let pair = projectRenamePair {
                let parentDir = xcodeproj.deletingLastPathComponent()
                let dstXcodeproj = parentDir
                    .appendingPathComponent("\(pair.new).xcodeproj", isDirectory: true)
                let fm = FileManager.default
                if dstXcodeproj.path != xcodeproj.path, !fm.fileExists(atPath: dstXcodeproj.path) {
                    try fm.moveItem(at: xcodeproj, to: dstXcodeproj)
                }
                // Update any sibling .xcworkspace/contents.xcworkspacedata referencing OldName.xcodeproj
                if let entries = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for entry in entries where entry.pathExtension.lowercased() == "xcworkspace" {
                        let wsData = entry.appendingPathComponent("contents.xcworkspacedata", isDirectory: false)
                        if fm.fileExists(atPath: wsData.path),
                           let xml = try? String(contentsOf: wsData, encoding: .utf8),
                           xml.contains("\(pair.old).xcodeproj") {
                            let updatedXML = xml.replacingOccurrences(
                                of: "\(pair.old).xcodeproj",
                                with: "\(pair.new).xcodeproj"
                            )
                            try? updatedXML.write(to: wsData, atomically: true, encoding: .utf8)
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    public static func updateBundleMetadata(
        in projectRoot: URL,
        bundleIdentifier: String? = nil,
        displayName: String? = nil,
        marketingVersion: String? = nil,
        buildVersion: String? = nil
    ) throws -> [String] {
        let trimmedBundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDisplayName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMarketing = marketingVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBuild = buildVersion?.trimmingCharacters(in: .whitespacesAndNewlines)

        let hasBundleID = (trimmedBundleID?.isEmpty == false)
        let hasDisplayName = (trimmedDisplayName?.isEmpty == false)
        let hasMarketing = (trimmedMarketing?.isEmpty == false)
        let hasBuild = (trimmedBuild?.isEmpty == false)
        guard hasBundleID || hasDisplayName || hasMarketing || hasBuild else { return [] }

        var modifiedRelativePaths: [String] = []
        let stdRoot = projectRoot.standardizedFileURL.path

        func relPath(of url: URL) -> String {
            let p = url.standardizedFileURL.path
            if p.hasPrefix(stdRoot + "/") {
                return String(p.dropFirst(stdRoot.count + 1))
            }
            return url.lastPathComponent
        }

        // 1. Update project.pbxproj buildSettings when present
        if let pbxprojURL = try? resolvePbxprojURL(projectRoot),
           var plist = try? loadPlist(from: pbxprojURL),
           var objects = plist["objects"] as? [String: [String: Any]] {
            // Map XCBuildConfiguration ID -> productType so test targets keep distinct bundle IDs.
            var configIDToProductType: [String: String] = [:]
            for (_, obj) in objects where (obj["isa"] as? String) == "PBXNativeTarget" {
                guard let productType = obj["productType"] as? String,
                      let cfgListID = obj["buildConfigurationList"] as? String,
                      let cfgList = objects[cfgListID],
                      let cfgIDs = cfgList["buildConfigurations"] as? [String] else { continue }
                for cfgID in cfgIDs {
                    configIDToProductType[cfgID] = productType
                }
            }

            var pbxChanged = false
            for (objID, var obj) in objects where (obj["isa"] as? String) == "XCBuildConfiguration" {
                guard var settings = obj["buildSettings"] as? [String: Any] else { continue }
                let productType = configIDToProductType[objID] ?? ""
                let isUnitTest = productType.contains("unit-test")
                let isUITest = productType.contains("ui-testing")
                var cfgChanged = false
                if let bid = trimmedBundleID, !bid.isEmpty, settings["PRODUCT_BUNDLE_IDENTIFIER"] != nil {
                    if isUITest {
                        settings["PRODUCT_BUNDLE_IDENTIFIER"] = "\(bid).UITests"
                    } else if isUnitTest {
                        settings["PRODUCT_BUNDLE_IDENTIFIER"] = "\(bid).Tests"
                    } else {
                        settings["PRODUCT_BUNDLE_IDENTIFIER"] = bid
                    }
                    cfgChanged = true
                }
                if let dname = trimmedDisplayName, !dname.isEmpty, !isUnitTest, !isUITest,
                   (settings["INFOPLIST_KEY_CFBundleDisplayName"] != nil || settings["GENERATE_INFOPLIST_FILE"] as? String == "YES") {
                    settings["INFOPLIST_KEY_CFBundleDisplayName"] = dname
                    cfgChanged = true
                }
                if let mver = trimmedMarketing, !mver.isEmpty, settings["MARKETING_VERSION"] != nil {
                    settings["MARKETING_VERSION"] = mver
                    cfgChanged = true
                }
                if let bver = trimmedBuild, !bver.isEmpty, settings["CURRENT_PROJECT_VERSION"] != nil {
                    settings["CURRENT_PROJECT_VERSION"] = bver
                    cfgChanged = true
                }
                if cfgChanged {
                    obj["buildSettings"] = settings
                    objects[objID] = obj
                    pbxChanged = true
                }
            }
            if pbxChanged {
                plist["objects"] = objects
                try writePlist(plist, to: pbxprojURL)
                modifiedRelativePaths.append(relPath(of: pbxprojURL))
            }
        }

        // 2. Update project Info.plist files (excluding Pods, .xcframework, DerivedData, .build)
        let fm = FileManager.default
        if let enumerator = fm.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) {
            while let item = enumerator.nextObject() as? URL {
                let name = item.lastPathComponent
                if name == ".git" || name == ".build" || name == "DerivedData" || name == "Pods"
                    || name.hasSuffix(".xcframework") || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") {
                    enumerator.skipDescendants()
                    continue
                }
                let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }
                guard vals?.isRegularFile == true, name == "Info.plist" else { continue }
                guard let data = try? Data(contentsOf: item) else { continue }
                var format: PropertyListSerialization.PropertyListFormat = .xml
                guard var dict = (try? PropertyListSerialization.propertyList(from: data, options: [.mutableContainersAndLeaves], format: &format)) as? [String: Any] else {
                    continue
                }

                var plistChanged = false
                if let bid = trimmedBundleID, !bid.isEmpty {
                    if let cur = dict["CFBundleIdentifier"] as? String, !cur.contains("$(") {
                        dict["CFBundleIdentifier"] = bid
                        plistChanged = true
                    } else if dict["CFBundleIdentifier"] == nil {
                        dict["CFBundleIdentifier"] = bid
                        plistChanged = true
                    }
                }
                if let dname = trimmedDisplayName, !dname.isEmpty {
                    dict["CFBundleDisplayName"] = dname
                    if let curName = dict["CFBundleName"] as? String, !curName.contains("$(") {
                        dict["CFBundleName"] = dname
                    }
                    plistChanged = true
                }
                if let mver = trimmedMarketing, !mver.isEmpty {
                    if let cur = dict["CFBundleShortVersionString"] as? String, !cur.contains("$(") {
                        dict["CFBundleShortVersionString"] = mver
                        plistChanged = true
                    } else if dict["CFBundleShortVersionString"] == nil {
                        dict["CFBundleShortVersionString"] = mver
                        plistChanged = true
                    }
                }
                if let bver = trimmedBuild, !bver.isEmpty {
                    if let cur = dict["CFBundleVersion"] as? String, !cur.contains("$(") {
                        dict["CFBundleVersion"] = bver
                        plistChanged = true
                    } else if dict["CFBundleVersion"] == nil {
                        dict["CFBundleVersion"] = bver
                        plistChanged = true
                    }
                }

                if plistChanged {
                    let outData = try PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)
                    try outData.write(to: item, options: [.atomic])
                    modifiedRelativePaths.append(relPath(of: item))
                }
            }
        }

        return Array(Set(modifiedRelativePaths)).sorted()
    }

    // MARK: - Private Builders

    private static func resolveTargetIDs(
        rootProject: [String: Any],
        objects: [String: [String: Any]],
        targetName: String?
    ) -> [String] {
        let allIDs = rootProject["targets"] as? [String] ?? []
        if let targetName {
            return allIDs.filter { (objects[$0]?["name"] as? String) == targetName }
        }
        // Default to first native target if present, else all targets.
        if let firstNative = allIDs.first(where: { (objects[$0]?["isa"] as? String) == "PBXNativeTarget" }) {
            return [firstNative]
        }
        return allIDs
    }

    private static func ensureBuildPhase(
        isa: String,
        forTargetID targetID: String,
        objects: inout [String: [String: Any]],
        usedIDs: inout Set<String>,
        prng: inout SeededPRNG
    ) -> String {
        var target = objects[targetID] ?? [:]
        var phaseIDs = target["buildPhases"] as? [String] ?? []
        if let existing = phaseIDs.first(where: { (objects[$0]?["isa"] as? String) == isa }) {
            return existing
        }
        let newPhaseID = generateUniqueUUID(existing: usedIDs, prng: &prng)
        usedIDs.insert(newPhaseID)
        objects[newPhaseID] = [
            "isa": isa,
            "buildActionMask": "2147483647",
            "files": [String](),
            "runOnlyForDeploymentPostprocessing": "0"
        ]
        phaseIDs.append(newPhaseID)
        target["buildPhases"] = phaseIDs
        objects[targetID] = target
        return newPhaseID
    }

    private static func resolveInsertGroupAndLocalPath(
        for relativePath: String,
        mainGroupID: String,
        objects: [String: [String: Any]]
    ) -> (groupID: String, localPath: String) {
        let components = relativePath.split(separator: "/").map(String.init)
        guard components.count > 1 else {
            return (mainGroupID, relativePath)
        }
        var currentGroupID = mainGroupID
        var index = 0
        while index < components.count - 1 {
            let segment = components[index]
            let children = objects[currentGroupID]?["children"] as? [String] ?? []
            if let matchingChild = children.first(where: { childID in
                guard let child = objects[childID],
                      (child["isa"] as? String) == "PBXGroup" else { return false }
                let path = child["path"] as? String
                return path == segment
            }) {
                currentGroupID = matchingChild
                index += 1
            } else {
                break
            }
        }
        let remaining = components[index...].joined(separator: "/")
        return (currentGroupID, remaining)
    }

    private static func findGroupNamed(
        _ name: String,
        in groupID: String,
        objects: [String: [String: Any]]
    ) -> String? {
        guard let children = objects[groupID]?["children"] as? [String] else { return nil }
        for childID in children {
            guard let child = objects[childID], (child["isa"] as? String) == "PBXGroup" else { continue }
            if (child["name"] as? String) == name || (child["path"] as? String) == name {
                // Only use if it has no path offset or matches name.
                if child["path"] == nil {
                    return childID
                }
            }
        }
        return nil
    }

    private static func inferLastKnownFileType(for path: String) -> String? {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "swift": return "sourcecode.swift"
        case "m": return "sourcecode.c.objc"
        case "mm": return "sourcecode.cpp.objcpp"
        case "c": return "sourcecode.c.c"
        case "cpp", "cc", "cxx": return "sourcecode.cpp.cpp"
        case "h", "hh", "hpp": return "sourcecode.c.h"
        case "png": return "image.png"
        case "jpg", "jpeg": return "image.jpeg"
        case "gif": return "image.gif"
        case "json": return "text.json"
        case "js": return "sourcecode.javascript"
        case "plist": return "text.plist.xml"
        case "storyboard": return "file.storyboard"
        case "xib": return "file.xib"
        case "xcassets": return "folder.assetcatalog"
        case "xcconfig": return "text.xcconfig"
        case "xcframework": return "wrapper.xcframework"
        case "sks": return "file.sks"
        case "dat": return "file"
        default: return nil
        }
    }

    private static func updateSchemes(
        in xcodeprojURL: URL,
        uuidMap: [String: String],
        targetRenames: [String: String],
        projectRename: (old: String, new: String)? = nil
    ) throws {
        let fm = FileManager.default
        var schemeFiles: [URL] = []

        let sharedDir = xcodeprojURL.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        if let items = try? fm.contentsOfDirectory(at: sharedDir, includingPropertiesForKeys: nil) {
            schemeFiles.append(contentsOf: items.filter { $0.pathExtension == "xcscheme" })
        }
        let userDataDir = xcodeprojURL.appendingPathComponent("xcuserdata", isDirectory: true)
        if let users = try? fm.contentsOfDirectory(at: userDataDir, includingPropertiesForKeys: nil) {
            for userDir in users {
                let sDir = userDir.appendingPathComponent("xcschemes", isDirectory: true)
                if let items = try? fm.contentsOfDirectory(at: sDir, includingPropertiesForKeys: nil) {
                    schemeFiles.append(contentsOf: items.filter { $0.pathExtension == "xcscheme" })
                }
            }
        }

        for schemeURL in schemeFiles {
            guard let doc = try? XMLDocument(contentsOf: schemeURL, options: [.nodePreserveAll]),
                  let root = doc.rootElement() else { continue }
            var modified = false
            walkElements(root) { element in
                if element.name == "BuildableReference" {
                    if let attr = element.attribute(forName: "BlueprintIdentifier"),
                       let oldID = attr.stringValue,
                       let newID = uuidMap[oldID] {
                        attr.stringValue = newID
                        modified = true
                    }
                    if let nameAttr = element.attribute(forName: "BlueprintName"),
                       let oldName = nameAttr.stringValue,
                       let newName = targetRenames[oldName] {
                        nameAttr.stringValue = newName
                        modified = true
                        if let buildableAttr = element.attribute(forName: "BuildableName"),
                           let oldBuildable = buildableAttr.stringValue {
                            let ext = URL(fileURLWithPath: oldBuildable).pathExtension
                            buildableAttr.stringValue = ext.isEmpty ? newName : "\(newName).\(ext)"
                        }
                    }
                    if let pair = projectRename,
                       let containerAttr = element.attribute(forName: "ReferencedContainer"),
                       let oldContainer = containerAttr.stringValue,
                       oldContainer == "container:\(pair.old).xcodeproj" {
                        containerAttr.stringValue = "container:\(pair.new).xcodeproj"
                        modified = true
                    }
                }
            }
            if modified {
                try doc.xmlData(options: [.nodePrettyPrint]).write(to: schemeURL, options: [.atomic])
            }
            let schemeStem = schemeURL.deletingPathExtension().lastPathComponent
            let newSchemeName = targetRenames[schemeStem] ?? (projectRename?.old == schemeStem ? projectRename?.new : nil)
            if let newSchemeName, newSchemeName != schemeStem {
                let dstSchemeURL = schemeURL.deletingLastPathComponent()
                    .appendingPathComponent("\(newSchemeName).xcscheme", isDirectory: false)
                if !fm.fileExists(atPath: dstSchemeURL.path) {
                    try fm.moveItem(at: schemeURL, to: dstSchemeURL)
                }
            }
        }
    }

    private static func walkElements(_ element: XMLElement, visit: (XMLElement) -> Void) {
        visit(element)
        for child in element.children ?? [] {
            if let el = child as? XMLElement {
                walkElements(el, visit: visit)
            }
        }
    }

    // MARK: - Gate 3 Validation (pbxproj & plist)

    public static func validatePbxprojAndPlist(in rootURL: URL) -> [String] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir) else {
            return ["Target path does not exist: \(rootURL.path)"]
        }

        var errors: [String] = []
        var pbxprojFiles: [URL] = []
        var plistFiles: [URL] = []

        if !isDir.boolValue {
            if rootURL.lastPathComponent == "project.pbxproj" {
                pbxprojFiles.append(rootURL)
            } else if rootURL.pathExtension.lowercased() == "plist" {
                plistFiles.append(rootURL)
            }
        } else if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) {
            while let itemURL = enumerator.nextObject() as? URL {
                let name = itemURL.lastPathComponent
                if name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata" {
                    enumerator.skipDescendants()
                    continue
                }
                let vals = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }
                guard vals?.isRegularFile == true else { continue }
                if name == "project.pbxproj" {
                    pbxprojFiles.append(itemURL)
                } else if itemURL.pathExtension.lowercased() == "plist" {
                    plistFiles.append(itemURL)
                }
            }
        }

        for pbxURL in pbxprojFiles {
            errors.append(contentsOf: validateSinglePbxproj(at: pbxURL))
        }

        for plistURL in plistFiles {
            do {
                let data = try Data(contentsOf: plistURL)
                _ = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            } catch {
                errors.append("Invalid plist at \(plistURL.path): \(error.localizedDescription)")
            }
        }

        return errors
    }

    public static func validateSinglePbxproj(at pbxURL: URL) -> [String] {
        var errors: [String] = []
        let data: Data
        do {
            data = try Data(contentsOf: pbxURL)
        } catch {
            return ["Unable to read pbxproj at \(pbxURL.path): \(error.localizedDescription)"]
        }

        // Check raw text for duplicate 24-hex UUID keys inside `objects` (which PropertyListSerialization collapses).
        if let rawText = String(data: data, encoding: .utf8) {
            let duplicateUUIDs = findDuplicateObjectUUIDs(inRawPbxprojText: rawText)
            for dup in duplicateUUIDs {
                errors.append("Duplicate 24-hex UUID '\(dup)' in \(pbxURL.path)")
            }
        }

        let plist: [String: Any]
        do {
            let raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = raw as? [String: Any] else {
                return ["pbxproj root is not a dictionary at \(pbxURL.path)"]
            }
            plist = dict
        } catch {
            errors.append("Invalid pbxproj syntax at \(pbxURL.path): \(error.localizedDescription)")
            return errors
        }

        guard let objects = plist["objects"] as? [String: [String: Any]] else {
            errors.append("Missing or invalid 'objects' dictionary in \(pbxURL.path)")
            return errors
        }

        guard let rootObjectID = plist["rootObject"] as? String, objects[rootObjectID] != nil else {
            errors.append("Missing or dangling rootObject in \(pbxURL.path)")
            return errors
        }

        // Check all 24-hex keys in objects are unique (covered above) and validate references.
        for (objID, obj) in objects {
            let isa = obj["isa"] as? String ?? ""
            switch isa {
            case "PBXBuildFile":
                if let fileRef = obj["fileRef"] as? String {
                    if objects[fileRef] == nil {
                        errors.append("Dangling fileRef '\(fileRef)' in PBXBuildFile '\(objID)' (\(pbxURL.path))")
                    }
                } else if let productRef = obj["productRef"] as? String {
                    if !productRef.isEmpty && objects[productRef] == nil {
                        errors.append("Dangling productRef '\(productRef)' in PBXBuildFile '\(objID)' (\(pbxURL.path))")
                    }
                } else if obj["platformFilter"] == nil && obj["platformFilters"] == nil {
                    errors.append("PBXBuildFile '\(objID)' missing fileRef or productRef (\(pbxURL.path))")
                }
            case "PBXGroup", "PBXVariantGroup", "XCVersionGroup":
                if let children = obj["children"] as? [String] {
                    for childID in children where objects[childID] == nil {
                        errors.append("Dangling child '\(childID)' in \(isa) '\(objID)' (\(pbxURL.path))")
                    }
                }
            case "PBXSourcesBuildPhase", "PBXResourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXHeadersBuildPhase", "PBXCopyFilesBuildPhase":
                if let files = obj["files"] as? [String] {
                    for bfID in files where objects[bfID] == nil {
                        errors.append("Dangling build file '\(bfID)' in \(isa) '\(objID)' (\(pbxURL.path))")
                    }
                }
            case "PBXNativeTarget", "PBXAggregateTarget", "PBXLegacyTarget":
                if let cfgListID = obj["buildConfigurationList"] as? String, objects[cfgListID] == nil {
                    errors.append("Dangling buildConfigurationList '\(cfgListID)' in target '\(objID)' (\(pbxURL.path))")
                }
                if let phases = obj["buildPhases"] as? [String] {
                    for phaseID in phases where objects[phaseID] == nil {
                        errors.append("Dangling buildPhase '\(phaseID)' in target '\(objID)' (\(pbxURL.path))")
                    }
                }
            case "PBXProject":
                if let mainGroup = obj["mainGroup"] as? String, objects[mainGroup] == nil {
                    errors.append("Dangling mainGroup '\(mainGroup)' in PBXProject '\(objID)' (\(pbxURL.path))")
                }
                if let cfgListID = obj["buildConfigurationList"] as? String, objects[cfgListID] == nil {
                    errors.append("Dangling buildConfigurationList '\(cfgListID)' in PBXProject '\(objID)' (\(pbxURL.path))")
                }
                if let targets = obj["targets"] as? [String] {
                    for targetID in targets where objects[targetID] == nil {
                        errors.append("Dangling target '\(targetID)' in PBXProject '\(objID)' (\(pbxURL.path))")
                    }
                }
            case "XCConfigurationList":
                if let configs = obj["buildConfigurations"] as? [String] {
                    for cfgID in configs where objects[cfgID] == nil {
                        errors.append("Dangling buildConfiguration '\(cfgID)' in XCConfigurationList '\(objID)' (\(pbxURL.path))")
                    }
                }
            case "XCBuildConfiguration":
                if let baseCfg = obj["baseConfigurationReference"] as? String, objects[baseCfg] == nil {
                    errors.append("Dangling baseConfigurationReference '\(baseCfg)' in XCBuildConfiguration '\(objID)' (\(pbxURL.path))")
                }
            default:
                break
            }
        }

        return errors
    }

    private static func findDuplicateObjectUUIDs(inRawPbxprojText text: String) -> [String] {
        // Check XML plist format first: <key>objects</key><dict> ... <key>24HEX</key><dict>
        if text.contains("<plist") {
            if let doc = try? XMLDocument(xmlString: text, options: []),
               let rootDict = doc.rootElement()?.elements(forName: "dict").first {
                let children = rootDict.children ?? []
                for idx in 0..<children.count {
                    if let keyEl = children[idx] as? XMLElement,
                       keyEl.name == "key",
                       keyEl.stringValue == "objects",
                       idx + 1 < children.count,
                       let objectsDict = children[idx + 1] as? XMLElement,
                       objectsDict.name == "dict" {
                        var seen = Set<String>()
                        var dups: [String] = []
                        for node in objectsDict.children ?? [] {
                            if let el = node as? XMLElement, el.name == "key",
                               let keyVal = el.stringValue, is24HexUUID(keyVal) {
                                if !seen.insert(keyVal).inserted && !dups.contains(keyVal) {
                                    dups.append(keyVal)
                                }
                            }
                        }
                        return dups
                    }
                }
            }
            return []
        }

        // OpenStep ASCII pbxproj: look for top-level object definitions inside `objects = { ... };`
        // Track brace depth so we only inspect keys at depth == 1 inside `objects`.
        guard let objectsRange = text.range(of: "objects") else { return [] }
        var seen = Set<String>()
        var duplicates: [String] = []
        var depth = 0
        var startedObjects = false
        var lineStart = objectsRange.lowerBound

        // Rewind to start of line containing `objects`
        while lineStart > text.startIndex {
            let prev = text.index(before: lineStart)
            if text[prev] == "\n" || text[prev] == "\r" { break }
            lineStart = prev
        }

        let slice = text[lineStart...]
        let pattern = try? NSRegularExpression(pattern: #"^\s*([0-9A-Fa-f]{24})(?:\s*/\*.*?\*/)?\s*="#)

        for rawLine in slice.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if !startedObjects {
                if line.contains("objects") && line.contains("{") {
                    startedObjects = true
                    depth = 1
                }
                continue
            }
            if depth == 1, let pattern {
                let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
                if let match = pattern.firstMatch(in: line, range: nsRange),
                   let keyRange = Range(match.range(at: 1), in: line) {
                    let uuid = String(line[keyRange]).uppercased()
                    if !seen.insert(uuid).inserted && !duplicates.contains(uuid) {
                        duplicates.append(uuid)
                    }
                }
            }
            for ch in line {
                if ch == "{" { depth += 1 }
                else if ch == "}" { depth -= 1 }
            }
            if startedObjects && depth <= 0 {
                break
            }
        }
        return duplicates
    }
}
