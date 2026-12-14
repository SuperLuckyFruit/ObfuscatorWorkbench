import Foundation
import WorkbenchModels

public struct VocabularyPack: Sendable, Equatable {
    public let name: String
    public var prefixes: [String]
    public var verbs: [String]
    public var nouns: [String]
    public var domains: [String]

    public init(
        name: String,
        prefixes: [String] = [],
        verbs: [String] = [],
        nouns: [String] = [],
        domains: [String] = []
    ) {
        self.name = name
        self.prefixes = prefixes
        self.verbs = verbs
        self.nouns = nouns
        self.domains = domains
    }

    public var isEmpty: Bool {
        prefixes.isEmpty && verbs.isEmpty && nouns.isEmpty && domains.isEmpty
    }
}

public final class VocabularyEngine: Sendable {
    public static let builtinPackName = "builtin_default"

    private let database: ProfileDatabase?

    public init(database: ProfileDatabase? = nil) {
        self.database = database
    }

    // MARK: - Loading Built-in Vocabulary

    @discardableResult
    public func loadDefaultVocabulary() throws -> VocabularyPack {
        let pack = try Self.loadBuiltinPackFromResources()
        if let database {
            let records = Self.records(from: pack)
            try database.upsertVocabTokens(records)
        }
        return pack
    }

    public static func loadBuiltinPackFromResources() throws -> VocabularyPack {
        let prefixes = try loadTokenLines(fileName: "prefixes.txt")
        let verbs = try loadTokenLines(fileName: "verbs.txt")
        let nouns = try loadTokenLines(fileName: "nouns.txt")
        let domains = try loadTokenLines(fileName: "domains.txt")
        return VocabularyPack(
            name: builtinPackName,
            prefixes: prefixes,
            verbs: verbs,
            nouns: nouns,
            domains: domains
        )
    }

    public func loadPack(named packName: String) throws -> VocabularyPack {
        if let database {
            let rows = try database.listVocabTokens(packName: packName)
            if !rows.isEmpty {
                return Self.pack(named: packName, from: rows)
            }
            if packName == Self.builtinPackName {
                return try loadDefaultVocabulary()
            }
            // Custom pack not found in DB: fall back to builtin_default loaded in DB.
            return try loadDefaultVocabulary()
        }
        return try Self.loadBuiltinPackFromResources()
    }

    // MARK: - Reference Project Extraction

