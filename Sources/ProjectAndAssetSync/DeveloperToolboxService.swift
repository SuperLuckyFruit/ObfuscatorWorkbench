import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import ProfileStore
import UniformTypeIdentifiers
import WorkbenchModels

// MARK: - Tool 1: Batch Prefix Replacer

public struct PrefixReplacePreviewItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(relativePath):\(replacementCount)" }
    public var relativePath: String
    public var renamedRelativePath: String?
    public var replacementCount: Int

    public init(relativePath: String, renamedRelativePath: String? = nil, replacementCount: Int) {
        self.relativePath = relativePath
        self.renamedRelativePath = renamedRelativePath
        self.replacementCount = replacementCount
    }
}

public struct PrefixReplaceResult: Codable, Sendable, Equatable, Hashable {
    public var oldPrefix: String
    public var newPrefix: String
    public var dryRun: Bool
    public var totalReplacements: Int
    public var modifiedFilesCount: Int
    public var renamedFilesCount: Int
    public var items: [PrefixReplacePreviewItem]

    public init(
        oldPrefix: String,
        newPrefix: String,
        dryRun: Bool,
        totalReplacements: Int,
        modifiedFilesCount: Int,
        renamedFilesCount: Int,
        items: [PrefixReplacePreviewItem]
    ) {
        self.oldPrefix = oldPrefix
        self.newPrefix = newPrefix
        self.dryRun = dryRun
        self.totalReplacements = totalReplacements
        self.modifiedFilesCount = modifiedFilesCount
        self.renamedFilesCount = renamedFilesCount
        self.items = items
    }
}

// MARK: - Tool 2: Unused Resource & Duplicate File Scanner

public struct UnusedResourceItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { relativePath }
    public var relativePath: String
    public var kind: String
    public var sizeBytes: Int64

    public init(relativePath: String, kind: String, sizeBytes: Int64) {
        self.relativePath = relativePath
        self.kind = kind
        self.sizeBytes = sizeBytes
    }
}

public struct DuplicateFileGroup: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var reason: String
    public var relativePaths: [String]
    public var sizeBytes: Int64

    public init(key: String, reason: String, relativePaths: [String], sizeBytes: Int64) {
        self.key = key
        self.reason = reason
        self.relativePaths = relativePaths
        self.sizeBytes = sizeBytes
    }
}

public struct ResourceCleanupReport: Codable, Sendable, Equatable, Hashable {
    public var projectPath: String
    public var unusedResources: [UnusedResourceItem]
    public var duplicateGroups: [DuplicateFileGroup]
    public var totalReclaimableBytes: Int64

    public init(
        projectPath: String,
        unusedResources: [UnusedResourceItem] = [],
        duplicateGroups: [DuplicateFileGroup] = [],
        totalReclaimableBytes: Int64 = 0
    ) {
        self.projectPath = projectPath
        self.unusedResources = unusedResources
        self.duplicateGroups = duplicateGroups
        self.totalReclaimableBytes = totalReclaimableBytes
    }
}

// MARK: - Tool 3: Manual String Cipher & Standalone Junk Files

public struct EncryptedStringSnippets: Codable, Sendable, Equatable, Hashable {
    public var plaintext: String
    public var seed: String
    public var xorKey: Int
    public var swiftSnippet: String
    public var objcSnippet: String
    public var dartSnippet: String
    public var jsSnippet: String
    public var cCppSnippet: String
    public var csharpSnippet: String
    public var luaSnippet: String
    public var verifiedRoundTrip: String

    public init(
        plaintext: String,
        seed: String,
        xorKey: Int,
        swiftSnippet: String,
        objcSnippet: String,
        dartSnippet: String,
        jsSnippet: String,
        cCppSnippet: String = "",
        csharpSnippet: String = "",
        luaSnippet: String = "",
        verifiedRoundTrip: String
    ) {
        self.plaintext = plaintext
        self.seed = seed
        self.xorKey = xorKey
        self.swiftSnippet = swiftSnippet
        self.objcSnippet = objcSnippet
        self.dartSnippet = dartSnippet
        self.jsSnippet = jsSnippet
        self.cCppSnippet = cCppSnippet
        self.csharpSnippet = csharpSnippet
        self.luaSnippet = luaSnippet
        self.verifiedRoundTrip = verifiedRoundTrip
    }
}

// MARK: - Tool 4: DFA Sensitive Word Scanner

