import Foundation
import WorkbenchModels

public struct ObjCCRewriteInput: Sendable {
    public let classRenameMap: [String: String]      // OrchardCatalog -> MeadowRegistry
    public let selectorRenameMap: [String: String]   // countOrchardPebbles: -> tallyMeadowNodes:
    public let propertyRenameMap: [String: String]   // pebbleLabel -> graniteTag
    public let cFunctionRenameMap: [String: String]  // helperFunc -> newHelper
    public let localVarRenameMap: [String: String]   // localX -> newLocalX
    public let macroRenameMap: [String: String]      // MY_MACRO -> NEW_MACRO
    public let stripComments: Bool

    public init(
        classRenameMap: [String: String] = [:],
        selectorRenameMap: [String: String] = [:],
        propertyRenameMap: [String: String] = [:],
        cFunctionRenameMap: [String: String] = [:],
        localVarRenameMap: [String: String] = [:],
        macroRenameMap: [String: String] = [:],
        stripComments: Bool = true
    ) {
        self.classRenameMap = classRenameMap
        self.selectorRenameMap = selectorRenameMap
        self.propertyRenameMap = propertyRenameMap
        self.cFunctionRenameMap = cFunctionRenameMap
        self.localVarRenameMap = localVarRenameMap
        self.macroRenameMap = macroRenameMap
        self.stripComments = stripComments
    }
}

public struct ObjCCSourceRewriter: Sendable {
    public enum TokenKind: Sendable, Equatable {
        case identifier
        case atKeyword       // @interface, @property, @selector, etc.
        case objcString      // @"..."
        case cString         // "..."
        case charLiteral     // '...'
        case number
        case preprocessor    // #import <...>, #include "...", #pragma ...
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
    }

    public init() {}

