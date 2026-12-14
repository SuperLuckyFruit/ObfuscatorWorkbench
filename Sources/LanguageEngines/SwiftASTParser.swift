import Foundation
import WorkbenchModels

public struct SwiftSourceLocation: Sendable, Equatable {
    public let file: String
    public let line: Int
    public let column: Int
}

public struct SwiftSourceRange: Sendable, Equatable {
    public let file: String
    public let startLine: Int
    public let startColumn: Int
    public let endLine: Int
    public let endColumn: Int
}

public struct SwiftPropertyInfo: Sendable, Equatable {
    public let name: String
    public let typeName: String?
    public let isStored: Bool
    public let isStatic: Bool
    public let isMutable: Bool
    public let isObjC: Bool
    public let isIBOutletOrInspectable: Bool
    public let hasInitialValue: Bool
    public let hasPropertyWrapper: Bool
    public let sourceFile: String
    public let line: Int

    public init(
        name: String,
        typeName: String?,
        isStored: Bool,
        isStatic: Bool,
        isMutable: Bool,
        isObjC: Bool,
        isIBOutletOrInspectable: Bool,
        hasInitialValue: Bool = false,
        hasPropertyWrapper: Bool = false,
        sourceFile: String,
        line: Int
    ) {
        self.name = name
        self.typeName = typeName
        self.isStored = isStored
        self.isStatic = isStatic
        self.isMutable = isMutable
        self.isObjC = isObjC
        self.isIBOutletOrInspectable = isIBOutletOrInspectable
        self.hasInitialValue = hasInitialValue
        self.hasPropertyWrapper = hasPropertyWrapper
        self.sourceFile = sourceFile
        self.line = line
    }
}

public struct SwiftMethodInfo: Sendable, Equatable {
    public let fullName: String
    public let baseName: String
    public let parameterLabels: [String]
    public let isObjC: Bool
    public let isIBAction: Bool
    public let isOverride: Bool
    public let sourceFile: String
    public let line: Int
    public let localVariables: [(name: String, line: Int)]

    public static func == (lhs: SwiftMethodInfo, rhs: SwiftMethodInfo) -> Bool {
        lhs.fullName == rhs.fullName &&
        lhs.baseName == rhs.baseName &&
        lhs.parameterLabels == rhs.parameterLabels &&
        lhs.isObjC == rhs.isObjC &&
        lhs.isIBAction == rhs.isIBAction &&
        lhs.isOverride == rhs.isOverride &&
        lhs.sourceFile == rhs.sourceFile &&
        lhs.line == rhs.line
    }
}

public struct SwiftTypeInfo: Sendable, Equatable {
    public let name: String
    public let kind: SymbolKind // .class, .enum, .protocol (struct -> .class in SymbolKind)
    public let isStruct: Bool
    public let hasExplicitInit: Bool
    public let enumCases: [String]
    public let isObjC: Bool
    public let isObjCMembers: Bool
    public let explicitObjCName: String?
    public let inherits: [String]
    public let isCodable: Bool
    public let hasExplicitCodingKeys: Bool
    public let existingCodingKeyCases: [String: String] // caseName -> rawStringValue
    public let sourceFile: String
    public let range: SwiftSourceRange
    public let properties: [SwiftPropertyInfo]
    public let methods: [SwiftMethodInfo]

    public init(
        name: String,
        kind: SymbolKind,
        isStruct: Bool,
        hasExplicitInit: Bool = false,
        enumCases: [String] = [],
        isObjC: Bool,
        isObjCMembers: Bool,
        explicitObjCName: String?,
        inherits: [String],
        isCodable: Bool,
        hasExplicitCodingKeys: Bool,
        existingCodingKeyCases: [String: String],
        sourceFile: String,
        range: SwiftSourceRange,
        properties: [SwiftPropertyInfo],
        methods: [SwiftMethodInfo]
    ) {
        self.name = name
        self.kind = kind
        self.isStruct = isStruct
        self.hasExplicitInit = hasExplicitInit
        self.enumCases = enumCases
        self.isObjC = isObjC
        self.isObjCMembers = isObjCMembers
        self.explicitObjCName = explicitObjCName
        self.inherits = inherits
        self.isCodable = isCodable
        self.hasExplicitCodingKeys = hasExplicitCodingKeys
        self.existingCodingKeyCases = existingCodingKeyCases
        self.sourceFile = sourceFile
        self.range = range
        self.properties = properties
        self.methods = methods
    }
}

public struct SwiftMemberwiseInitCallSite: Sendable, Equatable {
    public let typeName: String
    public let labels: [String]
    public let sourceFile: String
    public let line: Int
    public let column: Int
}

