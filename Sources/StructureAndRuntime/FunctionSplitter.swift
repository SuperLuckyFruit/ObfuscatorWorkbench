import Foundation
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels

public struct FunctionSplitResult: Codable, Sendable, Equatable, Hashable {
    public var modifiedFiles: [String]
    public var splitFunctionsCount: Int
    public var skippedUnsafeFunctionsCount: Int
    public var warnings: [String]

    public init(
        modifiedFiles: [String] = [],
        splitFunctionsCount: Int = 0,
        skippedUnsafeFunctionsCount: Int = 0,
        warnings: [String] = []
    ) {
        self.modifiedFiles = modifiedFiles
        self.splitFunctionsCount = splitFunctionsCount
        self.skippedUnsafeFunctionsCount = skippedUnsafeFunctionsCount
        self.warnings = warnings
    }
}

public struct FunctionSplitter: Sendable {
    public init() {}

    public func splitFunctions(
        in projectRoot: URL,
        seed: String,
        clangEnableObjCWeak: Bool? = nil,
        excludedRules: [WhitelistRule] = []
    ) throws -> FunctionSplitResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }

        let effectiveObjCWeak: Bool
        if let clangEnableObjCWeak {
            effectiveObjCWeak = clangEnableObjCWeak
        } else if let buildInfo = try? PbxprojSynchronizer.extractBuildInfo(from: projectRoot) {
            effectiveObjCWeak = buildInfo.clangEnableObjcWeak
        } else {
            effectiveObjCWeak = true
        }

        let whitelist = WhitelistEngine(rules: excludedRules)
        var prng = SeededPRNG(seed: "\(seed)::func-split")

        let files = StructureUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["m", "mm", "swift"]
        )

        var modifiedFiles: [String] = []
        var totalSplit = 0
        var totalSkipped = 0
        let warnings: [String] = []

        for fileURL in files {
            let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(relPath)
                || StructureUtilities.isSwiftPackageManifest(fileURL)
                || StructureUtilities.isTestOrPreviewRelativePath(relPath) {
                continue
            }
            guard let source = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            let ext = fileURL.pathExtension.lowercased()
            if ext == "m" || ext == "mm" {
                let res = splitObjCSource(source, prng: &prng, clangEnableObjCWeak: effectiveObjCWeak)
                totalSplit += res.splitCount
                totalSkipped += res.skippedCount
                if res.splitCount > 0 && res.code != source {
                    try res.code.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                }
            } else if ext == "swift" {
                let res = splitSwiftSource(source, prng: &prng)
                totalSplit += res.splitCount
                totalSkipped += res.skippedCount
                if res.splitCount > 0 && res.code != source {
                    try res.code.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                }
            }
        }

        return FunctionSplitResult(
            modifiedFiles: modifiedFiles,
            splitFunctionsCount: totalSplit,
            skippedUnsafeFunctionsCount: totalSkipped,
            warnings: warnings
        )
    }

    // MARK: - Objective-C Function Splitter

    public func splitObjCSource(
        _ source: String,
        prng: inout SeededPRNG,
        clangEnableObjCWeak: Bool
    ) -> (code: String, splitCount: Int, skippedCount: Int) {
        let chars = Array(source)
        var splitCount = 0
        var skippedCount = 0
        var generatedHelpers: [String] = []

        struct Replacement {
            let start: Int
            let end: Int
            let text: String
        }
        var replacements: [Replacement] = []

        // Scan for Objective-C method implementations inside @implementation ... @end
        var i = 0
        var inImplementation = false
        var currentClassName = ""

        while i < chars.count {
            // Skip comments and strings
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
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                let atKw = String(chars[i..<j])
                if atKw == "@implementation" {
                    inImplementation = true
                    var k = j
                    while k < chars.count && chars[k].isWhitespace { k += 1 }
                    var endName = k
                    while endName < chars.count && (chars[endName].isLetter || chars[endName].isNumber || chars[endName] == "_") { endName += 1 }
                    currentClassName = String(chars[k..<endName])
                } else if atKw == "@end" {
                    inImplementation = false
                    currentClassName = ""
                }
                i = j
                continue
            }

            if inImplementation && (chars[i] == "-" || chars[i] == "+") && isAtLineStartOrWhitespace(chars: chars, index: i) {
                if let methodSig = parseObjCMethodSignatureAndBody(chars: chars, startIndex: i) {
                    let bodyText = String(chars[(methodSig.bodyOpen + 1)..<methodSig.bodyClose])
                    if isUnsafeObjCBody(bodyText) {
                        skippedCount += 1
                        i = methodSig.bodyClose + 1
                        continue
                    }

                    if let split = attemptSplitObjCBody(
                        bodyText,
                        methodParams: methodSig.parameters,
                        className: currentClassName,
                        clangEnableObjCWeak: clangEnableObjCWeak,
                        prng: &prng
                    ) {
                        generatedHelpers.append(split.helperFunction)
                        replacements.append(Replacement(
                            start: methodSig.bodyOpen + 1,
                            end: methodSig.bodyClose,
                            text: "\n" + split.rewrittenBody + "\n"
                        ))
                        splitCount += 1
                    }
                    i = methodSig.bodyClose + 1
                    continue
                }
            }
            i += 1
        }

        guard splitCount > 0 else {
            return (source, 0, skippedCount)
        }

        // Apply body replacements from back to front
        var resultChars = chars
        for rep in replacements.sorted(by: { $0.start > $1.start }) {
            resultChars.replaceSubrange(rep.start..<rep.end, with: Array(rep.text))
        }
        var updated = String(resultChars)

        // Insert static helpers right before first @implementation (or after last #import)
        let helperBlock = "\n// Synthesized split-block helpers\n" + generatedHelpers.joined(separator: "\n\n") + "\n"
        if let implRange = updated.range(of: "@implementation") {
            updated.insert(contentsOf: helperBlock + "\n", at: implRange.lowerBound)
        } else {
            updated = helperBlock + "\n" + updated
        }

        // Ensure CLANG_ENABLE_OBJC_WEAK = NO guarantee
        if !clangEnableObjCWeak {
            assert(!updated.contains("__weak"), "Internal invariant: __weak must not be emitted when CLANG_ENABLE_OBJC_WEAK=NO")
        }

        return (updated, splitCount, skippedCount)
    }

    private struct ObjCMethodSpan {
        let parameters: [(name: String, type: String)]
        let bodyOpen: Int
        let bodyClose: Int
    }

    private func isAtLineStartOrWhitespace(chars: [Character], index: Int) -> Bool {
        var j = index - 1
        while j >= 0 {
            if chars[j] == "\n" { return true }
            if !chars[j].isWhitespace { return false }
            j -= 1
        }
        return true
    }

    private func parseObjCMethodSignatureAndBody(chars: [Character], startIndex: Int) -> ObjCMethodSpan? {
        var i = startIndex + 1
        // Skip return type (...)
        while i < chars.count && chars[i].isWhitespace { i += 1 }
        guard i < chars.count && chars[i] == "(" else { return nil }
        var pDepth = 0
        while i < chars.count {
            if chars[i] == "(" { pDepth += 1 }
            else if chars[i] == ")" {
                pDepth -= 1
                if pDepth == 0 {
                    i += 1
                    break
                }
            }
            i += 1
        }
        var params: [(name: String, type: String)] = []
        while i < chars.count {
            let c = chars[i]
            if c == ";" { return nil }
            if c == "{" {
                guard let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: i) else { return nil }
                return ObjCMethodSpan(parameters: params, bodyOpen: i, bodyClose: close)
            }
            if c == ":" {
                i += 1
                while i < chars.count && chars[i].isWhitespace { i += 1 }
                var paramType = "id"
                if i < chars.count && chars[i] == "(" {
                    let tStart = i + 1
                    var depth = 0
                    while i < chars.count {
                        if chars[i] == "(" { depth += 1 }
                        else if chars[i] == ")" {
                            depth -= 1
                            if depth == 0 {
                                paramType = String(chars[tStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                                i += 1
                                break
                            }
                        }
                        i += 1
                    }
                }
                while i < chars.count && chars[i].isWhitespace { i += 1 }
                let nStart = i
                while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") { i += 1 }
                let pName = String(chars[nStart..<i])
                if !pName.isEmpty {
                    params.append((name: pName, type: paramType))
                }
                continue
            }
            if c == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }
            i += 1
        }
        return nil
    }

    private func isUnsafeObjCBody(_ body: String) -> Bool {
        let unsafeTokens = [
            "@try", "@catch", "@finally", "@autoreleasepool", "@synchronized",
            "for ", "for(", "while ", "while(", "do ", "do{",
            "setjmp", "longjmp", "alloca", "super ", "[super ", "goto "
        ]
        for tok in unsafeTokens where body.contains(tok) {
            return true
        }
        if body.contains("self") {
            return true
        }
        return false
    }

    private struct ObjCLocalVar {
        let name: String
        let type: String
        let isBlock: Bool
        let isObject: Bool
    }

    private func attemptSplitObjCBody(
        _ body: String,
        methodParams: [(name: String, type: String)],
        className: String,
        clangEnableObjCWeak: Bool,
        prng: inout SeededPRNG
    ) -> (helperFunction: String, rewrittenBody: String)? {
        let statements = splitTopLevelStatements(body)
        guard statements.count >= 4 else { return nil }

        // Choose largest safe middle contiguous slice [splitStart ..< splitEnd]
        var splitStart = 1
        while splitStart < statements.count - 1 && (statements[splitStart].contains("^") || statements[splitStart].contains("return") || statements[splitStart].contains("goto")) {
            splitStart += 1
        }
        var splitEnd = statements.count - 1
        while splitEnd > splitStart && (statements[splitEnd - 1].contains("return") || statements[splitEnd - 1].contains("^") || statements[splitEnd - 1].contains("goto")) {
            splitEnd -= 1
        }
        guard splitEnd - splitStart >= 2 else { return nil }
        for idx in splitStart..<splitEnd {
            let st = statements[idx]
            if st.contains("return") || st.contains("goto") || st.contains("^") {
                return nil
            }
        }

        // Parse declared local variables in prefix [0..<splitStart] and split [splitStart..<splitEnd]
        var knownVars: [String: ObjCLocalVar] = [:]
        for p in methodParams {
            let isBlk = p.type.contains("^")
            let isObj = !isBlk && (p.type.contains("*") || p.type == "id" || p.type == "instancetype")
            knownVars[p.name] = ObjCLocalVar(name: p.name, type: p.type, isBlock: isBlk, isObject: isObj)
        }

        for idx in 0..<splitStart {
            if let decl = parseObjCLocalDecl(statements[idx]) {
                knownVars[decl.name] = decl
            }
        }

        var declaredInSplit: [ObjCLocalVar] = []
        for idx in splitStart..<splitEnd {
            if let decl = parseObjCLocalDecl(statements[idx]) {
                // Skip complex C array declarations or unboxed pointers
                if decl.type.contains("[") { return nil }
                knownVars[decl.name] = decl
                declaredInSplit.append(decl)
            }
        }

        let prefixText = statements[0..<splitStart].joined(separator: "\n")
        let splitText = statements[splitStart..<splitEnd].joined(separator: "\n")
        let suffixText = statements[splitEnd..<statements.count].joined(separator: "\n")

        let splitIdents = Set(VocabularyEngine.extractIdentifiers(from: splitText))
        let suffixIdents = Set(VocabularyEngine.extractIdentifiers(from: suffixText))

        // Live-in variables: declared before split and referenced in split
        var boxVars: [ObjCLocalVar] = []
        var seenVarNames = Set<String>()
        for (name, info) in knownVars.sorted(by: { $0.key < $1.key }) {
            let declaredInSplitBlock = declaredInSplit.contains(where: { $0.name == name })
            if !declaredInSplitBlock && splitIdents.contains(name) {
                if seenVarNames.insert(name).inserted {
                    boxVars.append(info)
                }
            }
        }
        // Escaping variables: declared inside split and referenced in suffix
        var hoistedDecls: [ObjCLocalVar] = []
        for decl in declaredInSplit {
            if suffixIdents.contains(decl.name) {
                hoistedDecls.append(decl)
                if seenVarNames.insert(decl.name).inserted {
                    boxVars.append(decl)
                }
            }
        }

        // Verify no raw non-object C pointer escapes (like int *)
        for v in boxVars {
            if !v.isBlock && !v.isObject && v.type.contains("*") {
                return nil
            }
        }

        let helperName = "OBFSplit_\(StructureUtilities.sanitizeCSymbol(className))_\(prng.nextInt(upperBound: 999_999))"

        // Build helper function using NSMutableArray boxing (with NSValue for scalars and [block copy] for blocks)
        var helperLines: [String] = []
        helperLines.append("static void \(helperName)(NSMutableArray * _Nonnull __obfBox) {")
        if !clangEnableObjCWeak {
            helperLines.append("    // CLANG_ENABLE_OBJC_WEAK=NO: strong/copy boxing only")
        }

        for (idx, v) in boxVars.enumerated() {
            if hoistedDecls.contains(where: { $0.name == v.name }) {
                // Will be declared inside split statements; just leave placeholder slot
                continue
            }
            if v.isBlock {
                let decl = formatObjCVarDeclaration(type: v.type, name: v.name, isBlock: true)
                helperLines.append("    \(decl) = (__obfBox[\(idx)] == [NSNull null]) ? nil : __obfBox[\(idx)];")
            } else if v.isObject {
                helperLines.append("    \(v.type) \(v.name) = (__obfBox[\(idx)] == [NSNull null]) ? nil : (\(v.type))__obfBox[\(idx)];")
            } else {
                helperLines.append("    \(v.type) \(v.name);")
                helperLines.append("    memset(&\(v.name), 0, sizeof(\(v.name)));")
                helperLines.append("    if ([__obfBox[\(idx)] isKindOfClass:[NSValue class]]) { [(NSValue *)__obfBox[\(idx)] getValue:&\(v.name)]; }")
            }
        }

        for idx in splitStart..<splitEnd {
            helperLines.append("    " + statements[idx].trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Write back escaping / modified variables into __obfBox
        for (idx, v) in boxVars.enumerated() where suffixIdents.contains(v.name) {
            if v.isBlock {
                let blkName = v.name
                helperLines.append("    __obfBox[\(idx)] = \(blkName) ? [\(blkName) copy] : [NSNull null];")
            } else if v.isObject {
                helperLines.append("    __obfBox[\(idx)] = \(v.name) ? (id)\(v.name) : [NSNull null];")
            } else {
                helperLines.append("    __obfBox[\(idx)] = [NSValue valueWithBytes:&\(v.name) objCType:@encode(__typeof__(\(v.name)))];")
            }
        }
        helperLines.append("}")

        // Build rewritten caller body
        var callerLines: [String] = []
        for idx in 0..<splitStart {
            callerLines.append("    " + statements[idx].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        for v in hoistedDecls {
            if v.isObject {
                callerLines.append("    \(v.type) \(v.name) = nil;")
            } else if v.isBlock {
                let decl = formatObjCVarDeclaration(type: v.type, name: v.name, isBlock: true)
                callerLines.append("    \(decl) = nil;")
            } else {
                callerLines.append("    \(v.type) \(v.name);")
                callerLines.append("    memset(&\(v.name), 0, sizeof(\(v.name)));")
            }
        }
        callerLines.append("    NSMutableArray *__obfBox = [NSMutableArray array];")
        for v in boxVars {
            if hoistedDecls.contains(where: { $0.name == v.name }) {
                callerLines.append("    [__obfBox addObject:[NSNull null]];")
            } else if v.isBlock {
                callerLines.append("    [__obfBox addObject:(\(v.name) ? [\(v.name) copy] : [NSNull null])];")
            } else if v.isObject {
                callerLines.append("    [__obfBox addObject:(\(v.name) ? (id)\(v.name) : [NSNull null])];")
            } else {
                callerLines.append("    [__obfBox addObject:[NSValue valueWithBytes:&\(v.name) objCType:@encode(__typeof__(\(v.name)))]];")
            }
        }
        callerLines.append("    \(helperName)(__obfBox);")
        for (idx, v) in boxVars.enumerated() where suffixIdents.contains(v.name) {
            if v.isBlock {
                callerLines.append("    \(v.name) = (__obfBox[\(idx)] == [NSNull null]) ? nil : __obfBox[\(idx)];")
            } else if v.isObject {
                callerLines.append("    \(v.name) = (__obfBox[\(idx)] == [NSNull null]) ? nil : (\(v.type))__obfBox[\(idx)];")
            } else {
                callerLines.append("    if ([__obfBox[\(idx)] isKindOfClass:[NSValue class]]) { [(NSValue *)__obfBox[\(idx)] getValue:&\(v.name)]; }")
            }
        }
        for idx in splitEnd..<statements.count {
            callerLines.append("    " + statements[idx].trimmingCharacters(in: .whitespacesAndNewlines))
        }

        _ = prefixText
        return (helperLines.joined(separator: "\n"), callerLines.joined(separator: "\n"))
    }

    private func formatObjCVarDeclaration(type: String, name: String, isBlock: Bool) -> String {
        guard isBlock else {
            return "\(type) \(name)"
        }
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        if type.range(of: "\\(\\^\\s*\(escapedName)\\s*\\)", options: .regularExpression) != nil {
            return type
        }
        if let regex = try? NSRegularExpression(pattern: #"\(\^([^)]*)\)"#),
           let match = regex.firstMatch(in: type, range: NSRange(type.startIndex..<type.endIndex, in: type)),
           let fullRange = Range(match.range, in: type),
           let innerRange = Range(match.range(at: 1), in: type) {
            let qualifier = String(type[innerRange]).trimmingCharacters(in: .whitespaces)
            let replacement = qualifier.isEmpty ? "(^\(name))" : "(^\(qualifier) \(name))"
            var updated = type
            updated.replaceSubrange(fullRange, with: replacement)
            return updated
        }
        return "\(type) \(name)"
    }

    private func isSafeObjCBlockDecl(_ statement: String) -> Bool {
        // Allow simple block variable declaration like `void (^fn)(void) = ^{ ... };`
        statement.contains("(^") && !statement.contains("__weak")
    }

    private func parseObjCLocalDecl(_ statement: String) -> ObjCLocalVar? {
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(";") else { return nil }

        // Check block decl: `ReturnType (^name)(params) = ...;`
        if let blockMatch = trimmed.range(of: #"\(\^\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)"#, options: .regularExpression) {
            let matched = String(trimmed[blockMatch])
            let name = matched
                .replacingOccurrences(of: "(^", with: "")
                .replacingOccurrences(of: ")", with: "")
                .trimmingCharacters(in: .whitespaces)
            let eqIdx = trimmed.firstIndex(of: "=") ?? trimmed.endIndex
            let fullDeclType = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            return ObjCLocalVar(name: name, type: fullDeclType, isBlock: true, isObject: false)
        }

        // Standard C/ObjC var decl: `Type [*] name [= ...];`
        let declPart: String
        if let eqIdx = trimmed.firstIndex(of: "=") {
            declPart = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespaces)
        } else {
            declPart = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
        }

        // Must not be a statement like `[obj msg];` or `return x;` or `count++;`
        if declPart.contains("[") || declPart.contains("(") || declPart.hasPrefix("return") || declPart.contains("+") || declPart.contains("-") {
            return nil
        }

        let tokens = declPart.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else { return nil }

        var rawName = tokens.last!
        var pointerStars = ""
        while rawName.hasPrefix("*") {
            pointerStars.append("*")
            rawName.removeFirst()
        }
        guard rawName.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
            return nil
        }
        let typeTokens = tokens.dropLast()
        let baseType = (typeTokens.joined(separator: " ") + (pointerStars.isEmpty ? "" : " " + pointerStars))
            .trimmingCharacters(in: .whitespaces)
        let forbiddenPrefixes = ["return", "typedef", "struct", "union", "enum", "static", "extern"]
        if let first = typeTokens.first, forbiddenPrefixes.contains(first) {
            return nil
        }

        let isObj = baseType.contains("*") || baseType == "id" || baseType == "instancetype"
        return ObjCLocalVar(name: rawName, type: baseType, isBlock: false, isObject: isObj)
    }

    private func splitTopLevelStatements(_ body: String) -> [String] {
        let chars = Array(body)
        var statements: [String] = []
        var current = ""
        var braceDepth = 0
        var parenDepth = 0
        var bracketDepth = 0
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if c == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" {
                        current.append(chars[i])
                        i += 1
                    }
                    continue
                } else if chars[i + 1] == "*" {
                    current.append("/*")
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                        current.append(chars[i])
                        i += 1
                    }
                    if i + 1 < chars.count {
                        current.append("*/")
                        i += 2
                    }
                    continue
                }
            }
            if c == "\"" {
                let end = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                current.append(contentsOf: chars[i..<end])
                i = end
                continue
            }
            if c == "'" {
                let end = StructureUtilities.skipSingleQuoted(in: chars, startIndex: i)
                current.append(contentsOf: chars[i..<end])
                i = end
                continue
            }

            if c == "{" { braceDepth += 1 }
            else if c == "}" { braceDepth = max(0, braceDepth - 1) }
            else if c == "(" { parenDepth += 1 }
            else if c == ")" { parenDepth = max(0, parenDepth - 1) }
            else if c == "[" { bracketDepth += 1 }
            else if c == "]" { bracketDepth = max(0, bracketDepth - 1) }

            current.append(c)
            if c == ";" && braceDepth == 0 && parenDepth == 0 && bracketDepth == 0 {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    statements.append(trimmed)
                }
                current.removeAll(keepingCapacity: true)
            }
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            statements.append(tail)
        }
        return statements
    }

    // MARK: - Swift Function Splitter

    public func splitSwiftSource(
        _ source: String,
        prng: inout SeededPRNG
    ) -> (code: String, splitCount: Int, skippedCount: Int) {
        let chars = Array(source)
        let protocolRanges = StructureUtilities.swiftProtocolBodyRanges(in: chars)
        var splitCount = 0
        var skippedCount = 0
        var helpers: [String] = []

        struct Replacement {
            let start: Int
            let end: Int
            let text: String
        }
        var replacements: [Replacement] = []

        var i = 0
        var braceDepth = 0
        while i < chars.count {
            if let protRange = protocolRanges.first(where: { $0.contains(i) }) {
                i = protRange.upperBound
                continue
            }
            if chars[i] == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    var depth = 1
                    i += 2
                    while i < chars.count && depth > 0 {
                        if chars[i] == "/" && i + 1 < chars.count && chars[i + 1] == "*" { depth += 1; i += 2 }
                        else if chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "/" { depth -= 1; i += 2 }
                        else { i += 1 }
                    }
                    continue
                }
            }
            if chars[i] == "\"" {
                i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                continue
            }

            if chars[i] == "{" {
                braceDepth += 1
                i += 1
                continue
            }
            if chars[i] == "}" {
                braceDepth = max(0, braceDepth - 1)
                i += 1
                continue
            }

            // Look for top-level `func <name>(...) ... {` (braceDepth == 0).
            // Member methods inside struct/class/enum/extension/actor have implicit `self` and
            // cannot safely be extracted to a file-level helper without full type-checked self-passing.
            if chars[i] == "f",
               i + 4 < chars.count,
               String(chars[i..<(i + 4)]) == "func",
               (i == 0 || !isIdentChar(chars[i - 1])),
               !isIdentChar(chars[i + 4]) {
                if let fn = parseSwiftFuncSignatureAndBody(chars: chars, funcKeywordIndex: i) {
                    if braceDepth > 0 {
                        skippedCount += 1
                        i = fn.bodyClose + 1
                        continue
                    }
                    let bodyText = String(chars[(fn.bodyOpen + 1)..<fn.bodyClose])
                    if StructureUtilities.isResultBuilderOrOpaqueViewFunction(chars: chars, funcIndex: i, signature: fn.signatureText)
                        || isUnsafeSwiftBody(bodyText, signature: fn.signatureText) {
                        skippedCount += 1
                        i = fn.bodyClose + 1
                        continue
                    }
                    if let split = attemptSplitSwiftBody(bodyText, params: fn.parameters, prng: &prng) {
                        helpers.append(split.helperFunction)
                        replacements.append(Replacement(
                            start: fn.bodyOpen + 1,
                            end: fn.bodyClose,
                            text: "\n" + split.rewrittenBody + "\n"
                        ))
                        splitCount += 1
                    }
                    i = fn.bodyClose + 1
                    continue
                }
            }
            i += 1
        }

        guard splitCount > 0 else {
            return (source, 0, skippedCount)
        }

        var resultChars = chars
        for rep in replacements.sorted(by: { $0.start > $1.start }) {
            resultChars.replaceSubrange(rep.start..<rep.end, with: Array(rep.text))
        }
        let updated = String(resultChars) + "\n\n// Synthesized Swift split-block helpers\n" + helpers.joined(separator: "\n\n") + "\n"
        return (updated, splitCount, skippedCount)
    }

    private struct SwiftFuncSpan {
        let signatureText: String
        let parameters: [(name: String, type: String)]
        let bodyOpen: Int
        let bodyClose: Int
    }

    private func parseSwiftFuncSignatureAndBody(chars: [Character], funcKeywordIndex: Int) -> SwiftFuncSpan? {
        var i = funcKeywordIndex + 4
        while i < chars.count && chars[i] != "(" {
            if chars[i] == "{" || chars[i] == "\n" && false { return nil }
            i += 1
        }
        guard i < chars.count && chars[i] == "(" else { return nil }
        let parenStart = i
        var pDepth = 0
        while i < chars.count {
            if chars[i] == "(" { pDepth += 1 }
            else if chars[i] == ")" {
                pDepth -= 1
                if pDepth == 0 { break }
            }
            i += 1
        }
        guard i < chars.count else { return nil }
        let parenEnd = i
        let paramSlice = String(chars[(parenStart + 1)..<parenEnd])

        guard let bodyOpen = StructureUtilities.findSwiftFunctionBodyOpenBrace(in: chars, funcKeywordIndex: funcKeywordIndex),
              let bodyClose = StructureUtilities.findMatchingBrace(in: chars, openIndex: bodyOpen) else {
            return nil
        }

        let sigText = String(chars[funcKeywordIndex..<bodyOpen])
        let params = parseSwiftParamList(paramSlice)
        return SwiftFuncSpan(signatureText: sigText, parameters: params, bodyOpen: bodyOpen, bodyClose: bodyClose)
    }

    private func parseSwiftParamList(_ slice: String) -> [(name: String, type: String)] {
        let trimmed = slice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        // Split top-level commas
        var parts: [String] = []
        var cur = ""
        var depth = 0
        for ch in trimmed {
            if ch == "(" || ch == "[" || ch == "<" { depth += 1 }
            else if ch == ")" || ch == "]" || ch == ">" { depth = max(0, depth - 1) }
            if ch == "," && depth == 0 {
                parts.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { parts.append(cur) }

        var params: [(name: String, type: String)] = []
        for p in parts {
            let comps = p.split(separator: ":", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard comps.count == 2 else { continue }
            let leftWords = comps[0].split(whereSeparator: \.isWhitespace).map(String.init)
            guard let internalName = leftWords.last, internalName != "_" else { continue }
            var typeStr = comps[1]
            if let eqIdx = typeStr.firstIndex(of: "=") {
                typeStr = String(typeStr[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            }
            params.append((name: internalName, type: typeStr))
        }
        return params
    }

    private func isUnsafeSwiftBody(_ body: String, signature: String) -> Bool {
        if signature.contains("inout ") || signature.contains("throws") || signature.contains("async") {
            return true
        }
        // Skip generic functions (e.g. `func foo<T>(...)`) because file-level helpers don't inherit generic parameters.
        if let parenIdx = signature.firstIndex(of: "("), signature[..<parenIdx].contains("<") {
            return true
        }
        let unsafeMarkers = [
            "for ", "while ", "repeat ", "defer ", "defer{", "do {", "do{", "catch ",
            "inout ", "UnsafePointer", "UnsafeMutablePointer", "UnsafeRawPointer",
            "UnsafeMutableRawPointer", "UnsafeBufferPointer", "withUnsafe",
            "self.", "super."
        ]
        for marker in unsafeMarkers where body.contains(marker) {
            return true
        }
        return false
    }

    private struct SwiftLocalVar {
        let name: String
        let type: String
        let isMutable: Bool
    }

    private func attemptSplitSwiftBody(
        _ body: String,
        params: [(name: String, type: String)],
        prng: inout SeededPRNG
    ) -> (helperFunction: String, rewrittenBody: String)? {
        let lines = splitSwiftStatements(body)
        guard lines.count >= 4 else { return nil }

        let splitStart = 1
        var splitEnd = lines.count - 1
        while splitEnd > splitStart && lines[splitEnd - 1].contains("return") {
            splitEnd -= 1
        }
        guard splitEnd - splitStart >= 2 else { return nil }
        for idx in splitStart..<splitEnd {
            let st = lines[idx]
            if st.contains("return") || st.contains("throw") || st.contains("guard ")
                || st.contains("switch ") || st.contains("break") || st.contains("continue") {
                return nil
            }
        }

        var knownVars: [String: SwiftLocalVar] = [:]
        var untypedPrefixVars = Set<String>()
        for p in params {
            if p.type.contains("inout") { return nil }
            knownVars[p.name] = SwiftLocalVar(name: p.name, type: p.type, isMutable: false)
        }
        for idx in 0..<splitStart {
            if let decl = parseSwiftLocalDecl(lines[idx]) {
                knownVars[decl.name] = decl
            } else {
                // Capture any untyped `let x = ...`, `var x = ...`, `guard let x = ...`, `if let x = ...`
                for bound in extractUntypedSwiftBindings(from: lines[idx]) where knownVars[bound] == nil {
                    untypedPrefixVars.insert(bound)
                }
            }
        }
        var declaredInSplit: [SwiftLocalVar] = []
        for idx in splitStart..<splitEnd {
            if let decl = parseSwiftLocalDecl(lines[idx]) {
                knownVars[decl.name] = decl
                declaredInSplit.append(decl)
            }
        }

        let splitText = lines[splitStart..<splitEnd].joined(separator: "\n")
        let suffixText = lines[splitEnd..<lines.count].joined(separator: "\n")
        let splitIdents = Set(VocabularyEngine.extractIdentifiers(from: splitText))
        let suffixIdents = Set(VocabularyEngine.extractIdentifiers(from: suffixText))

        // If the split block references any untyped local binding from the prefix, bail out safely.
        if !untypedPrefixVars.isDisjoint(with: splitIdents) {
            return nil
        }

        var inParams: [SwiftLocalVar] = []
        for (name, info) in knownVars.sorted(by: { $0.key < $1.key }) {
            let declaredInside = declaredInSplit.contains(where: { $0.name == name })
            if !declaredInside && splitIdents.contains(name) {
                guard !info.type.isEmpty else { return nil }
                inParams.append(info)
            }
        }

        // Outputs: variables modified inside split or declared in split that are used in suffix
        var outVars: [SwiftLocalVar] = []
        for decl in declaredInSplit where suffixIdents.contains(decl.name) {
            guard !decl.type.isEmpty else { return nil }
            outVars.append(decl)
        }
        for inp in inParams where inp.isMutable && suffixIdents.contains(inp.name) {
            // Check if mutated in splitText (`name =` or `name +=` or `name -=`)
            if isMutated(identifier: inp.name, in: splitText) {
                outVars.append(inp)
            }
        }

        let helperName = "_obfSplitHelper_\(prng.nextInt(upperBound: 999_999))"

        // Build private Swift helper function returning captured tuple
        let paramSig = inParams.map { "\($0.name): \($0.type)" }.joined(separator: ", ")
        let retSig: String
        if outVars.isEmpty {
            retSig = ""
        } else if outVars.count == 1 {
            retSig = " -> \(outVars[0].type)"
        } else {
            retSig = " -> (" + outVars.map(\.type).joined(separator: ", ") + ")"
        }

        var helperBodyLines: [String] = []
        for inp in inParams where outVars.contains(where: { $0.name == inp.name }) || isMutated(identifier: inp.name, in: splitText) {
            helperBodyLines.append("    var \(inp.name) = \(inp.name)")
        }
        for idx in splitStart..<splitEnd {
            helperBodyLines.append("    " + lines[idx])
        }
        if outVars.count == 1 {
            helperBodyLines.append("    return \(outVars[0].name)")
        } else if outVars.count > 1 {
            helperBodyLines.append("    return (" + outVars.map(\.name).joined(separator: ", ") + ")")
        }

        let helperFunc = """
        private func \(helperName)(\(paramSig))\(retSig) {
        \(helperBodyLines.joined(separator: "\n"))
        }
        """

        // Build rewritten caller body
        var callerLines: [String] = []
        for idx in 0..<splitStart {
            callerLines.append("    " + lines[idx])
        }
        let callArgs = inParams.map { "\($0.name): \($0.name)" }.joined(separator: ", ")
        if outVars.isEmpty {
            callerLines.append("    \(helperName)(\(callArgs))")
        } else if outVars.count == 1 {
            let v = outVars[0]
            let isAlreadyDeclaredBefore = !declaredInSplit.contains(where: { $0.name == v.name })
            if isAlreadyDeclaredBefore {
                callerLines.append("    \(v.name) = \(helperName)(\(callArgs))")
            } else {
                let kw = v.isMutable ? "var" : "let"
                callerLines.append("    \(kw) \(v.name): \(v.type) = \(helperName)(\(callArgs))")
            }
        } else {
            let tupleTmp = "__obfTuple"
            callerLines.append("    let \(tupleTmp) = \(helperName)(\(callArgs))")
            for (idx, v) in outVars.enumerated() {
                let isAlreadyDeclaredBefore = !declaredInSplit.contains(where: { $0.name == v.name })
                if isAlreadyDeclaredBefore {
                    callerLines.append("    \(v.name) = \(tupleTmp).\(idx)")
                } else {
                    let kw = v.isMutable ? "var" : "let"
                    callerLines.append("    \(kw) \(v.name): \(v.type) = \(tupleTmp).\(idx)")
                }
            }
        }
        for idx in splitEnd..<lines.count {
            callerLines.append("    " + lines[idx])
        }

        return (helperFunc, callerLines.joined(separator: "\n"))
    }

    private func splitSwiftStatements(_ body: String) -> [String] {
        var result: [String] = []
        var current = ""
        var braceDepth = 0
        var parenDepth = 0
        var bracketDepth = 0
        let chars = Array(body)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                let end = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                current.append(contentsOf: chars[i..<end])
                i = end
                continue
            }
            if c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                while i < chars.count && chars[i] != "\n" {
                    current.append(chars[i])
                    i += 1
                }
                continue
            }
            if c == "{" { braceDepth += 1 }
            else if c == "}" { braceDepth = max(0, braceDepth - 1) }
            else if c == "(" { parenDepth += 1 }
            else if c == ")" { parenDepth = max(0, parenDepth - 1) }
            else if c == "[" { bracketDepth += 1 }
            else if c == "]" { bracketDepth = max(0, bracketDepth - 1) }

            if (c == "\n" || c == ";") && braceDepth == 0 && parenDepth == 0 && bracketDepth == 0 {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append(trimmed)
                }
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(c)
            }
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            result.append(tail)
        }
        return result
    }

    private func parseSwiftLocalDecl(_ statement: String) -> SwiftLocalVar? {
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        let isVar: Bool
        let rest: String
        if trimmed.hasPrefix("let ") {
            isVar = false
            rest = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        } else if trimmed.hasPrefix("var ") {
            isVar = true
            rest = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        } else {
            return nil
        }

        // Extract name
        var idx = rest.startIndex
        while idx < rest.endIndex && (rest[idx].isLetter || rest[idx].isNumber || rest[idx] == "_") {
            idx = rest.index(after: idx)
        }
        let name = String(rest[..<idx])
        guard !name.isEmpty else { return nil }
        let afterName = String(rest[idx...]).trimmingCharacters(in: .whitespaces)

        if afterName.hasPrefix(":") {
            let afterColon = String(afterName.dropFirst()).trimmingCharacters(in: .whitespaces)
            let typeStr: String
            if let eqIdx = afterColon.firstIndex(of: "=") {
                typeStr = String(afterColon[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            } else {
                typeStr = afterColon
            }
            return SwiftLocalVar(name: name, type: typeStr, isMutable: isVar)
        }

        if afterName.hasPrefix("=") {
            let rhs = String(afterName.dropFirst()).trimmingCharacters(in: .whitespaces)
            if rhs.hasPrefix("\"") {
                return SwiftLocalVar(name: name, type: "String", isMutable: isVar)
            } else if rhs == "true" || rhs == "false" {
                return SwiftLocalVar(name: name, type: "Bool", isMutable: isVar)
            } else if Int(rhs) != nil {
                return SwiftLocalVar(name: name, type: "Int", isMutable: isVar)
            } else if Double(rhs) != nil {
                return SwiftLocalVar(name: name, type: "Double", isMutable: isVar)
            }
        }
        return SwiftLocalVar(name: name, type: "", isMutable: isVar)
    }

    private func extractUntypedSwiftBindings(from line: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\b(?:let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\b"#) else {
            return []
        }
        let ns = line as NSString
        return regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }

    private func isMutated(identifier: String, in code: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: identifier)
        let pattern = "\\b\(escaped)\\s*(?:=(?!=)|\\+=|-=|\\*=|/=)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.firstMatch(in: code, range: range) != nil
    }

    private func isIdentChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_"
    }
}
