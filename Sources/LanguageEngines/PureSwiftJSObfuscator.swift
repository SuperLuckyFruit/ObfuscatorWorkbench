import Foundation
import JavaScriptCore
import ProfileStore
import WorkbenchModels

public struct JSObfuscationConfig: Sendable, Equatable {
    public var renameIdentifiers: Bool
    public var encryptStrings: Bool
    public var stripComments: Bool
    public var minify: Bool
    public var seed: String
    public var explicitSymbolMap: [String: String]
    public var preservedIdentifiers: Set<String>
    public var preservedStrings: Set<String>
    public var useExternalCLIIfAvailable: Bool
    public var validateWithJavaScriptCore: Bool

    public init(
        renameIdentifiers: Bool = true,
        encryptStrings: Bool = true,
        stripComments: Bool = true,
        minify: Bool = true,
        seed: String = "default-js-seed",
        explicitSymbolMap: [String: String] = [:],
        preservedIdentifiers: Set<String> = [],
        preservedStrings: Set<String> = [],
        useExternalCLIIfAvailable: Bool = false,
        validateWithJavaScriptCore: Bool = true
    ) {
        self.renameIdentifiers = renameIdentifiers
        self.encryptStrings = encryptStrings
        self.stripComments = stripComments
        self.minify = minify
        self.seed = seed
        self.explicitSymbolMap = explicitSymbolMap
        self.preservedIdentifiers = preservedIdentifiers
        self.preservedStrings = preservedStrings
        self.useExternalCLIIfAvailable = useExternalCLIIfAvailable
        self.validateWithJavaScriptCore = validateWithJavaScriptCore
    }
}

public struct JSObfuscationResult: Sendable, Equatable {
    public let code: String
    public let renamedIdentifiers: [String: String]
    public let encodedStringCount: Int
    public let consoleOutputs: [String]
    public let validatedByJavaScriptCore: Bool

    public init(
        code: String,
        renamedIdentifiers: [String: String],
        encodedStringCount: Int,
        consoleOutputs: [String],
        validatedByJavaScriptCore: Bool
    ) {
        self.code = code
        self.renamedIdentifiers = renamedIdentifiers
        self.encodedStringCount = encodedStringCount
        self.consoleOutputs = consoleOutputs
        self.validatedByJavaScriptCore = validatedByJavaScriptCore
    }
}

public struct JSValidationResult: Sendable, Equatable {
    public let succeeded: Bool
    public let consoleOutputs: [String]
    public let returnValueDescription: String?
    public let errorMessage: String?

    public init(
        succeeded: Bool,
        consoleOutputs: [String],
        returnValueDescription: String? = nil,
        errorMessage: String? = nil
    ) {
        self.succeeded = succeeded
        self.consoleOutputs = consoleOutputs
        self.returnValueDescription = returnValueDescription
        self.errorMessage = errorMessage
    }
}

public struct PureSwiftJSObfuscator: Sendable {
    public enum TokenKind: Sendable, Equatable {
        case identifier
        case number
        case string(quote: Character)
        case templateLiteral
        case regexLiteral
        case lineComment
        case blockComment
        case whitespace
        case newline
        case punctuation
    }

    public struct Token: Sendable, Equatable {
        public let kind: TokenKind
        public let text: String
        public let line: Int

        public init(kind: TokenKind, text: String, line: Int) {
            self.kind = kind
            self.text = text
            self.line = line
        }
    }

    public init() {}

    // MARK: - Scanning

