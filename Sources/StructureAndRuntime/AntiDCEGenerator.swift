import Foundation
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels

public struct AntiDCEGenerationResult: Codable, Sendable, Equatable, Hashable {
    public var generatedFiles: [String]
    public var modifiedFiles: [String]
    public var generatedClasses: [String]
    public var injectedCallCount: Int
    public var warnings: [String]

    public init(
        generatedFiles: [String] = [],
        modifiedFiles: [String] = [],
        generatedClasses: [String] = [],
        injectedCallCount: Int = 0,
        warnings: [String] = []
    ) {
        self.generatedFiles = generatedFiles
        self.modifiedFiles = modifiedFiles
        self.generatedClasses = generatedClasses
        self.injectedCallCount = injectedCallCount
        self.warnings = warnings
    }
}

public struct AntiDCEGenerator: Sendable {
    public init() {}

    public func generateAndInject(
        in projectRoot: URL,
        classCount: Int,
        seed: String,
        vocabularyPackName: String = VocabularyEngine.builtinPackName,
        clangEnableObjCWeak: Bool? = nil,
        excludedRules: [WhitelistRule] = []
    ) throws -> AntiDCEGenerationResult {
        guard classCount > 0 else {
            return AntiDCEGenerationResult()
        }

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
        var prng = SeededPRNG(seed: "\(seed)::anti-dce")
        let vocab = VocabularyEngine()
        var usedNames = Set<String>(["OrchardLedger", "OrchardCatalog", "OrchardDelegate", "OrchardCrate", "OrchardBin"])

        let allFiles = StructureUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["swift", "m", "mm"]
        )
        let swiftFiles = allFiles.filter {
            $0.pathExtension.lowercased() == "swift"
                && !StructureUtilities.isSwiftPackageManifest($0)
                && !StructureUtilities.isTestOrPreviewRelativePath(StructureUtilities.relativePath(of: $0, from: projectRoot))
                && StructureUtilities.localSwiftPMTargetDir(for: $0, under: projectRoot) == nil
        }
        let objcFiles = allFiles.filter {
            let ext = $0.pathExtension.lowercased()
            return (ext == "m" || ext == "mm")
                && !StructureUtilities.isTestOrPreviewRelativePath(StructureUtilities.relativePath(of: $0, from: projectRoot))
        }

        var generatedFiles: [String] = []
        var modifiedFiles: [String] = []
        var generatedClasses: [String] = []
        var injectedCalls = 0

        var objcCallExpressions: [(header: String, call: String)] = []
        var swiftCallExpressions: [String] = []

        // Split requested classCount across Swift and ObjC targets present in workspace
        let wantsObjC = !objcFiles.isEmpty || swiftFiles.isEmpty
        let wantsSwift = !swiftFiles.isEmpty