public struct SwiftASTModule: Sendable, Equatable {
    public let types: [SwiftTypeInfo]
    public let topLevelFunctions: [SwiftMethodInfo]
    public let memberwiseInitCalls: [SwiftMemberwiseInitCallSite]
    public let usedASTCompiler: Bool
    public let diagnostics: [String]
}

// MARK: - S-Expression Node

final class SwiftSExprNode {
    let kind: String
    var headerText: String = ""
    var attributes: [String: String] = [:]
    var flags: Set<String> = []
    var quotedStrings: [String] = []
    var range: SwiftSourceRange?
    var location: SwiftSourceLocation?
    var children: [SwiftSExprNode] = []

    init(kind: String) {
        self.kind = kind
    }
}

public struct SwiftASTParser: Sendable {
    public init() {}

    public func parseModule(
        swiftFiles: [URL],
        context: PbxprojCompileContext
    ) throws -> SwiftASTModule {
        guard !swiftFiles.isEmpty else {
            return SwiftASTModule(types: [], topLevelFunctions: [], memberwiseInitCalls: [], usedASTCompiler: false, diagnostics: [])
        }

        if let sdkPath = LanguageEngineUtilities.resolveIPhoneOSSDKPath() {
            var args: [String] = [
                "swiftc",
                "-dump-ast",
                "-module-name", context.moduleName,
                "-target", "arm64-apple-ios\(context.deploymentTarget)",
                "-sdk", sdkPath
            ]
            if let bridging = context.bridgingHeader {
                args.append(contentsOf: ["-import-objc-header", bridging.path])
            }
            for inc in context.headerSearchPaths {
                args.append(contentsOf: ["-I", inc])
            }
            for fw in context.frameworkSearchPaths {
                args.append(contentsOf: ["-F", fw])
            }
            args.append(contentsOf: context.swiftCompilerFlags)
            args.append(contentsOf: swiftFiles.map(\.path))

            if let output = try? LanguageEngineUtilities.runProcess(
                executablePath: "/usr/bin/xcrun",
                arguments: args,
                currentDirectory: context.projectRoot
            ) {
                let astText = output.stdout
                if astText.contains("(source_file") {
                    let parsed = parseSExpressionDump(astText, swiftFiles: swiftFiles)
                    if !parsed.types.isEmpty || !parsed.topLevelFunctions.isEmpty || output.exitCode == 0 {
                        return parsed
                    }
                }
            }
        }

        // Pure-Swift structural fallback when swiftc cannot resolve external imports
        return parsePureSwiftFallback(swiftFiles: swiftFiles)
    }

    // MARK: - S-Expression Parser

    func parseSExpressionDump(_ dump: String, swiftFiles: [URL]) -> SwiftASTModule {
        let roots = parseSExprTrees(dump)
        let targetPaths = Set(swiftFiles.map { $0.standardizedFileURL.path })

        var types: [SwiftTypeInfo] = []
        var topLevelFunctions: [SwiftMethodInfo] = []
        var memberwiseCalls: [SwiftMemberwiseInitCallSite] = []

        for root in roots where root.kind == "source_file" {
            let filePath = normalizeSourceFilePath(root.quotedStrings.first ?? "")
            if !targetPaths.isEmpty && !filePath.isEmpty && !targetPaths.contains(filePath) {
                continue
            }
            let effectiveFile = filePath.isEmpty ? (swiftFiles.first?.standardizedFileURL.path ?? "") : filePath
            let fileContent = (try? String(contentsOfFile: effectiveFile, encoding: .utf8)) ?? ""
            let lines = fileContent.components(separatedBy: .newlines)

            for child in root.children {
                switch child.kind {
                case "class_decl", "struct_decl", "enum_decl", "protocol_decl":
                    if !child.flags.contains("implicit"),
                       let typeInfo = extractTypeInfo(from: child, defaultFile: effectiveFile, fileLines: lines) {
                        types.append(typeInfo)
                    }
                case "func_decl":
                    if !child.flags.contains("implicit"),
                       let fnInfo = extractMethodInfo(from: child, defaultFile: effectiveFile, fileLines: lines) {
                        topLevelFunctions.append(fnInfo)
                    }
                default:
                    break
                }
            }

            collectMemberwiseInitCalls(in: root, defaultFile: effectiveFile, into: &memberwiseCalls)
        }

        return SwiftASTModule(
            types: types,
            topLevelFunctions: topLevelFunctions,
            memberwiseInitCalls: memberwiseCalls,
            usedASTCompiler: true,
            diagnostics: []
        )
    }

    private func parseSExprTrees(_ text: String) -> [SwiftSExprNode] {
        let chars = Array(text)
        let count = chars.count
        var i = 0
        var roots: [SwiftSExprNode] = []

        while i < count {
            if chars[i] == "(" {
                if let (node, nextIndex) = parseOneNode(chars: chars, start: i) {
                    roots.append(node)
                    i = nextIndex
                } else {
                    i += 1
                }
            } else {
                i += 1
            }
        }
        return roots
    }