    public func scanSymbols(
        in source: String,
        relativeFilePath: String,
        systemSymbols: SystemSymbolFilter = .shared
    ) -> [SymbolCandidate] {
        let tokens = tokenize(source)
        let nonTrivia = tokens.enumerated().filter { _, tok in
            switch tok.kind {
            case .whitespace, .newline, .lineComment, .blockComment:
                return false
            default:
                return true
            }
        }

        let protectedBridgeIdents = collectBridgeProtectedIdentifiers(in: nonTrivia)
        var candidates: [SymbolCandidate] = []
        var seen = Set<String>()

        func addCandidate(name: String, kind: SymbolKind, line: Int, flags: [SymbolRiskFlag] = []) {
            guard !name.isEmpty,
                  !systemSymbols.isSystemSymbol(name, language: .jsTs),
                  !Self.defaultPreservedIdentifiers.contains(name) else {
                return
            }
            var finalFlags = flags
            var excluded = false
            if protectedBridgeIdents.contains(name) || Self.crossPlatformLifecycleHooks.contains(name) {
                if !finalFlags.contains(.crossPlatformBridge) {
                    finalFlags.append(.crossPlatformBridge)
                }
                excluded = true
            }
            let key = "\(kind.rawValue):\(name)"
            guard seen.insert(key).inserted else { return }
            candidates.append(SymbolCandidate(
                id: "js_ts:\(relativeFilePath):\(kind.rawValue):\(name)",
                language: .jsTs,
                kind: kind,
                originalName: name,
                proposedName: nil,
                riskFlags: finalFlags,
                excluded: excluded,
                sourceFile: relativeFilePath,
                sourceLine: line,
                referencedInFiles: [relativeFilePath]
            ))
        }

        var i = 0
        while i < nonTrivia.count {
            let tok = nonTrivia[i].element
            if tok.kind == .identifier {
                switch tok.text {
                case "function":
                    var nameIdx = i + 1
                    if nameIdx < nonTrivia.count && nonTrivia[nameIdx].element.text == "*" {
                        nameIdx += 1
                    }
                    if nameIdx < nonTrivia.count, nonTrivia[nameIdx].element.kind == .identifier {
                        let fnName = nonTrivia[nameIdx].element.text
                        addCandidate(name: fnName, kind: .method, line: nonTrivia[nameIdx].element.line)
                        // Scan parameter list
                        if nameIdx + 1 < nonTrivia.count && nonTrivia[nameIdx + 1].element.text == "(" {
                            let params = extractParameterNames(from: nonTrivia, openParenPos: nameIdx + 1)
                            for p in params {
                                addCandidate(name: p.0, kind: .localVar, line: p.1)
                            }
                        }
                    }
                case "class", "interface", "enum":
                    if i + 1 < nonTrivia.count, nonTrivia[i + 1].element.kind == .identifier {
                        let clsName = nonTrivia[i + 1].element.text
                        let kind: SymbolKind = tok.text == "enum" ? .enum : (tok.text == "interface" ? .protocol : .class)
                        addCandidate(name: clsName, kind: kind, line: nonTrivia[i + 1].element.line)
                    }
                case "const", "let", "var":
                    if i + 1 < nonTrivia.count, nonTrivia[i + 1].element.kind == .identifier {
                        let varName = nonTrivia[i + 1].element.text
                        // Check if initialized to arrow function or function expression
                        var isFuncExpr = false
                        if i + 3 < nonTrivia.count && nonTrivia[i + 2].element.text == "=" {
                            let rhs = nonTrivia[i + 3].element.text
                            if rhs == "function" || rhs == "async" || rhs == "(" {
                                isFuncExpr = true
                            }
                        }
                        addCandidate(
                            name: varName,
                            kind: isFuncExpr ? .method : .localVar,
                            line: nonTrivia[i + 1].element.line
                        )
                    }
                default:
                    break
                }
            }
            i += 1
        }

        return candidates
    }

    // MARK: - Obfuscation