    public func rewrite(
        source: String,
        input: ObjCCRewriteInput,
        systemSymbols: SystemSymbolFilter = .shared
    ) -> String {
        let tokens = tokenize(source)
        let nonTriviaIndices = tokens.indices.filter { idx in
            switch tokens[idx].kind {
            case .whitespace, .newline, .lineComment, .blockComment:
                return false
            default:
                return true
            }
        }
        var ntPosByTokIdx: [Int: Int] = [:]
        for (pos, tIdx) in nonTriviaIndices.enumerated() {
            ntPosByTokIdx[tIdx] = pos
        }

        func nt(_ pos: Int) -> Token? {
            guard pos >= 0 && pos < nonTriviaIndices.count else { return nil }
            return tokens[nonTriviaIndices[pos]]
        }

        // Build effective selector map including property getter/setter pairs (`pebbleLabel` / `setPebbleLabel:`)
        var effectiveSelectorMap = input.selectorRenameMap
        var ivarMap: [String: String] = [:]
        for (oldProp, newProp) in input.propertyRenameMap {
            if effectiveSelectorMap[oldProp] == nil && !systemSymbols.isSystemSelector(oldProp) {
                effectiveSelectorMap[oldProp] = newProp
            }
            let oldSetter = "set" + capitalizeFirst(oldProp) + ":"
            let newSetter = "set" + capitalizeFirst(newProp) + ":"
            if effectiveSelectorMap[oldSetter] == nil && !systemSymbols.isSystemSelector(oldSetter) {
                effectiveSelectorMap[oldSetter] = newSetter
            }
            ivarMap["_\(oldProp)"] = "_\(newProp)"
        }

        var tokenReplacements: [Int: String] = [:]

        // Pass 1: Identify ObjC method declaration selectors (`- (...) selPart:(T)p ...;/{`)
        var pos = 0
        while pos < nonTriviaIndices.count {
            let tok = tokens[nonTriviaIndices[pos]]
            if (tok.text == "-" || tok.text == "+"), isMethodDeclStart(at: pos, nt: nt) {
                if let (partPositions, selectorName, nextPos) = parseObjCMethodDeclSelector(from: pos, nonTriviaIndices: nonTriviaIndices, tokens: tokens) {
                    if let mappedSelector = effectiveSelectorMap[selectorName],
                       !systemSymbols.isSystemSelector(selectorName) {
                        applySelectorPartReplacements(
                            partTokenIndices: partPositions,
                            originalSelector: selectorName,
                            mappedSelector: mappedSelector,
                            into: &tokenReplacements
                        )
                    }
                    pos = nextPos
                    continue
                }
            }

            // Pass 2: `@selector(...)`
            if tok.kind == .atKeyword && tok.text == "@selector",
               let p1 = nt(pos + 1), p1.text == "(" {
                var scan = pos + 2
                var selectorParts: [String] = []
                var partTokIndices: [Int] = []
                var sawColon = false
                while scan < nonTriviaIndices.count {
                    let stIdx = nonTriviaIndices[scan]
                    let st = tokens[stIdx]
                    if st.text == ")" { break }
                    if st.kind == .identifier {
                        selectorParts.append(st.text)
                        partTokIndices.append(stIdx)
                    } else if st.text == ":" {
                        sawColon = true
                    }
                    scan += 1
                }
                let fullSel = sawColon ? selectorParts.map { $0 + ":" }.joined() : (selectorParts.first ?? "")
                if !fullSel.isEmpty,
                   let mappedSel = effectiveSelectorMap[fullSel],
                   !systemSymbols.isSystemSelector(fullSel) {
                    applySelectorPartReplacements(
                        partTokenIndices: partTokIndices,
                        originalSelector: fullSel,
                        mappedSelector: mappedSel,
                        into: &tokenReplacements
                    )
                }
            }

            // Pass 3: ObjC message sends `[receiver selPart:arg ...]` or `[receiver unarySel]`
            if tok.text == "[" {
                if let (partIndices, selectorName) = parseObjCMessageSend(fromOpenBracket: pos, nonTriviaIndices: nonTriviaIndices, tokens: tokens) {
                    if let mappedSel = effectiveSelectorMap[selectorName],
                       !systemSymbols.isSystemSelector(selectorName) {
                        applySelectorPartReplacements(
                            partTokenIndices: partIndices,
                            originalSelector: selectorName,
                            mappedSelector: mappedSel,
                            into: &tokenReplacements
                        )
                    }
                }
            }

            pos += 1
        }

        // Pass 4: Emit rewritten tokens
        var output = ""
        output.reserveCapacity(source.count)

        for (tIdx, tok) in tokens.enumerated() {
            switch tok.kind {
            case .lineComment:
                if input.stripComments { continue }
                output.append(tok.text)

            case .blockComment:
                if input.stripComments {
                    output.append(" ")
                    continue
                }
                output.append(tok.text)

            case .preprocessor:
                // Rewrite macros in `#define`, `#undef`, `#ifdef`, `#ifndef`, `#if`, `#elif`; keep `#import` / `#include` untouched
                output.append(rewritePreprocessorToken(tok.text, input: input))

            case .identifier:
                if let selectorPartReplacement = tokenReplacements[tIdx] {
                    output.append(selectorPartReplacement)
                    continue
                }

                if systemSymbols.isSystemSymbol(tok.text, language: .objc) {
                    output.append(tok.text)
                    continue
                }

                if let mappedClass = input.classRenameMap[tok.text] {
                    output.append(mappedClass)
                } else if let mappedIvar = ivarMap[tok.text] {
                    output.append(mappedIvar)
                } else if let mappedProp = input.propertyRenameMap[tok.text] {
                    output.append(mappedProp)
                } else if let mappedFn = input.cFunctionRenameMap[tok.text] {
                    output.append(mappedFn)
                } else if let mappedLocal = input.localVarRenameMap[tok.text] {
                    output.append(mappedLocal)
                } else if let mappedMacro = input.macroRenameMap[tok.text] {
                    output.append(mappedMacro)
                } else {
                    output.append(tok.text)
                }

            default:
                output.append(tok.text)
            }
        }

        return output
    }