    @discardableResult
    public func extractVocabulary(from directory: URL, packName: String) throws -> [VocabTokenRecord] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw WorkbenchError.fileNotFound(directory.path)
        }

        let supportedExtensions: Set<String> = [
            "swift", "h", "m", "mm", "c", "cpp", "cc", "hpp",
            "dart", "js", "ts", "tsx", "jsx", "cs", "lua"
        ]
        let skippedDirs: Set<String> = [
            ".git", ".build", "DerivedData", "node_modules", "Pods", "Carthage", "build"
        ]

        var prefixes = Set<String>()
        var verbs = Set<String>()
        var nouns = Set<String>()
        var domains = Set<String>()

        let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        while let itemURL = enumerator?.nextObject() as? URL {
            let resourceValues = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if resourceValues?.isDirectory == true {
                if skippedDirs.contains(itemURL.lastPathComponent) || itemURL.lastPathComponent.hasSuffix(".xcarchive") {
                    enumerator?.skipDescendants()
                }
                continue
            }
            guard resourceValues?.isRegularFile == true else { continue }
            guard supportedExtensions.contains(itemURL.pathExtension.lowercased()) else { continue }
            guard let content = try? String(contentsOf: itemURL, encoding: .utf8) else { continue }

            let identifiers = Self.extractIdentifiers(from: content)
            for ident in identifiers {
                let parts = Self.splitIdentifierTokens(ident)
                guard !parts.isEmpty else { continue }

                for (index, rawPart) in parts.enumerated() {
                    let lower = rawPart.lowercased()
                    guard lower.count >= 3, lower.count <= 24 else { continue }
                    guard !Self.stopWords.contains(lower) else { continue }
                    guard rawPart.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }

                    let startsLower = ident.first?.isLowercase ?? false
                    let startsUpper = ident.first?.isUppercase ?? false

                    if index == 0 && startsLower {
                        verbs.insert(lower)
                    } else if index == 0 && startsUpper && parts.count >= 2 {
                        prefixes.insert(Self.capitalizedToken(rawPart))
                        if parts.count >= 3 {
                            domains.insert(Self.capitalizedToken(rawPart))
                        }
                    } else {
                        nouns.insert(Self.capitalizedToken(rawPart))
                    }
                }
            }
        }

        var records: [VocabTokenRecord] = []
        for token in prefixes.sorted() {
            records.append(VocabTokenRecord(packName: packName, role: .prefix, token: token))
        }
        for token in verbs.sorted() {
            records.append(VocabTokenRecord(packName: packName, role: .verb, token: token))
        }
        for token in nouns.sorted() {
            records.append(VocabTokenRecord(packName: packName, role: .noun, token: token))
        }
        for token in domains.sorted() {
            records.append(VocabTokenRecord(packName: packName, role: .domain, token: token))
        }

        if let database, !records.isEmpty {
            try database.upsertVocabTokens(records)
        }
        return records
    }

    // MARK: - Identifier Generation

    public func generateIdentifier(
        for originalName: String,
        kind: SymbolKind,
        language: SymbolLanguage = .swift,
        strategy: NamingStrategy = .naturalVocabulary,
        packName: String = VocabularyEngine.builtinPackName,
        customPrefix: String = "",
        prng: inout SeededPRNG,
        usedIdentifiers: inout Set<String>
    ) throws -> String {
        if strategy == .equalLengthRandom {
            return try Self.generateEqualLengthIdentifier(
                matching: originalName,
                language: language,
                kind: kind,
                prng: &prng,
                usedIdentifiers: &usedIdentifiers
            )
        }

        let primaryPack = try loadPack(named: packName)
        let fallbackPack = (packName == Self.builtinPackName) ? primaryPack : try Self.loadBuiltinPackFromResources()

        let prefixes = primaryPack.prefixes.isEmpty ? fallbackPack.prefixes : primaryPack.prefixes
        let verbs = primaryPack.verbs.isEmpty ? fallbackPack.verbs : primaryPack.verbs
        let nouns = primaryPack.nouns.isEmpty ? fallbackPack.nouns : primaryPack.nouns
        let domains = primaryPack.domains.isEmpty ? fallbackPack.domains : primaryPack.domains

        let cleanPrefix = Self.sanitizeIdentifierPrefix(customPrefix)

        // Preserve ObjC selector colon count for multi-part / trailing-colon ObjC methods.
        if language == .objc, kind == .method, originalName.contains(":") {
            return generateObjCSelector(
                matching: originalName,
                strategy: strategy,
                cleanPrefix: cleanPrefix,
                prefixes: prefixes,
                verbs: verbs,
                nouns: nouns,
                domains: domains,
                prng: &prng,
                usedIdentifiers: &usedIdentifiers
            )
        }

        for attempt in 0..<256 {
            let candidate = buildCandidate(
                kind: kind,
                strategy: strategy,
                cleanPrefix: cleanPrefix,
                prefixes: prefixes,
                verbs: verbs,
                nouns: nouns,
                domains: domains,
                attempt: attempt,
                prng: &prng
            )
            if isAcceptable(candidate: candidate, originalName: originalName, usedIdentifiers: usedIdentifiers) {
                usedIdentifiers.insert(candidate)
                return candidate
            }
        }

        // Guaranteed deterministic fallback if vocabulary space is exhausted.
        for _ in 0..<512 {
            let suffixNum = prng.nextInt(upperBound: 999_999)
            let base = buildCandidate(
                kind: kind,
                strategy: strategy,
                cleanPrefix: cleanPrefix,
                prefixes: prefixes,
                verbs: verbs,
                nouns: nouns,
                domains: domains,
                attempt: 32,
                prng: &prng
            )
            let candidate = "\(base)\(suffixNum)"
            if isAcceptable(candidate: candidate, originalName: originalName, usedIdentifiers: usedIdentifiers) {
                usedIdentifiers.insert(candidate)
                return candidate
            }
        }

        throw WorkbenchError.invalidArguments("Unable to generate unique identifier for '\(originalName)'")
    }

    public static func generateEqualLengthIdentifier(
        matching originalName: String,
        language: SymbolLanguage = .swift,
        kind: SymbolKind = .class,
        prng: inout SeededPRNG,
        usedIdentifiers: inout Set<String>
    ) throws -> String {
        let targetByteLength = originalName.utf8.count
        guard targetByteLength > 0 else {
            throw WorkbenchError.invalidArguments("Cannot generate equal-length identifier for empty symbol name")
        }

        if language == .objc, kind == .method, originalName.contains(":") {
            return try generateEqualLengthObjCSelector(
                matching: originalName,
                prng: &prng,
                usedIdentifiers: &usedIdentifiers
            )
        }

        let upperLetters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let lowerLetters = Array("abcdefghijklmnopqrstuvwxyz")
        let allLetters = upperLetters + lowerLetters
        let bodyChars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

        let firstByte = originalName.utf8.first
        let preferUpper = firstByte.map { $0 >= 65 && $0 <= 90 } ?? (kind == .class || kind == .protocol || kind == .enum)
        let preferLower = firstByte.map { $0 >= 97 && $0 <= 122 } ?? false

        for _ in 0..<1024 {
            var chars: [Character] = []
            chars.reserveCapacity(targetByteLength)

            let firstPool = preferUpper ? upperLetters : (preferLower ? lowerLetters : allLetters)
            chars.append(prng.pick(from: firstPool) ?? "a")

            if targetByteLength > 1 {
                for _ in 1..<targetByteLength {
                    chars.append(prng.pick(from: bodyChars) ?? "x")
                }
            }

            let candidate = String(chars)
            if candidate.utf8.count == targetByteLength,
               candidate != originalName,
               !usedIdentifiers.contains(candidate),
               !stopWords.contains(candidate.lowercased()) {
                usedIdentifiers.insert(candidate)
                return candidate
            }
        }

        throw WorkbenchError.equalLengthViolation(original: originalName, mapped: "")
    }

    // MARK: - Private Helpers

    private static func generateEqualLengthObjCSelector(
        matching originalName: String,
        prng: inout SeededPRNG,
        usedIdentifiers: inout Set<String>
    ) throws -> String {
        let targetByteLength = originalName.utf8.count
        let parts = originalName.split(separator: ":", omittingEmptySubsequences: false)
        let lowerLetters = Array("abcdefghijklmnopqrstuvwxyz")
        let bodyChars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

        for _ in 0..<1024 {
            var rebuiltSegments: [String] = []
            var valid = true
            for (idx, part) in parts.enumerated() {
                let segLen = String(part).utf8.count
                if idx == parts.count - 1 && segLen == 0 {
                    rebuiltSegments.append("")
                    continue
                }
                if segLen == 0 {
                    valid = false
                    break
                }
                var chars: [Character] = [prng.pick(from: lowerLetters) ?? "a"]
                if segLen > 1 {
                    for _ in 1..<segLen {
                        chars.append(prng.pick(from: bodyChars) ?? "x")
                    }
                }
                rebuiltSegments.append(String(chars))
            }
            guard valid else { break }
            let candidate = rebuiltSegments.joined(separator: ":")
            if candidate.utf8.count == targetByteLength,
               candidate != originalName,
               !usedIdentifiers.contains(candidate) {
                usedIdentifiers.insert(candidate)
                return candidate
            }
        }

        // Fallback if internal empty colon segment existed: preserve trailing colon only.
        let hasTrailingColon = originalName.hasSuffix(":")
        let prefixLen = targetByteLength - (hasTrailingColon ? 1 : 0)
        if prefixLen >= 1 {
            for _ in 0..<512 {
                var chars: [Character] = [prng.pick(from: lowerLetters) ?? "a"]
                if prefixLen > 1 {
                    for _ in 1..<prefixLen {
                        chars.append(prng.pick(from: bodyChars) ?? "x")
                    }
                }
                let candidate = String(chars) + (hasTrailingColon ? ":" : "")
                if candidate.utf8.count == targetByteLength,
                   candidate != originalName,
                   !usedIdentifiers.contains(candidate) {
                    usedIdentifiers.insert(candidate)
                    return candidate
                }
            }
        }

        throw WorkbenchError.equalLengthViolation(original: originalName, mapped: "")
    }

    private func generateObjCSelector(
        matching originalName: String,
        strategy: NamingStrategy,
        cleanPrefix: String,
        prefixes: [String],
        verbs: [String],
        nouns: [String],
        domains: [String],
        prng: inout SeededPRNG,
        usedIdentifiers: inout Set<String>
    ) -> String {
        let parts = originalName.split(separator: ":", omittingEmptySubsequences: false)
        let hasTrailingColon = originalName.hasSuffix(":")
        let segmentCount = hasTrailingColon ? max(1, parts.count - 1) : parts.count

        for attempt in 0..<256 {
            var segments: [String] = []
            segments.reserveCapacity(segmentCount)
            for idx in 0..<segmentCount {
                let seg: String
                if idx == 0 {
                    seg = buildCandidate(
                        kind: .method,
                        strategy: strategy,
                        cleanPrefix: cleanPrefix,
                        prefixes: prefixes,
                        verbs: verbs,
                        nouns: nouns,
                        domains: domains,
                        attempt: attempt,
                        prng: &prng
                    )
                } else {
                    let prep = prng.pick(from: ["with", "for", "from", "into", "using"]) ?? "with"
                    let noun = Self.capitalizedToken(prng.pick(from: nouns) ?? "Item")
                    seg = "\(prep)\(noun)"
                }
                segments.append(seg)
            }
            let candidate = segments.joined(separator: ":") + (hasTrailingColon ? ":" : "")
            if isAcceptable(candidate: candidate, originalName: originalName, usedIdentifiers: usedIdentifiers) {
                usedIdentifiers.insert(candidate)
                return candidate
            }
        }

        let fallback = buildCandidate(
            kind: .method,
            strategy: strategy,
            cleanPrefix: cleanPrefix,
            prefixes: prefixes,
            verbs: verbs,
            nouns: nouns,
            domains: domains,
            attempt: 32,
            prng: &prng
        ) + "\(prng.nextInt(upperBound: 9999))" + (hasTrailingColon ? ":" : "")
        usedIdentifiers.insert(fallback)
        return fallback
    }

    private func buildCandidate(
        kind: SymbolKind,
        strategy: NamingStrategy,
        cleanPrefix: String,
        prefixes: [String],
        verbs: [String],
        nouns: [String],
        domains: [String],
        attempt: Int,
        prng: inout SeededPRNG
    ) -> String {
        let prefixWord = Self.capitalizedToken(prng.pick(from: prefixes) ?? "Meadow")
        let domainWord = Self.capitalizedToken(prng.pick(from: domains) ?? "Catalog")
        let nounWord = Self.capitalizedToken(prng.pick(from: nouns) ?? "Registry")
        let verbWord = (prng.pick(from: verbs) ?? "fetch").lowercased()
        let secondNoun = Self.capitalizedToken(prng.pick(from: nouns) ?? "Entry")

        let useThreeParts = attempt >= 16

        switch kind {
        case .class, .protocol, .enum:
            switch strategy {
            case .prefixSuffix:
                let effPrefix = cleanPrefix.isEmpty ? prefixWord : Self.capitalizedToken(cleanPrefix)
                return useThreeParts ? "\(effPrefix)\(domainWord)\(nounWord)" : "\(effPrefix)\(nounWord)"
            case .naturalVocabulary, .customPack, .equalLengthRandom:
                if useThreeParts {
                    return "\(prefixWord)\(domainWord)\(nounWord)"
                }
                if prng.nextInt(upperBound: 2) == 0 {
                    return "\(prefixWord)\(nounWord)"
                } else {
                    return "\(domainWord)\(nounWord)"
                }
            }

        case .method, .property, .localVar:
            switch strategy {
            case .prefixSuffix:
                let effPrefix = cleanPrefix.isEmpty ? verbWord : Self.lowercasedPrefix(cleanPrefix)
                return useThreeParts ? "\(effPrefix)\(domainWord)\(nounWord)" : "\(effPrefix)\(Self.capitalizedToken(verbWord))\(nounWord)"
            case .naturalVocabulary, .customPack, .equalLengthRandom:
                if useThreeParts {
                    return "\(verbWord)\(domainWord)\(nounWord)"
                }
                if kind == .property || kind == .localVar {
                    if prng.nextInt(upperBound: 2) == 0 {
                        return "\(Self.lowercasedPrefix(prefixWord))\(nounWord)"
                    } else {
                        return "\(verbWord)\(secondNoun)"
                    }
                } else {
                    return "\(verbWord)\(nounWord)"
                }
            }

        case .macro:
            let p = (cleanPrefix.isEmpty ? prefixWord : cleanPrefix).uppercased()
            let n = nounWord.uppercased()
            let d = domainWord.uppercased()
            return useThreeParts ? "\(p)_\(d)_\(n)" : "\(p)_\(n)"
        }
    }

    private func isAcceptable(candidate: String, originalName: String, usedIdentifiers: Set<String>) -> Bool {
        guard !candidate.isEmpty,
              candidate != originalName,
              !usedIdentifiers.contains(candidate),
              !Self.stopWords.contains(candidate.lowercased()) else {
            return false
        }
        return true
    }

    private static func loadTokenLines(fileName: String) throws -> [String] {
        let url = try ResourceLocator.defaultVocabularyURL(named: fileName)
        let content = try String(contentsOf: url, encoding: .utf8)
        return content
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private static func records(from pack: VocabularyPack) -> [VocabTokenRecord] {
        var records: [VocabTokenRecord] = []
        for token in pack.prefixes {
            records.append(VocabTokenRecord(packName: pack.name, role: .prefix, token: token))
        }
        for token in pack.verbs {
            records.append(VocabTokenRecord(packName: pack.name, role: .verb, token: token))
        }
        for token in pack.nouns {
            records.append(VocabTokenRecord(packName: pack.name, role: .noun, token: token))
        }
        for token in pack.domains {
            records.append(VocabTokenRecord(packName: pack.name, role: .domain, token: token))
        }
        return records
    }

    private static func pack(named name: String, from records: [VocabTokenRecord]) -> VocabularyPack {
        var prefixes: [String] = []
        var verbs: [String] = []
        var nouns: [String] = []
        var domains: [String] = []

        for row in records {
            switch row.role {
            case VocabRole.prefix.rawValue:
                prefixes.append(row.token)
            case VocabRole.verb.rawValue:
                verbs.append(row.token)
            case VocabRole.noun.rawValue:
                nouns.append(row.token)
            case VocabRole.domain.rawValue:
                domains.append(row.token)
            default:
                nouns.append(row.token)
            }
        }
        return VocabularyPack(name: name, prefixes: prefixes, verbs: verbs, nouns: nouns, domains: domains)
    }

    public static func extractIdentifiers(from sourceText: String) -> [String] {
        var result: [String] = []
        var current = ""
        for scalar in sourceText.unicodeScalars {
            let isIdentStart = (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122) || scalar.value == 95
            let isIdentCont = isIdentStart || (scalar.value >= 48 && scalar.value <= 57)
            if current.isEmpty {
                if isIdentStart {
                    current.unicodeScalars.append(scalar)
                }
            } else if isIdentCont {
                current.unicodeScalars.append(scalar)
            } else {
                result.append(current)
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    public static func splitIdentifierTokens(_ identifier: String) -> [String] {
        let snakeParts = identifier.split(separator: "_").map(String.init)
        var tokens: [String] = []
        for part in snakeParts where !part.isEmpty {
            let chars = Array(part)
            var start = 0
            for i in 1..<chars.count {
                let prev = chars[i - 1]
                let curr = chars[i]
                let nextIsLower = (i + 1 < chars.count) ? chars[i + 1].isLowercase : false

                let boundaryLowerToUpper = prev.isLowercase && curr.isUppercase
                let boundaryAcronymEnd = prev.isUppercase && curr.isUppercase && nextIsLower
                let boundaryDigitTransition = prev.isNumber != curr.isNumber

                if boundaryLowerToUpper || boundaryAcronymEnd || boundaryDigitTransition {
                    let slice = String(chars[start..<i])
                    if !slice.isEmpty {
                        tokens.append(slice)
                    }
                    start = i
                }
            }
            let tail = String(chars[start..<chars.count])
            if !tail.isEmpty {
                tokens.append(tail)
            }
        }
        return tokens
    }

    private static func capitalizedToken(_ token: String) -> String {
        guard let first = token.first else { return token }
        return String(first).uppercased() + token.dropFirst()
    }

    private static func lowercasedPrefix(_ token: String) -> String {
        guard let first = token.first else { return token }
        return String(first).lowercased() + token.dropFirst()
    }

    private static func sanitizeIdentifierPrefix(_ raw: String) -> String {
        let filtered = raw.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard let first = filtered.first else { return "" }
        if first.isNumber {
            return "P" + filtered
        }
        return filtered
    }

    private static let stopWords: Set<String> = [
        "func", "class", "struct", "enum", "protocol", "import", "return", "void", "self", "super",
        "true", "false", "null", "nil", "const", "static", "public", "private", "internal", "fileprivate",
        "open", "override", "final", "async", "await", "throw", "throws", "rethrows", "catch", "try",
        "switch", "case", "break", "continue", "default", "while", "for", "else", "guard", "defer",
        "typealias", "extension", "where", "init", "deinit", "var", "let", "int", "float", "double",
        "bool", "string", "char", "byte", "long", "short", "signed", "unsigned", "typedef", "sizeof",
        "include", "define", "ifdef", "ifndef", "endif", "pragma", "interface", "implementation",
        "property", "synthesize", "dynamic", "nonatomic", "atomic", "strong", "weak", "copy", "assign",
        "readonly", "readwrite", "nullable", "nonnull", "sel", "imp", "yes", "no", "this", "new",
        "delete", "export", "function", "extends", "implements", "abstract", "virtual", "override",
        "namespace", "using", "operator", "inout", "mutating", "nonmutating", "required", "convenience"
    ]
}
