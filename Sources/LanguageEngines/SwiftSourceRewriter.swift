import Foundation
import WorkbenchModels

public struct SwiftRewriteInput: Sendable {
    public let typeRenameMap: [String: String]      // OrchardLedger -> MeadowLedger
    public let methodRenameMap: [String: String]    // tallyOrchard -> countBasket
    public let propertyRenameMap: [String: String]  // pearCount -> berryTotal
    public let localVarRenameMap: [String: String]  // localVar -> newLocal
    public let objcExplicitMap: [String: String]    // @objc(OrchardLedger) -> @objc(MeadowLedger)
    public let structStoredProperties: [String: Set<String>] // OrchardCrate -> ["pearCount"]
    public let memberwiseInitCallLines: [Int: String] // line -> structTypeName
    public let stripComments: Bool
    public let syncCodableCodingKeys: Bool

    public init(
        typeRenameMap: [String: String] = [:],
        methodRenameMap: [String: String] = [:],
        propertyRenameMap: [String: String] = [:],
        localVarRenameMap: [String: String] = [:],
        objcExplicitMap: [String: String] = [:],
        structStoredProperties: [String: Set<String>] = [:],
        memberwiseInitCallLines: [Int: String] = [:],
        stripComments: Bool = true,
        syncCodableCodingKeys: Bool = true
    ) {
        self.typeRenameMap = typeRenameMap
        self.methodRenameMap = methodRenameMap
        self.propertyRenameMap = propertyRenameMap
        self.localVarRenameMap = localVarRenameMap
        self.objcExplicitMap = objcExplicitMap
        self.structStoredProperties = structStoredProperties
        self.memberwiseInitCallLines = memberwiseInitCallLines
        self.stripComments = stripComments
        self.syncCodableCodingKeys = syncCodableCodingKeys
    }
}

public struct SwiftRewriteResult: Sendable, Equatable {
    public let code: String
    public let patchedCodableTypes: [String]
}

public struct SwiftSourceRewriter: Sendable {
    public enum TokenKind: Sendable, Equatable {
        case identifier
        case backtickIdentifier
        case number
        case stringSegment
        case interpolationStart
        case interpolationEnd
        case lineComment
        case blockComment
        case whitespace
        case newline
        case punctuation
        case attribute
    }

    public struct Token: Sendable, Equatable {
        public let kind: TokenKind
        public let text: String
        public let line: Int
    }

    public init() {}

