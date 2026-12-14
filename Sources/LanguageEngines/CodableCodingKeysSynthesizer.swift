import Foundation

public struct CodableLineDelta: Sendable, Equatable {
    public let afterOriginalLine: Int
    public let deltaLines: Int

    public init(afterOriginalLine: Int, deltaLines: Int) {
        self.afterOriginalLine = afterOriginalLine
        self.deltaLines = deltaLines
    }
}

public struct CodableSynthesisReport: Sendable, Equatable {
    public let updatedSource: String
    public let patchedTypeNames: [String]
    public let lineDeltas: [CodableLineDelta]

    public init(updatedSource: String, patchedTypeNames: [String], lineDeltas: [CodableLineDelta] = []) {
        self.updatedSource = updatedSource
        self.patchedTypeNames = patchedTypeNames
        self.lineDeltas = lineDeltas
    }
}

public struct CodableCodingKeysSynthesizer: Sendable {
    public init() {}

    public func synthesizeOrUpdateCodingKeys(
        in source: String,
        typesInFile: [SwiftTypeInfo],
        propertyRenameMap: [String: String]
    ) -> CodableSynthesisReport {
        // Only synthesize/update CodingKeys for struct/class types (never raw-value enums or protocols).
        let codableTypes = typesInFile.filter { $0.isCodable && $0.kind == .class }
        guard !codableTypes.isEmpty else {
            return CodableSynthesisReport(updatedSource: source, patchedTypeNames: [])
        }

        // Apply edits from bottom-most line/offset to top-most so earlier offsets remain valid
        struct PendingEdit {
            let range: Range<String.Index>
            let replacement: String
            let typeName: String
        }

        var edits: [PendingEdit] = []
        let lineStartOffsets = computeLineStartOffsets(in: source)

        for typeInfo in codableTypes {
            let storedProps = typeInfo.properties.filter {
                $0.isStored && !$0.isStatic && !$0.hasPropertyWrapper && ($0.isMutable || !$0.hasInitialValue)
            }
            guard !storedProps.isEmpty else { continue }

            let hasCustomCodableMethods = typeInfo.methods.contains { $0.baseName == "encode" }
                && typeInfo.hasExplicitInit
            if !typeInfo.hasExplicitCodingKeys && hasCustomCodableMethods {
                continue
            }

            let hasRenamedStoredProp = storedProps.contains { prop in
                if let mapped = propertyRenameMap[prop.name], mapped != prop.name {
                    return true
                }
                return false
            }
            guard hasRenamedStoredProp else { continue }

            guard let typeBodyRange = findTypeBraceRange(in: source, startLine: typeInfo.range.startLine, lineStartOffsets: lineStartOffsets) else {
                continue
            }

            if typeInfo.hasExplicitCodingKeys,
               let ckBlockRange = findCodingKeysBlockRange(in: source, inside: typeBodyRange) {
                let blockText = String(source[ckBlockRange])
                let updatedBlock = updateExistingCodingKeysBlock(
                    blockText,
                    storedProps: storedProps,
                    existingCases: typeInfo.existingCodingKeyCases,
                    propertyRenameMap: propertyRenameMap
                )
                if updatedBlock != blockText {
                    edits.append(PendingEdit(range: ckBlockRange, replacement: updatedBlock, typeName: typeInfo.name))
                }
            } else {
                let indent = detectMemberIndentation(in: source, bodyRange: typeBodyRange)
                let enumText = generateCodingKeysEnum(
                    storedProps: storedProps,
                    propertyRenameMap: propertyRenameMap,
                    indent: indent
                )
                let closingBraceIndex = source.index(before: typeBodyRange.upperBound)
                let prefixCheck = source[typeBodyRange.lowerBound..<closingBraceIndex]
                let needsLeadingNewline = !prefixCheck.hasSuffix("\n")
                let insertion = (needsLeadingNewline ? "\n" : "") + enumText + "\n" + detectLineIndentation(in: source, at: closingBraceIndex)
                let insertRange = closingBraceIndex..<closingBraceIndex
                edits.append(PendingEdit(range: insertRange, replacement: insertion, typeName: typeInfo.name))
            }
        }

        guard !edits.isEmpty else {
            return CodableSynthesisReport(updatedSource: source, patchedTypeNames: [])
        }

        var result = source
        var patchedNames: [String] = []
        var lineDeltas: [CodableLineDelta] = []
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let originalSlice = source[edit.range]
            let origNewlines = originalSlice.filter { $0 == "\n" }.count
            let newNewlines = edit.replacement.filter { $0 == "\n" }.count
            let origLine = lineNumber(at: edit.range.lowerBound, lineStartOffsets: lineStartOffsets)
            let delta = newNewlines - origNewlines
            if delta != 0 {
                lineDeltas.append(CodableLineDelta(afterOriginalLine: origLine, deltaLines: delta))
            }
            result.replaceSubrange(edit.range, with: edit.replacement)
            if !patchedNames.contains(edit.typeName) {
                patchedNames.append(edit.typeName)
            }
        }