        for idx in 0..<classCount {
            let emitObjC = wantsObjC && (!wantsSwift || idx % 2 == 0)
            if emitObjC {
                let clsName = try vocab.generateIdentifier(
                    for: "BusinessService\(idx)",
                    kind: .class,
                    language: .objc,
                    strategy: .naturalVocabulary,
                    packName: vocabularyPackName,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )
                let propName = try vocab.generateIdentifier(
                    for: "metricTag\(idx)",
                    kind: .property,
                    language: .objc,
                    strategy: .naturalVocabulary,
                    packName: vocabularyPackName,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )
                let methodName = try vocab.generateIdentifier(
                    for: "evaluateBatch\(idx)",
                    kind: .method,
                    language: .objc,
                    strategy: .naturalVocabulary,
                    packName: vocabularyPackName,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )

                let headerName = "\(clsName).h"
                let implName = "\(clsName).m"

                let headerSource = """
                #import <Foundation/Foundation.h>

                NS_ASSUME_NONNULL_BEGIN
                @interface \(clsName) : NSObject
                @property (nonatomic, copy) NSString *\(propName);
                @property (nonatomic, assign) NSUInteger batchRevision;
                - (NSUInteger)\(methodName);
                @end
                NS_ASSUME_NONNULL_END
                """

                let weakComment = effectiveObjCWeak
                    ? ""
                    : "// CLANG_ENABLE_OBJC_WEAK=NO: strong/copy storage only, zero weak qualifiers.\n"

                let implSource = """
                #import "\(headerName)"
                #include <stdlib.h>

                \(weakComment)@implementation \(clsName)
                - (instancetype)init {
                    self = [super init];
                    if (self) {
                        _\(propName) = @"\(clsName)";
                        _batchRevision = \(prng.nextInt(upperBound: 8999) + 1000);
                    }
                    return self;
                }

                - (NSUInteger)\(methodName) {
                    volatile NSUInteger acc = self.batchRevision ^ (NSUInteger)arc4random_uniform(17);
                    acc = (acc * 131U) + (NSUInteger)self.\(propName).length;
                    return acc;
                }
                @end
                """

                try headerSource.write(to: projectRoot.appendingPathComponent(headerName), atomically: true, encoding: .utf8)
                try implSource.write(to: projectRoot.appendingPathComponent(implName), atomically: true, encoding: .utf8)
                generatedFiles.append(headerName)
                generatedFiles.append(implName)
                generatedClasses.append(clsName)
                objcCallExpressions.append((
                    header: headerName,
                    call: "if (arc4random_uniform(0x7fffffffU) == 0x7ffffffeU) { \(clsName) *__obfSvc = [[\(clsName) alloc] init]; (void)[__obfSvc \(methodName)]; }"
                ))
            } else {
                let clsName = try vocab.generateIdentifier(
                    for: "CatalogService\(idx)",
                    kind: .class,
                    language: .swift,
                    strategy: .naturalVocabulary,
                    packName: vocabularyPackName,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )
                let propName = try vocab.generateIdentifier(
                    for: "cacheBucket\(idx)",
                    kind: .property,
                    language: .swift,
                    strategy: .naturalVocabulary,
                    packName: vocabularyPackName,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )
                let methodName = try vocab.generateIdentifier(
                    for: "computeDigest\(idx)",
                    kind: .method,
                    language: .swift,
                    strategy: .naturalVocabulary,
                    packName: vocabularyPackName,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )

                let fileName = "\(clsName).swift"
                let swiftSource = """
                import Foundation

                final class \(clsName) {
                    var \(propName): String = "\(clsName)"
                    var revision: Int = \(prng.nextInt(upperBound: 8999) + 1000)

                    @inline(never)
                    func \(methodName)(seed: Int) -> Int {
                        let mixed = (revision &* 33) ^ (seed &+ \(propName).utf8.count)
                        return mixed & 0x7FFF_FFFF
                    }
                }
                """
                try swiftSource.write(to: projectRoot.appendingPathComponent(fileName), atomically: true, encoding: .utf8)
                generatedFiles.append(fileName)
                generatedClasses.append(clsName)
                swiftCallExpressions.append(
                    "if CommandLine.argc < 0 { _ = \(clsName)().\(methodName)(seed: Int(CommandLine.argc)) }"
                )
            }
        }

        // Inject low-frequency runtime-opaque calls into existing ObjC methods
        if !objcCallExpressions.isEmpty {
            for fileURL in objcFiles {
                let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
                if whitelist.isPathWhitelisted(relPath) { continue }
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
                let injected = injectObjCCalls(objcCallExpressions, into: content)
                if injected.injectedCount > 0 && injected.code != content {
                    try injected.code.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                    injectedCalls += injected.injectedCount
                }
            }
        }

        // Inject low-frequency runtime-opaque calls into existing Swift methods
        if !swiftCallExpressions.isEmpty {
            for fileURL in swiftFiles {
                let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
                if whitelist.isPathWhitelisted(relPath) { continue }
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
                let injected = injectSwiftCalls(swiftCallExpressions, into: content)
                if injected.injectedCount > 0 && injected.code != content {
                    try injected.code.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                    injectedCalls += injected.injectedCount
                }
            }
        }