    public func obfuscate(
        source: String,
        config: JSObfuscationConfig = JSObfuscationConfig(),
        systemSymbols: SystemSymbolFilter = .shared
    ) throws -> JSObfuscationResult {
        if config.useExternalCLIIfAvailable, let externalCode = configuredEngineOutput(source) {
            let validation = config.validateWithJavaScriptCore ? validateSyncWithJavaScriptCore(externalCode) : nil
            if validation == nil || validation?.succeeded == true {
                return JSObfuscationResult(
                    code: externalCode,
                    renamedIdentifiers: config.explicitSymbolMap,
                    encodedStringCount: 0,
                    consoleOutputs: validation?.consoleOutputs ?? [],
                    validatedByJavaScriptCore: validation != nil
                )
            }
        }

        let tokens = tokenize(source)
        let nonTrivia = tokens.enumerated().filter { _, tok in
            switch tok.kind {
            case .whitespace, .newline, .lineComment, .blockComment:
                return false
            default:
                return true
            }
        }

        // 1. Collect declared identifiers and bridge-protected names
        let protectedIdents = collectBridgeProtectedIdentifiers(in: nonTrivia)
            .union(config.preservedIdentifiers)
            .union(Self.defaultPreservedIdentifiers)

        var declaredNames: [String] = []
        var declaredSet = Set<String>()
        var memberDotNames = Set<String>()

        var idx = 0
        while idx < nonTrivia.count {
            let tok = nonTrivia[idx].element
            if tok.kind == .identifier {
                if tok.text == "function" {
                    var n = idx + 1
                    if n < nonTrivia.count && nonTrivia[n].element.text == "*" { n += 1 }
                    if n < nonTrivia.count && nonTrivia[n].element.kind == .identifier {
                        let name = nonTrivia[n].element.text
                        if declaredSet.insert(name).inserted { declaredNames.append(name) }
                        if n + 1 < nonTrivia.count && nonTrivia[n + 1].element.text == "(" {
                            for (param, _) in extractParameterNames(from: nonTrivia, openParenPos: n + 1) {
                                if declaredSet.insert(param).inserted { declaredNames.append(param) }
                            }
                        }
                    }
                } else if tok.text == "class" || tok.text == "const" || tok.text == "let" || tok.text == "var" {
                    if idx + 1 < nonTrivia.count && nonTrivia[idx + 1].element.kind == .identifier {
                        let name = nonTrivia[idx + 1].element.text
                        if declaredSet.insert(name).inserted { declaredNames.append(name) }
                    }
                    // Also handle arrow function parameters `(a, b) =>`
                    if idx + 3 < nonTrivia.count && nonTrivia[idx + 2].element.text == "=" && nonTrivia[idx + 3].element.text == "(" {
                        for (param, _) in extractParameterNames(from: nonTrivia, openParenPos: idx + 3) {
                            if declaredSet.insert(param).inserted { declaredNames.append(param) }
                        }
                    }
                }
            } else if tok.text == "." && idx + 1 < nonTrivia.count && nonTrivia[idx + 1].element.kind == .identifier {
                memberDotNames.insert(nonTrivia[idx + 1].element.text)
            }
            idx += 1
        }

        // Build deterministic rename map
        var renameMap: [String: String] = [:]
        var usedNames = Set<String>(declaredSet)
        usedNames.formUnion(protectedIdents)
        usedNames.formUnion(config.explicitSymbolMap.values)

        var prng = SeededPRNG(seed: config.seed + ":js")
        if config.renameIdentifiers {
            for (orig, mapped) in config.explicitSymbolMap {
                if !protectedIdents.contains(orig) && !systemSymbols.isSystemSymbol(orig, language: .jsTs) {
                    renameMap[orig] = mapped
                    usedNames.insert(mapped)
                }
            }

            for name in declaredNames {
                guard renameMap[name] == nil else { continue }
                guard !protectedIdents.contains(name),
                      !systemSymbols.isSystemSymbol(name, language: .jsTs),
                      !isExportedIdentifier(name, in: nonTrivia) else {
                    continue
                }
                let obf = generateJSIdentifier(prng: &prng, used: &usedNames)
                renameMap[name] = obf
            }
        }

        // 2. Rewrite tokens
        var decoderFuncName = "_owDec"
        while usedNames.contains(decoderFuncName) {
            decoderFuncName += "_"
        }
        usedNames.insert(decoderFuncName)

        let stringXorKey = prng.nextInt(upperBound: 127) + 17
        var encodedStringCount = 0

        // Map token array index -> nonTrivia position to inspect context quickly
        var nonTriviaPosByTokenIndex: [Int: Int] = [:]
        for (pos, entry) in nonTrivia.enumerated() {
            nonTriviaPosByTokenIndex[entry.offset] = pos
        }
        let (shorthandObjectKeys, methodLiteralKeys, preservedObjectPropertyKeys) = classifyBraceContexts(in: nonTrivia)

        var rewrittenPieces: [(kind: TokenKind, text: String)] = []
        rewrittenPieces.reserveCapacity(tokens.count)

        for (tIndex, token) in tokens.enumerated() {
            switch token.kind {
            case .lineComment, .blockComment:
                if config.stripComments {
                    continue
                }
                rewrittenPieces.append((token.kind, token.text))

            case .whitespace:
                if config.minify {
                    continue
                }
                rewrittenPieces.append((token.kind, token.text))

            case .newline:
                if config.minify {
                    continue
                }
                rewrittenPieces.append((token.kind, token.text))

            case .identifier:
                var outputText = token.text
                if config.renameIdentifiers, let replacement = renameMap[token.text] {
                    if let ntPos = nonTriviaPosByTokenIndex[tIndex] {
                        let prevTok = ntPos > 0 ? nonTrivia[ntPos - 1].element : nil
                        let nextTok = ntPos + 1 < nonTrivia.count ? nonTrivia[ntPos + 1].element : nil

                        let isPropertyAccess = prevTok?.text == "."
                        let isObjectLiteralKey = nextTok?.text == ":" && (prevTok?.text == "{" || prevTok?.text == ",")
                        let isMethodLiteralKey = methodLiteralKeys.contains(ntPos)
                        let isShorthandKey = shorthandObjectKeys.contains(ntPos)
                        let isInProtectedChain = isInsideProtectedMemberChain(at: ntPos, nonTrivia: nonTrivia)

                        // Only rename property access if it's an explicit symbol map entry NOT used as an object-literal key and NOT in a protected chain
                        let allowPropertyRename = config.explicitSymbolMap[token.text] != nil && !preservedObjectPropertyKeys.contains(token.text)
                        if !isInProtectedChain && !isObjectLiteralKey && !isMethodLiteralKey && (!isPropertyAccess || allowPropertyRename) {
                            if isShorthandKey {
                                // Preserve the external ES6 property key in `{ bar }` / `const { bar } = obj`
                                outputText = "\(token.text):\(config.minify ? "" : " ")\(replacement)"
                            } else {
                                outputText = replacement
                            }
                        }
                    }
                }
                rewrittenPieces.append((.identifier, outputText))

            case .string:
                if config.encryptStrings,
                   let ntPos = nonTriviaPosByTokenIndex[tIndex],
                   let unquoted = unescapeJSStringLiteral(token.text),
                   !unquoted.isEmpty,
                   unquoted != "use strict",
                   !config.preservedStrings.contains(unquoted),
                   !isModuleSpecifierOrImport(at: ntPos, nonTrivia: nonTrivia),
                   !isObjectLiteralPropertyKeyString(at: ntPos, nonTrivia: nonTrivia) {
                    let units = Array(unquoted.utf16).map { Int($0) ^ stringXorKey }
                    let encodedCall = "\(decoderFuncName)([\(units.map(String.init).joined(separator: ","))])"
                    encodedStringCount += 1
                    rewrittenPieces.append((.identifier, encodedCall))
                } else {
                    rewrittenPieces.append((token.kind, token.text))
                }

            default:
                rewrittenPieces.append((token.kind, token.text))
            }
        }

        // Reassemble with minimal required whitespace so tokens never accidentally merge
        var body = ""
        if config.minify {
            var prevNonEmptyText = ""
            var prevKind: TokenKind?
            for piece in rewrittenPieces {
                if let pKind = prevKind,
                   needsSeparator(prevText: prevNonEmptyText, prevKind: pKind, nextText: piece.text, nextKind: piece.kind) {
                    body.append(" ")
                }
                body.append(piece.text)
                prevNonEmptyText = piece.text
                prevKind = piece.kind
            }
        } else {
            for piece in rewrittenPieces {
                body.append(piece.text)
            }
        }

        var finalCode = body
        if encodedStringCount > 0 {
            let helper = "function \(decoderFuncName)(a){for(var r='',i=0;i<a.length;i++)r+=String.fromCharCode(a[i]^\(stringXorKey));return r;}"
            finalCode = helper + (config.minify ? "" : "\n") + body
        }

        let validation: JSValidationResult?
        if config.validateWithJavaScriptCore {
            validation = validateSyncWithJavaScriptCore(finalCode)
            if let validation, !validation.succeeded {
                throw WorkbenchError.compilerInvocationFailed(
                    tool: "JavaScriptCore",
                    exitCode: 1,
                    stderr: validation.errorMessage ?? "JS evaluation failed after obfuscation"
                )
            }
        } else {
            validation = nil
        }

        return JSObfuscationResult(
            code: finalCode,
            renamedIdentifiers: renameMap,
            encodedStringCount: encodedStringCount,
            consoleOutputs: validation?.consoleOutputs ?? [],
            validatedByJavaScriptCore: validation != nil
        )
    }