    public func rewrite(
        source: String,
        typesInFile: [SwiftTypeInfo],
        input: SwiftRewriteInput,
        systemSymbols: SystemSymbolFilter = .shared
    ) -> SwiftRewriteResult {
        // Step 1: Synthesize/update CodingKeys BEFORE token-level renaming so AST line numbers remain exact.
        var workingSource = source
        var patchedCodableTypes: [String] = []
        var codingKeysLineDeltas: [CodableLineDelta] = []
        if input.syncCodableCodingKeys {
            let synthesizer = CodableCodingKeysSynthesizer()
            let report = synthesizer.synthesizeOrUpdateCodingKeys(
                in: workingSource,
                typesInFile: typesInFile,
                propertyRenameMap: input.propertyRenameMap
            )
            workingSource = report.updatedSource
            patchedCodableTypes = report.patchedTypeNames
            codingKeysLineDeltas = report.lineDeltas
        }

        var adjustedMemberwiseCallLines: [Int: String] = [:]
        for (origLine, structName) in input.memberwiseInitCallLines {
            let shift = codingKeysLineDeltas.reduce(0) { acc, delta in
                origLine >= delta.afterOriginalLine ? acc + delta.deltaLines : acc
            }
            adjustedMemberwiseCallLines[origLine + shift] = structName
        }

        // Step 2: Tokenize with interpolation-aware Swift lexer
        let tokens = tokenize(workingSource)
        let nonTriviaIndices = tokens.indices.filter { idx in
            switch tokens[idx].kind {
            case .whitespace, .newline, .lineComment, .blockComment:
                return false
            default:
                return true
            }
        }
        var nonTriviaPosByTokenIndex: [Int: Int] = [:]
        for (pos, tokIdx) in nonTriviaIndices.enumerated() {
            nonTriviaPosByTokenIndex[tokIdx] = pos
        }

        func ntToken(_ pos: Int) -> Token? {
            guard pos >= 0 && pos < nonTriviaIndices.count else { return nil }
            return tokens[nonTriviaIndices[pos]]
        }

        // Identify CodingKeys enum brace spans so they are preserved verbatim
        var protectedTokenIndices = Set<Int>()
        var pos = 0
        while pos < nonTriviaIndices.count {
            if let t = ntToken(pos), t.text == "enum",
               let next = ntToken(pos + 1), next.text == "CodingKeys" {
                var scan = pos + 2
                var depth = 0
                var started = false
                while scan < nonTriviaIndices.count {
                    let st = tokens[nonTriviaIndices[scan]]
                    protectedTokenIndices.insert(nonTriviaIndices[scan])
                    if st.text == "{" {
                        depth += 1
                        started = true
                    } else if st.text == "}" {
                        depth -= 1
                        if started && depth == 0 {
                            break
                        }
                    }
                    scan += 1
                }
                pos = scan + 1
                continue
            }
            pos += 1
        }

        // Identify external parameter labels in `func`/`init`/`subscript` signatures so they are preserved,
        // internal parameter names (which CAN be renamed as local variables), and shadowed parameters/locals
        // inside their immediate function body so property/method maps don't hijack them.
        let (preservedExternalParamLabels, internalParamTokens, preservedBodyParamTokens) = collectPreservedExternalParamLabels(
            tokens: tokens,
            nonTriviaIndices: nonTriviaIndices,
            localVarRenameMap: input.localVarRenameMap
        )

        // Precompute struct line ranges (adjusted for CodingKeys insertions) so `Self(...)` calls inside a
        // struct body without an explicit `init` also synchronize memberwise argument labels.
        let structRangesInFile: [(name: String, startLine: Int, endLine: Int)] = typesInFile
            .filter { $0.isStruct && input.structStoredProperties[$0.name] != nil }
            .map { t in
                let startShift = codingKeysLineDeltas.reduce(0) { acc, delta in
                    t.range.startLine >= delta.afterOriginalLine ? acc + delta.deltaLines : acc
                }
                let endShift = codingKeysLineDeltas.reduce(0) { acc, delta in
                    t.range.endLine >= delta.afterOriginalLine ? acc + delta.deltaLines : acc
                }
                return (t.name, t.range.startLine + startShift, t.range.endLine + endShift)
            }

        // Precompute memberwise initializer call argument label token indices:
        // Matches `StructName(...)`, `StructName.init(...)`, `Self(...)`, `Self.init(...)`, or AST-reported line calls.
        var memberwiseLabelReplacements: [Int: String] = [:]
        for (ntIdx, tokIdx) in nonTriviaIndices.enumerated() {
            let tok = tokens[tokIdx]
            guard tok.kind == .identifier else { continue }

            var targetStructName: String?
            var openParenNTPos: Int?

            if input.structStoredProperties[tok.text] != nil {
                if let next = ntToken(ntIdx + 1), next.text == "(" {
                    targetStructName = tok.text
                    openParenNTPos = ntIdx + 1
                } else if let n1 = ntToken(ntIdx + 1), n1.text == ".",
                          let n2 = ntToken(ntIdx + 2), n2.text == "init",
                          let n3 = ntToken(ntIdx + 3), n3.text == "(" {
                    targetStructName = tok.text
                    openParenNTPos = ntIdx + 3
                }
            } else if tok.text == "Self",
                      let enclosingStruct = structRangesInFile.last(where: { tok.line >= $0.startLine && tok.line <= $0.endLine }) {
                if let next = ntToken(ntIdx + 1), next.text == "(" {
                    targetStructName = enclosingStruct.name
                    openParenNTPos = ntIdx + 1
                } else if let n1 = ntToken(ntIdx + 1), n1.text == ".",
                          let n2 = ntToken(ntIdx + 2), n2.text == "init",
                          let n3 = ntToken(ntIdx + 3), n3.text == "(" {
                    targetStructName = enclosingStruct.name
                    openParenNTPos = ntIdx + 3
                }
            } else if let astStruct = adjustedMemberwiseCallLines[tok.line],
                      let next = ntToken(ntIdx + 1), next.text == "(" {
                targetStructName = astStruct
                openParenNTPos = ntIdx + 1
            }

            guard let structName = targetStructName,
                  let openPos = openParenNTPos,
                  let structProps = input.structStoredProperties[structName] else {
                continue
            }

            // Walk top-level argument labels inside this (...) call
            var depth = 0
            var scan = openPos
            var expectLabel = true
            while scan < nonTriviaIndices.count {
                let sTokIdx = nonTriviaIndices[scan]
                let sTok = tokens[sTokIdx]
                if sTok.kind == .punctuation && (sTok.text == "(" || sTok.text == "[" || sTok.text == "{") {
                    depth += 1
                    scan += 1
                    continue
                }
                if sTok.kind == .punctuation && (sTok.text == ")" || sTok.text == "]" || sTok.text == "}") {
                    depth -= 1
                    if depth == 0 { break }
                    scan += 1
                    continue
                }
                if depth == 1 {
                    if sTok.text == "," {
                        expectLabel = true
                    } else if expectLabel && sTok.kind == .identifier,
                              let after = ntToken(scan + 1), after.text == ":" {
                        if structProps.contains(sTok.text), let newProp = input.propertyRenameMap[sTok.text] {
                            memberwiseLabelReplacements[sTokIdx] = newProp
                        }
                        expectLabel = false
                    } else {
                        expectLabel = false
                    }
                }
                scan += 1
            }
        }

        // Combined rename lookup (with context checks)
        var output = ""
        output.reserveCapacity(workingSource.count)

        for (tIdx, tok) in tokens.enumerated() {
            switch tok.kind {
            case .lineComment:
                if input.stripComments && !tok.text.lowercased().hasPrefix("// swift-tools-version:") {
                    continue
                }
                output.append(tok.text)

            case .blockComment:
                if input.stripComments {
                    // Preserve single space so adjacent identifiers don't fuse
                    output.append(" ")
                    continue
                }
                output.append(tok.text)

            case .attribute:
                // Handle @objc(ExplicitName)
                if tok.text == "@objc",
                   let ntPos = nonTriviaPosByTokenIndex[tIdx],
                   let p1 = ntToken(ntPos + 1), p1.text == "(",
                   let p2 = ntToken(ntPos + 2), p2.kind == .identifier,
                   let p3 = ntToken(ntPos + 3), p3.text == ")" {
                    // Handled when visiting p2 inside identifier branch
                }
                output.append(tok.text)

            case .identifier:
                if protectedTokenIndices.contains(tIdx) || preservedExternalParamLabels.contains(tIdx) {
                    output.append(tok.text)
                    continue
                }

                if internalParamTokens.contains(tIdx) {
                    if let mappedLocal = input.localVarRenameMap[tok.text],
                       !systemSymbols.isSystemSymbol(tok.text, language: .swift) {
                        output.append(mappedLocal)
                    } else {
                        output.append(tok.text)
                    }
                    continue
                }

                if preservedBodyParamTokens.contains(tIdx) {
                    // Bare identifier refers to the preserved function parameter or local var.
                    // Any member access (`self.prop`, `$0.prop`, `other.prop`) must still rename.
                    let isMemberAccess = nonTriviaPosByTokenIndex[tIdx].flatMap {
                        ntToken($0 - 1)?.text == "."
                    } ?? false
                    if !isMemberAccess {
                        output.append(tok.text)
                        continue
                    }
                }

                if let memberwiseReplacement = memberwiseLabelReplacements[tIdx] {
                    output.append(memberwiseReplacement)
                    continue
                }

                guard let ntPos = nonTriviaPosByTokenIndex[tIdx] else {
                    output.append(tok.text)
                    continue
                }

                let prev = ntToken(ntPos - 1)
                let next = ntToken(ntPos + 1)

                // @objc(ExplicitName) syncing
                if prev?.text == "(", ntToken(ntPos - 2)?.text == "@objc", next?.text == ")" {
                    if let mappedObjC = input.objcExplicitMap[tok.text] ?? input.typeRenameMap[tok.text] ?? input.methodRenameMap[tok.text] {
                        output.append(mappedObjC)
                    } else {
                        output.append(tok.text)
                    }
                    continue
                }

                // Never rename import module names (`import Foundation`)
                if prev?.text == "import" {
                    output.append(tok.text)
                    continue
                }

                // Protect SwiftUI/Foundation root keypath shorthand (`\.locale`, `\.dismiss`, `\.scenePhase`, etc.)
                if prev?.text == "." && ntToken(ntPos - 2)?.text == "\\" {
                    if systemSymbols.isSystemSymbol(tok.text, language: .swift) {
                        output.append(tok.text)
                        continue
                    }
                }

                // Never rename call-site argument labels (`foo(label: value)`) unless handled by memberwise init above
                if next?.text == ":" && !isTypeAnnotationContext(at: ntPos, ntToken: ntToken) && !isDictionaryOrDeclColon(at: ntPos, ntToken: ntToken) {
                    output.append(tok.text)
                    continue
                }

                // Never rename system symbols
                if systemSymbols.isSystemSymbol(tok.text, language: .swift) {
                    output.append(tok.text)
                    continue
                }

                // Apply rename priority:
                // 1) If preceded by `class`/`struct`/`enum`/`protocol`/`actor` or capitalized type usage -> typeRenameMap
                // 2) If followed by `(` or preceded by `func` -> methodRenameMap / typeRenameMap
                // 3) Otherwise check typeRenameMap -> propertyRenameMap -> methodRenameMap -> localVarRenameMap
                if let mappedType = input.typeRenameMap[tok.text] {
                    output.append(mappedType)
                } else if (next?.text == "(" || prev?.text == "func"), let mappedMethod = input.methodRenameMap[tok.text] {
                    output.append(mappedMethod)
                } else if let mappedProp = input.propertyRenameMap[tok.text] {
                    output.append(mappedProp)
                } else if let mappedMethod = input.methodRenameMap[tok.text] {
                    output.append(mappedMethod)
                } else if let mappedLocal = input.localVarRenameMap[tok.text] {
                    output.append(mappedLocal)
                } else {
                    output.append(tok.text)
                }

            default:
                output.append(tok.text)
            }
        }

        return SwiftRewriteResult(code: output, patchedCodableTypes: patchedCodableTypes)
    }

