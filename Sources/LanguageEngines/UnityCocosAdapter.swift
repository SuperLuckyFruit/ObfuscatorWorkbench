import Foundation
import ProfileStore
import WorkbenchModels

public struct UnityCocosAdapter: LanguageAdapter {
    public let stackKind: ProjectKind
    public let supportedLanguages: [SymbolLanguage] = [.csharp, .lua, .objc, .cCpp, .swift]

    public init(stackKind: ProjectKind = .unity) {
        self.stackKind = stackKind
    }

    public func detect(in projectRoot: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: projectRoot.appendingPathComponent("Unity-iPhone.xcodeproj").path) {
            return true
        }
        if fm.fileExists(atPath: projectRoot.appendingPathComponent("Data").path) {
            let csOrLua = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["cs", "lua"])
            if !csOrLua.isEmpty { return true }
        }
        let scriptFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["cs", "lua"])
        return !scriptFiles.isEmpty
    }

    public static func detectSpecificKind(in projectRoot: URL) -> ProjectKind {
        let fm = FileManager.default
        if fm.fileExists(atPath: projectRoot.appendingPathComponent("Unity-iPhone.xcodeproj").path) {
            return .unity
        }
        let csFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["cs"])
        if !csFiles.isEmpty {
            return .unity
        }
        return .cocos
    }

    public func scanSymbols(in projectRoot: URL, systemSymbols: SystemSymbolFilter) async throws -> [SymbolCandidate] {
        var candidates: [SymbolCandidate] = []
        var seenIDs = Set<String>()

        let csProcessor = PureSwiftCSharpProcessor()
        for csURL in LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["cs"]) {
            let rel = LanguageEngineUtilities.relativePath(of: csURL, from: projectRoot)
            guard let src = try? String(contentsOf: csURL, encoding: .utf8) else { continue }
            for cand in csProcessor.scanSymbols(in: src, relativePath: rel, systemSymbols: systemSymbols) {
                if seenIDs.insert(cand.id).inserted {
                    candidates.append(cand)
                }
            }
        }

        let luaProcessor = PureSwiftLuaProcessor()
        for luaURL in LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["lua"]) {
            let rel = LanguageEngineUtilities.relativePath(of: luaURL, from: projectRoot)
            guard let src = try? String(contentsOf: luaURL, encoding: .utf8) else { continue }
            for cand in luaProcessor.scanSymbols(in: src, relativePath: rel, systemSymbols: systemSymbols) {
                if seenIDs.insert(cand.id).inserted {
                    candidates.append(cand)
                }
            }
        }

        // Delegate native iOS / C++ sources (ios/ or root native files alongside Unity/Cocos)
        let nativeTargetDir: URL
        let iosSubdir = projectRoot.appendingPathComponent("ios")
        if FileManager.default.fileExists(atPath: iosSubdir.path) {
            nativeTargetDir = iosSubdir
        } else {
            nativeTargetDir = projectRoot
        }

        let nativeFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: nativeTargetDir,
            extensions: ["swift", "m", "mm", "h", "c", "cpp"]
        )
        if !nativeFiles.isEmpty {
            let nativeCandidates = try await IOSNativeAdapter().scanSymbols(in: nativeTargetDir, systemSymbols: systemSymbols)
            for var nc in nativeCandidates {
                if nativeTargetDir != projectRoot, let sf = nc.sourceFile {
                    nc.sourceFile = "ios/\(sf)"
                    nc.referencedInFiles = nc.referencedInFiles.map { "ios/\($0)" }
                }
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

        var csMap: [String: String] = [:]
        var luaMap: [String: String] = [:]
        var applied: [SymbolMappingEntry] = []

        for entry in plan.symbolMappings where !entry.excluded {
            guard !whitelist.isSymbolWhitelisted(name: entry.originalName, kind: entry.symbolKind, sourceFile: entry.sourceFile),
                  !systemSymbols.isSystemSymbol(entry.originalName, language: entry.language) else {
                continue
            }
            if entry.language == .csharp {
                guard !Self.csharpExemptSymbols.contains(entry.originalName),
                      Self.shouldRename(kind: entry.symbolKind, options: plan.options) else {
                    continue
                }
                csMap[entry.originalName] = entry.obfuscatedName
                applied.append(entry)
            } else if entry.language == .lua {
                guard !Self.luaExemptSymbols.contains(entry.originalName),
                      Self.shouldRename(kind: entry.symbolKind, options: plan.options) else {
                    continue
                }
                luaMap[entry.originalName] = entry.obfuscatedName
                applied.append(entry)
            }
        }

        var transformedFiles: [String] = []
        var warnings: [String] = []

        let csProcessor = PureSwiftCSharpProcessor()
        for csURL in LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["cs"]) {
            let rel = LanguageEngineUtilities.relativePath(of: csURL, from: projectRoot)
            if whitelist.isPathWhitelisted(rel) { continue }
            guard let original = try? String(contentsOf: csURL, encoding: .utf8) else { continue }
            let rewritten = csProcessor.rewrite(
                source: original,
                renameMap: csMap,
                encryptStrings: plan.options.encryptStrings,
                stripComments: plan.options.stripComments,
                injectJunk: plan.options.antiDCEInjection,
                seed: plan.obfuscationSeed + ":" + rel,
                systemSymbols: systemSymbols
            )
            if rewritten != original {
                try rewritten.write(to: csURL, atomically: true, encoding: .utf8)
                transformedFiles.append(rel)
            }
        }

        let luaProcessor = PureSwiftLuaProcessor()
        for luaURL in LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["lua"]) {
            let rel = LanguageEngineUtilities.relativePath(of: luaURL, from: projectRoot)
            if whitelist.isPathWhitelisted(rel) { continue }
            guard let original = try? String(contentsOf: luaURL, encoding: .utf8) else { continue }
            let rewritten = luaProcessor.rewrite(
                source: original,
                renameMap: luaMap,
                encryptStrings: plan.options.encryptStrings,
                stripComments: plan.options.stripComments,
                injectJunk: plan.options.antiDCEInjection,
                seed: plan.obfuscationSeed + ":" + rel,
                systemSymbols: systemSymbols
            )
            if rewritten != original {
                try rewritten.write(to: luaURL, atomically: true, encoding: .utf8)
                transformedFiles.append(rel)
            }
        }

        // Delegate native files
        var codablePatched: [String] = []
        var bridgedSynced: [String] = []
        let iosSubdir = projectRoot.appendingPathComponent("ios")
        let nativeDir = FileManager.default.fileExists(atPath: iosSubdir.path) ? iosSubdir : projectRoot
        let nativeMappings = plan.symbolMappings.filter { [.swift, .objc, .cCpp].contains($0.language) }
        let hasNativeFiles = !LanguageEngineUtilities.enumerateRegularFiles(in: nativeDir, extensions: ["swift", "m", "mm", "h", "c", "cpp"]).isEmpty
        if hasNativeFiles && (!nativeMappings.isEmpty || plan.options.stripComments) {
            var nativePlan = plan
            nativePlan.symbolMappings = nativeMappings
            let nativeResult = try await IOSNativeAdapter().applyTransform(plan: nativePlan, in: nativeDir)
            let prefix = (nativeDir == iosSubdir) ? "ios/" : ""
            transformedFiles.append(contentsOf: nativeResult.transformedFiles.map { prefix + $0 })
            applied.append(contentsOf: nativeResult.symbolMappingsApplied)
            codablePatched.append(contentsOf: nativeResult.codableTypesPatched)
            bridgedSynced.append(contentsOf: nativeResult.bridgedSymbolsSynced)
            warnings.append(contentsOf: nativeResult.warnings)
        }

        return SourceTransformResult(
            transformedFiles: Array(Set(transformedFiles)).sorted(),
            symbolMappingsApplied: applied,
            codableTypesPatched: codablePatched,
            bridgedSymbolsSynced: bridgedSynced,
            warnings: warnings
        )
    }

    private static func shouldRename(kind: SymbolKind, options: ObfuscationOptions) -> Bool {
        switch kind {
        case .class, .protocol, .enum: return options.renameClasses
        case .method: return options.renameMethods
        case .property: return options.renameProperties
        case .localVar: return options.renameLocalVariables
        case .macro: return true
        }
    }

    static let csharpExemptSymbols: Set<String> = [
        "Awake", "Start", "Update", "FixedUpdate", "LateUpdate", "OnEnable",
        "OnDisable", "OnDestroy", "OnApplicationPause", "OnApplicationQuit",
        "OnGUI", "UnitySendMessage", "DllImport", "MonoPInvokeCallback", "SerializeField"
    ]

    static let luaExemptSymbols: Set<String> = [
        "ctor", "dtor", "onEnter", "onExit", "update", "main", "tolua", "jsb", "xlua", "cc"
    ]
}