public struct SensitiveWordHit: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(relativePath):\(line):\(column):\(keyword)" }
    public var relativePath: String
    public var line: Int
    public var column: Int
    public var keyword: String
    public var lineExcerpt: String

    public init(relativePath: String, line: Int, column: Int, keyword: String, lineExcerpt: String) {
        self.relativePath = relativePath
        self.line = line
        self.column = column
        self.keyword = keyword
        self.lineExcerpt = lineExcerpt
    }
}

public struct SensitiveWordScanResult: Codable, Sendable, Equatable, Hashable {
    public var projectPath: String
    public var scannedFilesCount: Int
    public var keywordsCount: Int
    public var hits: [SensitiveWordHit]
    public var replacedCount: Int

    public init(
        projectPath: String,
        scannedFilesCount: Int,
        keywordsCount: Int,
        hits: [SensitiveWordHit],
        replacedCount: Int = 0
    ) {
        self.projectPath = projectPath
        self.scannedFilesCount = scannedFilesCount
        self.keywordsCount = keywordsCount
        self.hits = hits
        self.replacedCount = replacedCount
    }
}

// MARK: - Tool 5: Batch Image & File Crypto

public struct BatchImageProcessResult: Codable, Sendable, Equatable, Hashable {
    public var processedFiles: [String]
    public var outputDirectory: String
    public var skippedFiles: [String]

    public init(processedFiles: [String] = [], outputDirectory: String, skippedFiles: [String] = []) {
        self.processedFiles = processedFiles
        self.outputDirectory = outputDirectory
        self.skippedFiles = skippedFiles
    }
}

// MARK: - DeveloperToolboxService

public struct DeveloperToolboxService: Sendable {
    public static let defaultSensitiveKeywords: [String] = [
        "alipay", "wechatpay", "unionpay", "jailbreak", "cydia",
        "casino", "gambling", "poker", "betting", "lottery",
        "privateapi", "dlopen", "ptrace", "test_secret", "debug_token",
        "http://", "staging.", "localhost:"
    ]

    public init() {}

    // MARK: 1. Batch Prefix Replacer

    public static func replacePrefix(
        in rawProjectRoot: URL,
        oldPrefix: String,
        newPrefix: String,
        renameFiles: Bool = true,
        dryRun: Bool = false
    ) throws -> PrefixReplaceResult {
        let projectRoot = ResourceLocator.resolveWorkspaceRoot(for: rawProjectRoot)
        let oldTrim = oldPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrim = newPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldTrim.isEmpty, !newTrim.isEmpty, oldTrim != newTrim else {
            throw WorkbenchError.invalidArguments("Both oldPrefix and newPrefix must be non-empty and distinct")
        }
        guard FileManager.default.fileExists(atPath: projectRoot.path) else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }

        let escapedOld = NSRegularExpression.escapedPattern(for: oldTrim)
        let regex = try NSRegularExpression(pattern: #"(?<![A-Za-z0-9_])"# + escapedOld + #"([A-Z_][A-Za-z0-9_]*)"#)
        let files = enumerateFiles(in: projectRoot, extensions: ["swift", "h", "m", "mm", "c", "cpp", "xib", "storyboard", "pch"])

        var items: [PrefixReplacePreviewItem] = []
        var totalReplacements = 0
        var modifiedFilesCount = 0
        var renamedFilesCount = 0
        var pbxRenames: [String: String] = [:]
        let fm = FileManager.default

        for fileURL in files {
            let relPath = relativePath(of: fileURL, from: projectRoot)
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let ns = original as NSString
            let matches = regex.matches(in: original, range: NSRange(location: 0, length: ns.length))

            let fileName = fileURL.lastPathComponent
            let shouldRenameFile = renameFiles && fileName.hasPrefix(oldTrim) && ["swift", "h", "m", "mm"].contains(fileURL.pathExtension.lowercased())
            guard !matches.isEmpty || shouldRenameFile else { continue }

            var newRelPath: String?
            if shouldRenameFile {
                let newName = newTrim + String(fileName.dropFirst(oldTrim.count))
                let dstURL = fileURL.deletingLastPathComponent().appendingPathComponent(newName, isDirectory: false)
                newRelPath = relativePath(of: dstURL, from: projectRoot)
            }

            if !dryRun {
                if !matches.isEmpty {
                    let template = NSRegularExpression.escapedTemplate(for: newTrim) + "$1"
                    let updated = regex.stringByReplacingMatches(in: original, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
                    if updated != original {
                        try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                        modifiedFilesCount += 1
                    }
                }
                if let targetRel = newRelPath {
                    let dstURL = projectRoot.appendingPathComponent(targetRel, isDirectory: false)
                    if !fm.fileExists(atPath: dstURL.path) {
                        try fm.moveItem(at: fileURL, to: dstURL)
                        pbxRenames[relPath] = targetRel
                        renamedFilesCount += 1
                    }
                }
            } else {
                if !matches.isEmpty { modifiedFilesCount += 1 }
                if newRelPath != nil { renamedFilesCount += 1 }
            }

            totalReplacements += matches.count
            items.append(PrefixReplacePreviewItem(
                relativePath: relPath,
                renamedRelativePath: newRelPath,
                replacementCount: matches.count
            ))
        }

        if !dryRun && !pbxRenames.isEmpty, (try? PbxprojSynchronizer.resolvePbxprojURL(projectRoot)) != nil {
            try PbxprojSynchronizer.renameFileReferences(in: projectRoot, renames: pbxRenames)
        }

        return PrefixReplaceResult(
            oldPrefix: oldTrim,
            newPrefix: newTrim,
            dryRun: dryRun,
            totalReplacements: totalReplacements,
            modifiedFilesCount: modifiedFilesCount,
            renamedFilesCount: renamedFilesCount,
            items: items
        )
    }

    // MARK: 2. Unused Resource & Duplicate File Scanner

    public static func scanUnusedAndDuplicates(in rawProjectRoot: URL) throws -> ResourceCleanupReport {
        let projectRoot = ResourceLocator.resolveWorkspaceRoot(for: rawProjectRoot)
        let fm = FileManager.default
        guard fm.fileExists(atPath: projectRoot.path) else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }

        let referenceFiles = enumerateFiles(
            in: projectRoot,
            extensions: ["swift", "h", "m", "mm", "c", "cpp", "xib", "storyboard", "plist", "json", "html", "htm", "css", "js", "ts", "dart", "cs", "lua", "yaml", "yml"]
        )
        var corpus = ""
        corpus.reserveCapacity(128 * 1024)
        for refURL in referenceFiles {
            if let text = try? String(contentsOf: refURL, encoding: .utf8) {
                corpus.append(text)
                corpus.append("\n")
            }
        }

        var unused: [UnusedResourceItem] = []
        var shaBuckets: [String: [(rel: String, size: Int64)]] = [:]
        var classNameBuckets: [String: [(rel: String, size: Int64)]] = [:]

        let protectedAssetNames: Set<String> = ["AppIcon", "LaunchImage", "LaunchScreen", "AccentColor"]

        if let enumerator = fm.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            while let item = enumerator.nextObject() as? URL {
                let name = item.lastPathComponent
                if name == ".git" || name == ".build" || name == "DerivedData" || name == "Pods"
                    || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") || name.hasSuffix(".xcframework") {
                    enumerator.skipDescendants()
                    continue
                }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                if vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }

                // Check .imageset folders inside .xcassets
                if vals?.isDirectory == true && item.pathExtension.lowercased() == "imageset" {
                    let setName = item.deletingPathExtension().lastPathComponent
                    if !protectedAssetNames.contains(setName) && !corpus.contains(setName) {
                        let dirSize = directoryByteSize(at: item)
                        unused.append(UnusedResourceItem(
                            relativePath: relativePath(of: item, from: projectRoot),
                            kind: "imageset",
                            sizeBytes: dirSize
                        ))
                    }
                    enumerator.skipDescendants()
                    continue
                }

                guard vals?.isRegularFile == true else { continue }
                let rel = relativePath(of: item, from: projectRoot)
                let size = Int64(vals?.fileSize ?? 0)
                let ext = item.pathExtension.lowercased()

                // Check loose image/media files outside .xcassets
                if ["png", "jpg", "jpeg", "gif", "webp"].contains(ext) && !rel.contains(".xcassets/") {
                    let rawStem = item.deletingPathExtension().lastPathComponent
                    let cleanStem = rawStem
                        .replacingOccurrences(of: "@3x", with: "")
                        .replacingOccurrences(of: "@2x", with: "")
                    if !protectedAssetNames.contains(cleanStem)
                        && !corpus.contains(cleanStem)
                        && !corpus.contains(name) {
                        unused.append(UnusedResourceItem(relativePath: rel, kind: "image", sizeBytes: size))
                    }
                }

                // Track exact SHA-256 duplicates for non-empty files
                if size > 0, let data = try? Data(contentsOf: item) {
                    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    shaBuckets[sha, default: []].append((rel, size))
                }