    // MARK: - ObjC Selector Parsing Helpers

    private func isMethodDeclStart(at pos: Int, nt: (Int) -> Token?) -> Bool {
        // Must be preceded by nothing, `;`, `{`, `}`, `@end`, or preprocessor/interface header, AND followed by `(` return type
        guard let next = nt(pos + 1), next.text == "(" else { return false }
        if pos == 0 { return true }
        guard let prev = nt(pos - 1) else { return true }
        if [";", "{", "}", "@end"].contains(prev.text) { return true }
        // After `@interface Foo : Bar <Proto>` or `@implementation Foo` (no semicolon before first method!)
        // Walk backwards to see if previous token is part of `@interface`/`@implementation`/`@protocol` header
        var back = pos - 1
        while back >= 0 {
            guard let bt = nt(back) else { break }
            if bt.kind == .atKeyword && ["@interface", "@implementation", "@protocol", "@optional", "@required"].contains(bt.text) {
                return true
            }
            if [";", "{", "}", "=", "(", "[", "+", "-", "*"].contains(bt.text) {
                return false
            }
            back -= 1
        }
        return false
    }

    private func parseObjCMethodDeclSelector(
        from startPos: Int,
        nonTriviaIndices: [Int],
        tokens: [Token]
    ) -> (partIndices: [Int], selector: String, nextPos: Int)? {
        var pos = startPos + 1
        guard pos < nonTriviaIndices.count else { return nil }

        // Skip return type `(...)`
        if tokens[nonTriviaIndices[pos]].text == "(" {
            pos = skipBalancedParens(from: pos, nonTriviaIndices: nonTriviaIndices, tokens: tokens)
        }

        var parts: [String] = []
        var partIndices: [Int] = []
        var sawColon = false

        var parenDepth = 0
        while pos < nonTriviaIndices.count {
            let tIdx = nonTriviaIndices[pos]
            let tok = tokens[tIdx]
            if tok.text == ";" || tok.text == "{" {
                break
            }
            if tok.text == "(" {
                parenDepth += 1
                pos += 1
                continue
            }
            if tok.text == ")" {
                parenDepth = max(0, parenDepth - 1)
                pos += 1
                continue
            }
            if parenDepth == 0 && tok.kind == .identifier {
                if pos + 1 < nonTriviaIndices.count && tokens[nonTriviaIndices[pos + 1]].text == ":" {
                    sawColon = true
                    parts.append(tok.text)
                    partIndices.append(tIdx)
                    pos += 2 // skip `:`
                    // Skip param type `(...)` if present, then param name
                    if pos < nonTriviaIndices.count && tokens[nonTriviaIndices[pos]].text == "(" {
                        pos = skipBalancedParens(from: pos, nonTriviaIndices: nonTriviaIndices, tokens: tokens)
                    }
                    if pos < nonTriviaIndices.count && tokens[nonTriviaIndices[pos]].kind == .identifier {
                        pos += 1 // skip internal param name
                    }
                    continue
                } else if !sawColon && parts.isEmpty {
                    parts.append(tok.text)
                    partIndices.append(tIdx)
                }
            }
            pos += 1
        }

        guard !parts.isEmpty else { return nil }
        let selector = sawColon ? parts.map { $0 + ":" }.joined() : parts[0]
        return (partIndices, selector, pos)
    }