        return CodableSynthesisReport(
            updatedSource: result,
            patchedTypeNames: patchedNames.reversed(),
            lineDeltas: lineDeltas.reversed()
        )
    }

    private func lineNumber(at index: String.Index, lineStartOffsets: [String.Index]) -> Int {
        var line = 1
        for (i, offset) in lineStartOffsets.enumerated() {
            if offset <= index {
                line = i + 1
            } else {
                break
            }
        }
        return line
    }

    // MARK: - Code Generation

    private func generateCodingKeysEnum(
        storedProps: [SwiftPropertyInfo],
        propertyRenameMap: [String: String],
        indent: String
    ) -> String {
        var lines: [String] = []
        lines.append("\(indent)private enum CodingKeys: String, CodingKey {")
        for prop in storedProps {
            let newCase = propertyRenameMap[prop.name] ?? prop.name
            let originalJSONKey = prop.name
            if newCase == originalJSONKey {
                lines.append("\(indent)    case \(newCase)")
            } else {
                lines.append("\(indent)    case \(newCase) = \"\(escapeStringLiteral(originalJSONKey))\"")
            }
        }
        lines.append("\(indent)}")
        return lines.joined(separator: "\n")
    }

    private func updateExistingCodingKeysBlock(
        _ blockText: String,
        storedProps: [SwiftPropertyInfo],
        existingCases: [String: String],
        propertyRenameMap: [String: String]
    ) -> String {
        // Handle both multi-line and single-line `private enum CodingKeys: String, CodingKey { case charted, other }`
        guard let openBrace = blockText.firstIndex(of: "{"),
              let closeBrace = blockText.lastIndex(of: "}"),
              openBrace < closeBrace else {
            return blockText
        }

        let header = String(blockText[...openBrace])
        let inner = String(blockText[blockText.index(after: openBrace)..<closeBrace])
        let trailer = String(blockText[closeBrace...])
        let isSingleLine = !blockText.contains("\n")

        func rewriteCaseBody(_ body: String) -> [String] {
            let parts = splitTopLevelCommas(body)
            var newParts: [String] = []
            for part in parts {
                let pTrim = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !pTrim.isEmpty else { continue }
                if let eqRange = pTrim.range(of: "=") {
                    let caseName = pTrim[..<eqRange.lowerBound].trimmingCharacters(in: .whitespaces)
                    let rawPart = pTrim[eqRange.upperBound...].trimmingCharacters(in: .whitespaces)
                    let newCaseName = propertyRenameMap[caseName] ?? caseName
                    newParts.append("\(newCaseName) = \(rawPart)")
                } else {
                    let caseName = pTrim
                    let newCaseName = propertyRenameMap[caseName] ?? caseName
                    let originalJSONKey = existingCases[caseName] ?? caseName
                    if newCaseName != originalJSONKey {
                        newParts.append("\(newCaseName) = \"\(escapeStringLiteral(originalJSONKey))\"")
                    } else {
                        newParts.append(newCaseName)
                    }
                }
            }
            return newParts
        }

        if isSingleLine {
            let statements = inner.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var outStmts: [String] = []
            for stmt in statements {
                if stmt.hasPrefix("case ") {
                    let body = String(stmt.dropFirst(5))
                    let rewritten = rewriteCaseBody(body)
                    let hasRaw = rewritten.contains(where: { $0.contains("=") })
                    if hasRaw && rewritten.count > 1 {
                        for p in rewritten { outStmts.append("case \(p)") }
                    } else if !rewritten.isEmpty {
                        outStmts.append("case \(rewritten.joined(separator: ", "))")
                    }
                } else {
                    outStmts.append(stmt)
                }
            }
            return "\(header) \(outStmts.joined(separator: "; ")) \(trailer)"
        }

        let lines = inner.components(separatedBy: .newlines)
        var outLines: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("case ") else {
                outLines.append(line)
                continue
            }
            let leadingWS = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            let body = String(trimmed.dropFirst(5))
            let newParts = rewriteCaseBody(body)
            if newParts.count == 1 {
                outLines.append("\(leadingWS)case \(newParts[0])")
            } else if !newParts.isEmpty {
                let hasRaw = newParts.contains(where: { $0.contains("=") })
                if hasRaw {
                    for p in newParts {
                        outLines.append("\(leadingWS)case \(p)")
                    }
                } else {
                    outLines.append("\(leadingWS)case \(newParts.joined(separator: ", "))")
                }
            }
        }
        return header + outLines.joined(separator: "\n") + trailer
    }

    // MARK: - Source Structure Helpers

    private func computeLineStartOffsets(in text: String) -> [String.Index] {
        var offsets: [String.Index] = [text.startIndex]
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "\n" {
                let next = text.index(after: idx)
                offsets.append(next)
            }
            idx = text.index(after: idx)
        }
        return offsets
    }

    private func findTypeBraceRange(
        in source: String,
        startLine: Int,
        lineStartOffsets: [String.Index]
    ) -> Range<String.Index>? {
        let lineIdx = max(0, min(startLine - 1, lineStartOffsets.count - 1))
        var i = lineStartOffsets[lineIdx]
        var openBrace: String.Index?

        // Scan forward outside strings/comments to the first '{' of the type declaration
        while i < source.endIndex {
            let ch = source[i]
            if ch == "\"" {
                i = skipSwiftStringLiteral(in: source, from: i)
                continue
            }
            if ch == "/" {
                let next = source.index(after: i)
                if next < source.endIndex && source[next] == "/" {
                    i = skipToEndOfLine(in: source, from: next)
                    continue
                }
                if next < source.endIndex && source[next] == "*" {
                    i = skipSwiftBlockComment(in: source, from: i)
                    continue
                }
            }
            if ch == "{" {
                openBrace = i
                break
            }
            i = source.index(after: i)
        }

        guard let startBrace = openBrace else { return nil }
        var depth = 0
        var cur = startBrace
        while cur < source.endIndex {
            let ch = source[cur]
            if ch == "\"" {
                cur = skipSwiftStringLiteral(in: source, from: cur)
                continue
            }
            if ch == "/" {
                let next = source.index(after: cur)
                if next < source.endIndex && source[next] == "/" {
                    cur = skipToEndOfLine(in: source, from: next)
                    continue
                }
                if next < source.endIndex && source[next] == "*" {
                    cur = skipSwiftBlockComment(in: source, from: cur)
                    continue
                }
            }
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return startBrace..<source.index(after: cur)
                }
            }
            cur = source.index(after: cur)
        }
        return nil
    }

    private func findCodingKeysBlockRange(in source: String, inside typeRange: Range<String.Index>) -> Range<String.Index>? {
        let sub = String(source[typeRange])
        guard let regex = try? NSRegularExpression(pattern: #"(?:private\s+|fileprivate\s+|internal\s+|public\s+)?enum\s+CodingKeys\b[^{]*\{"#) else {
            return nil
        }
        let ns = sub as NSString
        guard let match = regex.firstMatch(in: sub, range: NSRange(location: 0, length: ns.length)),
              let swiftMatchRange = Range(match.range, in: sub) else {
            return nil
        }

        let offset = sub.distance(from: sub.startIndex, to: swiftMatchRange.lowerBound)
        let absStart = source.index(typeRange.lowerBound, offsetBy: offset)
        let braceOffset = sub.distance(from: sub.startIndex, to: swiftMatchRange.upperBound) - 1
        let openBrace = source.index(typeRange.lowerBound, offsetBy: braceOffset)

        var depth = 0
        var cur = openBrace
        while cur < typeRange.upperBound {
            let ch = source[cur]
            if ch == "\"" {
                cur = skipSwiftStringLiteral(in: source, from: cur)
                continue
            }
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return absStart..<source.index(after: cur)
                }
            }
            cur = source.index(after: cur)
        }
        return nil
    }

    private func detectMemberIndentation(in source: String, bodyRange: Range<String.Index>) -> String {
        let body = String(source[bodyRange])
        for line in body.components(separatedBy: .newlines).dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty && trimmed != "}" {
                return String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            }
        }
        return "    "
    }

    private func detectLineIndentation(in source: String, at index: String.Index) -> String {
        var lineStart = index
        while lineStart > source.startIndex {
            let prev = source.index(before: lineStart)
            if source[prev] == "\n" { break }
            lineStart = prev
        }
        var ws = ""
        var cur = lineStart
        while cur < index && (source[cur] == " " || source[cur] == "\t") {
            ws.append(source[cur])
            cur = source.index(after: cur)
        }
        return ws
    }

    private func skipSwiftStringLiteral(in source: String, from start: String.Index) -> String.Index {
        var cur = source.index(after: start)
        while cur < source.endIndex {
            let c = source[cur]
            if c == "\\" {
                cur = source.index(after: cur)
                if cur < source.endIndex { cur = source.index(after: cur) }
                continue
            }
            if c == "\"" {
                return source.index(after: cur)
            }
            cur = source.index(after: cur)
        }
        return source.endIndex
    }

    private func skipToEndOfLine(in source: String, from start: String.Index) -> String.Index {
        var cur = start
        while cur < source.endIndex && source[cur] != "\n" {
            cur = source.index(after: cur)
        }
        return cur
    }

    private func skipSwiftBlockComment(in source: String, from start: String.Index) -> String.Index {
        var cur = source.index(start, offsetBy: 2, limitedBy: source.endIndex) ?? source.endIndex
        var depth = 1
        while cur < source.endIndex && depth > 0 {
            if source[cur] == "/" {
                let next = source.index(after: cur)
                if next < source.endIndex && source[next] == "*" {
                    depth += 1
                    cur = source.index(after: next)
                    continue
                }
            } else if source[cur] == "*" {
                let next = source.index(after: cur)
                if next < source.endIndex && source[next] == "/" {
                    depth -= 1
                    cur = source.index(after: next)
                    continue
                }
            }
            cur = source.index(after: cur)
        }
        return cur
    }

    private func splitTopLevelCommas(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inQuote = false
        var escaped = false
        for c in text {
            if escaped {
                current.append(c)
                escaped = false
                continue
            }
            if c == "\\" && inQuote {
                current.append(c)
                escaped = true
                continue
            }
            if c == "\"" {
                inQuote.toggle()
                current.append(c)
                continue
            }
            if c == "," && !inQuote {
                parts.append(current)
                current = ""
                continue
            }
            current.append(c)
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(current)
        }
        return parts
    }

    private func escapeStringLiteral(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
