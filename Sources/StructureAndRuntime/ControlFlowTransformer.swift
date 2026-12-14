import Foundation
import ProfileStore
import WorkbenchModels

public struct ControlFlowTransformResult: Codable, Sendable, Equatable, Hashable {
    public var modifiedFiles: [String]
    public var flattenedFunctionsCount: Int
    public var opaquePredicatesInjected: Int
    public var shuffledTypesCount: Int
    public var warnings: [String]

    public init(
        modifiedFiles: [String] = [],
        flattenedFunctionsCount: Int = 0,
        opaquePredicatesInjected: Int = 0,
        shuffledTypesCount: Int = 0,
        warnings: [String] = []
    ) {
        self.modifiedFiles = modifiedFiles
        self.flattenedFunctionsCount = flattenedFunctionsCount
        self.opaquePredicatesInjected = opaquePredicatesInjected
        self.shuffledTypesCount = shuffledTypesCount
        self.warnings = warnings
    }
}

public struct ControlFlowTransformer: Sendable {
    public init() {}

    public func transform(
        in projectRoot: URL,
        seed: String,
        excludedRules: [WhitelistRule] = [],
        shuffleMethodsOnly: Bool = false
    ) throws -> ControlFlowTransformResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }

        let whitelist = WhitelistEngine(rules: excludedRules)
        var prng = SeededPRNG(seed: "\(seed)::cfg-transform")

        let files = StructureUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["m", "mm", "c", "cpp", "swift"]
        )

        var modifiedFiles: [String] = []
        var flattenedCount = 0
        var opaqueCount = 0
        var shuffledCount = 0

        for fileURL in files {
            let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(relPath)
                || StructureUtilities.isSwiftPackageManifest(fileURL)
                || StructureUtilities.isTestOrPreviewRelativePath(relPath) {
                continue
            }
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            let ext = fileURL.pathExtension.lowercased()
            var current = original
            var fileModified = false

            if ext == "swift" {
                let shuffleRes = shuffleSwiftTypeMethods(in: current, prng: &prng)
                if shuffleRes.shuffledTypes > 0 {
                    current = shuffleRes.code
                    shuffledCount += shuffleRes.shuffledTypes
                    fileModified = true
                }
                if !shuffleMethodsOnly {
                    let cfgRes = transformSwiftBodies(in: current, prng: &prng)
                    if cfgRes.flattened > 0 || cfgRes.opaque > 0 {
                        current = cfgRes.code
                        flattenedCount += cfgRes.flattened
                        opaqueCount += cfgRes.opaque
                        fileModified = true
                    }
                }
            } else {
                if ext == "m" || ext == "mm" {
                    let shuffleRes = shuffleObjCImplementationMethods(in: current, prng: &prng)
                    if shuffleRes.shuffledTypes > 0 {
                        current = shuffleRes.code
                        shuffledCount += shuffleRes.shuffledTypes
                        fileModified = true
                    }
                }
                if !shuffleMethodsOnly {
                    let cfgRes = transformObjCCBodies(in: current, prng: &prng)
                    if cfgRes.flattened > 0 || cfgRes.opaque > 0 {
                        current = cfgRes.code
                        flattenedCount += cfgRes.flattened
                        opaqueCount += cfgRes.opaque
                        fileModified = true
                    }
                }
            }

            if fileModified && current != original {
                try current.write(to: fileURL, atomically: true, encoding: .utf8)
                modifiedFiles.append(relPath)
            }
        }

        return ControlFlowTransformResult(
            modifiedFiles: modifiedFiles,
            flattenedFunctionsCount: flattenedCount,
            opaquePredicatesInjected: opaqueCount,
            shuffledTypesCount: shuffledCount
        )
    }

    // MARK: - Method Order Shuffling

    public func shuffleObjCImplementationMethods(
        in source: String,
        prng: inout SeededPRNG
    ) -> (code: String, shuffledTypes: Int) {
        let chars = Array(source)
        var i = 0
        var shuffledTypes = 0
        var replacements: [(start: Int, end: Int, text: String)] = []

        while i < chars.count {
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if chars[i] == "@" && matchWord(chars: chars, at: i, word: "@implementation") {
                // Find end of @implementation line (and optional ivar brace block)
                var scan = i + "@implementation".count
                while scan < chars.count && chars[scan] != "\n" {
                    if chars[scan] == "{" {
                        if let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: scan) {
                            scan = close + 1
                            break
                        }
                    }
                    scan += 1
                }
                if scan < chars.count && chars[scan] == "\n" { scan += 1 }
                let implBodyStart = scan

                // Find matching @end
                var endScan = implBodyStart
                while endScan < chars.count {
                    if chars[endScan] == "\"" {
                        endScan = StructureUtilities.skipQuotedString(in: chars, startIndex: endScan)
                        continue
                    }
                    if chars[endScan] == "/" && endScan + 1 < chars.count {
                        if chars[endScan + 1] == "/" {
                            while endScan < chars.count && chars[endScan] != "\n" { endScan += 1 }
                            continue
                        } else if chars[endScan + 1] == "*" {
                            endScan += 2
                            while endScan + 1 < chars.count && !(chars[endScan] == "*" && chars[endScan + 1] == "/") { endScan += 1 }
                            endScan += 2
                            continue
                        }
                    }
                    if chars[endScan] == "@" && matchWord(chars: chars, at: endScan, word: "@end") {
                        break
                    }
                    endScan += 1
                }

                if endScan > implBodyStart {
                    let slice = String(chars[implBodyStart..<endScan])
                    if let shuffledSlice = shuffleObjCMethodBlocks(in: slice, prng: &prng) {
                        replacements.append((implBodyStart, endScan, shuffledSlice))
                        shuffledTypes += 1
                    }
                }
                i = endScan + 4
                continue
            }
            i += 1
        }

        guard !replacements.isEmpty else { return (source, 0) }
        var outChars = chars
        for rep in replacements.sorted(by: { $0.start > $1.start }) {
            outChars.replaceSubrange(rep.start..<rep.end, with: Array(rep.text))
        }
        return (String(outChars), shuffledTypes)
    }

    private func shuffleObjCMethodBlocks(in implBody: String, prng: inout SeededPRNG) -> String? {
        let chars = Array(implBody)
        var methodRanges: [(start: Int, end: Int)] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if (chars[i] == "-" || chars[i] == "+") && isAtLineStart(chars: chars, index: i) {
                var j = i + 1
                while j < chars.count && chars[j] != "{" && chars[j] != ";" {
                    if chars[j] == "\"" {
                        j = StructureUtilities.skipQuotedString(in: chars, startIndex: j)
                        continue
                    }
                    j += 1
                }
                if j < chars.count && chars[j] == "{" {
                    if let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: j) {
                        methodRanges.append((i, close + 1))
                        i = close + 1
                        continue
                    }
                }
            }
            i += 1
        }

        guard methodRanges.count >= 2 else { return nil }
        // Only shuffle when the body between methods contains whitespace/comments only (no C functions or @synthesize interleaved)
        for idx in 0..<(methodRanges.count - 1) {
            let between = String(chars[methodRanges[idx].end..<methodRanges[idx + 1].start]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !between.isEmpty { return nil }
        }

        let blocks = methodRanges.map { String(chars[$0.start..<$0.end]) }
        var shuffled = prng.shuffled(blocks)
        if shuffled == blocks && blocks.count >= 2 {
            shuffled.swapAt(0, 1)
        }
        let prefix = String(chars[0..<methodRanges.first!.start])
        let suffix = String(chars[methodRanges.last!.end..<chars.count])
        return prefix + shuffled.joined(separator: "\n") + suffix
    }

    public func shuffleSwiftTypeMethods(
        in source: String,
        prng: inout SeededPRNG
    ) -> (code: String, shuffledTypes: Int) {
        let chars = Array(source)
        var i = 0
        var shuffledTypes = 0
        var replacements: [(start: Int, end: Int, text: String)] = []

        while i < chars.count {
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if matchWord(chars: chars, at: i, word: "class") || matchWord(chars: chars, at: i, word: "struct") {
                let kwLen = matchWord(chars: chars, at: i, word: "class") ? 5 : 6
                let prevNonSpace = previousNonWhitespaceChar(chars: chars, before: i)
                let prevWord = previousWord(chars: chars, before: i)
                let isValidStart = (prevNonSpace == nil || prevNonSpace == "\n" || prevNonSpace == "}" || prevNonSpace == ";" || prevNonSpace == ")" || ["public", "private", "internal", "fileprivate", "open", "final"].contains(prevWord ?? ""))
                if isValidStart && prevWord != "func" {
                    // Check not `class func` / `class var` / `class let`
                    var after = i + kwLen
                    while after < chars.count && chars[after].isWhitespace { after += 1 }
                    if !matchWord(chars: chars, at: after, word: "func")
                        && !matchWord(chars: chars, at: after, word: "var")
                        && !matchWord(chars: chars, at: after, word: "let") {
                        var bracePos = after
                        while bracePos < chars.count && chars[bracePos] != "{" && chars[bracePos] != ";" {
                            bracePos += 1
                        }
                        if bracePos < chars.count && chars[bracePos] == "{" {
                            if let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: bracePos) {
                                let inner = String(chars[(bracePos + 1)..<close])
                                if let shuffledInner = shuffleTopLevelSwiftFuncDecls(in: inner, prng: &prng) {
                                    replacements.append((bracePos + 1, close, shuffledInner))
                                    shuffledTypes += 1
                                }
                                i = close + 1
                                continue
                            }
                        }
                    }
                }
            }
            i += 1
        }

        guard !replacements.isEmpty else { return (source, 0) }
        var outChars = chars
        for rep in replacements.sorted(by: { $0.start > $1.start }) {
            outChars.replaceSubrange(rep.start..<rep.end, with: Array(rep.text))
        }
        return (String(outChars), shuffledTypes)
    }

    private func shuffleTopLevelSwiftFuncDecls(in typeBody: String, prng: inout SeededPRNG) -> String? {
        let chars = Array(typeBody)
        var funcRanges: [(start: Int, end: Int)] = []
        var i = 0
        var depth = 0

        while i < chars.count {
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if chars[i] == "{" { depth += 1; i += 1; continue }
            if chars[i] == "}" { depth = max(0, depth - 1); i += 1; continue }

            if depth == 0 && matchWord(chars: chars, at: i, word: "func") {
                // Walk backward to start of line (to keep `@objc` / `private` / `static` modifiers)
                var lineStart = i
                while lineStart > 0 && chars[lineStart - 1] != "\n" {
                    lineStart -= 1
                }
                if let bodyOpen = StructureUtilities.findSwiftFunctionBodyOpenBrace(in: chars, funcKeywordIndex: i),
                   let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: bodyOpen) {
                    funcRanges.append((lineStart, close + 1))
                    i = close + 1
                    continue
                }
            }
            i += 1
        }

        guard funcRanges.count >= 2 else { return nil }
        for idx in 0..<(funcRanges.count - 1) {
            let between = String(chars[funcRanges[idx].end..<funcRanges[idx + 1].start]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !between.isEmpty { return nil }
        }

        let blocks = funcRanges.map { String(chars[$0.start..<$0.end]) }
        var shuffled = prng.shuffled(blocks)
        if shuffled == blocks {
            shuffled.swapAt(0, 1)
        }
        let prefix = String(chars[0..<funcRanges.first!.start])
        let suffix = String(chars[funcRanges.last!.end..<chars.count])
        return prefix + shuffled.joined(separator: "\n\n") + suffix
    }

    // MARK: - Control Flow Flattening & Seeded Opaque Predicates

    public func transformObjCCBodies(
        in source: String,
        prng: inout SeededPRNG
    ) -> (code: String, flattened: Int, opaque: Int) {
        let chars = Array(source)
        var flattened = 0
        var opaque = 0
        var replacements: [(start: Int, end: Int, text: String)] = []

        var i = 0
        var inImpl = false
        while i < chars.count {
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if chars[i] == "@" {
                if matchWord(chars: chars, at: i, word: "@implementation") { inImpl = true }
                else if matchWord(chars: chars, at: i, word: "@end") { inImpl = false }
            }

            if inImpl && (chars[i] == "-" || chars[i] == "+") && isAtLineStart(chars: chars, index: i) {
                var j = i + 1
                while j < chars.count && chars[j] != "{" && chars[j] != ";" {
                    if chars[j] == "\"" {
                        j = StructureUtilities.skipQuotedString(in: chars, startIndex: j)
                        continue
                    }
                    j += 1
                }
                if j < chars.count && chars[j] == "{" {
                    if let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: j) {
                        let body = String(chars[(j + 1)..<close])
                        if let transformed = transformObjCBody(body, prng: &prng) {
                            replacements.append((j + 1, close, "\n" + transformed.code + "\n"))
                            flattened += transformed.didFlatten ? 1 : 0
                            opaque += transformed.opaqueCount
                        }
                        i = close + 1
                        continue
                    }
                }
            }
            i += 1
        }

        guard !replacements.isEmpty else { return (source, 0, 0) }
        var outChars = chars
        for rep in replacements.sorted(by: { $0.start > $1.start }) {
            outChars.replaceSubrange(rep.start..<rep.end, with: Array(rep.text))
        }
        return (String(outChars), flattened, opaque)
    }

    private func transformObjCBody(
        _ body: String,
        prng: inout SeededPRNG
    ) -> (code: String, didFlatten: Bool, opaqueCount: Int)? {
        let unsafeMarkers = ["@try", "@catch", "@finally", "@autoreleasepool", "@synchronized", "for ", "for(", "while ", "while(", "do ", "do{", "goto "]
        for m in unsafeMarkers where body.contains(m) {
            return nil
        }

        let stmts = splitCStatements(body)
        guard !stmts.isEmpty else { return nil }

        // Only flatten into switch-state-machine if statements have no variable declarations crossing blocks
        // or if we can safely inject opaque predicate + flatten non-declaring blocks.
        let hasLocalDeclInMiddle = stmts.dropLast().contains { looksLikeCDeclaration($0) }
        let seedVal = Int32(bitPattern: UInt32(prng.nextInt(upperBound: 0x3FFF_FFFF)))
        let anchorVar = "__obfAnchor_\(prng.nextInt(upperBound: 99999))"

        if stmts.count >= 3 && !hasLocalDeclInMiddle {
            // Switch-state-machine flattening + seeded opaque predicate
            let s0 = Int(seedVal & 0xFFFF) + 100
            let s1 = s0 + Int(prng.nextInt(upperBound: 50) + 1)
            let s2 = s1 + Int(prng.nextInt(upperBound: 50) + 1)
            let sEnd = s2 + Int(prng.nextInt(upperBound: 50) + 1)

            let mid = stmts.count / 2
            let blockA = stmts[0..<mid].joined(separator: "\n            ")
            let blockB = stmts[mid..<(stmts.count - 1)].joined(separator: "\n            ")
            let lastStmt = stmts.last!

            let flattenedCode = """
                volatile int \(anchorVar) = \(prng.nextInt(upperBound: 97) + 3);
                int __obfState = \(s0);
                while (__obfState != \(sEnd)) {
                    switch (__obfState) {
                        case \(s0): {
                            if (((\(anchorVar) * (\(anchorVar) + 1)) & 1) == 0) {
                                __obfState = \(s1);
                            } else {
                                __obfState = \(sEnd);
                            }
                            break;
                        }
                        case \(s1): {
                            \(blockA)
                            __obfState = \(s2);
                            break;
                        }
                        case \(s2): {
                            \(blockB)
                            __obfState = \(sEnd);
                            break;
                        }
                        default:
                            __obfState = \(sEnd);
                            break;
                    }
                }
                \(lastStmt)
            """
            return (flattenedCode, true, 1)
        }

        // Otherwise inject a seeded opaque predicate guard around the first non-declaration statement or body
        if !stmts.last!.hasPrefix("return") {
            return nil
        }
        let prefixStmts = stmts.dropLast().joined(separator: "\n        ")
        let retStmt = stmts.last!
        let safeOpaque: String
        if hasLocalDeclInMiddle {
            safeOpaque = """
                volatile int \(anchorVar) = \(prng.nextInt(upperBound: 113) + 5);
                if (((\(anchorVar) * (\(anchorVar) + 1)) & 1) != 0) {
                    \(retStmt)
                }
                \(prefixStmts)
                \(retStmt)
            """
        } else {
            safeOpaque = """
                volatile int \(anchorVar) = \(prng.nextInt(upperBound: 113) + 5);
                if (((\(anchorVar) * (\(anchorVar) + 1)) & 1) == 0) {
                    \(prefixStmts.isEmpty ? "(void)\(anchorVar);" : prefixStmts)
                }
                \(retStmt)
            """
        }
        return (safeOpaque, false, 1)
    }

    private func defaultReturnExprForObjCCFallback(in returnStmt: String) -> String {
        if returnStmt.contains("YES") || returnStmt.contains("NO") { return "NO" }
        return "nil"
    }

    public func transformSwiftBodies(
        in source: String,
        prng: inout SeededPRNG
    ) -> (code: String, flattened: Int, opaque: Int) {
        let chars = Array(source)
        let protocolRanges = StructureUtilities.swiftProtocolBodyRanges(in: chars)
        var flattened = 0
        var opaque = 0
        var replacements: [(start: Int, end: Int, text: String)] = []

        var i = 0
        while i < chars.count {
            if let protRange = protocolRanges.first(where: { $0.contains(i) }) {
                i = protRange.upperBound
                continue
            }
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if matchWord(chars: chars, at: i, word: "func") {
                if let bodyOpen = StructureUtilities.findSwiftFunctionBodyOpenBrace(in: chars, funcKeywordIndex: i),
                   let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: bodyOpen) {
                    let sig = String(chars[i..<bodyOpen])
                    if StructureUtilities.isResultBuilderOrOpaqueViewFunction(chars: chars, funcIndex: i, signature: sig) {
                        i = close + 1
                        continue
                    }
                    let body = String(chars[(bodyOpen + 1)..<close])
                    if let transformed = transformSwiftBody(body, signature: sig, prng: &prng) {
                        replacements.append((bodyOpen + 1, close, "\n" + transformed.code + "\n"))
                        flattened += transformed.didFlatten ? 1 : 0
                        opaque += transformed.opaqueCount
                    }
                    i = close + 1
                    continue
                }
            }
            i += 1
        }

        guard !replacements.isEmpty else { return (source, 0, 0) }
        var outChars = chars
        for rep in replacements.sorted(by: { $0.start > $1.start }) {
            outChars.replaceSubrange(rep.start..<rep.end, with: Array(rep.text))
        }
        return (String(outChars), flattened, opaque)
    }

    private func transformSwiftBody(
        _ body: String,
        signature: String,
        prng: inout SeededPRNG
    ) -> (code: String, didFlatten: Bool, opaqueCount: Int)? {
        let unsafeMarkers = [
            "do {", "do{", "catch ", "defer ", "defer{", "for ", "while ",
            "repeat ", "switch ", "guard ", "break", "continue"
        ]
        for u in unsafeMarkers where body.contains(u) {
            return nil
        }

        let stmts = StructureUtilities.splitSwiftTopLevelStatements(body)
        guard !stmts.isEmpty else { return nil }

        // Crucial: do not inject statements before a single-expression implicit return in Swift
        let hasArrowReturn = StructureUtilities.functionSignatureHasNonVoidReturn(signature)
        let hasExplicitReturn = stmts.contains { $0.hasPrefix("return ") || $0 == "return" }
        if hasArrowReturn && !hasExplicitReturn {
            return nil
        }

        let hasDecl = stmts.dropLast().contains { $0.hasPrefix("let ") || $0.hasPrefix("var ") }
        let seedConst = prng.nextInt(upperBound: 127) + 3
        let stateVar = "__obfState_\(prng.nextInt(upperBound: 99999))"
        let probeVar = "__obfProbe_\(prng.nextInt(upperBound: 99999))"

        let bodyStmts = hasArrowReturn ? Array(stmts.dropLast()) : stmts
        if bodyStmts.count >= 2 && !hasDecl && (!hasArrowReturn || stmts.last!.hasPrefix("return ")) {
            let s0 = prng.nextInt(upperBound: 500) + 10
            let s1 = s0 + prng.nextInt(upperBound: 40) + 1
            let s2 = s1 + prng.nextInt(upperBound: 40) + 1
            let sEnd = s2 + prng.nextInt(upperBound: 40) + 1

            let tailReturn = hasArrowReturn ? stmts.last! : ""
            let mid = max(1, bodyStmts.count / 2)
            let partA = bodyStmts[0..<mid].joined(separator: "\n                ")
            let partB = bodyStmts[mid..<bodyStmts.count].joined(separator: "\n                ")

            let flattened = """
                let \(probeVar) = (Int(CommandLine.argc) & 0xFF) ^ \(seedConst)
                var \(stateVar) = \(s0)
                while \(stateVar) != \(sEnd) {
                    switch \(stateVar) {
                    case \(s0):
                        if ((\(probeVar) &* (\(probeVar) &+ 1)) & 1) == 0 {
                            \(stateVar) = \(s1)
                        } else {
                            \(stateVar) = \(sEnd)
                        }
                    case \(s1):
                        \(partA)
                        \(stateVar) = \(s2)
                    case \(s2):
                        \(partB.isEmpty ? "_ = \(probeVar)" : partB)
                        \(stateVar) = \(sEnd)
                    default:
                        \(stateVar) = \(sEnd)
                    }
                }
                \(tailReturn)
            """
            return (flattened, true, 1)
        }

        // Inject seeded opaque predicate without breaking local variable scope
        if hasExplicitReturn, let lastStmt = stmts.last, lastStmt.hasPrefix("return ") {
            let prefix = stmts.dropLast().joined(separator: "\n    ")
            let code: String
            if hasDecl {
                code = """
                    let \(probeVar) = (Int(CommandLine.argc) & 0xFF) &+ \(seedConst)
                    if ((\(probeVar) &* (\(probeVar) &+ 1)) & 1) != 0 {
                        fatalError()
                    }
                    \(prefix)
                    \(lastStmt)
                """
            } else {
                code = """
                    let \(probeVar) = (Int(CommandLine.argc) & 0xFF) &+ \(seedConst)
                    if ((\(probeVar) &* (\(probeVar) &+ 1)) & 1) == 0 {
                        \(prefix.isEmpty ? "_ = \(probeVar)" : prefix)
                    }
                    \(lastStmt)
                """
            }
            return (code, false, 1)
        }

        return nil
    }

    // MARK: - Helpers

    private func splitCStatements(_ body: String) -> [String] {
        var stmts: [String] = []
        var cur = ""
        var bDepth = 0
        var pDepth = 0
        let chars = Array(body)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                let end = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                cur.append(contentsOf: chars[i..<end])
                i = end
                continue
            }
            if c == "{" { bDepth += 1 }
            else if c == "}" { bDepth = max(0, bDepth - 1) }
            else if c == "(" { pDepth += 1 }
            else if c == ")" { pDepth = max(0, pDepth - 1) }
            cur.append(c)
            if c == ";" && bDepth == 0 && pDepth == 0 {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { stmts.append(t) }
                cur.removeAll(keepingCapacity: true)
            }
            i += 1
        }
        return stmts
    }

    private func looksLikeCDeclaration(_ stmt: String) -> Bool {
        let trimmed = stmt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("return ") || trimmed.hasPrefix("[") || trimmed.hasPrefix("self.") {
            return false
        }
        guard let eqIdx = trimmed.firstIndex(of: "=") else {
            return false
        }
        let lhs = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespaces)
        if lhs.contains(".") || lhs.contains("[") || lhs.contains("->") {
            return false
        }
        if let last = lhs.last, ["+", "-", "*", "/", "%", "&", "|", "^", "<", ">", "!"].contains(last) {
            return false
        }
        return lhs.split(whereSeparator: \.isWhitespace).count >= 2 || lhs.contains("*")
    }

    private func matchWord(chars: [Character], at index: Int, word: String) -> Bool {
        let wordChars = Array(word)
        guard index + wordChars.count <= chars.count else { return false }
        for k in 0..<wordChars.count where chars[index + k] != wordChars[k] {
            return false
        }
        if index > 0 && (chars[index - 1].isLetter || chars[index - 1].isNumber || chars[index - 1] == "_") {
            return false
        }
        let after = index + wordChars.count
        if after < chars.count && (chars[after].isLetter || chars[after].isNumber || chars[after] == "_") {
            return false
        }
        return true
    }

    private func isAtLineStart(chars: [Character], index: Int) -> Bool {
        var j = index - 1
        while j >= 0 {
            if chars[j] == "\n" { return true }
            if !chars[j].isWhitespace { return false }
            j -= 1
        }
        return true
    }

    private func previousNonWhitespaceChar(chars: [Character], before index: Int) -> Character? {
        var j = index - 1
        while j >= 0 {
            if !chars[j].isWhitespace { return chars[j] }
            j -= 1
        }
        return nil
    }

    private func previousWord(chars: [Character], before index: Int) -> String? {
        var j = index - 1
        while j >= 0 && chars[j].isWhitespace { j -= 1 }
        guard j >= 0 && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") else { return nil }
        let end = j + 1
        while j >= 0 && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j -= 1 }
        return String(chars[(j + 1)..<end])
    }
}