// MARK: - Pure-Swift C# Processor

struct PureSwiftCSharpProcessor: Sendable {
    enum TokenKind: Equatable {
        case identifier, string, number, lineComment, blockComment, whitespace, newline, punctuation
    }

    struct Token: Equatable {
        let kind: TokenKind
        let text: String
        let line: Int
    }

    func scanSymbols(in source: String, relativePath: String, systemSymbols: SystemSymbolFilter) -> [SymbolCandidate] {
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
            guard !name.isEmpty, !systemSymbols.isSystemSymbol(name, language: .csharp) else { return }
            let key = "\(kind.rawValue):\(name)"
            guard seen.insert(key).inserted else { return }
            candidates.append(SymbolCandidate(
                id: "csharp:\(relativePath):\(kind.rawValue):\(name)",
                language: .csharp,
                kind: kind,
                originalName: name,
                riskFlags: flags,
                excluded: excluded,
                sourceFile: relativePath,
                sourceLine: line,
                referencedInFiles: [relativePath]
            ))
        }

        var pendingAttributes: [String] = []
        var braceDepth = 0
        var i = 0
        while i < nonTrivia.count {
            let tok = nonTrivia[i]
            if tok.text == "{" { braceDepth += 1; pendingAttributes.removeAll(); i += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); pendingAttributes.removeAll(); i += 1; continue }
            if tok.text == ";" { pendingAttributes.removeAll(); i += 1; continue }