                // Track duplicate source class filenames across directories
                if ["swift", "m", "mm"].contains(ext) {
                    classNameBuckets[name, default: []].append((rel, size))
                }
            }
        }

        var duplicateGroups: [DuplicateFileGroup] = []
        for (sha, entries) in shaBuckets where entries.count > 1 {
            let paths = entries.map(\.rel).sorted()
            duplicateGroups.append(DuplicateFileGroup(
                key: "sha256:\(sha.prefix(12))",
                reason: "identical_content",
                relativePaths: paths,
                sizeBytes: entries.first?.size ?? 0
            ))
        }
        for (fileName, entries) in classNameBuckets where entries.count > 1 {
            let paths = entries.map(\.rel).sorted()
            duplicateGroups.append(DuplicateFileGroup(
                key: "filename:\(fileName)",
                reason: "duplicate_source_filename",
                relativePaths: paths,
                sizeBytes: entries.first?.size ?? 0
            ))
        }

        unused.sort { $0.sizeBytes > $1.sizeBytes }
        duplicateGroups.sort { $0.sizeBytes > $1.sizeBytes }

        let unusedBytes = unused.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let dupBytes = duplicateGroups
            .filter { $0.reason == "identical_content" }
            .reduce(Int64(0)) { $0 + Int64(max(0, $1.relativePaths.count - 1)) * $1.sizeBytes }

        return ResourceCleanupReport(
            projectPath: projectRoot.path,
            unusedResources: unused,
            duplicateGroups: duplicateGroups,
            totalReclaimableBytes: unusedBytes + dupBytes
        )
    }

    @discardableResult
    public static func removeItems(_ relativePaths: [String], in rawProjectRoot: URL) throws -> Int {
        let projectRoot = ResourceLocator.resolveWorkspaceRoot(for: rawProjectRoot)
        let fm = FileManager.default
        var removed = 0
        for rel in relativePaths {
            let url = projectRoot.appendingPathComponent(rel)
            guard url.standardizedFileURL.path.hasPrefix(projectRoot.standardizedFileURL.path + "/") else { continue }
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
                removed += 1
            }
        }
        return removed
    }

    // MARK: 3. Manual String Cipher & Standalone Junk File Generator

    public static func generateEncryptedStringSnippets(plaintext: String, seed: String = "manual-seed") -> EncryptedStringSnippets {
        var prng = SeededPRNG(seed: "\(seed)::manual-string")
        let key = prng.nextInt(upperBound: 180) + 31
        let utf8Bytes = Array(plaintext.utf8)
        let encodedBytes = utf8Bytes.map { UInt8(Int($0) ^ key) }
        let bytesCSV = encodedBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
        let intCSV = encodedBytes.map { String($0) }.joined(separator: ", ")
        let funcSuffix = String(format: "%04X", prng.nextInt(upperBound: 0xFFFF))

        let swiftSnippet = """
        private func _owStr_\(funcSuffix)() -> String {
            let enc: [UInt8] = [\(bytesCSV)]
            let dec = enc.map { $0 ^ \(String(format: "0x%02X", key)) }
            return String(decoding: dec, as: UTF8.self)
        }
        """

        let objcSnippet = """
        static inline NSString *_owStr_\(funcSuffix)(void) {
            const uint8_t enc[] = { \(bytesCSV) };
            uint8_t dec[\(max(1, encodedBytes.count)) + 1];
            for (size_t i = 0; i < \(encodedBytes.count); i++) { dec[i] = enc[i] ^ \(String(format: "0x%02X", key)); }
            dec[\(encodedBytes.count)] = 0;
            return [NSString stringWithUTF8String:(const char *)dec];
        }
        """

        let dartSnippet = """
        String _owStr_\(funcSuffix)() {
          const enc = <int>[\(intCSV)];
          return utf8.decode(enc.map((b) => b ^ \(key)).toList());
        }
        """

        let jsSnippet = """
        function _owStr_\(funcSuffix)() {
          var a = [\(intCSV)], r = '';
          for (var i = 0; i < a.length; i++) r += String.fromCharCode(a[i] ^ \(key));
          return decodeURIComponent(escape(r));
        }
        """

        let cCppSnippet = """
        static inline std::string _owStr_\(funcSuffix)() {
            const uint8_t enc[] = { \(bytesCSV) };
            std::string out(\(encodedBytes.count), '\\0');
            for (size_t i = 0; i < \(encodedBytes.count); ++i) out[i] = static_cast<char>(enc[i] ^ \(String(format: "0x%02X", key)));
            return out;
        }
        """

        let csharpSnippet = """
        private static string _owStr_\(funcSuffix)() {
            byte[] enc = new byte[] { \(bytesCSV) };
            byte[] dec = new byte[enc.Length];
            for (int i = 0; i < enc.Length; i++) dec[i] = (byte)(enc[i] ^ \(String(format: "0x%02X", key)));
            return System.Text.Encoding.UTF8.GetString(dec);
        }
        """

        let luaSnippet = """
        local function _owStr_\(funcSuffix)()
            local enc = { \(intCSV) }
            local out = {}
            for i = 1, #enc do out[i] = string.char(enc[i] ~ \(key)) end
            return table.concat(out)
        end
        """

        let decodedBytes = encodedBytes.map { UInt8(Int($0) ^ key) }
        let verified = String(decoding: decodedBytes, as: UTF8.self)

        return EncryptedStringSnippets(
            plaintext: plaintext,
            seed: seed,
            xorKey: key,
            swiftSnippet: swiftSnippet,
            objcSnippet: objcSnippet,
            dartSnippet: dartSnippet,
            jsSnippet: jsSnippet,
            cCppSnippet: cCppSnippet,
            csharpSnippet: csharpSnippet,
            luaSnippet: luaSnippet,
            verifiedRoundTrip: verified
        )
    }

    /// Parses a user-entered XOR key in hexadecimal (`0x..` / `0X..`) or decimal (`0...255`) notation.
    public static func parseXORKey(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
            let hexPart = trimmed.dropFirst(2)
            guard !hexPart.isEmpty,
                  hexPart.allSatisfy({ $0.isHexDigit }),
                  let value = Int(hexPart, radix: 16),
                  (0...255).contains(value) else {
                return nil
            }
            return value
        }
        guard trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(trimmed, radix: 10),
              (0...255).contains(value) else {
            return nil
        }
        return value
    }

    /// Extracts an XOR key (`0...255`) embedded in a generated code snippet (e.g. `^ 0x7A`, `^ 122`, or Lua `~ 122`).
    public static func extractXORKey(from snippet: String) -> Int? {
        let keyPattern = #"(?:\^|~)\s*(0[xX][0-9A-Fa-f]+|\d+)\b"#
        guard let regex = try? NSRegularExpression(pattern: keyPattern) else { return nil }
        let ns = snippet as NSString
        for match in regex.matches(in: snippet, range: NSRange(location: 0, length: ns.length)) {
            guard match.range(at: 1).location != NSNotFound else { continue }
            let token = ns.substring(with: match.range(at: 1))
            if let key = parseXORKey(token) {
                return key
            }
        }
        return nil
    }

    /// Reverses a manual XOR byte-array literal (hex `0x..` or decimal bytes, comma/space separated)
    /// back into a UTF-8 string. Supports pasting directly from generated Swift/ObjC/Dart/JS/C++/C#/Lua snippets.
    public static func decryptByteArraySnippet(_ byteText: String, xorKey: Int) throws -> String {
        guard xorKey >= 0 && xorKey <= 255 else {
            throw WorkbenchError.invalidArguments("xorKey must be in range 0...255")
        }

        let tokenPattern = #"\b0[xX][0-9A-Fa-f]+\b|\b\d+\b"#
        let tokenRegex = try NSRegularExpression(pattern: tokenPattern)

        func decodeBytes(in region: String) -> [UInt8] {
            let ns = region as NSString
            let matches = tokenRegex.matches(in: region, range: NSRange(location: 0, length: ns.length))
            var decoded: [UInt8] = []
            decoded.reserveCapacity(matches.count)
            for m in matches {
                let token = ns.substring(with: m.range)
                if token.hasPrefix("0x") || token.hasPrefix("0X") {
                    if let val = UInt8(token.dropFirst(2), radix: 16) {
                        decoded.append(val ^ UInt8(xorKey))
                    }
                } else if let intVal = Int(token), intVal >= 0 && intVal <= 255 {
                    decoded.append(UInt8(intVal) ^ UInt8(xorKey))
                }
            }
            return decoded
        }

        // If the user pasted a full generated code snippet (Swift/ObjC/C++/Dart/JS/C#/Lua),
        // inspect array initializer interiors (`= [...]` or `= {...}`) so loop counters,
        // `$0`, array lengths, and the XOR key constant itself are not decoded as payload bytes.
        // Prefer the first initializer containing valid bytes; if initializers exist but are all
        // empty (e.g. `let enc: [UInt8] = []`), do NOT fall back to scanning surrounding code.
        let arrayPattern = #"=\s*(?:<[^>]+>|new\s+[A-Za-z0-9_\[\]]+)?\s*[\[\{]([^\]\}]*)[\]\}]"#
        let nsFull = byteText as NSString
        let arrayMatches = (try? NSRegularExpression(pattern: arrayPattern))?
            .matches(in: byteText, range: NSRange(location: 0, length: nsFull.length)) ?? []

        let bytes: [UInt8]
        if !arrayMatches.isEmpty {
            var found: [UInt8] = []
            for match in arrayMatches {
                guard match.range(at: 1).location != NSNotFound else { continue }
                let interior = nsFull.substring(with: match.range(at: 1))
                let candidate = decodeBytes(in: interior)
                if !candidate.isEmpty {
                    found = candidate
                    break
                }
            }
            bytes = found
        } else {
            bytes = decodeBytes(in: byteText)
        }

        guard !bytes.isEmpty else {
            throw WorkbenchError.invalidArguments("No valid byte values found in input")
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func generateStandaloneJunkFiles(
        in outputDir: URL,
        language: SymbolLanguage = .swift,
        fileCount: Int = 3,
        classPrefix: String = "MDW",
        seed: String = "junk-seed"
    ) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        var prng = SeededPRNG(seed: "\(seed)::standalone-junk")
        let count = max(1, min(50, fileCount))
        let domains = ["Harbor", "Meadow", "Canyon", "Lantern", "Compass", "Timber", "Horizon", "Beacon", "Anchor", "Vertex"]
        let roles = ["Coordinator", "Ledger", "Planner", "Resolver", "Registry", "Cache", "Adapter", "Dispatcher", "Matrix", "Router"]
        var generated: [String] = []

        for idx in 0..<count {
            let d = domains[prng.nextInt(upperBound: domains.count)]
            let r = roles[prng.nextInt(upperBound: roles.count)]
            let suffix = String(format: "%02d", idx + 1)
            let className = "\(classPrefix)\(d)\(r)\(suffix)"
            let salt = prng.nextInt(upperBound: 899) + 101

            if language == .objc {
                let hURL = outputDir.appendingPathComponent("\(className).h")
                let mURL = outputDir.appendingPathComponent("\(className).m")
                let hCode = """
                #import <Foundation/Foundation.h>

                NS_ASSUME_NONNULL_BEGIN

                @interface \(className) : NSObject
                @property (nonatomic, copy) NSString *tagIdentifier;
                - (NSInteger)computeChecksumWithSeed:(NSInteger)seed;
                - (NSArray<NSNumber *> *)normalizedWeightsForCount:(NSUInteger)count;
                @end

                NS_ASSUME_NONNULL_END
                """
                let mCode = """
                #import "\(className).h"

                @implementation \(className)

                - (instancetype)init {
                    self = [super init];
                    if (self) {
                        _tagIdentifier = @"\(className)_\(salt)";
                    }
                    return self;
                }

                - (NSInteger)computeChecksumWithSeed:(NSInteger)seed {
                    NSInteger acc = seed ^ \(salt);
                    for (NSInteger i = 1; i <= 5; i++) {
                        acc = ((acc * 31) + i) & 0x7FFFFFFF;
                    }
                    return acc;
                }

                - (NSArray<NSNumber *> *)normalizedWeightsForCount:(NSUInteger)count {
                    NSMutableArray<NSNumber *> *items = [NSMutableArray arrayWithCapacity:count];
                    for (NSUInteger i = 0; i < count; i++) {
                        [items addObject:@((double)((i + \(salt)) % 17) / 17.0)];
                    }
                    return [items copy];
                }

                @end
                """
                try hCode.write(to: hURL, atomically: true, encoding: .utf8)
                try mCode.write(to: mURL, atomically: true, encoding: .utf8)
                generated.append(hURL.path)
                generated.append(mURL.path)
            } else {
                let swiftURL = outputDir.appendingPathComponent("\(className).swift")
                let swiftCode = """
                import Foundation

                public final class \(className): Sendable {
                    public let identifier: String

                    public init(identifier: String = "\(className)_\(salt)") {
                        self.identifier = identifier
                    }

                    public func computeDigest(seed: Int) -> Int {
                        var acc = seed ^ \(salt)
                        for step in 1...5 {
                            acc = ((acc &* 31) &+ step) & 0x7FFF_FFFF
                        }
                        return acc
                    }

                    public func normalizedSeries(length: Int) -> [Double] {
                        guard length > 0 else { return [] }
                        return (0..<length).map { Double(($0 + \(salt)) % 19) / 19.0 }
                    }
                }
                """
                try swiftCode.write(to: swiftURL, atomically: true, encoding: .utf8)
                generated.append(swiftURL.path)
            }
        }
        return generated
    }

    // MARK: 4. DFA Sensitive Word Scanner & Sanitizer

    private final class DFANode {
        var children: [Character: DFANode] = [:]
        var matchedWord: String?
    }

    public static func scanSensitiveWords(
        in rawProjectRoot: URL,
        keywords: [String],
        replaceWith: String? = nil
    ) throws -> SensitiveWordScanResult {
        let projectRoot = ResourceLocator.resolveWorkspaceRoot(for: rawProjectRoot)
        guard FileManager.default.fileExists(atPath: projectRoot.path) else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }
        let activeKeywords = Array(Set(
            keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        )).sorted()
        guard !activeKeywords.isEmpty else {
            return SensitiveWordScanResult(projectPath: projectRoot.path, scannedFilesCount: 0, keywordsCount: 0, hits: [])
        }

        // Build case-insensitive DFA Trie
        let root = DFANode()
        for word in activeKeywords {
            var node = root
            for ch in word.lowercased() {
                if let next = node.children[ch] {
                    node = next
                } else {
                    let created = DFANode()
                    node.children[ch] = created
                    node = created
                }
            }
            node.matchedWord = word
        }

        let files = enumerateFiles(
            in: projectRoot,
            extensions: ["swift", "h", "m", "mm", "c", "cpp", "plist", "strings", "json", "js", "ts", "html", "dart", "cs", "lua"]
        )

        var hits: [SensitiveWordHit] = []
        var replacedCount = 0

        for fileURL in files {
            let rel = relativePath(of: fileURL, from: projectRoot)
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let lines = original.components(separatedBy: .newlines)
            var fileHadHits = false

            for (lineIdx, line) in lines.enumerated() {
                let chars = Array(line.lowercased())
                var i = 0
                while i < chars.count {
                    var node = root
                    var j = i
                    var longestMatch: String?
                    while j < chars.count, let next = node.children[chars[j]] {
                        node = next
                        if let matched = node.matchedWord {
                            longestMatch = matched
                        }
                        j += 1
                    }
                    if let matched = longestMatch {
                        // Ignore standard Apple / W3C XML DOCTYPE / namespace URLs for `http://`
                        let loweredLine = line.lowercased()
                        let isStandardXMLDTD = matched.lowercased() == "http://" && (
                            loweredLine.contains("http://www.apple.com/dtds/")
                                || loweredLine.contains("http://www.w3.org/")
                                || loweredLine.contains("http://schemas.xmlsoap.org/")
                        )
                        if !isStandardXMLDTD {
                            fileHadHits = true
                            hits.append(SensitiveWordHit(
                                relativePath: rel,
                                line: lineIdx + 1,
                                column: i + 1,
                                keyword: matched,
                                lineExcerpt: String(line.trimmingCharacters(in: .whitespaces).prefix(120))
                            ))
                        }
                        i += max(1, matched.count)
                    } else {
                        i += 1
                    }
                }
            }

            if fileHadHits, let replacement = replaceWith {
                var updated = original
                for word in activeKeywords.sorted(by: { $0.count > $1.count }) {
                    let escaped = NSRegularExpression.escapedPattern(for: word)
                    if let regex = try? NSRegularExpression(pattern: escaped, options: [.caseInsensitive]) {
                        let ns = updated as NSString
                        let count = regex.numberOfMatches(in: updated, range: NSRange(location: 0, length: ns.length))
                        if count > 0 {
                            replacedCount += count
                            updated = regex.stringByReplacingMatches(
                                in: updated,
                                range: NSRange(location: 0, length: ns.length),
                                withTemplate: NSRegularExpression.escapedTemplate(for: replacement)
                            )
                        }
                    }
                }
                if updated != original {
                    try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                }
            }
        }

        return SensitiveWordScanResult(
            projectPath: projectRoot.path,
            scannedFilesCount: files.count,
            keywordsCount: activeKeywords.count,
            hits: hits,
            replacedCount: replacedCount
        )
    }

    // MARK: 5. Batch Image Resize / Color Tint / Format Conversion & File AES-GCM Crypto

    public static func processImages(
        in inputURL: URL,
        outputDir: URL,
        scaleFactor: Double = 1.0,
        tintRed: Double? = nil,
        tintGreen: Double? = nil,
        tintBlue: Double? = nil,
        tintStrength: Double = 0.0,
        outputFormat: String = "png"
    ) throws -> BatchImageProcessResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: inputURL.path, isDirectory: &isDir) else {
            throw WorkbenchError.fileNotFound(inputURL.path)
        }
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let imageURLs: [URL]
        if isDir.boolValue {
            imageURLs = enumerateFiles(in: inputURL, extensions: ["png", "jpg", "jpeg", "tiff", "bmp"])
        } else {
            imageURLs = [inputURL]
        }

        let clampedScale = max(0.1, min(4.0, scaleFactor))
        let clampedStrength = max(0.0, min(1.0, tintStrength))
        let normalizedFmt = outputFormat.lowercased()
        let targetUTType: CFString
        let targetExt: String
        switch normalizedFmt {
        case "jpg", "jpeg":
            targetUTType = UTType.jpeg.identifier as CFString
            targetExt = "jpg"
        case "tiff", "tif":
            targetUTType = UTType.tiff.identifier as CFString
            targetExt = "tiff"
        default:
            targetUTType = UTType.png.identifier as CFString
            targetExt = "png"
        }

        var processed: [String] = []
        var skipped: [String] = []

        for imgURL in imageURLs {
            guard let source = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                skipped.append(imgURL.lastPathComponent)
                continue
            }

            let newW = max(1, Int(round(Double(cgImage.width) * clampedScale)))
            let newH = max(1, Int(round(Double(cgImage.height) * clampedScale)))
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: newW,
                height: newH,
                bitsPerComponent: 8,
                bytesPerRow: newW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                skipped.append(imgURL.lastPathComponent)
                continue
            }

            ctx.interpolationQuality = .high
            let rect = CGRect(x: 0, y: 0, width: newW, height: newH)
            ctx.draw(cgImage, in: rect)

            if clampedStrength > 0.001, let r = tintRed, let g = tintGreen, let b = tintBlue {
                ctx.setBlendMode(.sourceAtop)
                ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: clampedStrength))
                ctx.fill(rect)
            }

            guard let outImage = ctx.makeImage() else {
                skipped.append(imgURL.lastPathComponent)
                continue
            }

            let baseStem = imgURL.deletingPathExtension().lastPathComponent
            let dstURL = outputDir.appendingPathComponent("\(baseStem).\(targetExt)")
            guard let dest = CGImageDestinationCreateWithURL(dstURL as CFURL, targetUTType, 1, nil) else {
                skipped.append(imgURL.lastPathComponent)
                continue
            }
            CGImageDestinationAddImage(dest, outImage, nil)
            if CGImageDestinationFinalize(dest) {
                processed.append(dstURL.path)
            } else {
                skipped.append(imgURL.lastPathComponent)
            }
        }

        return BatchImageProcessResult(
            processedFiles: processed,
            outputDirectory: outputDir.path,
            skippedFiles: skipped
        )
    }

    public static func encryptOrDecryptFile(
        inputURL: URL,
        outputURL: URL,
        passphrase: String,
        decrypt: Bool
    ) throws {
        guard FileManager.default.fileExists(atPath: inputURL.path) else {
            throw WorkbenchError.fileNotFound(inputURL.path)
        }
        let raw = try Data(contentsOf: inputURL)
        let outData: Data
        if decrypt {
            outData = try OfflineResourceEncryptor.decryptData(raw, passphraseOrSeed: passphrase)
        } else {
            outData = try OfflineResourceEncryptor.encryptData(raw, passphraseOrSeed: passphrase)
        }
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try outData.write(to: outputURL, options: [.atomic])
    }

    // MARK: - Helpers

    private static func enumerateFiles(in root: URL, extensions: Set<String>) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent
            if name == ".git" || name == ".build" || name == "DerivedData" || name == "Pods"
                || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") || name.hasSuffix(".xcframework") {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isRegularFile == true else { continue }
            if extensions.contains(item.pathExtension.lowercased()) {
                results.append(item)
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func relativePath(of fileURL: URL, from root: URL) -> String {
        let stdRoot = root.standardizedFileURL.path
        let stdFile = fileURL.standardizedFileURL.path
        if stdFile.hasPrefix(stdRoot + "/") {
            return String(stdFile.dropFirst(stdRoot.count + 1))
        }
        return fileURL.lastPathComponent
    }

    private static func directoryByteSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: []) {
            for case let file as URL in enumerator {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }
}