    private func parseOneNode(chars: [Character], start: Int) -> (SwiftSExprNode, Int)? {
        let count = chars.count
        guard start < count, chars[start] == "(" else { return nil }
        var i = start + 1

        while i < count && chars[i].isWhitespace { i += 1 }
        let kindStart = i
        while i < count && !chars[i].isWhitespace && chars[i] != "(" && chars[i] != ")" {
            i += 1
        }
        let kind = String(chars[kindStart..<i])
        let node = SwiftSExprNode(kind: kind)

        var headerChars: [Character] = []
        while i < count {
            let c = chars[i]
            if c == ")" {
                i += 1
                break
            }
            if c == "(" {
                if let (child, nextI) = parseOneNode(chars: chars, start: i) {
                    node.children.append(child)
                    i = nextI
                    continue
                }
            }
            if c == "\"" {
                headerChars.append(c)
                i += 1
                while i < count {
                    let sc = chars[i]
                    headerChars.append(sc)
                    if sc == "\\" && i + 1 < count {
                        headerChars.append(chars[i + 1])
                        i += 2
                        continue
                    }
                    if sc == "\"" {
                        i += 1
                        break
                    }
                    i += 1
                }
                continue
            }
            if c == "[" {
                headerChars.append(c)
                i += 1
                while i < count {
                    let bc = chars[i]
                    headerChars.append(bc)
                    i += 1
                    if bc == "]" { break }
                }
                continue
            }
            headerChars.append(c)
            i += 1
        }

        let header = String(headerChars)
        node.headerText = header
        parseHeaderMetadata(header, into: node)
        return (node, i)
    }