    // MARK: - Context Helpers

    private func isTypeAnnotationContext(at ntPos: Int, ntToken: (Int) -> Token?) -> Bool {
        // e.g. `let crate: OrchardCrate` or `var pearCount: Int`
        if let prev = ntToken(ntPos - 1), ["let", "var", "case"].contains(prev.text) {
            return true
        }
        return false
    }

    private func isDictionaryOrDeclColon(at ntPos: Int, ntToken: (Int) -> Token?) -> Bool {
        // e.g. `struct Foo: Codable` or `class Bar: NSObject`
        if let prev1 = ntToken(ntPos - 1), ["class", "struct", "enum", "protocol", "extension", "actor"].contains(prev1.text) {
            return true
        }
        // e.g. `func foo(_ fruit: String)` where `_` is the external label and `fruit` is internal param name
        if let prev = ntToken(ntPos - 1), prev.text == "_" {
            return true
        }
        // Call-site argument labels in Swift only ever follow `(` or `,`.
        // Any other preceding symbol (e.g. `[Key: Val]`, `cond ? a : b`, `cond ? prev.prop : nil`,
        // `[obj.prop: val]`, `case .foo:`, `cond ? !flag : false`) is NOT an argument label.
        if let prev = ntToken(ntPos - 1), prev.kind == .punctuation && prev.text != "(" && prev.text != "," {
            return true
        }
        return false
    }

