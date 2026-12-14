import Foundation
import WorkbenchModels

public struct ClangSymbolRecord: Sendable, Equatable {
    public let name: String
    public let language: SymbolLanguage
    public let kind: SymbolKind
    public let sourceFile: String
    public let line: Int
    public let ownerType: String?
    public let adoptedProtocols: [String]
    public let riskFlags: [SymbolRiskFlag]
    public let isImplicit: Bool
}

public struct ClangASTResult: Sendable, Equatable {
    public let records: [ClangSymbolRecord]
    public let macroNames: [(name: String, file: String, line: Int)]
    public let dynamicReflectionHits: [(symbol: String, file: String, line: Int)]
    public let usedClangAST: Bool

    public static func == (lhs: ClangASTResult, rhs: ClangASTResult) -> Bool {
        lhs.records == rhs.records && lhs.usedClangAST == rhs.usedClangAST
    }
}

public struct ClangASTParser: Sendable {
    public init() {}

    public func parseFiles(
        _ files: [URL],
        context: PbxprojCompileContext
    ) -> ClangASTResult {
        var allRecords: [ClangSymbolRecord] = []
        var allMacros: [(name: String, file: String, line: Int)] = []
        var allReflection: [(symbol: String, file: String, line: Int)] = []
        var usedClang = false

        let sdkPath = LanguageEngineUtilities.resolveIPhoneOSSDKPath()
        let projectRootPath = context.projectRoot.standardizedFileURL.path

        for fileURL in files {
            let ext = fileURL.pathExtension.lowercased()
            let langFlag: String
            let defaultSymbolLang: SymbolLanguage
            var needsObjCARC = false

            switch ext {
            case "m":
                langFlag = "objective-c"
                defaultSymbolLang = .objc
                needsObjCARC = true
            case "mm":
                langFlag = "objective-c++"
                defaultSymbolLang = .objc
                needsObjCARC = true
            case "h":
                langFlag = "objective-c"
                defaultSymbolLang = .objc
                needsObjCARC = true
            case "c":
                langFlag = "c"
                defaultSymbolLang = .cCpp
            case "cpp", "cc", "cxx":
                langFlag = "c++"
                defaultSymbolLang = .cCpp
            case "hpp":
                langFlag = "c++"
                defaultSymbolLang = .cCpp
            default:
                continue
            }

            let sourceText = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            let fileMacros = extractMacros(from: sourceText, filePath: fileURL.standardizedFileURL.path)
            allMacros.append(contentsOf: fileMacros)
            let fileReflection = extractDynamicReflectionHints(from: sourceText, filePath: fileURL.standardizedFileURL.path)
            allReflection.append(contentsOf: fileReflection)

            var parsedFromClang = false
            if let sdkPath {
                var args: [String] = [
                    "clang",
                    "-Xclang", "-ast-dump=json",
                    "-fsyntax-only",
                    "-arch", "arm64",
                    "-isysroot", sdkPath,
                    "-miphoneos-version-min=\(context.deploymentTarget)",
                    "-fmodules",
                    "-x", langFlag
                ]
                if needsObjCARC {
                    args.append("-fobjc-arc")
                }
                if let pch = context.prefixHeader, pch.standardizedFileURL.path != fileURL.standardizedFileURL.path {
                    args.append(contentsOf: ["-include", pch.path])
                }
                for inc in context.headerSearchPaths {
                    args.append(contentsOf: ["-I", inc])
                }
                for fw in context.frameworkSearchPaths {
                    args.append(contentsOf: ["-F", fw])
                }
                args.append(contentsOf: context.clangCompilerFlags)
                args.append(fileURL.path)

                if let output = try? LanguageEngineUtilities.runProcess(
                    executablePath: "/usr/bin/xcrun",
                    arguments: args,
                    currentDirectory: context.projectRoot
                ), let jsonData = output.stdout.data(using: .utf8), !jsonData.isEmpty,
                   let rootObj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                   let inner = rootObj["inner"] as? [[String: Any]] {
                    let parsed = extractRecordsFromClangJSON(
                        inner: inner,
                        targetFile: fileURL.standardizedFileURL.path,
                        projectRootPath: projectRootPath,
                        defaultLanguage: defaultSymbolLang,
                        sourceText: sourceText
                    )
                    if !parsed.isEmpty || output.exitCode == 0 {
                        allRecords.append(contentsOf: parsed)
                        parsedFromClang = true
                        usedClang = true
                    }
                }
            }

            if !parsedFromClang {
                allRecords.append(contentsOf: parsePureCFallback(
                    source: sourceText,
                    filePath: fileURL.standardizedFileURL.path,
                    defaultLanguage: defaultSymbolLang
                ))
            }
        }

        return ClangASTResult(
            records: allRecords,
            macroNames: allMacros,
            dynamicReflectionHits: allReflection,
            usedClangAST: usedClang
        )
    }