            // Collect `[Attr(...)]`
            if tok.text == "[" {
                var j = i + 1
                var attrText = ""
                var depth = 1
                while j < nonTrivia.count && depth > 0 {
                    if nonTrivia[j].text == "[" { depth += 1 }
                    else if nonTrivia[j].text == "]" { depth -= 1; if depth == 0 { break } }
                    attrText += nonTrivia[j].text + " "
                    j += 1
                }
                pendingAttributes.append(attrText)
                i = j + 1
                continue
            }

            if tok.kind == .identifier {
                if ["class", "struct", "interface", "enum"].contains(tok.text),
                   i + 1 < nonTrivia.count, nonTrivia[i + 1].kind == .identifier {
                    let kind: SymbolKind = tok.text == "enum" ? .enum : (tok.text == "interface" ? .protocol : .class)
                    add(name: nonTrivia[i + 1].text, kind: kind, line: nonTrivia[i + 1].line)
                    pendingAttributes.removeAll()
                    i += 2
                    continue
                }

                // Method declaration: `Modifier* ReturnType Name(`
                if i + 1 < nonTrivia.count && nonTrivia[i + 1].text == "(",
                   i > 0, nonTrivia[i - 1].kind == .identifier,
                   !["new", "return", "throw", "if", "for", "while", "switch", "catch", "typeof", "nameof"].contains(nonTrivia[i - 1].text) {
                    let attrBlob = pendingAttributes.joined(separator: " ")
                    let isDllImport = attrBlob.contains("DllImport") || (i >= 2 && nonTrivia[i - 2].text == "extern")
                    let isPInvoke = attrBlob.contains("MonoPInvokeCallback")
                    let isLifecycle = UnityCocosAdapter.csharpExemptSymbols.contains(tok.text)
                    let isBridge = isDllImport || isPInvoke || isLifecycle
                    let flags: [SymbolRiskFlag] = isBridge ? [.crossPlatformBridge] : []
                    add(name: tok.text, kind: .method, line: tok.line, flags: flags, excluded: isBridge)
                    pendingAttributes.removeAll()
                }

                // Field / property at class body depth
                if braceDepth == 1 || braceDepth == 2,
                   ["public", "private", "protected", "internal", "readonly", "static"].contains(tok.text) {
                    var scan = i + 1
                    while scan < nonTrivia.count && ["public", "private", "protected", "internal", "readonly", "static", "volatile", "const"].contains(nonTrivia[scan].text) {
                        scan += 1
                    }
                    // Skip type name (and optional generic `<...>`)
                    if scan < nonTrivia.count && nonTrivia[scan].kind == .identifier {
                        scan += 1
                        if scan < nonTrivia.count && nonTrivia[scan].text == "<" {
                            var gd = 1; scan += 1
                            while scan < nonTrivia.count && gd > 0 {
                                if nonTrivia[scan].text == "<" { gd += 1 }
                                else if nonTrivia[scan].text == ">" { gd -= 1 }
                                scan += 1
                            }
                        }
                        if scan < nonTrivia.count && nonTrivia[scan].text == "[" {
                            while scan < nonTrivia.count && nonTrivia[scan].text != "]" { scan += 1 }
                            if scan < nonTrivia.count { scan += 1 }
                        }
                        if scan < nonTrivia.count && nonTrivia[scan].kind == .identifier,
                           scan + 1 < nonTrivia.count && ["=", ";", "{"].contains(nonTrivia[scan + 1].text) {
                            let name = nonTrivia[scan].text
                            let attrBlob = pendingAttributes.joined(separator: " ")
                            let isSerializeField = attrBlob.contains("SerializeField")
                            let flags: [SymbolRiskFlag] = isSerializeField ? [.crossPlatformBridge] : []
                            add(name: name, kind: .property, line: nonTrivia[scan].line, flags: flags, excluded: isSerializeField)
                            pendingAttributes.removeAll()
                        }
                    }
                }
            }
            i += 1
        }

        return candidates
    }

    func rewrite(
        source: String,
        renameMap: [String: String],
        encryptStrings: Bool,
        stripComments: Bool,
        injectJunk: Bool,
        seed: String,
        systemSymbols: SystemSymbolFilter
    ) -> String {
        let tokens = tokenize(source)
        let nonTriviaIndices = tokens.indices.filter {
            switch tokens[$0].kind {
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
        let xorKey = prng.nextInt(upperBound: 110) + 21
        let decoderName = "_OwDec\(abs(prng.nextInt(upperBound: 8999)) + 1000)"
        var encodedStrings = 0
        var inConst = false
        var attrDepth = 0

        var out = ""
        out.reserveCapacity(source.count)

        for (tIdx, tok) in tokens.enumerated() {
            switch tok.kind {
            case .lineComment:
                if stripComments { continue }
                out.append(tok.text)
            case .blockComment:
                if stripComments { out.append(" "); continue }
                out.append(tok.text)
            case .punctuation:
                if tok.text == "[" { attrDepth += 1 }
                else if tok.text == "]" && attrDepth > 0 { attrDepth -= 1 }
                if tok.text == ";" { inConst = false }
                out.append(tok.text)
            case .identifier:
                if tok.text == "const" { inConst = true }
                if systemSymbols.isSystemSymbol(tok.text, language: .csharp) || UnityCocosAdapter.csharpExemptSymbols.contains(tok.text) {
                    out.append(tok.text)
                    continue
                }
                if let mapped = renameMap[tok.text] {
                    out.append(mapped)
                } else {
                    out.append(tok.text)
                }
            case .string:
                let ntPos = ntPosByTok[tIdx]
                let isProtected = inConst
                    || attrDepth > 0
                    || tok.text.hasPrefix("@")
                    || tok.text.hasPrefix("$")
                    || isUnitySendMessageArg(ntPos: ntPos, nt: nt)
                    || isCaseLabelString(ntPos: ntPos, nt: nt)
                    || isDefaultParameterString(ntPos: ntPos, nt: nt, count: nonTriviaIndices.count)
                if encryptStrings && !isProtected, let plain = unquoteCSharp(tok.text), !plain.isEmpty {
                    let bytes = Array(plain.utf8).map { Int($0) ^ xorKey }
                    encodedStrings += 1
                    out.append("\(decoderName)(new byte[]{\(bytes.map(String.init).joined(separator: ","))})")
                } else {
                    out.append(tok.text)
                }
            default:
                out.append(tok.text)
            }
        }

        if encodedStrings > 0 || injectJunk {
            var helperBlock = "\ninternal static class _OwCsRuntime\(abs(prng.nextInt(upperBound: 8999)) + 1000) {\n"
            if encodedStrings > 0 {
                helperBlock += "    internal static string Decode(byte[] data) {\n"
                helperBlock += "        for (int i = 0; i < data.Length; i++) data[i] = (byte)(data[i] ^ \(xorKey));\n"
                helperBlock += "        return System.Text.Encoding.UTF8.GetString(data);\n"
                helperBlock += "    }\n"
            }
            if injectJunk {
                helperBlock += "    internal static int ComputeCheck(int v) => (v ^ \(xorKey)) + 3;\n"
            }
            helperBlock += "}\n"

            if encodedStrings > 0 {
                let className = "_OwCsRuntime"
                if let range = helperBlock.range(of: "internal static class ") {
                    let after = helperBlock[range.upperBound...]
                    if let endName = after.firstIndex(of: " ") {
                        let actualClass = String(after[..<endName])
                        out = out.replacingOccurrences(of: "\(decoderName)(", with: "\(actualClass).Decode(")
                    }
                }
                _ = className
            }
            out += helperBlock
        }

        return out
    }

    private func isUnitySendMessageArg(ntPos: Int?, nt: (Int) -> Token?) -> Bool {
        guard let ntPos else { return false }
        var back = ntPos - 1
        var steps = 0
        while back >= 0 && steps < 8 {
            if let t = nt(back), t.text == "UnitySendMessage" {
                return true
            }
            if let t = nt(back), t.text == ";" || t.text == "{" { break }
            back -= 1
            steps += 1
        }
        return false
    }

    private func isCaseLabelString(ntPos: Int?, nt: (Int) -> Token?) -> Bool {
        guard let ntPos else { return false }
        if nt(ntPos - 1)?.text == "case" {
            return true
        }
        // Also handle C# switch pattern labels like `case "a" or "b":`
        var back = ntPos - 1
        var steps = 0
        while back >= 0 && steps < 10 {
            guard let t = nt(back) else { break }
            if t.text == "case" { return true }
            if [":", ";", "{", "}"].contains(t.text) { break }
            back -= 1
            steps += 1
        }
        return false
    }

    private func isDefaultParameterString(ntPos: Int?, nt: (Int) -> Token?, count: Int) -> Bool {
        guard let ntPos else { return false }
        guard nt(ntPos - 1)?.text == "=" else { return false }
        // Verify `Type paramName = "default"` pattern inside a method/constructor parameter list `( ... )`
        guard let paramTok = nt(ntPos - 2), paramTok.kind == .identifier,
              let typeTok = nt(ntPos - 3), typeTok.kind == .identifier || [">", "]", "?"].contains(typeTok.text) else {
            return false
        }
        // Walk backwards to enclosing `(` at depth 1 (not `for (`) and verify matching `)` is followed by `{`, `=>`, `;`, `:`, `where`
        var depth = 0
        var back = ntPos - 3
        var openParenPos: Int?
        while back >= 0 {
            guard let t = nt(back) else { break }
            if t.text == ")" { depth += 1 }
            else if t.text == "(" {
                if depth == 0 {
                    openParenPos = back
                    break
                }
                depth -= 1
            } else if [";", "{", "}"].contains(t.text) {
                return false
            }
            back -= 1
        }
        guard let openPos = openParenPos else { return false }
        if openPos > 0, let beforeParen = nt(openPos - 1), ["for", "while", "if", "using", "catch"].contains(beforeParen.text) {
            return false
        }
        // Find matching `)` forward
        var fDepth = 0
        var fwd = openPos
        while fwd < count {
            guard let t = nt(fwd) else { break }
            if t.text == "(" { fDepth += 1 }
            else if t.text == ")" {
                fDepth -= 1
                if fDepth == 0 {
                    if let after = nt(fwd + 1) {
                        return ["{", "=>", ";", ":", "where"].contains(after.text)
                    }
                    return false
                }
            }
            fwd += 1
        }
        return false
    }

    private func unquoteCSharp(_ raw: String) -> String? {
        guard raw.count >= 2 && raw.hasPrefix("\"") && raw.hasSuffix("\"") else { return nil }
        return String(raw.dropFirst().dropLast())
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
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
                line += 1; i = j; continue
            }
            if c == " " || c == "\t" {
                var j = i + 1
                while j < count && (chars[j] == " " || chars[j] == "\t") { j += 1 }
                tokens.append(Token(kind: .whitespace, text: String(chars[i..<j]), line: line))
                i = j; continue
            }
            if c == "/" && i + 1 < count && chars[i + 1] == "/" {
                var j = i + 2
                while j < count && chars[j] != "\n" && chars[j] != "\r" { j += 1 }
                tokens.append(Token(kind: .lineComment, text: String(chars[i..<j]), line: line))
                i = j; continue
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
                i = j; continue
            }
            if c == "\"" || ((c == "@" || c == "$") && i + 1 < count && chars[i + 1] == "\"") {
                let startLine = line
                let startIdx = i
                if c == "@" || c == "$" { i += 1 }
                var j = i + 1
                while j < count {
                    if c != "@" && chars[j] == "\\" && j + 1 < count { j += 2; continue }
                    if chars[j] == "\"" { j += 1; break }
                    if chars[j] == "\n" { line += 1 }
                    j += 1
                }
                tokens.append(Token(kind: .string, text: String(chars[startIdx..<min(j, count)]), line: startLine))
                i = min(j, count); continue
            }
            if c.isLetter || c == "_" {
                var j = i + 1
                while j < count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                tokens.append(Token(kind: .identifier, text: String(chars[i..<j]), line: line))
                i = j; continue
            }
            if c.isNumber {
                var j = i + 1
                while j < count && (chars[j].isHexDigit || chars[j] == "." || chars[j] == "f" || chars[j] == "x") { j += 1 }
                tokens.append(Token(kind: .number, text: String(chars[i..<j]), line: line))
                i = j; continue
            }
            tokens.append(Token(kind: .punctuation, text: String(c), line: line))
            i += 1
        }
        return tokens
    }
}

