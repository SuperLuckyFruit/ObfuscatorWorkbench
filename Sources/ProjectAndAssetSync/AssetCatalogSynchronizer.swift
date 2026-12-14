import CryptoKit
import Foundation
import ProfileStore
import WorkbenchModels

public struct AssetCatalogSyncResult: Codable, Sendable, Equatable, Hashable {
    public var renamedSets: [String: String]
    public var renamedFiles: [String: String]
    public var updatedContentsFiles: [String]
    public var resourceMappings: [ResourceMappingEntry]

    public init(
        renamedSets: [String: String] = [:],
        renamedFiles: [String: String] = [:],
        updatedContentsFiles: [String] = [],
        resourceMappings: [ResourceMappingEntry] = []
    ) {
        self.renamedSets = renamedSets
        self.renamedFiles = renamedFiles
        self.updatedContentsFiles = updatedContentsFiles
        self.resourceMappings = resourceMappings
    }
}

public struct AssetCatalogSynchronizer: Sendable {
    public init() {}

    private static let assetSetExtensions: Set<String> = [
        "imageset", "dataset", "appiconset", "colorset", "symbolset", "launchimage"
    ]

    public static func syncAssetCatalog(
        at xcassetsURL: URL,
        setRenames: [String: String] = [:],
        filenameRenames: [String: String] = [:],
        autoRenameWithSeed seed: String? = nil,
        profileId: String = ""
    ) throws -> AssetCatalogSyncResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: xcassetsURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(xcassetsURL.path)
        }

        let setURLs = collectAssetSetDirectories(under: xcassetsURL)
        var prng = seed.map { SeededPRNG(seed: "\($0)::xcassets") }

        var renamedSets: [String: String] = [:]
        var renamedFiles: [String: String] = [:]
        var updatedContentsFiles: [String] = []
        var resourceMappings: [ResourceMappingEntry] = []

        // Track occupied set folder names per parent directory to avoid directory collisions
        // before renaming internal files or recording resourceMappings.
        var occupiedSetDirsByParent: [String: Set<String>] = [:]
        for setURL in setURLs {
            let parentPath = setURL.deletingLastPathComponent().path
            occupiedSetDirsByParent[parentPath, default: []].insert(setURL.lastPathComponent)
        }

        for setURL in setURLs {
            let ext = setURL.pathExtension.lowercased()
            let setName = setURL.deletingPathExtension().lastPathComponent
            let parentURL = setURL.deletingLastPathComponent()
            let parentPath = parentURL.path
            let contentsURL = setURL.appendingPathComponent("Contents.json", isDirectory: false)
            guard fm.fileExists(atPath: contentsURL.path) else { continue }

            let rawData = try Data(contentsOf: contentsURL)
            guard var json = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
                throw WorkbenchError.unsupportedFormat("Invalid Contents.json at \(contentsURL.path)")
            }

            // Determine collision-free targetSetName BEFORE renaming internal files or recording resourceMappings.
            var occupiedInParent = occupiedSetDirsByParent[parentPath] ?? []
            occupiedInParent.remove(setURL.lastPathComponent)

            let targetSetName: String
            if let explicit = setRenames[setName], !explicit.isEmpty, explicit != setName {
                var candidate = explicit
                var disambiguator = 2
                while occupiedInParent.contains("\(candidate).\(ext)") ||
                        fm.fileExists(atPath: parentURL.appendingPathComponent("\(candidate).\(ext)", isDirectory: true).path) {
                    candidate = "\(explicit)_\(disambiguator)"
                    disambiguator += 1
                }
                targetSetName = candidate
            } else if prng != nil,
                      (ext == "imageset" || ext == "dataset"),
                      setName != "AppIcon",
                      setName != "AccentColor" {
                var candidate: String
                repeat {
                    let suffix = randomToken(prng: &prng!, length: 6)
                    candidate = "Asset\(suffix)"
                } while occupiedInParent.contains("\(candidate).\(ext)") ||
                        fm.fileExists(atPath: parentURL.appendingPathComponent("\(candidate).\(ext)", isDirectory: true).path)
                targetSetName = candidate
            } else {
                targetSetName = setName
            }
            occupiedInParent.insert("\(targetSetName).\(ext)")
            occupiedSetDirsByParent[parentPath] = occupiedInParent

            var contentsChanged = false
            for arrayKey in ["images", "data"] {
                guard var items = json[arrayKey] as? [[String: Any]] else { continue }
                var fileMapInsideSet: [String: String] = [:]

                // Track filenames already present on disk or claimed inside this set to guarantee uniqueness
                // across multi-appearance / multi-idiom entries sharing the same scaleTag.
                var usedFilenamesInsideSet = Set<String>()
                if let diskFiles = try? fm.contentsOfDirectory(atPath: setURL.path) {
                    for f in diskFiles where f != "Contents.json" {
                        usedFilenamesInsideSet.insert(f)
                    }
                }
                for item in items {
                    if let fn = item["filename"] as? String, !fn.isEmpty {
                        usedFilenamesInsideSet.insert(fn)
                    }
                }

                for i in items.indices {
                    guard let oldFilename = items[i]["filename"] as? String, !oldFilename.isEmpty else {
                        continue
                    }

                    let relOld = "\(setURL.lastPathComponent)/\(oldFilename)"
                    let newFilename: String
                    if let reused = fileMapInsideSet[oldFilename] {
                        newFilename = reused
                    } else {
                        let proposedBase: String
                        if let explicit = filenameRenames[relOld] ?? filenameRenames[oldFilename] {
                            proposedBase = (explicit as NSString).lastPathComponent
                        } else if targetSetName != setName || prng != nil {
                            if prng != nil && (ext == "imageset" || ext == "dataset") {
                                let fileExt = (oldFilename as NSString).pathExtension
                                let stem = (oldFilename as NSString).deletingPathExtension
                                let scaleTag = stem.hasSuffix("@3x") ? "@3x" : (stem.hasSuffix("@2x") ? "@2x" : "")
                                let basePrefix = targetSetName != setName ? targetSetName : "Media\(randomToken(prng: &prng!, length: 5))"
                                let candidateBase = "\(basePrefix)\(scaleTag)"
                                proposedBase = fileExt.isEmpty ? candidateBase : "\(candidateBase).\(fileExt)"
                            } else {
                                proposedBase = oldFilename
                            }
                        } else {
                            proposedBase = oldFilename
                        }

                        if proposedBase == oldFilename {
                            newFilename = oldFilename
                        } else {
                            // Ensure newFilename doesn't collide with another distinct file in the same set.
                            usedFilenamesInsideSet.remove(oldFilename)
                            let proposedExt = (proposedBase as NSString).pathExtension
                            let proposedStem = (proposedBase as NSString).deletingPathExtension
                            let proposedScale = proposedStem.hasSuffix("@3x") ? "@3x" : (proposedStem.hasSuffix("@2x") ? "@2x" : "")
                            let stemWithoutScale = proposedScale.isEmpty
                                ? proposedStem
                                : String(proposedStem.dropLast(proposedScale.count))

                            var candidate = proposedBase
                            var variantIdx = 2
                            while usedFilenamesInsideSet.contains(candidate) ||
                                    fm.fileExists(atPath: setURL.appendingPathComponent(candidate, isDirectory: false).path) {
                                let uniqueStem = "\(stemWithoutScale)_\(variantIdx)\(proposedScale)"
                                candidate = proposedExt.isEmpty ? uniqueStem : "\(uniqueStem).\(proposedExt)"
                                variantIdx += 1
                            }
                            usedFilenamesInsideSet.insert(candidate)
                            newFilename = candidate
                        }
                    }

                    if newFilename != oldFilename {
                        let oldFileURL = setURL.appendingPathComponent(oldFilename, isDirectory: false)
                        let newFileURL = setURL.appendingPathComponent(newFilename, isDirectory: false)
                        if fm.fileExists(atPath: oldFileURL.path) {
                            let oldSHA = sha256Hex(of: try Data(contentsOf: oldFileURL))
                            try fm.moveItem(at: oldFileURL, to: newFileURL)
                            let newSHA = sha256Hex(of: try Data(contentsOf: newFileURL))
                            renamedFiles[oldFilename] = newFilename
                            resourceMappings.append(
                                ResourceMappingEntry(
                                    profileId: profileId,
                                    resourceKind: .image,
                                    originalPath: relOld,
                                    obfuscatedPath: "\(targetSetName).\(ext)/\(newFilename)",
                                    originalSHA256: oldSHA,
                                    obfuscatedSHA256: newSHA
                                )
                            )
                        }
                        fileMapInsideSet[oldFilename] = newFilename
                        items[i]["filename"] = newFilename
                        contentsChanged = true
                    }
                }

                if contentsChanged {
                    json[arrayKey] = items
                }
            }

            if contentsChanged {
                let updatedData = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
                try updatedData.write(to: contentsURL, options: [.atomic])
                updatedContentsFiles.append(contentsURL.path)
            }

            if targetSetName != setName {
                let newSetURL = parentURL.appendingPathComponent("\(targetSetName).\(ext)", isDirectory: true)
                try fm.moveItem(at: setURL, to: newSetURL)
                renamedSets[setName] = targetSetName
                if !contentsChanged {
                    resourceMappings.append(
                        ResourceMappingEntry(
                            profileId: profileId,
                            resourceKind: .xcasset,
                            originalPath: setURL.lastPathComponent,
                            obfuscatedPath: newSetURL.lastPathComponent
                        )
                    )
                }
            }
        }

        return AssetCatalogSyncResult(
            renamedSets: renamedSets,
            renamedFiles: renamedFiles,
            updatedContentsFiles: updatedContentsFiles,
            resourceMappings: resourceMappings
        )
    }

    /// Gate 1 validation: verifies every `Contents.json` `filename` inside `.xcassets` exists on disk.
    public static func validateAssetCatalog(at xcassetsURL: URL) -> [String] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: xcassetsURL.path, isDirectory: &isDir), isDir.boolValue else {
            return ["Asset catalog directory not found: \(xcassetsURL.path)"]
        }

        var errors: [String] = []
        let setURLs = collectAssetSetDirectories(under: xcassetsURL)

        for setURL in setURLs {
            let contentsURL = setURL.appendingPathComponent("Contents.json", isDirectory: false)
            guard fm.fileExists(atPath: contentsURL.path) else {
                errors.append("Missing Contents.json in asset set: \(setURL.path)")
                continue
            }

            let data: Data
            do {
                data = try Data(contentsOf: contentsURL)
            } catch {
                errors.append("Unable to read Contents.json at \(contentsURL.path): \(error.localizedDescription)")
                continue
            }

            let jsonObj: Any
            do {
                jsonObj = try JSONSerialization.jsonObject(with: data)
            } catch {
                errors.append("Invalid JSON in \(contentsURL.path): \(error.localizedDescription)")
                continue
            }

            guard let dict = jsonObj as? [String: Any] else {
                errors.append("Contents.json root is not a JSON object at \(contentsURL.path)")
                continue
            }

            for arrayKey in ["images", "data"] {
                guard let entries = dict[arrayKey] as? [[String: Any]] else { continue }
                for entry in entries {
                    guard let filename = entry["filename"] as? String, !filename.isEmpty else {
                        continue
                    }
                    let expectedFileURL = setURL.appendingPathComponent(filename, isDirectory: false)
                    var fileIsDir: ObjCBool = false
                    if !fm.fileExists(atPath: expectedFileURL.path, isDirectory: &fileIsDir) || fileIsDir.boolValue {
                        errors.append("Missing asset file '\(filename)' referenced by \(contentsURL.path)")
                    }
                }
            }
        }

        return errors
    }

    // MARK: - Helpers

    private static func collectAssetSetDirectories(under xcassetsURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: xcassetsURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }

        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isDirectory == true else { continue }
            let ext = url.pathExtension.lowercased()
            if assetSetExtensions.contains(ext) {
                results.append(url)
                enumerator.skipDescendants()
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func randomToken(prng: inout SeededPRNG, length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        let firstChars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var result = String(firstChars[prng.nextInt(upperBound: firstChars.count)])
        for _ in 1..<max(1, length) {
            result.append(chars[prng.nextInt(upperBound: chars.count)])
        }
        return result
    }

    private static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