        return AntiDCEGenerationResult(
            generatedFiles: generatedFiles,
            modifiedFiles: modifiedFiles,
            generatedClasses: generatedClasses,
            injectedCallCount: injectedCalls
        )
    }

    // MARK: - Call Injection Helpers

    private func injectObjCCalls(
        _ calls: [(header: String, call: String)],
        into source: String
    ) -> (code: String, injectedCount: Int) {
        let chars = Array(source)
        var i = 0
        var inImpl = false
        var injectOffset: Int?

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
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                let kw = String(chars[i..<j])
                if kw == "@implementation" { inImpl = true }
                else if kw == "@end" { inImpl = false }
                i = j
                continue
            }
            if inImpl && (chars[i] == "-" || chars[i] == "+") {
                var j = i + 1
                while j < chars.count && chars[j] != "{" && chars[j] != ";" {
                    if chars[j] == "\"" {
                        j = StructureUtilities.skipQuotedString(in: chars, startIndex: j)
                        continue
                    }
                    j += 1
                }
                if j < chars.count && chars[j] == "{" {
                    injectOffset = j + 1
                    break
                }
            }
            i += 1
        }

        guard let offset = injectOffset else {
            return (source, 0)
        }

        var updatedChars = chars
        let callBlock = "\n    " + calls.map(\.call).joined(separator: "\n    ")
        updatedChars.insert(contentsOf: Array(callBlock), at: offset)
        var updated = String(updatedChars)

        // Add #import lines for generated headers
        let imports = calls.map { "#import \"\($0.header)\"" }
        updated = insertHeaderImports(imports, into: updated)
        return (updated, calls.count)
    }

    private func injectSwiftCalls(
        _ calls: [String],
        into source: String
    ) -> (code: String, injectedCount: Int) {
        let chars = Array(source)
        let protocolRanges = StructureUtilities.swiftProtocolBodyRanges(in: chars)
        var i = 0
        var targetBodyRange: (open: Int, close: Int, signature: String)?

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
            if StructureUtilities.matchWord(in: chars, at: i, word: "func") {
                if let bodyOpen = StructureUtilities.findSwiftFunctionBodyOpenBrace(in: chars, funcKeywordIndex: i),
                   let close = StructureUtilities.findMatchingBrace(in: chars, openIndex: bodyOpen) {
                    let sig = String(chars[i..<bodyOpen])
                    if StructureUtilities.isResultBuilderOrOpaqueViewFunction(chars: chars, funcIndex: i, signature: sig) {
                        i = close + 1
                        continue
                    }
                    let candidateBody = String(chars[(bodyOpen + 1)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let nonVoidReturn = StructureUtilities.functionSignatureHasNonVoidReturn(sig)
                    let hasExplicitReturn = candidateBody.contains("return ") || candidateBody == "return"
                    let stmts = StructureUtilities.splitSwiftTopLevelStatements(candidateBody)
                    let unsafeImplicitPrefixes = ["for ", "while ", "repeat ", "guard ", "let ", "var ", "do ", "defer ", "throw ", "switch ", "if "]
                    let startsWithStatement = unsafeImplicitPrefixes.contains(where: { candidateBody.hasPrefix($0) })
                    if nonVoidReturn && !hasExplicitReturn && (stmts.count != 1 || startsWithStatement) {
                        i = close + 1
                        continue
                    }
                    targetBodyRange = (bodyOpen, close, sig)
                    break
                }
            }
            i += 1
        }

        guard let range = targetBodyRange else {
            return (source, 0)
        }

        let bodyText = String(chars[(range.open + 1)..<range.close]).trimmingCharacters(in: .whitespacesAndNewlines)
        let callSnippet = calls.joined(separator: "\n    ")
        let hasArrow = StructureUtilities.functionSignatureHasNonVoidReturn(range.signature)
        let hasExplicitReturn = bodyText.contains("return ") || bodyText == "return"
        let unsafeImplicitPrefixes = ["for ", "while ", "repeat ", "guard ", "let ", "var ", "do ", "defer ", "throw ", "switch ", "if "]
        let startsWithStatement = unsafeImplicitPrefixes.contains(where: { bodyText.hasPrefix($0) })

        let replacementBody: String
        if hasArrow && !hasExplicitReturn && !startsWithStatement {
            // Single-expression implicit return: convert cleanly to explicit `return`
            replacementBody = "\n    \(callSnippet)\n    return \(bodyText)\n"
        } else {
            replacementBody = "\n    \(callSnippet)\n    \(bodyText)\n"
        }

        var updatedChars = chars
        updatedChars.replaceSubrange((range.open + 1)..<range.close, with: Array(replacementBody))
        return (String(updatedChars), calls.count)
    }

    private func insertHeaderImports(_ imports: [String], into source: String) -> String {
        var lines = source.components(separatedBy: "\n")
        var lastImportIdx: Int?
        for (idx, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#import") || t.hasPrefix("#include") {
                lastImportIdx = idx
            } else if !t.isEmpty && !t.hasPrefix("//") && !t.hasPrefix("/*") && lastImportIdx != nil {
                break
            }
        }
        let missing = imports.filter { !source.contains($0) }
        guard !missing.isEmpty else { return source }
        if let idx = lastImportIdx {
            lines.insert(contentsOf: missing, at: idx + 1)
        } else {
            lines.insert(contentsOf: missing, at: 0)
        }
        return lines.joined(separator: "\n")
    }
}