// MARK: - Pure-Swift Lua Processor

struct PureSwiftLuaProcessor: Sendable {
    enum TokenKind: Equatable {
        case identifier, string, number, lineComment, blockComment, whitespace, newline, punctuation
    }

    struct Token: Equatable {
        let kind: TokenKind
        let text: String
        let line: Int
    }

    func scanSymbols(in source: String, relativePath: String, systemSymbols: SystemSymbolFilter) -> [SymbolCandidate] {
        let tokens = tokenize(source)
        let nonTrivia = tokens.filter {
            switch $0.kind {
            case .whitespace, .newline, .lineComment, .blockComment: return false
            default: return true
            }
        }

        var candidates: [SymbolCandidate] = []
        var seen = Set<String>()

        func add(name: String, kind: SymbolKind, line: Int, excluded: Bool = false) {
            guard !name.isEmpty, !systemSymbols.isSystemSymbol(name, language: .lua) else { return }
            let key = "\(kind.rawValue):\(name)"
            guard seen.insert(key).inserted else { return }
            candidates.append(SymbolCandidate(
                id: "lua:\(relativePath):\(kind.rawValue):\(name)",
                language: .lua,
                kind: kind,
                originalName: name,
                riskFlags: excluded ? [.crossPlatformBridge] : [],
                excluded: excluded,
                sourceFile: relativePath,
                sourceLine: line,
                referencedInFiles: [relativePath]
            ))
        }

        var i = 0
        while i < nonTrivia.count {
            let tok = nonTrivia[i]
            if tok.kind == .identifier && tok.text == "function" {
                if i + 1 < nonTrivia.count && nonTrivia[i + 1].kind == .identifier {
                    if i + 3 < nonTrivia.count && (nonTrivia[i + 2].text == ":" || nonTrivia[i + 2].text == ".") && nonTrivia[i + 3].kind == .identifier {
                        let cls = nonTrivia[i + 1].text
                        let meth = nonTrivia[i + 3].text
                        let isBridge = ["tolua", "jsb", "xlua", "cc"].contains(cls)
                        add(name: cls, kind: .class, line: nonTrivia[i + 1].line, excluded: isBridge)
                        add(name: meth, kind: .method, line: nonTrivia[i + 3].line, excluded: isBridge || UnityCocosAdapter.luaExemptSymbols.contains(meth))
                    } else {
                        let fn = nonTrivia[i + 1].text
                        add(name: fn, kind: .method, line: nonTrivia[i + 1].line, excluded: UnityCocosAdapter.luaExemptSymbols.contains(fn))
                    }
                }
            } else if tok.kind == .identifier && tok.text == "local" {
                if i + 1 < nonTrivia.count && nonTrivia[i + 1].text != "function" && nonTrivia[i + 1].kind == .identifier {
                    let varName = nonTrivia[i + 1].text
                    let isClassDecl = (i + 3 < nonTrivia.count && nonTrivia[i + 2].text == "=" && nonTrivia[i + 3].text == "class")
                    add(name: varName, kind: isClassDecl ? .class : .localVar, line: nonTrivia[i + 1].line)
                }
            }
            i += 1
        }
        return candidates
    }

