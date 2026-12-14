import Foundation
import ProfileStore
import WorkbenchModels

public struct FlutterAdapter: LanguageAdapter {
    public let stackKind: ProjectKind = .flutter
    public let supportedLanguages: [SymbolLanguage] = [.dart, .swift, .objc, .cCpp]

    public init() {}

    public func detect(in projectRoot: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: projectRoot.appendingPathComponent("pubspec.yaml").path) {
            return true
        }
        let dartFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["dart"])
        return !dartFiles.isEmpty
    }

    public func scanSymbols(in projectRoot: URL, systemSymbols: SystemSymbolFilter) async throws -> [SymbolCandidate] {
        var candidates: [SymbolCandidate] = []
        var seenIDs = Set<String>()

        let dartFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["dart"])
        let dartLexer = PureSwiftDartProcessor()

        for fileURL in dartFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            guard let source = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for cand in dartLexer.scanSymbols(in: source, relativePath: rel, systemSymbols: systemSymbols) {
                if seenIDs.insert(cand.id).inserted {
                    candidates.append(cand)
                }
            }
        }

        // Delegate ios/Runner native sources if present
        let iosDir = projectRoot.appendingPathComponent("ios")
        if FileManager.default.fileExists(atPath: iosDir.path) {
            let nativeAdapter = IOSNativeAdapter()
            let nativeCandidates = try await nativeAdapter.scanSymbols(in: iosDir, systemSymbols: systemSymbols)
            for var nc in nativeCandidates {
                if let sf = nc.sourceFile {
                    nc.sourceFile = "ios/\(sf)"
                }
                nc.referencedInFiles = nc.referencedInFiles.map { "ios/\($0)" }
                if seenIDs.insert(nc.id).inserted {
                    candidates.append(nc)
                }
            }
        }

        return candidates
    }

    public func applyTransform(plan: SourceTransformPlan, in projectRoot: URL) async throws -> SourceTransformResult {
        let systemSymbols = SystemSymbolFilter.shared
        let whitelist = WhitelistEngine(rules: plan.excludedPatterns)
        let dartProcessor = PureSwiftDartProcessor()

        var classMap: [String: String] = [:]
        var methodMap: [String: String] = [:]
        var propMap: [String: String] = [:]
        var localMap: [String: String] = [:]
        var applied: [SymbolMappingEntry] = []

        for entry in plan.symbolMappings where entry.language == .dart && !entry.excluded {
            guard !whitelist.isSymbolWhitelisted(name: entry.originalName, kind: entry.symbolKind, sourceFile: entry.sourceFile),
                  !systemSymbols.isSystemSymbol(entry.originalName, language: .dart),
                  !Self.dartBridgeExemptNames.contains(entry.originalName) else {
                continue
            }
            switch entry.symbolKind {
            case .class, .enum, .protocol:
                if plan.options.renameClasses {
                    classMap[entry.originalName] = entry.obfuscatedName
                    applied.append(entry)
                }
            case .method:
                if plan.options.renameMethods {
                    methodMap[entry.originalName] = entry.obfuscatedName
                    applied.append(entry)
                }
            case .property:
                if plan.options.renameProperties {
                    propMap[entry.originalName] = entry.obfuscatedName
                    applied.append(entry)
                }
            case .localVar:
                if plan.options.renameLocalVariables {
                    localMap[entry.originalName] = entry.obfuscatedName
                    applied.append(entry)
                }
            case .macro:
                break
            }
        }

        var transformedFiles: [String] = []
        var warnings: [String] = []

        let dartFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["dart"])
        for fileURL in dartFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(rel) { continue }
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            let rewritten = dartProcessor.rewrite(
                source: original,
                classMap: classMap,
                methodMap: methodMap,
                propertyMap: propMap,
                localVarMap: localMap,
                resourceMappings: plan.resourceMappings,
                encryptStrings: plan.options.encryptStrings,
                stripComments: plan.options.stripComments,
                injectDeadCode: plan.options.antiDCEInjection,
                seed: plan.obfuscationSeed + ":" + rel,
                systemSymbols: systemSymbols
            )
            if rewritten != original {
                try rewritten.write(to: fileURL, atomically: true, encoding: .utf8)
                transformedFiles.append(rel)
            }
        }

        // Sync pubspec.yaml `assets:` entries when resourceMappings exist
        let pubspecURL = projectRoot.appendingPathComponent("pubspec.yaml")
        if !plan.resourceMappings.isEmpty,
           let pubspecText = try? String(contentsOf: pubspecURL, encoding: .utf8) {
            var updatedPubspec = pubspecText
            for rm in plan.resourceMappings where rm.originalPath != rm.obfuscatedPath {
                updatedPubspec = updatedPubspec.replacingOccurrences(of: rm.originalPath, with: rm.obfuscatedPath)
            }
            if updatedPubspec != pubspecText {
                try updatedPubspec.write(to: pubspecURL, atomically: true, encoding: .utf8)
                transformedFiles.append("pubspec.yaml")
            }
        }

        // Delegate ios/Runner native files to IOSNativeAdapter
        var codablePatched: [String] = []
        var bridgedSynced: [String] = []
        let iosDir = projectRoot.appendingPathComponent("ios")
        if FileManager.default.fileExists(atPath: iosDir.path) {
            let nativeMappings = plan.symbolMappings.filter { $0.language == .swift || $0.language == .objc || $0.language == .cCpp }
            if !nativeMappings.isEmpty || plan.options.stripComments {
                var iosPlan = plan
                iosPlan.symbolMappings = nativeMappings
                let nativeResult = try await IOSNativeAdapter().applyTransform(plan: iosPlan, in: iosDir)
                transformedFiles.append(contentsOf: nativeResult.transformedFiles.map { "ios/\($0)" })
                applied.append(contentsOf: nativeResult.symbolMappingsApplied)
                codablePatched.append(contentsOf: nativeResult.codableTypesPatched)
                bridgedSynced.append(contentsOf: nativeResult.bridgedSymbolsSynced)
                warnings.append(contentsOf: nativeResult.warnings)
            }
        }

        return SourceTransformResult(
            transformedFiles: Array(Set(transformedFiles)).sorted(),
            symbolMappingsApplied: applied,
            codableTypesPatched: codablePatched,
            bridgedSymbolsSynced: bridgedSynced,
            warnings: warnings
        )
    }

    static let dartBridgeExemptNames: Set<String> = [
        "fromJson", "toJson", "MethodChannel", "EventChannel", "BasicMessageChannel",
        "invokeMethod", "setMethodCallHandler", "main", "build", "initState", "dispose"
    ]
}