    private func parseObjCMessageSend(
        fromOpenBracket openPos: Int,
        nonTriviaIndices: [Int],
        tokens: [Token]
    ) -> (partIndices: [Int], selector: String)? {
        // Inside `[receiver ...]`, track depth relative to openPos.
        // Skip receiver expression: either an identifier, `self`, `super`, nested `[...]`, or `(...)` followed by `.prop` chains.
        var pos = openPos + 1
        guard pos < nonTriviaIndices.count else { return nil }

        // Advance past receiver (at depth 1)
        let first = tokens[nonTriviaIndices[pos]]
        if first.text == "[" {
            pos = skipBalancedBrackets(from: pos, nonTriviaIndices: nonTriviaIndices, tokens: tokens)
        } else if first.text == "(" {
            pos = skipBalancedParens(from: pos, nonTriviaIndices: nonTriviaIndices, tokens: tokens)
        } else if first.kind == .identifier || first.kind == .atKeyword {
            pos += 1
        } else {
            return nil
        }

        // Consume chained `.member` or `->member` on the receiver if followed by more tokens before `]`
        while pos + 1 < nonTriviaIndices.count {
            let cur = tokens[nonTriviaIndices[pos]].text
            if (cur == "." || cur == "->"), tokens[nonTriviaIndices[pos + 1]].kind == .identifier {
                // Only treat `.ident` as part of receiver if there's still a selector token before `]`
                if pos + 2 < nonTriviaIndices.count && tokens[nonTriviaIndices[pos + 2]].text != "]" {
                    pos += 2
                    continue
                }
            }
            break
        }

        guard pos < nonTriviaIndices.count, tokens[nonTriviaIndices[pos]].text != "]" else {
            return nil
        }

        // Now collect selector parts at bracket/paren/brace depth 0 relative to inside `[...]`
        var bracketDepth = 0
        var parenDepth = 0
        var braceDepth = 0
        var parts: [String] = []
        var partIndices: [Int] = []
        var sawColon = false
        var ternaryDepth = 0

        while pos < nonTriviaIndices.count {
            let tIdx = nonTriviaIndices[pos]
            let tok = tokens[tIdx]

            if tok.text == "[" { bracketDepth += 1; pos += 1; continue }
            if tok.text == "]" {
                if bracketDepth == 0 { break }
                bracketDepth -= 1
                pos += 1
                continue
            }
            if tok.text == "(" { parenDepth += 1; pos += 1; continue }
            if tok.text == ")" { parenDepth = max(0, parenDepth - 1); pos += 1; continue }
            if tok.text == "{" { braceDepth += 1; pos += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); pos += 1; continue }

            if bracketDepth == 0 && parenDepth == 0 && braceDepth == 0 {
                if tok.text == "?" {
                    ternaryDepth += 1
                } else if tok.text == ":" && ternaryDepth > 0 {
                    ternaryDepth -= 1
                } else if tok.kind == .identifier && ternaryDepth == 0 {
                    if pos + 1 < nonTriviaIndices.count && tokens[nonTriviaIndices[pos + 1]].text == ":" {
                        // Make sure preceding token is NOT `?` or `:` (unless it's the very start of selector or after an argument expression)
                        sawColon = true
                        parts.append(tok.text)
                        partIndices.append(tIdx)
                        pos += 2
                        continue
                    } else if !sawColon && parts.isEmpty,
                              pos + 1 < nonTriviaIndices.count && tokens[nonTriviaIndices[pos + 1]].text == "]" {
                        parts.append(tok.text)
                        partIndices.append(tIdx)
                        pos += 1
                        break
                    }
                }
            }
            pos += 1
        }