    private func parseHeaderMetadata(_ header: String, into node: SwiftSExprNode) {
        let chars = Array(header)
        let count = chars.count
        var i = 0

        while i < count {
            while i < count && chars[i].isWhitespace { i += 1 }
            guard i < count else { break }

            if chars[i] == "\"" {
                let (str, nextI) = readQuoted(chars: chars, start: i)
                node.quotedStrings.append(str)
                i = nextI
                continue
            }

            // Read token up to whitespace
            let tokStart = i
            while i < count && !chars[i].isWhitespace {
                if chars[i] == "\"" {
                    let (_, nextI) = readQuoted(chars: chars, start: i)
                    i = nextI
                } else if chars[i] == "[" {
                    i += 1
                    while i < count && chars[i] != "]" { i += 1 }
                    if i < count { i += 1 }
                } else {
                    i += 1
                }
            }

            let token = String(chars[tokStart..<i])
            if let eqIdx = token.firstIndex(of: "=") {
                let key = String(token[..<eqIdx])
                var val = String(token[token.index(after: eqIdx)...])
                if key == "range" && val.hasPrefix("[") && val.hasSuffix("]") {
                    node.range = parseRange(String(val.dropFirst().dropLast()))
                } else if key == "location" {
                    node.location = parseLocation(val)
                } else {
                    if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                        val = String(val.dropFirst().dropLast())
                    }
                    node.attributes[key] = val
                }
            } else {
                node.flags.insert(token)
            }
        }
    }

    private func readQuoted(chars: [Character], start: Int) -> (String, Int) {
        var i = start + 1
        var result = ""
        while i < chars.count {
            let c = chars[i]
            if c == "\\" && i + 1 < chars.count {
                result.append(chars[i + 1])
                i += 2
                continue
            }
            if c == "\"" {
                i += 1
                break
            }
            result.append(c)
            i += 1
        }
        return (result, i)
    }

    private func parseRange(_ raw: String) -> SwiftSourceRange? {
        // Format: "/path/file.swift:2:35 - line:4:1" or "<invalid loc>"
        let parts = raw.components(separatedBy: " - ")
        guard parts.count == 2 else { return nil }
        guard let startLoc = parseLocation(parts[0]) else { return nil }
        let endParts = parts[1].split(separator: ":")
        guard endParts.count >= 3,
              let endLine = Int(endParts[endParts.count - 2]),
              let endCol = Int(endParts[endParts.count - 1]) else {
            return nil
        }
        return SwiftSourceRange(
            file: startLoc.file,
            startLine: startLoc.line,
            startColumn: startLoc.column,
            endLine: endLine,
            endColumn: endCol
        )
    }

    private func parseLocation(_ raw: String) -> SwiftSourceLocation? {
        // Format: "/path/file.swift:15:25" (path may not have colons on macOS, split from right)
        let parts = raw.split(separator: ":")
        guard parts.count >= 3,
              let col = Int(parts[parts.count - 1]),
              let line = Int(parts[parts.count - 2]) else {
            return nil
        }
        let file = parts.dropLast(2).joined(separator: ":")
        return SwiftSourceLocation(file: normalizeSourceFilePath(file), line: line, column: col)
    }

    private func normalizeSourceFilePath(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        return URL(fileURLWithPath: raw).standardizedFileURL.path
    }

    // MARK: - AST Node Extraction

    private func extractTypeInfo(from node: SwiftSExprNode, defaultFile: String, fileLines: [String]) -> SwiftTypeInfo? {
        guard let name = node.quotedStrings.first, !name.isEmpty else { return nil }
        let sourceFile = node.range?.file.isEmpty == false ? (node.range?.file ?? defaultFile) : defaultFile
        let range = node.range ?? SwiftSourceRange(file: sourceFile, startLine: 1, startColumn: 1, endLine: max(1, fileLines.count), endColumn: 1)

        let symbolKind: SymbolKind
        let isStruct = node.kind == "struct_decl"
        switch node.kind {
        case "enum_decl": symbolKind = .enum
        case "protocol_decl": symbolKind = .protocol
        default: symbolKind = .class
        }

        var isObjC = node.flags.contains("@objc")
        var isObjCMembers = false
        var explicitObjCName: String?

        for child in node.children {
            if child.kind == "objc_attr" {
                isObjC = true
                if let explicit = child.attributes["name"], !explicit.isEmpty {
                    explicitObjCName = explicit
                }
            } else if child.kind == "objc_members_attr" {
                isObjCMembers = true
                isObjC = true
            }
        }

        let inheritsRaw = node.attributes["inherits"] ?? ""
        let inherits = inheritsRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let codableProtocols: Set<String> = ["Codable", "Decodable", "Encodable"]
        let isCodable = inherits.contains(where: { codableProtocols.contains($0) })

        var hasExplicitCodingKeys = false
        var hasExplicitInit = false
        var enumCases: [String] = []
        var existingCodingKeyCases: [String: String] = [:]
        var properties: [SwiftPropertyInfo] = []
        var methods: [SwiftMethodInfo] = []

        for child in node.children {
            switch child.kind {
            case "constructor_decl":
                if !child.flags.contains("implicit") {
                    hasExplicitInit = true
                }

            case "enum_case_decl":
                for elem in child.children where elem.kind == "enum_element_decl" {
                    if let caseName = elem.quotedStrings.first, !caseName.isEmpty {
                        enumCases.append(caseName)
                    }
                }

            case "enum_element_decl":
                if let caseName = child.quotedStrings.first, !caseName.isEmpty {
                    enumCases.append(caseName)
                }

            case "var_decl":
                guard !child.flags.contains("implicit"),
                      let propName = child.quotedStrings.first,
                      !propName.isEmpty else { continue }
                let readImpl = child.attributes["readImpl"] ?? ""
                let isStored = readImpl == "stored" || child.children.contains(where: { $0.kind == "has_storage_attr" })
                let isStatic = child.flags.contains("static") || child.children.contains(where: { $0.kind == "static_attr" })
                let isMutable = !child.flags.contains("let")
                let propObjC = isObjCMembers || child.flags.contains("@objc") || child.children.contains(where: { $0.kind == "objc_attr" })
                let isIB = child.children.contains(where: { $0.kind == "iboutlet_attr" || $0.kind == "ibinspectable_attr" })
                let line = child.range?.startLine ?? range.startLine
                let srcLine = (line - 1 >= 0 && line - 1 < fileLines.count) ? fileLines[line - 1] : ""
                let hasWrapper = child.children.contains(where: { $0.kind == "custom_attr" })
                    || Self.lineHasPropertyWrapper(srcLine)
                let hasInitVal = Self.propertyDeclHasInitialValue(srcLine)
                properties.append(SwiftPropertyInfo(
                    name: propName,
                    typeName: child.attributes["interface_type"],
                    isStored: isStored,
                    isStatic: isStatic,
                    isMutable: isMutable,
                    isObjC: propObjC,
                    isIBOutletOrInspectable: isIB,
                    hasInitialValue: hasInitVal,
                    hasPropertyWrapper: hasWrapper,
                    sourceFile: child.range?.file ?? sourceFile,
                    line: line
                ))

            case "func_decl":
                guard !child.flags.contains("implicit"),
                      let fnInfo = extractMethodInfo(from: child, defaultFile: sourceFile, fileLines: fileLines, parentIsObjCMembers: isObjCMembers) else {
                    continue
                }
                methods.append(fnInfo)

            case "enum_decl":
                if !child.flags.contains("implicit"), child.quotedStrings.first == "CodingKeys" {
                    hasExplicitCodingKeys = true
                    for elem in child.children where elem.kind == "enum_element_decl" {
                        if let caseName = elem.quotedStrings.first {
                            existingCodingKeyCases[caseName] = caseName
                        }
                    }
                    // Refine raw string values from source lines if available
                    if let ckRange = child.range {
                        let parsedCases = parseCodingKeysCases(from: fileLines, startLine: ckRange.startLine, endLine: ckRange.endLine)
                        for (k, v) in parsedCases {
                            existingCodingKeyCases[k] = v
                        }
                    }
                }

            default:
                break
            }
        }

        // Fallback check on source line for @IBOutlet/@IBInspectable/@objcMembers
        if range.startLine - 1 >= 0 && range.startLine - 1 < fileLines.count {
            let declLine = fileLines[range.startLine - 1]
            if declLine.contains("@objcMembers") {
                isObjCMembers = true
                isObjC = true
            }
        }

        return SwiftTypeInfo(
            name: name,
            kind: symbolKind,
            isStruct: isStruct,
            hasExplicitInit: hasExplicitInit,
            enumCases: enumCases,
            isObjC: isObjC,
            isObjCMembers: isObjCMembers,
            explicitObjCName: explicitObjCName,
            inherits: inherits,
            isCodable: isCodable,
            hasExplicitCodingKeys: hasExplicitCodingKeys,
            existingCodingKeyCases: existingCodingKeyCases,
            sourceFile: sourceFile,
            range: range,
            properties: properties,
            methods: methods
        )
    }

    private func extractMethodInfo(
        from node: SwiftSExprNode,
        defaultFile: String,
        fileLines: [String],
        parentIsObjCMembers: Bool = false
    ) -> SwiftMethodInfo? {
        guard let fullName = node.quotedStrings.first, !fullName.isEmpty else { return nil }
        let baseName = fullName.split(separator: "(").first.map(String.init) ?? fullName
        guard !baseName.isEmpty, !baseName.hasPrefix("<"), !baseName.hasPrefix("$") else { return nil }

        var paramLabels: [String] = []
        if let openParen = fullName.firstIndex(of: "("), let closeParen = fullName.lastIndex(of: ")"), openParen < closeParen {
            let inside = String(fullName[fullName.index(after: openParen)..<closeParen])
            if !inside.isEmpty {
                paramLabels = inside.split(separator: ":").map(String.init)
            }
        }

        let isObjC = parentIsObjCMembers || node.flags.contains("@objc") || node.children.contains(where: { $0.kind == "objc_attr" })
        let isIBAction = node.children.contains(where: { $0.kind == "ibaction_attr" })
        let isOverride = node.children.contains(where: { $0.kind == "override_attr" })
        let line = node.range?.startLine ?? 1
        let sourceFile = node.range?.file ?? defaultFile

        var locals: [(name: String, line: Int)] = []
        for child in node.children where child.kind == "brace_stmt" {
            collectLocalVariables(in: child, defaultLine: line, into: &locals)
        }

        return SwiftMethodInfo(
            fullName: fullName,
            baseName: baseName,
            parameterLabels: paramLabels,
            isObjC: isObjC,
            isIBAction: isIBAction,
            isOverride: isOverride,
            sourceFile: sourceFile,
            line: line,
            localVariables: locals
        )
    }

    private func collectLocalVariables(in node: SwiftSExprNode, defaultLine: Int, into locals: inout [(name: String, line: Int)]) {
        if node.kind == "var_decl", !node.flags.contains("implicit"), let name = node.quotedStrings.first, !name.isEmpty, !name.hasPrefix("$") {
            let line = node.range?.startLine ?? defaultLine
            locals.append((name, line))
        }
        for child in node.children {
            collectLocalVariables(in: child, defaultLine: defaultLine, into: &locals)
        }
    }

    private func collectMemberwiseInitCalls(in node: SwiftSExprNode, defaultFile: String, into calls: inout [SwiftMemberwiseInitCallSite]) {
        if node.kind == "call_expr" {
            var initTypeName: String?
            var labels: [String] = []
            for child in node.children {
                if child.kind == "constructor_ref_call_expr" {
                    for sub in child.children where sub.kind == "declref_expr" {
                        if let decl = sub.attributes["decl"],
                           let initRange = decl.range(of: ".init(") {
                            let prefix = String(decl[..<initRange.lowerBound])
                            if let lastDot = prefix.lastIndex(of: ".") {
                                initTypeName = String(prefix[prefix.index(after: lastDot)...])
                            }
                        }
                    }
                } else if child.kind == "argument_list" {
                    if let rawLabels = child.attributes["labels"] {
                        labels = rawLabels.split(separator: ":").map(String.init)
                    }
                    if labels.isEmpty {
                        for arg in child.children where arg.kind == "argument" {
                            if let lbl = arg.attributes["label"], !lbl.isEmpty {
                                labels.append(lbl)
                            }
                        }
                    }
                }
            }
            if let typeName = initTypeName, !labels.isEmpty, let loc = node.location {
                calls.append(SwiftMemberwiseInitCallSite(
                    typeName: typeName,
                    labels: labels,
                    sourceFile: loc.file.isEmpty ? defaultFile : loc.file,
                    line: loc.line,
                    column: loc.column
                ))
            }
        }
        for child in node.children {
            collectMemberwiseInitCalls(in: child, defaultFile: defaultFile, into: &calls)
        }
    }

    private func parseCodingKeysCases(from lines: [String], startLine: Int, endLine: Int) -> [String: String] {
        var result: [String: String] = [:]
        let lo = max(0, startLine - 1)
        let hi = min(lines.count - 1, endLine - 1)
        guard lo <= hi else { return result }

        let pattern = #"case\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*=\s*"([^"]*)")?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }

        for idx in lo...hi {
            let line = lines[idx]
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            for m in matches {
                let caseName = ns.substring(with: m.range(at: 1))
                let rawValue = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : caseName
                result[caseName] = rawValue
            }
        }
        return result
    }

    // MARK: - Pure-Swift Fallback Parser

    private func parsePureSwiftFallback(swiftFiles: [URL]) -> SwiftASTModule {
        var types: [SwiftTypeInfo] = []
        var topLevelFunctions: [SwiftMethodInfo] = []

        for fileURL in swiftFiles {
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let path = fileURL.standardizedFileURL.path
            let lines = content.components(separatedBy: .newlines)

            var braceDepth = 0
            var typeStack: [(depth: Int, name: String, isStruct: Bool, hasExplicitInit: Bool, enumCases: [String], kind: SymbolKind, isObjC: Bool, isObjCMembers: Bool, explicitObjCName: String?, inherits: [String], isCodable: Bool, startLine: Int, properties: [SwiftPropertyInfo], methods: [SwiftMethodInfo], hasCodingKeys: Bool, codingKeyCases: [String: String])] = []
            var inCodingKeysDepth: Int?

            for (idx, line) in lines.enumerated() {
                let lineNum = idx + 1
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("//") { continue }

                // Detect type declarations
                if let typeMatch = matchSwiftTypeDecl(trimmed) {
                    let isObjCMembers = trimmed.contains("@objcMembers")
                    let explicitObjC = extractObjCAttrName(in: trimmed)
                    let isObjC = isObjCMembers || explicitObjC != nil || trimmed.contains("@objc")
                    let isCodable = typeMatch.inherits.contains(where: { ["Codable", "Decodable", "Encodable"].contains($0) })
                    if typeMatch.name == "CodingKeys", !typeStack.isEmpty {
                        typeStack[typeStack.count - 1].hasCodingKeys = true
                        let inlineParsed = parseCodingKeysCases(from: [trimmed], startLine: 1, endLine: 1)
                        for (k, v) in inlineParsed {
                            typeStack[typeStack.count - 1].codingKeyCases[k] = v
                        }
                        inCodingKeysDepth = braceDepth + 1
                    } else {
                        typeStack.append((
                            depth: braceDepth + 1,
                            name: typeMatch.name,
                            isStruct: typeMatch.isStruct,
                            hasExplicitInit: false,
                            enumCases: [],
                            kind: typeMatch.kind,
                            isObjC: isObjC,
                            isObjCMembers: isObjCMembers,
                            explicitObjCName: explicitObjC,
                            inherits: typeMatch.inherits,
                            isCodable: isCodable,
                            startLine: lineNum,
                            properties: [],
                            methods: [],
                            hasCodingKeys: false,
                            codingKeyCases: [:]
                        ))
                    }
                } else if inCodingKeysDepth != nil {
                    let parsed = parseCodingKeysCases(from: [trimmed], startLine: 1, endLine: 1)
                    if !parsed.isEmpty, !typeStack.isEmpty {
                        for (k, v) in parsed {
                            typeStack[typeStack.count - 1].codingKeyCases[k] = v
                        }
                    }
                } else if matchSwiftInitDecl(trimmed) {
                    if !typeStack.isEmpty && braceDepth == typeStack[typeStack.count - 1].depth {
                        typeStack[typeStack.count - 1].hasExplicitInit = true
                    }
                } else if !typeStack.isEmpty,
                          typeStack[typeStack.count - 1].kind == .enum,
                          braceDepth == typeStack[typeStack.count - 1].depth,
                          trimmed.hasPrefix("case ") || trimmed.hasPrefix("indirect case ") {
                    let extracted = extractEnumCases(fromLine: trimmed)
                    if !extracted.isEmpty {
                        typeStack[typeStack.count - 1].enumCases.append(contentsOf: extracted)
                    }
                } else if let funcName = matchSwiftFuncDecl(trimmed) {
                    let isObjC = trimmed.contains("@objc") || (typeStack.last?.isObjCMembers == true)
                    let isIBAction = trimmed.contains("@IBAction")
                    let isOverride = trimmed.contains("override ")
                    let method = SwiftMethodInfo(
                        fullName: "\(funcName)()",
                        baseName: funcName,
                        parameterLabels: [],
                        isObjC: isObjC,
                        isIBAction: isIBAction,
                        isOverride: isOverride,
                        sourceFile: path,
                        line: lineNum,
                        localVariables: []
                    )
                    if !typeStack.isEmpty && braceDepth >= typeStack[typeStack.count - 1].depth {
                        typeStack[typeStack.count - 1].methods.append(method)
                    } else {
                        topLevelFunctions.append(method)
                    }
                } else if let prop = matchSwiftPropertyDecl(trimmed) {
                    if !typeStack.isEmpty && braceDepth == typeStack[typeStack.count - 1].depth {
                        let propObjC = trimmed.contains("@objc") || typeStack[typeStack.count - 1].isObjCMembers
                        let isIB = trimmed.contains("@IBOutlet") || trimmed.contains("@IBInspectable")
                        let nextNonEmptyLine: String = {
                            var k = idx + 1
                            while k < lines.count {
                                let t = lines[k].trimmingCharacters(in: .whitespacesAndNewlines)
                                if !t.isEmpty && !t.hasPrefix("//") { return t }
                                k += 1
                            }
                            return ""
                        }()
                        let isStored = Self.isStoredPropertyDecl(line: trimmed, nextLine: nextNonEmptyLine)
                        let hasInitVal = Self.propertyDeclHasInitialValue(trimmed)
                        let prevLine = idx > 0 ? lines[idx - 1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                        let hasWrapper = Self.lineHasPropertyWrapper(trimmed) || Self.lineHasPropertyWrapper(prevLine)
                        typeStack[typeStack.count - 1].properties.append(SwiftPropertyInfo(
                            name: prop.name,
                            typeName: prop.typeName,
                            isStored: isStored,
                            isStatic: trimmed.contains("static "),
                            isMutable: prop.isVar,
                            isObjC: propObjC,
                            isIBOutletOrInspectable: isIB,
                            hasInitialValue: hasInitVal,
                            hasPropertyWrapper: hasWrapper,
                            sourceFile: path,
                            line: lineNum
                        ))
                    }
                }

                // Update brace depth outside string literals and trailing line comments
                let braceScanLine = Self.stripStringsAndLineComment(from: trimmed)
                for ch in braceScanLine {
                    if ch == "{" { braceDepth += 1 }
                    else if ch == "}" {
                        braceDepth = max(0, braceDepth - 1)
                        if let ckDepth = inCodingKeysDepth, braceDepth < ckDepth {
                            inCodingKeysDepth = nil
                        }
                        while let last = typeStack.last, braceDepth < last.depth {
                            let finished = typeStack.removeLast()
                            types.append(SwiftTypeInfo(
                                name: finished.name,
                                kind: finished.kind,
                                isStruct: finished.isStruct,
                                hasExplicitInit: finished.hasExplicitInit,
                                enumCases: finished.enumCases,
                                isObjC: finished.isObjC,
                                isObjCMembers: finished.isObjCMembers,
                                explicitObjCName: finished.explicitObjCName,
                                inherits: finished.inherits,
                                isCodable: finished.isCodable,
                                hasExplicitCodingKeys: finished.hasCodingKeys,
                                existingCodingKeyCases: finished.codingKeyCases,
                                sourceFile: path,
                                range: SwiftSourceRange(file: path, startLine: finished.startLine, startColumn: 1, endLine: lineNum, endColumn: 1),
                                properties: finished.properties,
                                methods: finished.methods
                            ))
                        }
                    }
                }
            }
        }

        return SwiftASTModule(
            types: types,
            topLevelFunctions: topLevelFunctions,
            memberwiseInitCalls: [],
            usedASTCompiler: false,
            diagnostics: []
        )
    }

    private func extractObjCAttrName(in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"@objc\(([A-Za-z_][A-Za-z0-9_]*)\)"#) else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private func matchSwiftTypeDecl(_ line: String) -> (name: String, isStruct: Bool, kind: SymbolKind, inherits: [String])? {
        let pattern = #"(?:^|\s)(class|struct|enum|protocol|actor)\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*:\s*([^{]+))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let kw = ns.substring(with: m.range(at: 1))
        let name = ns.substring(with: m.range(at: 2))
        var inherits: [String] = []
        if m.range(at: 3).location != NSNotFound {
            let raw = ns.substring(with: m.range(at: 3))
            inherits = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        let kind: SymbolKind = kw == "enum" ? .enum : (kw == "protocol" ? .protocol : .class)
        return (name, kw == "struct", kind, inherits)
    }

    private func matchSwiftFuncDecl(_ line: String) -> String? {
        let pattern = #"(?:^|\s)func\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>]+>)?\s*\("#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private func matchSwiftPropertyDecl(_ line: String) -> (name: String, typeName: String?, isVar: Bool)? {
        let pattern = #"^(?:.*?\s)?(let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*([^=]+))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let kw = ns.substring(with: m.range(at: 1))
        let name = ns.substring(with: m.range(at: 2))
        let typeName = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return (name, typeName, kw == "var")
    }

    private func matchSwiftInitDecl(_ line: String) -> Bool {
        let pattern = #"(?:^|\s)(?:convenience\s+|required\s+|override\s+|public\s+|internal\s+|private\s+|fileprivate\s+|open\s+)*init[?!]?\s*(?:<[^>]+>)?\s*\("#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = line as NSString
        return regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private func extractEnumCases(fromLine line: String) -> [String] {
        let stripped = line.replacingOccurrences(of: #"^indirect\s+"#, with: "", options: .regularExpression)
        guard stripped.hasPrefix("case ") else { return [] }
        let body = String(stripped.dropFirst(5))
        var names: [String] = []
        var depth = 0
        var inString = false
        var current = ""
        for ch in body {
            if ch == "\"" { inString.toggle() }
            if !inString {
                if ch == "(" { depth += 1 }
                else if ch == ")" { depth = max(0, depth - 1) }
                else if ch == "," && depth == 0 {
                    if let name = parseLeadingIdentifier(current) { names.append(name) }
                    current = ""
                    continue
                }
            }
            current.append(ch)
        }
        if let name = parseLeadingIdentifier(current) { names.append(name) }
        return names
    }

    private func parseLeadingIdentifier(_ segment: String) -> String? {
        let t = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, first.isLetter || first == "_" else { return nil }
        let id = String(t.prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" }))
        return id.isEmpty ? nil : id
    }

    private static let propertyWrapperAttrs: [String] = [
        "@State", "@StateObject", "@ObservedObject", "@Binding", "@Published",
        "@AppStorage", "@SceneStorage", "@FocusState", "@GestureState",
        "@Environment", "@EnvironmentObject"
    ]

    private static func lineHasPropertyWrapper(_ line: String) -> Bool {
        for attr in propertyWrapperAttrs {
            if line.contains(attr) {
                return true
            }
        }
        return false
    }

    private static func stripStringsAndLineComment(from line: String) -> String {
        var out = ""
        let chars = Array(line)
        var i = 0
        var inString = false
        while i < chars.count {
            if !inString && chars[i] == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                break
            }
            if chars[i] == "\"" {
                inString.toggle()
                i += 1
                continue
            }
            if !inString {
                out.append(chars[i])
            } else if chars[i] == "\\" && i + 1 < chars.count {
                i += 1
            }
            i += 1
        }
        return out
    }

    private static func propertyDeclHasInitialValue(_ line: String) -> Bool {
        let cleaned = stripStringsAndLineComment(from: line)
        let beforeBrace = cleaned.split(separator: "{", maxSplits: 1).first.map(String.init) ?? cleaned
        // Ignore `==`, `!=`, `<=`, `>=` and `private(set)`
        let chars = Array(beforeBrace)
        for i in 0..<chars.count {
            if chars[i] == "=" {
                let prev = i > 0 ? chars[i - 1] : " "
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                if prev != "=" && prev != "!" && prev != "<" && prev != ">" && next != "=" {
                    return true
                }
            }
        }
        return false
    }

    private static func isStoredPropertyDecl(line: String, nextLine: String) -> Bool {
        let cleaned = stripStringsAndLineComment(from: line)
        guard let braceIdx = cleaned.firstIndex(of: "{") else {
            return true
        }
        // If `=` appears before `{`, it is a stored property initialized with a closure/expression (e.g. `var x = { ... }()`).
        let beforeBrace = String(cleaned[..<braceIdx])
        if propertyDeclHasInitialValue(beforeBrace) {
            return true
        }
        // No `=` before `{`: it is stored ONLY if the brace opens property observers (`willSet` / `didSet`).
        let afterBrace = String(cleaned[cleaned.index(after: braceIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let probe = afterBrace.isEmpty ? nextLine : afterBrace
        if probe.hasPrefix("willSet") || probe.hasPrefix("didSet") {
            return true
        }
        return false
    }
}