    private func collectPreservedExternalParamLabels(
        tokens: [Token],
        nonTriviaIndices: [Int],
        localVarRenameMap: [String: String]
    ) -> (signatureLabels: Set<Int>, internalParams: Set<Int>, bodyShadowedTokens: Set<Int>) {
        var preserved = Set<Int>()
        var internalParams = Set<Int>()
        var bodyShadowed = Set<Int>()
        let count = nonTriviaIndices.count
        var pos = 0

        while pos < count {
            let tok = tokens[nonTriviaIndices[pos]]
            let isDeclStart = (tok.kind == .identifier && ["func", "init", "subscript"].contains(tok.text))
            guard isDeclStart else {
                pos += 1
                continue
            }

            // Advance to opening `(` of parameter list (skipping function name and optional generic `<...>`)
            var scan = pos + 1
            if tok.text == "func" && scan < count && tokens[nonTriviaIndices[scan]].kind == .identifier {
                scan += 1
            }
            // Skip generic `<...>` if present
            if scan < count && tokens[nonTriviaIndices[scan]].text == "<" {
                var angleDepth = 0
                while scan < count {
                    let t = tokens[nonTriviaIndices[scan]].text
                    if t == "<" { angleDepth += 1 }
                    else if t == ">" {
                        angleDepth -= 1
                        if angleDepth == 0 { scan += 1; break }
                    }
                    scan += 1
                }
            }

            guard scan < count && tokens[nonTriviaIndices[scan]].text == "(" else {
                pos += 1
                continue
            }

            // Walk parameters at depth 1 inside `(...)`
            var parenDepth = 0
            var bracketDepth = 0
            var angleDepth = 0
            var segmentTokens: [Int] = []
            var seenColonInSegment = false
            var singleLabelParamNames = Set<String>()

            func finalizeParamSegment() {
                if seenColonInSegment, let firstIdx = segmentTokens.first {
                    if tokens[firstIdx].text != "_" {
                        preserved.insert(firstIdx)
                    }
                    if segmentTokens.count == 1 && tokens[firstIdx].text != "_" {
                        singleLabelParamNames.insert(tokens[firstIdx].text)
                    } else if segmentTokens.count >= 2 {
                        let internalIdx = segmentTokens[1]
                        let internalName = tokens[internalIdx].text
                        internalParams.insert(internalIdx)
                        if localVarRenameMap[internalName] == nil {
                            singleLabelParamNames.insert(internalName)
                        }
                    }
                }
                segmentTokens.removeAll()
                seenColonInSegment = false
            }

            while scan < count {
                let tIdx = nonTriviaIndices[scan]
                let st = tokens[tIdx]

                if st.text == "(" {
                    parenDepth += 1
                    if parenDepth == 1 {
                        scan += 1
                        continue
                    }
                } else if st.text == ")" {
                    parenDepth -= 1
                    if parenDepth == 0 {
                        finalizeParamSegment()
                        scan += 1
                        break
                    }
                } else if parenDepth == 1 {
                    if st.text == "[" { bracketDepth += 1 }
                    else if st.text == "]" && bracketDepth > 0 { bracketDepth -= 1 }
                    else if st.text == "<" { angleDepth += 1 }
                    else if st.text == ">" && angleDepth > 0 { angleDepth -= 1 }
                    else if bracketDepth == 0 && angleDepth == 0 {
                        if st.text == "," {
                            finalizeParamSegment()
                            scan += 1
                            continue
                        } else if st.text == ":" && !seenColonInSegment {
                            seenColonInSegment = true
                        } else if !seenColonInSegment && st.kind == .identifier {
                            segmentTokens.append(tIdx)
                        }
                    }
                }
                scan += 1
            }

            // Scan ahead to `{ ... }` body of this function to shield parameters and local bindings from property/method renames
            var bodyScan = scan
            while bodyScan < count {
                let bText = tokens[nonTriviaIndices[bodyScan]].text
                if bText == "{" {
                    var braceDepth = 0
                    var shadowedNames = singleLabelParamNames
                    var scanIdx = bodyScan
                    while scanIdx < count {
                        let btIdx = nonTriviaIndices[scanIdx]
                        let bt = tokens[btIdx]
                        if bt.text == "{" {
                            braceDepth += 1
                            // Check for closure parameter list `{ a, b in` or `{ (a, b) in`
                            var cPos = scanIdx + 1
                            var candidateClosureParams: [String] = []
                            var foundIn = false
                            while cPos < count && cPos < scanIdx + 20 {
                                let ct = tokens[nonTriviaIndices[cPos]]
                                if ct.text == "in" {
                                    foundIn = true
                                    break
                                }
                                if ct.text == "{" || ct.text == "}" || ct.text == ";" {
                                    break
                                }
                                if ct.kind == .identifier && ct.text != "_" {
                                    let nextT = (cPos + 1 < count) ? tokens[nonTriviaIndices[cPos + 1]].text : ""
                                    if nextT == "," || nextT == "in" || nextT == ")" || nextT == ":" {
                                        candidateClosureParams.append(ct.text)
                                    }
                                }
                                cPos += 1
                            }
                            if foundIn {
                                for p in candidateClosureParams where localVarRenameMap[p] == nil {
                                    shadowedNames.insert(p)
                                }
                            }
                        } else if bt.text == "}" {
                            braceDepth -= 1
                            if braceDepth == 0 { break }
                        } else if bt.kind == .identifier {
                            // Detect local declarations: `let x`, `var x`, `for x in`, `for (x, y) in`
                            // Skip Swift 5.7+ shorthand optional unwraps (`if let x,`, `guard let x else`, `if let x {`)
                            if (bt.text == "let" || bt.text == "var"),
                               scanIdx + 1 < count,
                               tokens[nonTriviaIndices[scanIdx + 1]].kind == .identifier {
                                let localName = tokens[nonTriviaIndices[scanIdx + 1]].text
                                let afterLocal = (scanIdx + 2 < count) ? tokens[nonTriviaIndices[scanIdx + 2]].text : ""
                                let isShorthandUnwrap = (afterLocal == "," || afterLocal == "{" || afterLocal == "else" || afterLocal == "where")
                                if !isShorthandUnwrap && localName != "_" && localVarRenameMap[localName] == nil {
                                    shadowedNames.insert(localName)
                                }
                            } else if bt.text == "for", scanIdx + 1 < count {
                                let nextTok = tokens[nonTriviaIndices[scanIdx + 1]]
                                if nextTok.kind == .identifier && nextTok.text != "_" && localVarRenameMap[nextTok.text] == nil {
                                    shadowedNames.insert(nextTok.text)
                                } else if nextTok.text == "(" {
                                    var tupPos = scanIdx + 2
                                    while tupPos < count && tokens[nonTriviaIndices[tupPos]].text != ")" && tupPos < scanIdx + 12 {
                                        let tt = tokens[nonTriviaIndices[tupPos]]
                                        if tt.kind == .identifier && tt.text != "_" && localVarRenameMap[tt.text] == nil {
                                            shadowedNames.insert(tt.text)
                                        }
                                        tupPos += 1
                                    }
                                }
                            } else if shadowedNames.contains(bt.text) {
                                let prevText = scanIdx > 0 ? tokens[nonTriviaIndices[scanIdx - 1]].text : ""
                                let prevIsDot = prevText == "."
                                let nextIsColon = scanIdx + 1 < count && tokens[nonTriviaIndices[scanIdx + 1]].text == ":"
                                let isCallArgLabel = nextIsColon && (prevText == "(" || prevText == ",")
                                // In `let x = x(...)` or `var x = x(...)`, the RHS `x` refers to the outer symbol, never the new local `x`.
                                // Must be preceded by `let`/`var` (NOT `self.x = x` or `obj.x = x`).
                                let isSelfInitRHS = scanIdx >= 3
                                    && (tokens[nonTriviaIndices[scanIdx - 3]].text == "let" || tokens[nonTriviaIndices[scanIdx - 3]].text == "var")
                                    && tokens[nonTriviaIndices[scanIdx - 2]].text == bt.text
                                    && tokens[nonTriviaIndices[scanIdx - 1]].text == "="
                                if !prevIsDot && !isCallArgLabel && !isSelfInitRHS {
                                    bodyShadowed.insert(btIdx)
                                }
                            }
                        }
                        scanIdx += 1
                    }
                    break
                }
                if bText == ";" || bText == "}" { break }
                bodyScan += 1
            }

            pos = scan
        }
        return (preserved, internalParams, bodyShadowed)
    }

