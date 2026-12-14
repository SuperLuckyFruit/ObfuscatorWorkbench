import Foundation
import ProfileStore
import WorkbenchModels

public struct LocalizationObfuscationResult: Codable, Sendable, Equatable, Hashable {
    public var keyMappings: [String: String]
    public var modifiedFiles: [String]

    public init(keyMappings: [String: String] = [:], modifiedFiles: [String] = []) {
        self.keyMappings = keyMappings
        self.modifiedFiles = modifiedFiles
    }
}

public struct LocalizationStringsSynchronizer: Sendable {
    public init() {}

    public static func obfuscateLocalizableStrings(
        in projectRoot: URL,
        seed: String,
        excludedRules: [WhitelistRule] = []
    ) throws -> LocalizationObfuscationResult {
        let fm = FileManager.default
        let whitelist = WhitelistEngine(rules: excludedRules)
        let stdRoot = projectRoot.standardizedFileURL.path

        func relPath(of url: URL) -> String {
            let p = url.standardizedFileURL.path
            return p.hasPrefix(stdRoot + "/") ? String(p.dropFirst(stdRoot.count + 1)) : url.lastPathComponent
        }

        var stringsFiles: [URL] = []
        var sourceFiles: [URL] = []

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
                guard vals?.isRegularFile == true else { continue }
                let rel = relPath(of: item)
                if whitelist.isPathWhitelisted(rel) { continue }

                let ext = item.pathExtension.lowercased()
                if ext == "strings" {
                    let lowerName = name.lowercased()
                    // Never obfuscate system InfoPlist.strings permission keys
                    if lowerName == "infoplist.strings" { continue }
                    stringsFiles.append(item)
                } else if ["swift", "m", "mm", "h"].contains(ext) {
                    sourceFiles.append(item)
                }
            }
        }

        guard !stringsFiles.isEmpty else {
            return LocalizationObfuscationResult()
        }

        // Collect all keys across all Localizable.strings files so every .lproj stays synchronized
        let entryRegex = try NSRegularExpression(
            pattern: #"^(\s*)"((?:\\.|[^"\\])+)"(\s*=\s*"(?:\\.|[^"\\])*"\s*;)"#,
            options: [.anchorsMatchLines]
        )

        var discoveredKeys: [String] = []
        var seenKeys = Set<String>()
        var fileContents: [(url: URL, rel: String, text: String)] = []

        for fileURL in stringsFiles.sorted(by: { $0.path < $1.path }) {
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            fileContents.append((fileURL, relPath(of: fileURL), text))
            let ns = text as NSString
            for match in entryRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: match.range(at: 2))
                if isProtectedKey(key) || whitelist.isSymbolWhitelisted(name: key, kind: .property, sourceFile: relPath(of: fileURL)) {
                    continue
                }
                if seenKeys.insert(key).inserted {
                    discoveredKeys.append(key)
                }
            }
        }

        guard !discoveredKeys.isEmpty else {
            return LocalizationObfuscationResult()
        }

        var prng = SeededPRNG(seed: "\(seed)::l10n-strings-keys")
        var keyMap: [String: String] = [:]
        var usedMappedKeys = Set<String>(discoveredKeys)

        for key in discoveredKeys.sorted() {
            var candidate: String
            repeat {
                let token = String(format: "%06x", prng.nextInt(upperBound: 0xFFFFFF))
                candidate = "lk_\(token)"
            } while !usedMappedKeys.insert(candidate).inserted
            keyMap[key] = candidate
        }

        var modifiedFiles: [String] = []

        // 1. Rewrite all .strings files
        for item in fileContents {
            var updated = item.text
            let ns = updated as NSString
            let matches = entryRegex.matches(in: updated, range: NSRange(location: 0, length: ns.length))
            var mutable = updated
            for match in matches.reversed() {
                let keyRange = match.range(at: 2)
                let origKey = ns.substring(with: keyRange)
                if let newKey = keyMap[origKey], let swiftRange = Range(keyRange, in: mutable) {
                    mutable.replaceSubrange(swiftRange, with: newKey)
                }
            }
            updated = mutable
            if updated != item.text {
                try updated.write(to: item.url, atomically: true, encoding: .utf8)
                modifiedFiles.append(item.rel)
            }
        }

        // 2. Sync NSLocalizedString / String(localized:) call sites in Swift & ObjC sources
        let sortedKeys = keyMap.keys.sorted { $0.count > $1.count }
        for srcURL in sourceFiles {
            guard let original = try? String(contentsOf: srcURL, encoding: .utf8) else { continue }
            var updated = original
            for origKey in sortedKeys {
                guard let newKey = keyMap[origKey], updated.contains(origKey) else { continue }
                let pairs: [(String, String)] = [
                    ("NSLocalizedString(@\"\(origKey)\"", "NSLocalizedString(@\"\(newKey)\""),
                    ("NSLocalizedStringFromTable(@\"\(origKey)\"", "NSLocalizedStringFromTable(@\"\(newKey)\""),
                    ("localizedStringForKey:@\"\(origKey)\"", "localizedStringForKey:@\"\(newKey)\""),
                    ("localizedStringForKey: @\"\(origKey)\"", "localizedStringForKey: @\"\(newKey)\""),
                    ("NSLocalizedString(\"\(origKey)\"", "NSLocalizedString(\"\(newKey)\""),
                    ("String(localized: \"\(origKey)\"", "String(localized: \"\(newKey)\""),
                    ("LocalizedStringKey(\"\(origKey)\"", "LocalizedStringKey(\"\(newKey)\"")
                ]
                for (from, to) in pairs where updated.contains(from) {
                    updated = updated.replacingOccurrences(of: from, with: to)
                }
            }
            if updated != original {
                try updated.write(to: srcURL, atomically: true, encoding: .utf8)
                modifiedFiles.append(relPath(of: srcURL))
            }
        }

        return LocalizationObfuscationResult(
            keyMappings: keyMap,
            modifiedFiles: Array(Set(modifiedFiles)).sorted()
        )
    }

    private static func isProtectedKey(_ key: String) -> Bool {
        if key.isEmpty { return true }
        if key.hasPrefix("NS") && key.hasSuffix("UsageDescription") { return true }
        if key.hasPrefix("CFBundle") || key.hasPrefix("UI") { return true }
        return false
    }
}