    // MARK: - Synchronous JavaScriptCore Validation (Swift 6 Safe)

    public func validateSyncWithJavaScriptCore(_ code: String) -> JSValidationResult {
        // JSContext & JSValue stay strictly synchronous inside this non-escaping scope.
        let vm = JSVirtualMachine()
        guard let context = JSContext(virtualMachine: vm) else {
            return JSValidationResult(succeeded: false, consoleOutputs: [], errorMessage: "Failed to allocate JSContext")
        }

        var logs: [String] = []
        var capturedError: String?

        context.exceptionHandler = { _, exception in
            capturedError = exception?.toString() ?? "Unknown JS exception"
        }

        let logCollector: @convention(block) (JSValue) -> Void = { value in
            logs.append(value.toString() ?? "")
        }

        context.setObject(logCollector, forKeyedSubscript: "__ow_console_log" as NSString)
        context.evaluateScript("""
        var console = { log: function() { var parts = []; for (var i = 0; i < arguments.length; i++) parts.push(String(arguments[i])); __ow_console_log(parts.join(' ')); }, warn: function(){}, error: function(){}, info: function(){} };
        if (typeof window === 'undefined') {
            var window = {
                webkit: {
                    messageHandlers: new Proxy({}, {
                        get: function() { return { postMessage: function(){} }; }
                    })
                }
            };
        }
        if (typeof NativeModules === 'undefined') {
            var NativeModules = new Proxy({}, {
                get: function() {
                    return new Proxy({}, { get: function() { return function(){}; } });
                }
            });
        }
        """)

        let result = context.evaluateScript(code)
        if let capturedError {
            return JSValidationResult(
                succeeded: false,
                consoleOutputs: logs,
                returnValueDescription: nil,
                errorMessage: capturedError
            )
        }

        return JSValidationResult(
            succeeded: true,
            consoleOutputs: logs,
            returnValueDescription: result?.isUndefined == true ? nil : result?.toString(),
            errorMessage: nil
        )
    }

    // MARK: - Lexer

    public func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        let count = chars.count
        var i = 0
        var line = 1
        var lastSignificantToken: Token?