    // MARK: - Clang JSON AST Walker

    private func extractRecordsFromClangJSON(
        inner: [[String: Any]],
        targetFile: String,
        projectRootPath: String,
        defaultLanguage: SymbolLanguage,
        sourceText: String
    ) -> [ClangSymbolRecord] {
        var records: [ClangSymbolRecord] = []
        var inheritedFile = ""
        let lines = sourceText.components(separatedBy: .newlines)

        for node in inner {
            let locFile = resolveNodeFile(node: node, fallback: inheritedFile)
            if !locFile.isEmpty {
                inheritedFile = locFile
            }
            let effectiveFile = locFile.isEmpty ? inheritedFile : locFile
            let normalizedFile = URL(fileURLWithPath: effectiveFile).standardizedFileURL.path

            // Only collect declarations belonging to project workspace files (not Apple SDK headers)
            guard !normalizedFile.isEmpty,
                  normalizedFile == targetFile || normalizedFile.hasPrefix(projectRootPath) else {
                continue
            }
            if node["isImplicit"] as? Bool == true { continue }

            let kind = node["kind"] as? String ?? ""
            let line = extractLineNumber(node: node) ?? 1

            switch kind {
            case "ObjCInterfaceDecl", "ObjCImplementationDecl":
                if let name = node["name"] as? String, !name.isEmpty {
                    let protocols = extractAdoptedProtocols(node: node)
                    var flags: [SymbolRiskFlag] = []
                    if isNameUsedInKVCOrReflection(name, sourceText: sourceText) {
                        flags.append(.kvcOrReflection)
                    }
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .objc,
                        kind: .class,
                        sourceFile: normalizedFile,
                        line: line,
                        ownerType: nil,
                        adoptedProtocols: protocols,
                        riskFlags: flags,
                        isImplicit: false
                    ))

                    if let children = node["inner"] as? [[String: Any]] {
                        extractObjCMembers(
                            children: children,
                            ownerType: name,
                            adoptedProtocols: protocols,
                            sourceFile: normalizedFile,
                            lines: lines,
                            sourceText: sourceText,
                            into: &records
                        )
                    }
                }

            case "ObjCProtocolDecl":
                if let name = node["name"] as? String, !name.isEmpty {
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .objc,
                        kind: .protocol,
                        sourceFile: normalizedFile,
                        line: line,
                        ownerType: nil,
                        adoptedProtocols: [],
                        riskFlags: [],
                        isImplicit: false
                    ))
                    if let children = node["inner"] as? [[String: Any]] {
                        extractObjCMembers(
                            children: children,
                            ownerType: name,
                            adoptedProtocols: [],
                            sourceFile: normalizedFile,
                            lines: lines,
                            sourceText: sourceText,
                            into: &records
                        )
                    }
                }

            case "ObjCCategoryDecl", "ObjCCategoryImplDecl":
                let className = (node["interface"] as? [String: Any])?["name"] as? String ?? (node["name"] as? String)
                if let children = node["inner"] as? [[String: Any]] {
                    extractObjCMembers(
                        children: children,
                        ownerType: className,
                        adoptedProtocols: extractAdoptedProtocols(node: node),
                        sourceFile: normalizedFile,
                        lines: lines,
                        sourceText: sourceText,
                        into: &records
                    )
                }

            case "FunctionDecl":
                if let name = node["name"] as? String, !name.isEmpty, name != "main",
                   !SystemSymbolFilter.reactNativeBridgeMacros.contains(name) {
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: defaultLanguage == .objc ? .cCpp : defaultLanguage,
                        kind: .method,
                        sourceFile: normalizedFile,
                        line: line,
                        ownerType: nil,
                        adoptedProtocols: [],
                        riskFlags: [],
                        isImplicit: false
                    ))
                    if let children = node["inner"] as? [[String: Any]] {
                        extractLocalVars(
                            in: children,
                            language: defaultLanguage == .objc ? .cCpp : defaultLanguage,
                            sourceFile: normalizedFile,
                            defaultLine: line,
                            into: &records
                        )
                    }
                }

            case "RecordDecl", "CXXRecordDecl":
                if let name = node["name"] as? String, !name.isEmpty {
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .cCpp,
                        kind: .class,
                        sourceFile: normalizedFile,
                        line: line,
                        ownerType: nil,
                        adoptedProtocols: [],
                        riskFlags: [],
                        isImplicit: false
                    ))
                }

            case "EnumDecl":
                if let name = node["name"] as? String, !name.isEmpty {
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .cCpp,
                        kind: .enum,
                        sourceFile: normalizedFile,
                        line: line,
                        ownerType: nil,
                        adoptedProtocols: [],
                        riskFlags: [],
                        isImplicit: false
                    ))
                }

            case "VarDecl":
                if let name = node["name"] as? String, !name.isEmpty {
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .cCpp,
                        kind: .property,
                        sourceFile: normalizedFile,
                        line: line,
                        ownerType: nil,
                        adoptedProtocols: [],
                        riskFlags: [],
                        isImplicit: false
                    ))
                }

            default:
                break
            }
        }

        return records
    }

    private func extractObjCMembers(
        children: [[String: Any]],
        ownerType: String?,
        adoptedProtocols: [String],
        sourceFile: String,
        lines: [String],
        sourceText: String,
        into records: inout [ClangSymbolRecord]
    ) {
        for child in children {
            if child["isImplicit"] as? Bool == true { continue }
            let kind = child["kind"] as? String ?? ""
            let line = extractLineNumber(node: child) ?? 1
            let lineText = (line - 1 >= 0 && line - 1 < lines.count) ? lines[line - 1] : ""

            switch kind {
            case "ObjCPropertyDecl":
                if let name = child["name"] as? String, !name.isEmpty {
                    var flags: [SymbolRiskFlag] = []
                    if lineText.contains("IBOutlet") || lineText.contains("IBInspectable") {
                        flags.append(.ibOutletOrAction)
                    }
                    if isNameUsedInKVCOrReflection(name, sourceText: sourceText) {
                        flags.append(.kvcOrReflection)
                    }
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .objc,
                        kind: .property,
                        sourceFile: sourceFile,
                        line: line,
                        ownerType: ownerType,
                        adoptedProtocols: adoptedProtocols,
                        riskFlags: flags,
                        isImplicit: false
                    ))
                }

            case "ObjCIvarDecl":
                if let name = child["name"] as? String, !name.isEmpty {
                    records.append(ClangSymbolRecord(
                        name: name,
                        language: .objc,
                        kind: .property,
                        sourceFile: sourceFile,
                        line: line,
                        ownerType: ownerType,
                        adoptedProtocols: adoptedProtocols,
                        riskFlags: [],
                        isImplicit: false
                    ))
                }

            case "ObjCMethodDecl":
                if let selector = child["name"] as? String, !selector.isEmpty {
                    let isInstance = child["instance"] as? Bool ?? true
                    var flags: [SymbolRiskFlag] = []
                    if !isInstance && (selector == "load" || selector == "initialize") {
                        flags.append(.plusLoadMethod)
                    }
                    if lineText.contains("IBAction") {
                        flags.append(.ibOutletOrAction)
                    }
                    if isNameUsedInKVCOrReflection(selector, sourceText: sourceText) {
                        flags.append(.kvcOrReflection)
                    }
                    records.append(ClangSymbolRecord(
                        name: selector,
                        language: .objc,
                        kind: .method,
                        sourceFile: sourceFile,
                        line: line,
                        ownerType: ownerType,
                        adoptedProtocols: adoptedProtocols,
                        riskFlags: flags,
                        isImplicit: false
                    ))

                    if let sub = child["inner"] as? [[String: Any]] {
                        extractLocalVars(
                            in: sub,
                            language: .objc,
                            sourceFile: sourceFile,
                            defaultLine: line,
                            into: &records
                        )
                    }
                }

            default:
                break
            }
        }
    }

    private func extractLocalVars(
        in children: [[String: Any]],
        language: SymbolLanguage,
        sourceFile: String,
        defaultLine: Int,
        into records: inout [ClangSymbolRecord]
    ) {
        for child in children {
            let kind = child["kind"] as? String ?? ""
            if kind == "VarDecl", child["isImplicit"] as? Bool != true, let name = child["name"] as? String, !name.isEmpty {
                let line = extractLineNumber(node: child) ?? defaultLine
                records.append(ClangSymbolRecord(
                    name: name,
                    language: language,
                    kind: .localVar,
                    sourceFile: sourceFile,
                    line: line,
                    ownerType: nil,
                    adoptedProtocols: [],
                    riskFlags: [],
                    isImplicit: false
                ))
            }
            if let sub = child["inner"] as? [[String: Any]] {
                extractLocalVars(in: sub, language: language, sourceFile: sourceFile, defaultLine: defaultLine, into: &records)
            }
        }
    }

    private func resolveNodeFile(node: [String: Any], fallback: String) -> String {
        if let loc = node["loc"] as? [String: Any] {
            if let file = loc["file"] as? String, !file.isEmpty {
                return file
            }
            if let exp = loc["expansionLoc"] as? [String: Any], let file = exp["file"] as? String, !file.isEmpty {
                return file
            }
        }
        if let range = node["range"] as? [String: Any],
           let begin = range["begin"] as? [String: Any],
           let file = begin["file"] as? String, !file.isEmpty {
            return file
        }
        return fallback
    }

    private func extractLineNumber(node: [String: Any]) -> Int? {
        if let loc = node["loc"] as? [String: Any] {
            if let line = loc["line"] as? Int { return line }
            if let exp = loc["expansionLoc"] as? [String: Any], let line = exp["line"] as? Int {
                return line
            }
        }
        if let range = node["range"] as? [String: Any],
           let begin = range["begin"] as? [String: Any],
           let line = begin["line"] as? Int {
            return line
        }
        return nil
    }

    private func extractAdoptedProtocols(node: [String: Any]) -> [String] {
        guard let protos = node["protocols"] as? [[String: Any]] else { return [] }
        return protos.compactMap { $0["name"] as? String }
    }

    // MARK: - Macros & Reflection Scanning

    private func extractMacros(from source: String, filePath: String) -> [(name: String, file: String, line: Int)] {
        var macros: [(String, String, Int)] = []
        guard let regex = try? NSRegularExpression(pattern: #"^\s*#\s*define\s+([A-Za-z_][A-Za-z0-9_]*)"#) else {
            return macros
        }
        for (idx, line) in source.components(separatedBy: .newlines).enumerated() {
            let ns = line as NSString
            if let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                macros.append((ns.substring(with: m.range(at: 1)), filePath, idx + 1))
            }
        }
        return macros
    }

    private func extractDynamicReflectionHints(from source: String, filePath: String) -> [(symbol: String, file: String, line: Int)] {
        let patterns = [
            "NSClassFromString", "NSSelectorFromString", "performSelector:", "valueForKey:", "setValue:"
        ]
        var hits: [(String, String, Int)] = []
        for (idx, line) in source.components(separatedBy: .newlines).enumerated() {
            for p in patterns where line.contains(p) {
                hits.append((p, filePath, idx + 1))
            }
        }
        return hits
    }

    private func isNameUsedInKVCOrReflection(_ name: String, sourceText: String) -> Bool {
        let clean = name.replacingOccurrences(of: ":", with: "")
        return sourceText.contains("@\"\(name)\"")
            || sourceText.contains("@\"\(clean)\"")
            || sourceText.contains("@selector(\(name))")
    }

    // MARK: - Pure-C/ObjC Fallback

    private func parsePureCFallback(
        source: String,
        filePath: String,
        defaultLanguage: SymbolLanguage
    ) -> [ClangSymbolRecord] {
        var records: [ClangSymbolRecord] = []
        let lines = source.components(separatedBy: .newlines)
        var currentClass: String?

        let ifaceRegex = try? NSRegularExpression(pattern: #"@(?:interface|implementation|protocol)\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        let propRegex = try? NSRegularExpression(pattern: #"@property\s*(?:\([^)]*\))?\s*[^;]*?\b([A-Za-z_][A-Za-z0-9_]*)\s*;"#)
        let funcRegex = try? NSRegularExpression(pattern: #"^[A-Za-z_][A-Za-z0-9_\s\*]+\s+([A-Za-z_][A-Za-z0-9_]*)\s*\([^;]*\)\s*\{"#)

        for (idx, line) in lines.enumerated() {
            let lineNum = idx + 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let ns = trimmed as NSString

            if let ifaceRegex, let m = ifaceRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                let name = ns.substring(with: m.range(at: 1))
                currentClass = name
                let kind: SymbolKind = trimmed.hasPrefix("@protocol") ? .protocol : .class
                records.append(ClangSymbolRecord(
                    name: name,
                    language: .objc,
                    kind: kind,
                    sourceFile: filePath,
                    line: lineNum,
                    ownerType: nil,
                    adoptedProtocols: [],
                    riskFlags: [],
                    isImplicit: false
                ))
            } else if trimmed.hasPrefix("@end") {
                currentClass = nil
            } else if let propRegex, let m = propRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                let propName = ns.substring(with: m.range(at: 1))
                records.append(ClangSymbolRecord(
                    name: propName,
                    language: .objc,
                    kind: .property,
                    sourceFile: filePath,
                    line: lineNum,
                    ownerType: currentClass,
                    adoptedProtocols: [],
                    riskFlags: trimmed.contains("IBOutlet") ? [.ibOutletOrAction] : [],
                    isImplicit: false
                ))
            } else if trimmed.hasPrefix("-") || trimmed.hasPrefix("+") {
                if let sel = extractObjCSelectorFromSignature(trimmed) {
                    var flags: [SymbolRiskFlag] = []
                    if trimmed.hasPrefix("+") && (sel == "load" || sel == "initialize") {
                        flags.append(.plusLoadMethod)
                    }
                    if trimmed.contains("IBAction") {
                        flags.append(.ibOutletOrAction)
                    }
                    records.append(ClangSymbolRecord(
                        name: sel,
                        language: .objc,
                        kind: .method,
                        sourceFile: filePath,
                        line: lineNum,
                        ownerType: currentClass,
                        adoptedProtocols: [],
                        riskFlags: flags,
                        isImplicit: false
                    ))
                }
            } else if let funcRegex, let m = funcRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                let fnName = ns.substring(with: m.range(at: 1))
                if fnName != "main" && fnName != "if" && fnName != "for" && fnName != "while" && fnName != "switch"
                    && !SystemSymbolFilter.reactNativeBridgeMacros.contains(fnName) {
                    records.append(ClangSymbolRecord(
                        name: fnName,
                        language: defaultLanguage == .objc ? .cCpp : defaultLanguage,
                        kind: .method,
                        sourceFile: filePath,
                        line: lineNum,
                        ownerType: nil,
                        adoptedProtocols: [],
                        riskFlags: [],
                        isImplicit: false
                    ))
                }
            }
        }
        return records
    }

    private func extractObjCSelectorFromSignature(_ line: String) -> String? {
        // Strip leading +/- and return type `(...)`
        var s = line.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("-") || s.hasPrefix("+") else { return nil }
        s.removeFirst()
        s = s.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("("), let closeParen = s.firstIndex(of: ")") {
            s = String(s[s.index(after: closeParen)...]).trimmingCharacters(in: .whitespaces)
        }
        if let endSemi = s.firstIndex(of: ";") { s = String(s[..<endSemi]) }
        if let endBrace = s.firstIndex(of: "{") { s = String(s[..<endBrace]) }
        if !s.contains(":") {
            return s.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
        }
        guard let regex = try? NSRegularExpression(pattern: #"([A-Za-z_][A-Za-z0-9_]*)\s*:"#) else { return nil }
        let ns = s as NSString
        let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
        let parts = matches.map { ns.substring(with: $0.range(at: 1)) + ":" }
        return parts.isEmpty ? nil : parts.joined()
    }
}