        guard !parts.isEmpty else { return nil }
        let selector = sawColon ? parts.map { $0 + ":" }.joined() : parts[0]
        return (partIndices, selector)
    }

    private func applySelectorPartReplacements(
        partTokenIndices: [Int],
        originalSelector: String,
        mappedSelector: String,
        into replacements: inout [Int: String]
    ) {
        let origParts = originalSelector.split(separator: ":", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
        let newParts = mappedSelector.split(separator: ":", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
        guard partTokenIndices.count == origParts.count else { return }

        if newParts.count == origParts.count {
            for (idx, tokIndex) in partTokenIndices.enumerated() {
                replacements[tokIndex] = newParts[idx]
            }
        } else if !newParts.isEmpty {
            // If mapped selector has fewer parts (e.g. user supplied 1-part replacement), map first part and preserve trailing labels
            replacements[partTokenIndices[0]] = newParts[0]
        }
    }

    private func skipBalancedParens(from start: Int, nonTriviaIndices: [Int], tokens: [Token]) -> Int {
        var depth = 0
        var pos = start
        while pos < nonTriviaIndices.count {
            let t = tokens[nonTriviaIndices[pos]].text
            if t == "(" { depth += 1 }
            else if t == ")" {
                depth -= 1
                if depth == 0 { return pos + 1 }
            }
            pos += 1
        }
        return pos
    }

    private func skipBalancedBrackets(from start: Int, nonTriviaIndices: [Int], tokens: [Token]) -> Int {
        var depth = 0
        var pos = start
        while pos < nonTriviaIndices.count {
            let t = tokens[nonTriviaIndices[pos]].text
            if t == "[" { depth += 1 }
            else if t == "]" {
                depth -= 1
                if depth == 0 { return pos + 1 }
            }
            pos += 1
        }
        return pos
    }

    private func rewritePreprocessorToken(_ text: String, input: ObjCCRewriteInput) -> String {
        guard !input.macroRenameMap.isEmpty else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return text }
        let afterHash = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
        let directive = afterHash.split(whereSeparator: { $0.isWhitespace || $0 == "(" || $0 == "!" }).first.map(String.init) ?? ""
        let macroDirectives: Set<String> = ["define", "undef", "ifdef", "ifndef", "if", "elif"]
        guard macroDirectives.contains(directive) else {
            return text
        }

        // Token-walk the directive text so string/char literals and comments inside `#define` / `#if` are preserved verbatim.
        let chars = Array(text)
        let count = chars.count
        var i = 0
        var out = ""
        out.reserveCapacity(count)

        while i < count {
            let c = chars[i]
            if c == "\"" || c == "'" {
                let quote = c
                out.append(c)
                i += 1
                while i < count {
                    out.append(chars[i])
                    if chars[i] == "\\" && i + 1 < count {
                        out.append(chars[i + 1])
                        i += 2
                        continue
                    }
                    if chars[i] == quote {
                        i += 1
                        break
                    }
                    i += 1
                }
                continue
            }
            if c == "/" && i + 1 < count && chars[i + 1] == "/" {
                while i < count {
                    out.append(chars[i])
                    i += 1
                }
                break
            }
            if c == "/" && i + 1 < count && chars[i + 1] == "*" {
                out.append(c)
                out.append(chars[i + 1])
                i += 2
                while i < count {
                    out.append(chars[i])
                    if chars[i] == "*" && i + 1 < count && chars[i + 1] == "/" {
                        out.append(chars[i + 1])
                        i += 2
                        break
                    }
                    i += 1
                }
                continue
            }
            if isCIdentStart(c) {
                var j = i + 1
                while j < count && isCIdentContinue(chars[j]) { j += 1 }
                let ident = String(chars[i..<j])
                if let mapped = input.macroRenameMap[ident] {
                    out.append(mapped)
                } else {
                    out.append(ident)
                }
                i = j
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    private func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + text.dropFirst()
    }

    // MARK: - C / ObjC / C++ State-Machine Lexer

    public func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        let count = chars.count
        var i = 0
        var line = 1
        var atLineStart = true

        while i < count {
            let c = chars[i]

            if c == "\n" || c == "\r" {
                var j = i + 1
                if c == "\r" && j < count && chars[j] == "\n" { j += 1 }
                tokens.append(Token(kind: .newline, text: String(chars[i..<j]), line: line))
                line += 1
                i = j
                atLineStart = true
                continue
            }

            if c == " " || c == "\t" {
                var j = i + 1
                while j < count && (chars[j] == " " || chars[j] == "\t") { j += 1 }
                tokens.append(Token(kind: .whitespace, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }

            // Preprocessor directive (`#...` possibly with `\` line continuation)
            if c == "#" && atLineStart {
                let startLine = line
                var j = i + 1
                while j < count {
                    if chars[j] == "\\" && j + 1 < count && chars[j + 1] == "\n" {
                        line += 1
                        j += 2
                        continue
                    }
                    if chars[j] == "\n" || chars[j] == "\r" {
                        break
                    }
                    j += 1
                }
                tokens.append(Token(kind: .preprocessor, text: String(chars[i..<j]), line: startLine))
                i = j
                atLineStart = false
                continue
            }

            atLineStart = false

            // Line comment
            if c == "/" && i + 1 < count && chars[i + 1] == "/" {
                var j = i + 2
                while j < count && chars[j] != "\n" && chars[j] != "\r" { j += 1 }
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

            // Objective-C string literal `@"..."` or `@keyword`
            if c == "@" {
                if i + 1 < count && chars[i + 1] == "\"" {
                    let startLine = line
                    var j = i + 2
                    while j < count {
                        if chars[j] == "\\" && j + 1 < count {
                            if chars[j + 1] == "\n" { line += 1 }
                            j += 2
                            continue
                        }
                        if chars[j] == "\"" {
                            j += 1
                            break
                        }
                        if chars[j] == "\n" { line += 1 }
                        j += 1
                    }
                    tokens.append(Token(kind: .objcString, text: String(chars[i..<j]), line: startLine))
                    i = j
                    continue
                }
                if i + 1 < count && isCIdentStart(chars[i + 1]) {
                    var j = i + 2
                    while j < count && isCIdentContinue(chars[j]) { j += 1 }
                    tokens.append(Token(kind: .atKeyword, text: String(chars[i..<j]), line: line))
                    i = j
                    continue
                }
            }

            // C string literal `"..."`
            if c == "\"" {
                let startLine = line
                var j = i + 1
                while j < count {
                    if chars[j] == "\\" && j + 1 < count {
                        if chars[j + 1] == "\n" { line += 1 }
                        j += 2
                        continue
                    }
                    if chars[j] == "\"" {
                        j += 1
                        break
                    }
                    if chars[j] == "\n" { line += 1 }
                    j += 1
                }
                tokens.append(Token(kind: .cString, text: String(chars[i..<j]), line: startLine))
                i = j
                continue
            }

            // Char literal `'...'`
            if c == "'" {
                var j = i + 1
                while j < count {
                    if chars[j] == "\\" && j + 1 < count {
                        j += 2
                        continue
                    }
                    if chars[j] == "'" {
                        j += 1
                        break
                    }
                    j += 1
                }
                tokens.append(Token(kind: .charLiteral, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }

            // Identifier
            if isCIdentStart(c) {
                var j = i + 1
                while j < count && isCIdentContinue(chars[j]) { j += 1 }
                tokens.append(Token(kind: .identifier, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }

            // Number
            if c.isNumber {
                var j = i + 1
                while j < count && (chars[j].isHexDigit || chars[j] == "." || chars[j] == "x" || chars[j] == "X" || chars[j] == "u" || chars[j] == "U" || chars[j] == "l" || chars[j] == "L" || chars[j] == "f" || chars[j] == "F") {
                    j += 1
                }
                tokens.append(Token(kind: .number, text: String(chars[i..<j]), line: line))
                i = j
                continue
            }

            // Multi-char operators (`->`, `::`, `==`, etc.)
            if i + 1 < count {
                let two = String([c, chars[i + 1]])
                if ["->", "::", "==", "!=", "<=", ">=", "&&", "||", "++", "--", "<<", ">>", "+=", "-="].contains(two) {
                    tokens.append(Token(kind: .punctuation, text: two, line: line))
                    i += 2
                    continue
                }
            }

            tokens.append(Token(kind: .punctuation, text: String(c), line: line))
            i += 1
        }

        return tokens
    }

    private func isCIdentStart(_ c: Character) -> Bool {
        c.isLetter || c == "_"
    }

    private func isCIdentContinue(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_"
    }
}