// MARK: - Pure-Swift Dart Lexer & Rewriter

struct PureSwiftDartProcessor: Sendable {
    enum TokenKind: Equatable {
        case identifier
        case string
        case number
        case lineComment
        case blockComment
        case whitespace
        case newline
        case punctuation
    }

    struct Token: Equatable {
        let kind: TokenKind
        let text: String
        let line: Int
    }

    func scanSymbols(
        in source: String,
        relativePath: String,
        systemSymbols: SystemSymbolFilter
    ) -> [SymbolCandidate] {
        let tokens = tokenize(source)
        let nonTrivia = tokens.filter {
            switch $0.kind {
            case .whitespace, .newline, .lineComment, .blockComment: return false
            default: return true
            }
        }

        var candidates: [SymbolCandidate] = []
        var seen = Set<String>()

        func add(name: String, kind: SymbolKind, line: Int, flags: [SymbolRiskFlag] = [], excluded: Bool = false) {
            guard !name.isEmpty,
                  !systemSymbols.isSystemSymbol(name, language: .dart) else { return }
            let key = "\(kind.rawValue):\(name)"
            guard seen.insert(key).inserted else { return }
            candidates.append(SymbolCandidate(
                id: "dart:\(relativePath):\(kind.rawValue):\(name)",
                language: .dart,
                kind: kind,
                originalName: name,
                riskFlags: flags,
                excluded: excluded,
                sourceFile: relativePath,
                sourceLine: line,
                referencedInFiles: [relativePath]
            ))
        }

        var braceDepth = 0
        var pendingEntryPoint = false

        var i = 0
        while i < nonTrivia.count {
            let tok = nonTrivia[i]
            if tok.text == "{" { braceDepth += 1; i += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); i += 1; continue }

            // Detect @pragma('vm:entry-point')
            if tok.text == "@", i + 1 < nonTrivia.count && nonTrivia[i + 1].text == "pragma" {
                var j = i + 2
                while j < nonTrivia.count && nonTrivia[j].text != ")" {
                    if nonTrivia[j].text.contains("vm:entry-point") {
                        pendingEntryPoint = true
                    }
                    j += 1
                }
                i = j + 1
                continue
            }

            if tok.kind == .identifier {
                if ["class", "mixin", "enum", "extension"].contains(tok.text),
                   i + 1 < nonTrivia.count, nonTrivia[i + 1].kind == .identifier {
                    let name = nonTrivia[i + 1].text
                    let kind: SymbolKind = tok.text == "enum" ? .enum : .class
                    let flags: [SymbolRiskFlag] = pendingEntryPoint ? [.crossPlatformBridge] : []
                    add(name: name, kind: kind, line: nonTrivia[i + 1].line, flags: flags, excluded: pendingEntryPoint)
                    pendingEntryPoint = false
                    i += 2
                    continue
                }

                // Method declaration: `<returnType?> name(...) { | async | => | ;` at top/class level
                if tok.kind == .identifier,
                   i + 1 < nonTrivia.count, nonTrivia[i + 1].text == "(",
                   i > 0, !["if", "for", "while", "switch", "catch", "return", "new", "const", "await", ".", "=", ":"].contains(nonTrivia[i - 1].text),
                   braceDepth <= 1 {
                    let prev = nonTrivia[i - 1]
                    let prevIsReturnTypeOrModifier = prev.kind == .identifier || [">", "?"].contains(prev.text)
                    if prevIsReturnTypeOrModifier,
                       let afterParen = skipDartParens(in: nonTrivia, openIndex: i + 1),
                       afterParen < nonTrivia.count,
                       ["{", "async", "sync", "=>", ";"].contains(nonTrivia[afterParen].text) {
                        let isBridge = FlutterAdapter.dartBridgeExemptNames.contains(tok.text) || pendingEntryPoint
                        let flags: [SymbolRiskFlag] = isBridge ? [.crossPlatformBridge] : []
                        add(name: tok.text, kind: .method, line: tok.line, flags: flags, excluded: isBridge)
                        pendingEntryPoint = false
                    }
                }

                // Field / local variable: `(final|var|late|String|int|double|bool) ident (=|;)`
                if ["final", "var", "late"].contains(tok.text) {
                    var nameIdx = i + 1
                    if nameIdx + 1 < nonTrivia.count && nonTrivia[nameIdx].kind == .identifier && nonTrivia[nameIdx + 1].kind == .identifier {
                        nameIdx += 1
                    }
                    if nameIdx < nonTrivia.count && nonTrivia[nameIdx].kind == .identifier {
                        let name = nonTrivia[nameIdx].text
                        let kind: SymbolKind = braceDepth <= 1 ? .property : .localVar
                        let flags: [SymbolRiskFlag] = pendingEntryPoint ? [.crossPlatformBridge] : []
                        add(name: name, kind: kind, line: nonTrivia[nameIdx].line, flags: flags, excluded: pendingEntryPoint)
                        pendingEntryPoint = false
                    }
                }
            }
            i += 1
        }