    func rewrite(
        source: String,
        renameMap: [String: String],
        encryptStrings: Bool,
        stripComments: Bool,
        injectJunk: Bool,
        seed: String,
        systemSymbols: SystemSymbolFilter
    ) -> String {
        let tokens = tokenize(source)
        let nonTriviaIndices = tokens.indices.filter {
            switch tokens[$0].kind {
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
        let xorKey = prng.nextInt(upperBound: 90) + 13
        let decoderName = "_ow_lua_dec_\(abs(prng.nextInt(upperBound: 8999)) + 1000)"
        var encodedStrings = 0

        var out = ""
        out.reserveCapacity(source.count)

        for (tIdx, tok) in tokens.enumerated() {
            switch tok.kind {
            case .lineComment:
                if stripComments { continue }
                out.append(tok.text)
            case .blockComment:
                if stripComments { out.append(" "); continue }
                out.append(tok.text)
            case .identifier:
                if systemSymbols.isSystemSymbol(tok.text, language: .lua) || UnityCocosAdapter.luaExemptSymbols.contains(tok.text) {
                    out.append(tok.text)
                    continue
                }
                // Preserve member access on `cc.*`, `tolua.*`, `jsb.*`, `xlua.*`
                if let ntPos = ntPosByTok[tIdx], let prev = nt(ntPos - 1), (prev.text == "." || prev.text == ":"),
                   let owner = nt(ntPos - 2), ["cc", "tolua", "jsb", "xlua", "string", "table", "math"].contains(owner.text) {
                    out.append(tok.text)
                    continue
                }
                if let mapped = renameMap[tok.text] {
                    out.append(mapped)
                } else {
                    out.append(tok.text)
                }
            case .string:
                let isRequire = ntPosByTok[tIdx].flatMap { nt($0 - 1)?.text == "require" || (nt($0 - 1)?.text == "(" && nt($0 - 2)?.text == "require") } ?? false
                if encryptStrings && !isRequire, let plain = unquoteLua(tok.text), !plain.isEmpty {
                    let bytes = Array(plain.utf8).map { Int($0) ^ xorKey }
                    encodedStrings += 1
                    out.append("\(decoderName)({\(bytes.map(String.init).joined(separator: ","))})")
                } else {
                    out.append(tok.text)
                }
            default:
                out.append(tok.text)
            }
        }

        if encodedStrings > 0 {
            let helper = """
            local function \(decoderName)(t)
                local out = {}
                for i = 1, #t do
                    local v = t[i]
                    local r = 0
                    local k = \(xorKey)
                    for b = 0, 7 do
                        local bit = (v % 2) ~= (k % 2)
                        if bit then r = r + (2 ^ b) end
                        v = math.floor(v / 2)
                        k = math.floor(k / 2)
                    end
                    out[i] = string.char(r)
                end
                return table.concat(out)
            end
            """
            out = helper + "\n" + out
        }

        if injectJunk {
            out += "\nlocal function _ow_guard_\(abs(prng.nextInt(upperBound: 8999)) + 1000)(n) return (n or 0) + \(xorKey) end\n"
        }

        return out
    }

    private func unquoteLua(_ raw: String) -> String? {
        guard raw.count >= 2, (raw.hasPrefix("\"") && raw.hasSuffix("\"")) || (raw.hasPrefix("'") && raw.hasSuffix("'")) else {
            return nil
        }
        return String(raw.dropFirst().dropLast())
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\'", with: "'")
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
                line += 1; i = j; continue
            }
            if c == " " || c == "\t" {
                var j = i + 1
                while j < count && (chars[j] == " " || chars[j] == "\t") { j += 1 }
                tokens.append(Token(kind: .whitespace, text: String(chars[i..<j]), line: line))
                i = j; continue
            }
            if c == "-" && i + 1 < count && chars[i + 1] == "-" {
                if i + 3 < count && chars[i + 2] == "[" && chars[i + 3] == "[" {
                    let startLine = line
                    var j = i + 4
                    while j + 1 < count {
                        if chars[j] == "\n" { line += 1 }
                        if chars[j] == "]" && chars[j + 1] == "]" { j += 2; break }
                        j += 1
                    }
                    if j >= count { j = count }
                    tokens.append(Token(kind: .blockComment, text: String(chars[i..<j]), line: startLine))
                    i = j; continue
                } else {
                    var j = i + 2
                    while j < count && chars[j] != "\n" && chars[j] != "\r" { j += 1 }
                    tokens.append(Token(kind: .lineComment, text: String(chars[i..<j]), line: line))
                    i = j; continue
                }
            }
            if c == "\"" || c == "'" {
                let startLine = line
                var j = i + 1
                while j < count {
                    if chars[j] == "\\" && j + 1 < count { j += 2; continue }
                    if chars[j] == c { j += 1; break }
                    if chars[j] == "\n" { line += 1 }
                    j += 1
                }
                tokens.append(Token(kind: .string, text: String(chars[i..<min(j, count)]), line: startLine))
                i = min(j, count); continue
            }
            if c.isLetter || c == "_" {
                var j = i + 1
                while j < count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                tokens.append(Token(kind: .identifier, text: String(chars[i..<j]), line: line))
                i = j; continue
            }
            if c.isNumber {
                var j = i + 1
                while j < count && (chars[j].isHexDigit || chars[j] == "." || chars[j] == "x") { j += 1 }
                tokens.append(Token(kind: .number, text: String(chars[i..<j]), line: line))
                i = j; continue
            }
            tokens.append(Token(kind: .punctuation, text: String(c), line: line))
            i += 1
        }
        return tokens
    }
}