        while i < count {
            let c = chars[i]

            // Newlines
            if c == "\n" || c == "\r" {
                var j = i + 1
                if c == "\r" && j < count && chars[j] == "\n" {
                    j += 1
                }
                tokens.append(Token(kind: .newline, text: String(chars[i..<j]), line: line))
                line += 1
                i = j
                continue
            }

            // Whitespace (excluding newline)
            if c == " " || c == "\t" || c == "\u{000B}" || c == "\u{000C}" {
                var j = i + 1
                while j < count && (chars[j] == " " || chars[j] == "\t" || chars[j] == "\u{000B}" || chars[j] == "\u{000C}") {
                    j += 1
                }
                tokens.append(Token(kind: .whitespace, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }

            // Line comment
            if c == "/" && i + 1 < count && chars[i + 1] == "/" {
                var j = i + 2
                while j < count && chars[j] != "\n" && chars[j] != "\r" {
                    j += 1
                }
                tokens.append(Token(kind: .lineComment, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }

            // Block comment
            if c == "/" && i + 1 < count && chars[i + 1] == "*" {
                let startLine = line
                var j = i + 2
                while j + 1 < count {
                    if chars[j] == "\n" { line += 1 }
                    if chars[j] == "*" && chars[j + 1] == "/" {
                        j += 2
                        break
                    }
                    j += 1
                }
                if j >= count { j = count }
                tokens.append(Token(kind: .blockComment, text: String(chars[i..<j]), line: startLine))
                i = j
                continue
            }

            // Strings ('...' or "...")
            if c == "\"" || c == "'" {
                let startLine = line
                let quote = c
                var j = i + 1
                while j < count {
                    let ch = chars[j]
                    if ch == "\\" && j + 1 < count {
                        if chars[j + 1] == "\n" { line += 1 }
                        j += 2
                        continue
                    }
                    if ch == "\n" { line += 1 }
                    if ch == quote {
                        j += 1
                        break
                    }
                    j += 1
                }
                let tok = Token(kind: .string(quote: quote), text: String(chars[i..<j]), line: startLine)
                tokens.append(tok)
                lastSignificantToken = tok
                i = j
                continue
            }

            // Template literal (`...`)
            if c == "`" {
                let startLine = line
                var j = i + 1
                var braceDepth = 0
                while j < count {
                    let ch = chars[j]
                    if ch == "\\" && j + 1 < count {
                        if chars[j + 1] == "\n" { line += 1 }
                        j += 2
                        continue
                    }
                    if ch == "\n" { line += 1 }
                    if ch == "$" && j + 1 < count && chars[j + 1] == "{" {
                        braceDepth += 1
                        j += 2
                        continue
                    }
                    if braceDepth > 0 {
                        if ch == "{" { braceDepth += 1 }
                        else if ch == "}" { braceDepth -= 1 }
                        j += 1
                        continue
                    }
                    if ch == "`" {
                        j += 1
                        break
                    }
                    j += 1
                }
                let tok = Token(kind: .templateLiteral, text: String(chars[i..<j]), line: startLine)
                tokens.append(tok)
                lastSignificantToken = tok
                i = j
                continue
            }

            // Regex literal vs division
            if c == "/" && isRegexLiteralStart(after: lastSignificantToken) {
                var j = i + 1
                var inCharClass = false
                var closed = false
                while j < count {
                    let ch = chars[j]
                    if ch == "\n" || ch == "\r" { break }
                    if ch == "\\" && j + 1 < count {
                        j += 2
                        continue
                    }
                    if ch == "[" { inCharClass = true }
                    else if ch == "]" { inCharClass = false }
                    else if ch == "/" && !inCharClass {
                        j += 1
                        while j < count && chars[j].isLetter {
                            j += 1
                        }
                        closed = true
                        break
                    }
                    j += 1
                }
                if closed {
                    let tok = Token(kind: .regexLiteral, text: String(chars[i..<j]), line: line)
                    tokens.append(tok)
                    lastSignificantToken = tok
                    i = j
                    continue
                }
            }

            // Identifiers
            if isJSIdentStart(c) {
                var j = i + 1
                while j < count && isJSIdentContinue(chars[j]) {
                    j += 1
                }
                let tok = Token(kind: .identifier, text: String(chars[i..<j]), line: line)
                tokens.append(tok)
                lastSignificantToken = tok
                i = j
                continue
            }

            // Numbers
            if c.isNumber || (c == "." && i + 1 < count && chars[i + 1].isNumber) {
                var j = i + 1
                while j < count && (chars[j].isHexDigit || chars[j] == "." || chars[j] == "x" || chars[j] == "X" || chars[j] == "e" || chars[j] == "E" || chars[j] == "_" || chars[j] == "n") {
                    j += 1
                }
                let tok = Token(kind: .number, text: String(chars[i..<j]), line: line)
                tokens.append(tok)
                lastSignificantToken = tok
                i = j
                continue
            }

            // Multi-char operators
            let multiOps = ["===", "!==", ">>>", "<<=", ">>=", "...", "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "++", "--", "**", "+=", "-=", "*=", "/=", "%=", "?."]
            var matchedOp: String?
            for op in multiOps {
                let opChars = Array(op)
                if i + opChars.count <= count && Array(chars[i..<(i + opChars.count)]) == opChars {
                    matchedOp = op
                    break
                }
            }
            if let op = matchedOp {
                let tok = Token(kind: .punctuation, text: op, line: line)
                tokens.append(tok)
                lastSignificantToken = tok
                i += op.count
                continue
            }

            let tok = Token(kind: .punctuation, text: String(c), line: line)
            tokens.append(tok)
            lastSignificantToken = tok
            i += 1
        }

        return tokens
    }

    // MARK: - Helpers

    private func classifyBraceContexts(
        in nonTrivia: [(offset: Int, element: Token)]
    ) -> (shorthandKeys: Set<Int>, methodKeys: Set<Int>, objectPropertyNames: Set<String>) {
        enum BraceKind {
            case block
            case objectOrPattern(expectingKey: Bool, parenDepthAtEntry: Int, bracketDepthAtEntry: Int)
        }

        var shorthandKeys = Set<Int>()
        var methodKeys = Set<Int>()
        var objectPropertyNames = Set<String>()
        var stack: [BraceKind] = []
        var parenDepth = 0
        var bracketDepth = 0

        let objectPredecessors: Set<String> = [
            "const", "let", "var", "return", "=", "(", "[", ",", ":", "?",
            "throw", "yield", "await", "&&", "||", "??"
        ]

        for i in 0..<nonTrivia.count {
            let tok = nonTrivia[i].element
            let prev = i > 0 ? nonTrivia[i - 1].element : nil
            let next = i + 1 < nonTrivia.count ? nonTrivia[i + 1].element : nil

            if tok.text == "(" {
                parenDepth += 1
                continue
            }
            if tok.text == ")" {
                parenDepth = max(0, parenDepth - 1)
                continue
            }
            if tok.text == "[" {
                bracketDepth += 1
                continue
            }
            if tok.text == "]" {
                bracketDepth = max(0, bracketDepth - 1)
                continue
            }

            if tok.text == "{" {
                let isObjOrPattern = prev.map { objectPredecessors.contains($0.text) } ?? false
                if isObjOrPattern {
                    stack.append(.objectOrPattern(expectingKey: true, parenDepthAtEntry: parenDepth, bracketDepthAtEntry: bracketDepth))
                } else {
                    stack.append(.block)
                }
                continue
            }

            if tok.text == "}" {
                if !stack.isEmpty {
                    stack.removeLast()
                }
                continue
            }

            guard let top = stack.last,
                  case let .objectOrPattern(expectingKey, pBase, bBase) = top,
                  parenDepth == pBase,
                  bracketDepth == bBase else {
                continue
            }

            if tok.text == "," {
                stack[stack.count - 1] = .objectOrPattern(expectingKey: true, parenDepthAtEntry: pBase, bracketDepthAtEntry: bBase)
                continue
            }

            if tok.text == ":" || tok.text == "=" || tok.text == "..." {
                stack[stack.count - 1] = .objectOrPattern(expectingKey: false, parenDepthAtEntry: pBase, bracketDepthAtEntry: bBase)
                continue
            }

            if expectingKey && tok.kind == .identifier {
                if ["async", "get", "set"].contains(tok.text),
                   let n1 = next, n1.kind == .identifier,
                   i + 2 < nonTrivia.count && nonTrivia[i + 2].element.text == "(" {
                    methodKeys.insert(i + 1)
                    objectPropertyNames.insert(n1.text)
                    stack[stack.count - 1] = .objectOrPattern(expectingKey: false, parenDepthAtEntry: pBase, bracketDepthAtEntry: bBase)
                } else if next?.text == "(" {
                    methodKeys.insert(i)
                    objectPropertyNames.insert(tok.text)
                    stack[stack.count - 1] = .objectOrPattern(expectingKey: false, parenDepthAtEntry: pBase, bracketDepthAtEntry: bBase)
                } else if next?.text == "}" || next?.text == "," || next?.text == "=" {
                    shorthandKeys.insert(i)
                    objectPropertyNames.insert(tok.text)
                    stack[stack.count - 1] = .objectOrPattern(expectingKey: false, parenDepthAtEntry: pBase, bracketDepthAtEntry: bBase)
                } else if next?.text == ":" {
                    objectPropertyNames.insert(tok.text)
                    stack[stack.count - 1] = .objectOrPattern(expectingKey: false, parenDepthAtEntry: pBase, bracketDepthAtEntry: bBase)
                }
            }
        }

        return (shorthandKeys, methodKeys, objectPropertyNames)
    }

    private func isRegexLiteralStart(after prev: Token?) -> Bool {
        guard let prev else { return true }
        switch prev.kind {
        case .identifier:
            return ["return", "throw", "case", "typeof", "void", "delete", "in", "instanceof", "new", "await", "yield", "else"].contains(prev.text)
        case .number, .string, .templateLiteral, .regexLiteral:
            return false
        case .punctuation:
            return ![")", "]", "}", "++", "--"].contains(prev.text)
        case .lineComment, .blockComment, .whitespace, .newline:
            return true
        }
    }

    private func isJSIdentStart(_ c: Character) -> Bool {
        c.isLetter || c == "_" || c == "$"
    }

    private func isJSIdentContinue(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "$"
    }

    private func extractParameterNames(
        from nonTrivia: [(offset: Int, element: Token)],
        openParenPos: Int
    ) -> [(String, Int)] {
        var params: [(String, Int)] = []
        var depth = 0
        var i = openParenPos
        var expectParamName = true

        while i < nonTrivia.count {
            let tok = nonTrivia[i].element
            if tok.text == "(" || tok.text == "[" || tok.text == "{" {
                depth += 1
                i += 1
                continue
            }
            if tok.text == ")" || tok.text == "]" || tok.text == "}" {
                depth -= 1
                if depth == 0 {
                    break
                }
                i += 1
                continue
            }
            if depth == 1 {
                if tok.text == "," {
                    expectParamName = true
                } else if tok.text == "=" || tok.text == ":" {
                    expectParamName = false
                } else if expectParamName && tok.kind == .identifier && tok.text != "..." {
                    params.append((tok.text, tok.line))
                    expectParamName = false
                }
            }
            i += 1
        }
        return params
    }

    private func collectBridgeProtectedIdentifiers(in nonTrivia: [(offset: Int, element: Token)]) -> Set<String> {
        var protected = Set<String>()
        for i in 0..<nonTrivia.count {
            let tok = nonTrivia[i].element
            if tok.text == "messageHandlers" && i >= 2 && nonTrivia[i - 1].element.text == "." {
                if i + 2 < nonTrivia.count && nonTrivia[i + 1].element.text == "." {
                    protected.insert(nonTrivia[i + 2].element.text)
                }
            } else if tok.text == "NativeModules" && i + 2 < nonTrivia.count && nonTrivia[i + 1].element.text == "." {
                protected.insert(nonTrivia[i + 2].element.text)
                if i + 4 < nonTrivia.count && nonTrivia[i + 3].element.text == "." {
                    protected.insert(nonTrivia[i + 4].element.text)
                }
            } else if tok.text == "JSExport" {
                protected.insert(tok.text)
            }
        }
        return protected
    }

    private func isInsideProtectedMemberChain(at pos: Int, nonTrivia: [(offset: Int, element: Token)]) -> Bool {
        var back = pos
        var chain: [String] = []
        while back >= 2 && nonTrivia[back - 1].element.text == "." && nonTrivia[back - 2].element.kind == .identifier {
            chain.insert(nonTrivia[back - 2].element.text, at: 0)
            back -= 2
        }
        if chain.contains("messageHandlers") || chain.contains("webkit") || chain.contains("NativeModules") || chain.contains("JSExport") {
            return true
        }
        if let root = chain.first, ["window", "console", "JSON", "Math", "Object", "Array", "uni", "plus", "wx", "module", "exports"].contains(root) {
            return true
        }
        return false
    }

    private func isExportedIdentifier(_ name: String, in nonTrivia: [(offset: Int, element: Token)]) -> Bool {
        for i in 0..<nonTrivia.count {
            let tok = nonTrivia[i].element
            if tok.text == name {
                if i > 0 && nonTrivia[i - 1].element.text == "export" {
                    return true
                }
                if i > 1 && nonTrivia[i - 2].element.text == "export" && nonTrivia[i - 1].element.text == "default" {
                    return true
                }
            }
        }
        return false
    }

    private func isModuleSpecifierOrImport(at pos: Int, nonTrivia: [(offset: Int, element: Token)]) -> Bool {
        if pos > 0 && nonTrivia[pos - 1].element.text == "from" { return true }
        if pos > 0 && nonTrivia[pos - 1].element.text == "import" { return true }
        if pos >= 2 && nonTrivia[pos - 1].element.text == "(" && nonTrivia[pos - 2].element.text == "require" {
            return true
        }
        return false
    }

    private func isObjectLiteralPropertyKeyString(at pos: Int, nonTrivia: [(offset: Int, element: Token)]) -> Bool {
        if pos + 1 < nonTrivia.count && nonTrivia[pos + 1].element.text == ":" {
            if pos == 0 || nonTrivia[pos - 1].element.text == "{" || nonTrivia[pos - 1].element.text == "," {
                return true
            }
        }
        return false
    }

    private func unescapeJSStringLiteral(_ literal: String) -> String? {
        guard literal.count >= 2 else { return nil }
        let inner = String(literal.dropFirst().dropLast())
        var result = ""
        let chars = Array(inner)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\" && i + 1 < chars.count {
                let next = chars[i + 1]
                switch next {
                case "n": result.append("\n"); i += 2
                case "r": result.append("\r"); i += 2
                case "t": result.append("\t"); i += 2
                case "\\": result.append("\\"); i += 2
                case "\"": result.append("\""); i += 2
                case "'": result.append("'"); i += 2
                case "x" where i + 3 < chars.count:
                    let hex = String(chars[(i + 2)...(i + 3)])
                    if let val = UInt32(hex, radix: 16), let scalar = UnicodeScalar(val) {
                        result.append(Character(scalar))
                        i += 4
                    } else {
                        return nil
                    }
                case "u":
                    // Handle \uXXXX and \u{...}
                    if i + 2 < chars.count && chars[i + 2] == "{" {
                        if let closeIdx = chars[(i + 3)...].firstIndex(of: "}") {
                            let hex = String(chars[(i + 3)..<closeIdx])
                            if let val = UInt32(hex, radix: 16), let scalar = UnicodeScalar(val) {
                                result.append(Character(scalar))
                                i = closeIdx + 1
                                continue
                            }
                        }
                        return nil
                    } else if i + 5 < chars.count {
                        let hex = String(chars[(i + 2)...(i + 5)])
                        if let val = UInt32(hex, radix: 16), let scalar = UnicodeScalar(val) {
                            result.append(Character(scalar))
                            i += 6
                        } else {
                            return nil
                        }
                    } else {
                        return nil
                    }
                default:
                    result.append(next)
                    i += 2
                }
            } else {
                result.append(c)
                i += 1
            }
        }
        return result
    }

    private func needsSeparator(prevText: String, prevKind: TokenKind, nextText: String, nextKind: TokenKind) -> Bool {
        guard let prevLast = prevText.last, let nextFirst = nextText.first else { return false }
        let prevWord = prevLast.isLetter || prevLast.isNumber || prevLast == "_" || prevLast == "$"
        let nextWord = nextFirst.isLetter || nextFirst.isNumber || nextFirst == "_" || nextFirst == "$"
        if prevWord && nextWord {
            return true
        }
        if (prevLast == "+" && nextFirst == "+") || (prevLast == "-" && nextFirst == "-") {
            return true
        }
        if prevLast == "/" && nextFirst == "/" {
            return true
        }
        if case .number = prevKind, nextFirst == "." {
            return true
        }
        return false
    }

    private func generateJSIdentifier(prng: inout SeededPRNG, used: inout Set<String>) -> String {
        let prefixes = ["_a", "_b", "_c", "_d", "_e", "_f", "_g", "_h", "_k", "_m", "_n", "_p", "_r", "_s", "_t", "_v", "_x"]
        let alpha = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        for _ in 0..<256 {
            let p = prng.pick(from: prefixes) ?? "_x"
            var chars: [Character] = []
            for _ in 0..<4 {
                chars.append(prng.pick(from: alpha) ?? "a")
            }
            let cand = p + String(chars)
            if !used.contains(cand) {
                used.insert(cand)
                return cand
            }
        }
        let fallback = "_z\(prng.nextInt(upperBound: 999_999))"
        used.insert(fallback)
        return fallback
    }

    private func configuredEngineOutput(_ source: String) -> String? {
        if let output = ScriptComponent.run(source: source) { return output }
        guard let cli = DeveloperToolchain.scriptExecutable("javascript-obfuscator") else { return nil }
        return try? runExternalObfuscator(cliPath: cli, source: source)
    }

    private func runExternalObfuscator(cliPath: String, source: String) throws -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ow_js_\(UUID().uuidString).js")
        let outTmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ow_js_out_\(UUID().uuidString).js")
        defer {
            try? FileManager.default.removeItem(at: tmp)
            try? FileManager.default.removeItem(at: outTmp)
        }
        try source.write(to: tmp, atomically: true, encoding: .utf8)
        let res = try LanguageEngineUtilities.runProcess(
            executablePath: cliPath,
            arguments: [tmp.path, "--output", outTmp.path],
            environment: ["PATH": DeveloperToolchain.scriptSearchPath]
        )
        guard res.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(tool: "javascript-obfuscator", exitCode: res.exitCode, stderr: res.stderr)
        }
        return try String(contentsOf: outTmp, encoding: .utf8)
    }

    private static let crossPlatformLifecycleHooks: Set<String> = [
        "onLaunch", "onShow", "onHide", "onLoad", "onReady", "onUnload",
        "onPullDownRefresh", "onReachBottom", "onShareAppMessage"
    ]

    private static let defaultPreservedIdentifiers: Set<String> = [
        "window", "document", "console", "JSON", "Math", "Array", "Object", "String",
        "Number", "Boolean", "Promise", "Date", "RegExp", "Error", "Map", "Set",
        "webkit", "messageHandlers", "postMessage", "NativeModules", "JSExport",
        "module", "exports", "require", "globalThis", "self",
        "uni", "plus", "wx", "getApp", "getCurrentPages", "Page", "App", "Component"
    ]
}