        return candidates
    }

    private func skipDartParens(in tokens: [Token], openIndex: Int) -> Int? {
        guard openIndex < tokens.count && tokens[openIndex].text == "(" else { return nil }
        var depth = 0
        var idx = openIndex
        while idx < tokens.count {
            if tokens[idx].text == "(" { depth += 1 }
            else if tokens[idx].text == ")" {
                depth -= 1
                if depth == 0 { return idx + 1 }
            }
            idx += 1
        }
        return nil
    }

    func rewrite(
        source: String,
        classMap: [String: String],
        methodMap: [String: String],
        propertyMap: [String: String],
        localVarMap: [String: String],
        resourceMappings: [ResourceMappingEntry],
        encryptStrings: Bool,
        stripComments: Bool,
        injectDeadCode: Bool,
        seed: String,
        systemSymbols: SystemSymbolFilter
    ) -> String {
        let tokens = tokenize(source)
        let nonTriviaIndices = tokens.indices.filter { idx in
            switch tokens[idx].kind {
            case .whitespace, .newline, .lineComment, .blockComment: return false
            default: return true
            }
        }
        var ntPosByTok: [Int: Int] = [:]
        for (pos, tIdx) in nonTriviaIndices.enumerated() { ntPosByTok[tIdx] = pos }

        func nt(_ pos: Int) -> Token? {
            guard pos >= 0 && pos < nonTriviaIndices.count else { return nil }
            return tokens[nonTriviaIndices[pos]]
        }

        var prng = SeededPRNG(seed: seed)
        let xorKey = prng.nextInt(upperBound: 120) + 19
        let decoderName = "_owDecode\(abs(prng.nextInt(upperBound: 8999)) + 1000)"
        var encodedStringCount = 0
        var hasDartConvertImport = source.contains("import 'dart:convert'") || source.contains("import \"dart:convert\"")

        var constBraceDepth = 0
        var inConstStatement = false
        var out = ""
        out.reserveCapacity(source.count)

        for (tIdx, tok) in tokens.enumerated() {
            switch tok.kind {
            case .lineComment:
                if stripComments { continue }
                out.append(tok.text)

            case .blockComment:
                if stripComments {
                    out.append(" ")
                    continue
                }
                out.append(tok.text)

            case .identifier:
                if tok.text == "const" {
                    inConstStatement = true
                }
                if systemSymbols.isSystemSymbol(tok.text, language: .dart) || FlutterAdapter.dartBridgeExemptNames.contains(tok.text) {
                    out.append(tok.text)
                    continue
                }
                if let mapped = classMap[tok.text] ?? methodMap[tok.text] ?? propertyMap[tok.text] ?? localVarMap[tok.text] {
                    out.append(mapped)
                } else {
                    out.append(tok.text)
                }

            case .punctuation:
                if tok.text == ";" || tok.text == "\n" {
                    inConstStatement = false
                }
                if tok.text == "{" && inConstStatement { constBraceDepth += 1 }
                if tok.text == "}" && constBraceDepth > 0 { constBraceDepth -= 1 }
                out.append(tok.text)

            case .string:
                var stringVal = unquoteDartString(tok.text)
                // Sync asset paths first
                if let val = stringVal {
                    var replaced = val
                    for rm in resourceMappings where rm.originalPath != rm.obfuscatedPath {
                        replaced = replaced.replacingOccurrences(of: rm.originalPath, with: rm.obfuscatedPath)
                    }
                    stringVal = replaced
                }

                let ntPos = ntPosByTok[tIdx]
                let skipEncrypt = isProtectedDartStringContext(
                    rawToken: tok.text,
                    unquoted: stringVal,
                    ntPos: ntPos,
                    nt: nt,
                    inConst: inConstStatement || constBraceDepth > 0
                )

                if encryptStrings, !skipEncrypt, let plain = stringVal, !plain.isEmpty {
                    let bytes = Array(plain.utf8).map { Int($0) ^ xorKey }
                    encodedStringCount += 1
                    out.append("\(decoderName)(const <int>[\(bytes.map(String.init).joined(separator: ","))])")
                } else if let plain = stringVal, plain != unquoteDartString(tok.text) {
                    let q = tok.text.first ?? "'"
                    out.append("\(q)\(plain)\(q)")
                } else {
                    out.append(tok.text)
                }

            default:
                out.append(tok.text)
            }
        }

        if encodedStringCount > 0 {
            let helper = """
            String \(decoderName)(List<int> data) {
              return utf8.decode(data.map((b) => b ^ \(xorKey)).toList());
            }
            """
            if !hasDartConvertImport {
                out = "import 'dart:convert';\n" + out
                hasDartConvertImport = true
            }
            out = out + "\n\n" + helper + "\n"
        }

        if injectDeadCode {
            let helperClass = "final class _OwShadowVault\(abs(prng.nextInt(upperBound: 8999)) + 1000) { static int computeMask(int v) => (v ^ \(xorKey)) + 1; }\n"
            out = out + "\n" + helperClass
        }

        return out
    }

    private func isProtectedDartStringContext(
        rawToken: String,
        unquoted: String?,
        ntPos: Int?,
        nt: (Int) -> Token?,
        inConst: Bool
    ) -> Bool {
        if inConst { return true }
        if rawToken.hasPrefix("r\"") || rawToken.hasPrefix("r'") || rawToken.hasPrefix("\"\"\"") || rawToken.hasPrefix("'''") {
            return true
        }
        // Skip Dart string interpolation `$foo` or `${foo}`
        if rawToken.contains("$") { return true }
        guard let unquoted, !unquoted.isEmpty else { return true }

        if let ntPos {
            if let prev = nt(ntPos - 1) {
                if ["import", "export", "part", "case", "const"].contains(prev.text) {
                    return true
                }
                if prev.text == "(" {
                    if let p2 = nt(ntPos - 2) {
                        if ["MethodChannel", "EventChannel", "BasicMessageChannel", "invokeMethod", "pragma"].contains(p2.text) {
                            return true
                        }
                    }
                }
            }
            // Skip Map keys (`'key': value`) and json_serializable lookups (`json['key']`)
            if let next = nt(ntPos + 1), next.text == ":" || next.text == "]" {
                return true
            }
        }
        return false
    }

    private func unquoteDartString(_ raw: String) -> String? {
        guard raw.count >= 2, (raw.hasPrefix("'") && raw.hasSuffix("'")) || (raw.hasPrefix("\"") && raw.hasSuffix("\"")),
              !raw.hasPrefix("'''"), !raw.hasPrefix("\"\"\"") else {
            return nil
        }
        return String(raw.dropFirst().dropLast())
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
            .replacingOccurrences(of: "\\'", with: "'")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        let count = chars.count
        var i = 0
        var line = 1

        while i < count {
            let c = chars[i]
            if c == "\n" || c == "\r" {
                var j = i + 1
                if c == "\r" && j < count && chars[j] == "\n" { j += 1 }
                tokens.append(Token(kind: .newline, text: String(chars[i..<j]), line: line))
                line += 1
                i = j
                continue
            }
            if c == " " || c == "\t" {
                var j = i + 1
                while j < count && (chars[j] == " " || chars[j] == "\t") { j += 1 }
                tokens.append(Token(kind: .whitespace, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }
            if c == "/" && i + 1 < count && chars[i + 1] == "/" {
                var j = i + 2
                while j < count && chars[j] != "\n" && chars[j] != "\r" { j += 1 }
                tokens.append(Token(kind: .lineComment, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }
            if c == "/" && i + 1 < count && chars[i + 1] == "*" {
                let startLine = line
                var j = i + 2
                while j + 1 < count {
                    if chars[j] == "\n" { line += 1 }
                    if chars[j] == "*" && chars[j + 1] == "/" { j += 2; break }
                    j += 1
                }
                if j >= count { j = count }
                tokens.append(Token(kind: .blockComment, text: String(chars[i..<j]), line: startLine))
                i = j
                continue
            }
            if c == "'" || c == "\"" || (c == "r" && i + 1 < count && (chars[i + 1] == "'" || chars[i + 1] == "\"")) {
                let startLine = line
                let startIdx = i
                if c == "r" { i += 1 }
                let quote = chars[i]
                let isTriple = (i + 2 < count && chars[i + 1] == quote && chars[i + 2] == quote)
                var j = i + (isTriple ? 3 : 1)
                while j < count {
                    if isTriple {
                        if j + 2 < count && chars[j] == quote && chars[j + 1] == quote && chars[j + 2] == quote {
                            j += 3
                            break
                        }
                    } else {
                        if chars[j] == "\\" && j + 1 < count { j += 2; continue }
                        if chars[j] == quote { j += 1; break }
                    }
                    if chars[j] == "\n" { line += 1 }
                    j += 1
                }
                tokens.append(Token(kind: .string, text: String(chars[startIdx..<min(j, count)]), line: startLine))
                i = min(j, count)
                continue
            }
            if c.isLetter || c == "_" || c == "$" {
                var j = i + 1
                while j < count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_" || chars[j] == "$") { j += 1 }
                tokens.append(Token(kind: .identifier, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }
            if c.isNumber {
                var j = i + 1
                while j < count && (chars[j].isHexDigit || chars[j] == "." || chars[j] == "x" || chars[j] == "X") { j += 1 }
                tokens.append(Token(kind: .number, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }
            tokens.append(Token(kind: .punctuation, text: String(c), line: line))
            i += 1
        }
        return tokens
    }
}