    // MARK: - Interpolation-Aware Swift Tokenizer

    public func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        let count = chars.count
        var i = 0
        var line = 1

        enum LexState {
            case code
            case string(poundCount: Int, isMultiline: Bool)
        }
        var stateStack: [LexState] = [.code]
        var interpParenDepthStack: [Int] = []

        while i < count {
            let currentState = stateStack.last ?? .code

            switch currentState {
            case let .string(poundCount, isMultiline):
                let startLine = line
                var segChars: [Character] = []
                while i < count {
                    let c = chars[i]

                    // Check closing quote(s) + matching #s
                    if isMultiline {
                        if i + 2 < count && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                            let afterQuotes = i + 3
                            if hasPoundRun(chars: chars, at: afterQuotes, count: poundCount) {
                                if !segChars.isEmpty {
                                    tokens.append(Token(kind: .stringSegment, text: String(segChars), line: startLine))
                                    segChars.removeAll()
                                }
                                let endIdx = afterQuotes + poundCount
                                tokens.append(Token(kind: .stringSegment, text: String(chars[i..<endIdx]), line: line))
                                i = endIdx
                                stateStack.removeLast()
                                break
                            }
                        }
                    } else if c == "\"" {
                        let afterQuote = i + 1
                        if hasPoundRun(chars: chars, at: afterQuote, count: poundCount) {
                            if !segChars.isEmpty {
                                tokens.append(Token(kind: .stringSegment, text: String(segChars), line: startLine))
                                segChars.removeAll()
                            }
                            let endIdx = afterQuote + poundCount
                            tokens.append(Token(kind: .stringSegment, text: String(chars[i..<endIdx]), line: line))
                            i = endIdx
                            stateStack.removeLast()
                            break
                        }
                    }

                    // Check string interpolation `\#*(...)`
                    if c == "\\" {
                        let afterSlash = i + 1
                        if hasPoundRun(chars: chars, at: afterSlash, count: poundCount),
                           afterSlash + poundCount < count,
                           chars[afterSlash + poundCount] == "(" {
                            if !segChars.isEmpty {
                                tokens.append(Token(kind: .stringSegment, text: String(segChars), line: startLine))
                                segChars.removeAll()
                            }
                            let interpEnd = afterSlash + poundCount + 1
                            tokens.append(Token(kind: .interpolationStart, text: String(chars[i..<interpEnd]), line: line))
                            i = interpEnd
                            stateStack.append(.code)
                            interpParenDepthStack.append(1)
                            break
                        } else if afterSlash < count {
                            segChars.append(c)
                            if chars[afterSlash] == "\n" { line += 1 }
                            segChars.append(chars[afterSlash])
                            i += 2
                            continue
                        }
                    }

                    if c == "\n" { line += 1 }
                    if !isMultiline && c == "\n" {
                        // Unterminated single-line string safety
                        segChars.append(c)
                        i += 1
                        tokens.append(Token(kind: .stringSegment, text: String(segChars), line: startLine))
                        stateStack.removeLast()
                        break
                    }
                    segChars.append(c)
                    i += 1
                }
                if i >= count && !segChars.isEmpty {
                    tokens.append(Token(kind: .stringSegment, text: String(segChars), line: startLine))
                }

            case .code:
                let c = chars[i]

                // Handle interpolation parenthesis closing
                if !interpParenDepthStack.isEmpty {
                    if c == "(" {
                        interpParenDepthStack[interpParenDepthStack.count - 1] += 1
                    } else if c == ")" {
                        interpParenDepthStack[interpParenDepthStack.count - 1] -= 1
                        if interpParenDepthStack.last == 0 {
                            interpParenDepthStack.removeLast()
                            stateStack.removeLast() // back to .string
                            tokens.append(Token(kind: .interpolationEnd, text: ")", line: line))
                            i += 1
                            continue
                        }
                    }
                }

                // Newlines
                if c == "\n" || c == "\r" {
                    var j = i + 1
                    if c == "\r" && j < count && chars[j] == "\n" { j += 1 }
                    tokens.append(Token(kind: .newline, text: String(chars[i..<j]), line: line))
                    line += 1
                    i = j
                    continue
                }

                // Whitespace
                if c == " " || c == "\t" {
                    var j = i + 1
                    while j < count && (chars[j] == " " || chars[j] == "\t") { j += 1 }
                    tokens.append(Token(kind: .whitespace, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                // Line comment
                if c == "/" && i + 1 < count && chars[i + 1] == "/" {
                    var j = i + 2
                    while j < count && chars[j] != "\n" && chars[j] != "\r" { j += 1 }
                    tokens.append(Token(kind: .lineComment, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                // Nested block comment
                if c == "/" && i + 1 < count && chars[i + 1] == "*" {
                    let startLine = line
                    var j = i + 2
                    var depth = 1
                    while j < count && depth > 0 {
                        if chars[j] == "\n" { line += 1 }
                        if chars[j] == "/" && j + 1 < count && chars[j + 1] == "*" {
                            depth += 1
                            j += 2
                            continue
                        }
                        if chars[j] == "*" && j + 1 < count && chars[j + 1] == "/" {
                            depth -= 1
                            j += 2
                            continue
                        }
                        j += 1
                    }
                    tokens.append(Token(kind: .blockComment, text: String(chars[i..<j]), line: startLine))
                    i = j
                    continue
                }

                // Raw string `#"..."#` or `#"""..."""#`
                if c == "#" {
                    var p = i
                    while p < count && chars[p] == "#" { p += 1 }
                    let poundCount = p - i
                    if p < count && chars[p] == "\"" {
                        let isMultiline = (p + 2 < count && chars[p + 1] == "\"" && chars[p + 2] == "\"")
                        let quoteLen = isMultiline ? 3 : 1
                        let endOpen = p + quoteLen
                        tokens.append(Token(kind: .stringSegment, text: String(chars[i..<endOpen]), line: line))
                        i = endOpen
                        stateStack.append(.string(poundCount: poundCount, isMultiline: isMultiline))
                        continue
                    }
                }

                // Normal or multiline string
                if c == "\"" {
                    let isMultiline = (i + 2 < count && chars[i + 1] == "\"" && chars[i + 2] == "\"")
                    let quoteLen = isMultiline ? 3 : 1
                    let endOpen = i + quoteLen
                    tokens.append(Token(kind: .stringSegment, text: String(chars[i..<endOpen]), line: line))
                    i = endOpen
                    stateStack.append(.string(poundCount: 0, isMultiline: isMultiline))
                    continue
                }

                // Attribute `@objc`, `@IBOutlet`, `@available`
                if c == "@" && i + 1 < count && isSwiftIdentStart(chars[i + 1]) {
                    var j = i + 2
                    while j < count && isSwiftIdentContinue(chars[j]) { j += 1 }
                    tokens.append(Token(kind: .attribute, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                // Backtick identifier
                if c == "`" {
                    var j = i + 1
                    while j < count && chars[j] != "`" && chars[j] != "\n" { j += 1 }
                    if j < count && chars[j] == "`" { j += 1 }
                    tokens.append(Token(kind: .backtickIdentifier, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                // Identifier
                if isSwiftIdentStart(c) {
                    var j = i + 1
                    while j < count && isSwiftIdentContinue(chars[j]) { j += 1 }
                    tokens.append(Token(kind: .identifier, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                // Shorthand closure arguments (`$0`, `$1`, ...) so `0` never enters the number lexer
                // (Keep `$ident` as `.punctuation("$")` + `.identifier("ident")` so `@State` projected values rename.)
                if c == "$" && i + 1 < count && chars[i + 1].isNumber {
                    var j = i + 1
                    while j < count && chars[j].isNumber { j += 1 }
                    tokens.append(Token(kind: .identifier, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                // Numbers (decimal, 0x hex, 0b binary, 0o octal)
                // Only consume `.` when followed by a digit (never consume `.` in `0.cost`, `0..<3`, etc.)
                if c.isNumber {
                    var j = i + 1
                    if c == "0" && j < count && (chars[j] == "x" || chars[j] == "X") {
                        j += 1
                        while j < count && (chars[j].isHexDigit || chars[j] == "_") { j += 1 }
                    } else if c == "0" && j < count && (chars[j] == "b" || chars[j] == "B") {
                        j += 1
                        while j < count && (chars[j] == "0" || chars[j] == "1" || chars[j] == "_") { j += 1 }
                    } else if c == "0" && j < count && (chars[j] == "o" || chars[j] == "O") {
                        j += 1
                        while j < count && ((chars[j] >= "0" && chars[j] <= "7") || chars[j] == "_") { j += 1 }
                    } else {
                        while j < count && (chars[j].isNumber || chars[j] == "_") { j += 1 }
                        if j + 1 < count && chars[j] == "." && chars[j + 1].isNumber {
                            j += 1
                            while j < count && (chars[j].isNumber || chars[j] == "_") { j += 1 }
                        }
                        if j < count && (chars[j] == "e" || chars[j] == "E") {
                            var expPos = j + 1
                            if expPos < count && (chars[expPos] == "+" || chars[expPos] == "-") {
                                expPos += 1
                            }
                            if expPos < count && chars[expPos].isNumber {
                                j = expPos + 1
                                while j < count && (chars[j].isNumber || chars[j] == "_") { j += 1 }
                            }
                        }
                    }
                    tokens.append(Token(kind: .number, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }

                tokens.append(Token(kind: .punctuation, text: String(c), line: line))
                i += 1
            }
        }

        return tokens
    }

    private func hasPoundRun(chars: [Character], at index: Int, count poundCount: Int) -> Bool {
        guard poundCount > 0 else { return true }
        guard index + poundCount <= chars.count else { return false }
        for offset in 0..<poundCount {
            if chars[index + offset] != "#" { return false }
        }
        return true
    }

    private func isSwiftIdentStart(_ c: Character) -> Bool {
        c.isLetter || c == "_"
    }

    private func isSwiftIdentContinue(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_"
    }
}
