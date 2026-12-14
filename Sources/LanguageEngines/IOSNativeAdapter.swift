import Foundation
import ProfileStore
import WorkbenchModels

public struct IOSNativeAdapter: LanguageAdapter {
    public let stackKind: ProjectKind = .iosNative
    public let supportedLanguages: [SymbolLanguage] = [.swift, .objc, .cCpp]

    public init() {}

    public func detect(in projectRoot: URL) -> Bool {
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            if children.contains(where: { $0.pathExtension == "xcodeproj" || $0.pathExtension == "xcworkspace" }) {
                return true
            }
        }
        let nativeFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["swift", "m", "mm", "h", "c", "cpp"]
        )
        return !nativeFiles.isEmpty
    }

    public func scanSymbols(in projectRoot: URL, systemSymbols: SystemSymbolFilter) async throws -> [SymbolCandidate] {
        let context = PbxprojCompileContext.discover(in: projectRoot)
        let allFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["swift", "m", "mm", "h", "c", "cpp", "cc", "cxx", "hpp"]
        )

        let swiftFiles = allFiles.filter {
            $0.pathExtension.lowercased() == "swift" && !Self.isSwiftPackageManifest($0)
        }
        let clangFiles = allFiles.filter { $0.pathExtension.lowercased() != "swift" }

        let swiftParser = SwiftASTParser()
        let swiftAST = try swiftParser.parseModule(swiftFiles: swiftFiles, context: context)

        let clangParser = ClangASTParser()
        let clangAST = clangParser.parseFiles(clangFiles, context: context)

        let bridgeCoordinator = ObjcSwiftBridgeCoordinator()
        let bridgedHeaders = Set(
            bridgeCoordinator.bridgingHeaderImportedHeaders(from: context.bridgingHeader)
                .map { URL(fileURLWithPath: $0).lastPathComponent }
        )

        var candidates: [SymbolCandidate] = []
        var seenIDs = Set<String>()

        func appendUnique(_ candidate: SymbolCandidate) {
            if seenIDs.insert(candidate.id).inserted {
                candidates.append(candidate)
            }
        }

        // 1. Swift Symbols
        for typeInfo in swiftAST.types {
            let relFile = LanguageEngineUtilities.relativePath(of: URL(fileURLWithPath: typeInfo.sourceFile), from: projectRoot)
            let fileContent = (try? String(contentsOfFile: typeInfo.sourceFile, encoding: .utf8)) ?? ""

            if !systemSymbols.isSystemSymbol(typeInfo.name, language: .swift) {
                var flags: [SymbolRiskFlag] = []
                if typeInfo.isObjC || typeInfo.inherits.contains("NSObject") {
                    flags.append(.objcBridged)
                }
                if fileContent.contains("NSClassFromString") || fileContent.contains("#keyPath") {
                    flags.append(.kvcOrReflection)
                }
                var excluded = false
                if systemSymbols.detectThirdPartySDKPrefix(for: typeInfo.name) != nil {
                    flags.append(.staticSDKPublicSymbol)
                    excluded = true
                }

                appendUnique(SymbolCandidate(
                    id: "swift:\(relFile):\(typeInfo.kind.rawValue):\(typeInfo.name)",
                    language: .swift,
                    kind: typeInfo.kind,
                    originalName: typeInfo.name,
                    riskFlags: flags,
                    excluded: excluded,
                    sourceFile: relFile,
                    sourceLine: typeInfo.range.startLine,
                    referencedInFiles: [relFile]
                ))
            }

            for prop in typeInfo.properties where !prop.isStatic {
                guard !systemSymbols.isSystemSymbol(prop.name, language: .swift) else { continue }
                var flags: [SymbolRiskFlag] = []
                if prop.isObjC || typeInfo.isObjCMembers {
                    flags.append(.objcBridged)
                }
                if typeInfo.isCodable && prop.isStored {
                    flags.append(.codableProperty)
                }
                if prop.isIBOutletOrInspectable {
                    flags.append(.ibOutletOrAction)
                }
                appendUnique(SymbolCandidate(
                    id: "swift:\(relFile):property:\(typeInfo.name).\(prop.name)",
                    language: .swift,
                    kind: .property,
                    originalName: prop.name,
                    riskFlags: flags,
                    excluded: false,
                    sourceFile: relFile,
                    sourceLine: prop.line,
                    referencedInFiles: [relFile]
                ))
            }

            for method in typeInfo.methods {
                guard !systemSymbols.isSystemSymbol(method.baseName, language: .swift) else { continue }
                guard !method.isOverride else { continue }

                let isXCTestMethod = method.baseName.hasPrefix("test") && (
                    typeInfo.inherits.contains("XCTestCase")
                        || relFile.contains("Tests/")
                        || relFile.hasSuffix("Tests.swift")
                )

                var flags: [SymbolRiskFlag] = []
                let displayName: String
                if method.isObjC || typeInfo.isObjCMembers {
                    flags.append(.objcBridged)
                    displayName = swiftMethodObjCSelectorName(method)
                } else {
                    displayName = method.fullName
                }
                if method.isIBAction {
                    flags.append(.ibOutletOrAction)
                }
                if fileContent.contains("#selector(\(method.baseName)") || fileContent.contains("#selector(\(typeInfo.name).\(method.baseName)") {
                    flags.append(.kvcOrReflection)
                }

                appendUnique(SymbolCandidate(
                    id: "swift:\(relFile):method:\(typeInfo.name).\(displayName)",
                    language: .swift,
                    kind: .method,
                    originalName: displayName,
                    riskFlags: flags,
                    excluded: isXCTestMethod,
                    sourceFile: relFile,
                    sourceLine: method.line,
                    referencedInFiles: [relFile]
                ))

                for local in method.localVariables {
                    guard !systemSymbols.isSystemSymbol(local.name, language: .swift) else { continue }
                    appendUnique(SymbolCandidate(
                        id: "swift:\(relFile):local_var:\(typeInfo.name).\(method.baseName).\(local.name)",
                        language: .swift,
                        kind: .localVar,
                        originalName: local.name,
                        riskFlags: [],
                        excluded: false,
                        sourceFile: relFile,
                        sourceLine: local.line,
                        referencedInFiles: [relFile]
                    ))
                }
            }
        }

        for fn in swiftAST.topLevelFunctions {
            guard !systemSymbols.isSystemSymbol(fn.baseName, language: .swift) else { continue }
            let relFile = LanguageEngineUtilities.relativePath(of: URL(fileURLWithPath: fn.sourceFile), from: projectRoot)
            let displayName = fn.isObjC ? swiftMethodObjCSelectorName(fn) : fn.fullName
            appendUnique(SymbolCandidate(
                id: "swift:\(relFile):method:\(displayName)",
                language: .swift,
                kind: .method,
                originalName: displayName,
                riskFlags: fn.isObjC ? [.objcBridged] : [],
                excluded: false,
                sourceFile: relFile,
                sourceLine: fn.line,
                referencedInFiles: [relFile]
            ))
        }

        // 2. Objective-C / C / C++ Symbols
        // Collect protocol-mandated property/method exemptions
        for record in clangAST.records {
            let relFile = LanguageEngineUtilities.relativePath(of: URL(fileURLWithPath: record.sourceFile), from: projectRoot)
            let fileName = URL(fileURLWithPath: record.sourceFile).lastPathComponent

            if record.language == .objc && record.kind == .method {
                if systemSymbols.isSystemSelector(record.name) {
                    continue
                }
            } else {
                if systemSymbols.isSystemSymbol(record.name, language: record.language) {
                    continue
                }
            }

            // Skip standard UIApplicationDelegate / UISceneDelegate / UITableViewDelegate protocol requirements
            if record.adoptedProtocols.contains(where: { ["UIApplicationDelegate", "UISceneDelegate", "UITableViewDataSource", "UITableViewDelegate", "WKScriptMessageHandler"].contains($0) }) {
                if systemSymbols.isSystemSelector(record.name) || systemSymbols.isSystemSymbol(record.name, language: .objc) {
                    continue
                }
            }

            var flags = record.riskFlags
            var excluded = false

            if flags.contains(.plusLoadMethod) {
                excluded = true
            }
            if bridgedHeaders.contains(fileName) && !flags.contains(.objcBridged) {
                flags.append(.objcBridged)
            }
            if systemSymbols.detectThirdPartySDKPrefix(for: record.name) != nil
                || context.staticSDKHeaders.contains(where: { fileName.hasPrefix($0) }) {
                if !flags.contains(.staticSDKPublicSymbol) {
                    flags.append(.staticSDKPublicSymbol)
                }
                excluded = true
            }

            let ownerPrefix = record.ownerType.map { "\($0)." } ?? ""
            appendUnique(SymbolCandidate(
                id: "\(record.language.rawValue):\(relFile):\(record.kind.rawValue):\(ownerPrefix)\(record.name)",
                language: record.language,
                kind: record.kind,
                originalName: record.name,
                riskFlags: flags,
                excluded: excluded,
                sourceFile: relFile,
                sourceLine: record.line,
                referencedInFiles: [relFile]
            ))
        }

        for macro in clangAST.macroNames {
            guard !systemSymbols.isSystemSymbol(macro.name, language: .cCpp) else { continue }
            let relFile = LanguageEngineUtilities.relativePath(of: URL(fileURLWithPath: macro.file), from: projectRoot)
            appendUnique(SymbolCandidate(
                id: "c_cpp:\(relFile):macro:\(macro.name)",
                language: .cCpp,
                kind: .macro,
                originalName: macro.name,
                riskFlags: [],
                excluded: false,
                sourceFile: relFile,
                sourceLine: macro.line,
                referencedInFiles: [relFile]
            ))
        }

        return candidates
    }

    public func applyTransform(plan: SourceTransformPlan, in projectRoot: URL) async throws -> SourceTransformResult {
        let systemSymbols = SystemSymbolFilter.shared
        let whitelist = WhitelistEngine(rules: plan.excludedPatterns)
        let context = PbxprojCompileContext.discover(in: projectRoot)

        let allFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["swift", "m", "mm", "h", "c", "cpp", "cc", "cxx", "hpp", "js", "json"]
        )

        let swiftFiles = allFiles.filter {
            $0.pathExtension.lowercased() == "swift" && !Self.isSwiftPackageManifest($0)
        }
        let clangFiles = allFiles.filter {
            ["m", "mm", "h", "c", "cpp", "cc", "cxx", "hpp"].contains($0.pathExtension.lowercased())
        }
        let jsFiles = allFiles.filter { $0.pathExtension.lowercased() == "js" }
        let jsonFiles = allFiles.filter { $0.pathExtension.lowercased() == "json" }

        let swiftParser = SwiftASTParser()
        let swiftAST = try swiftParser.parseModule(swiftFiles: swiftFiles, context: context)
        let clangAST = ClangASTParser().parseFiles(clangFiles, context: context)

        // Filter mappings through whitelist & system symbols
        let activeMappings = plan.symbolMappings.filter { entry in
            !entry.excluded
                && !whitelist.isSymbolWhitelisted(name: entry.originalName, kind: entry.symbolKind, sourceFile: entry.sourceFile)
                && !systemSymbols.isSystemSymbol(entry.originalName, language: entry.language)
        }

        let bridgeCoordinator = ObjcSwiftBridgeCoordinator()
        var bridgePlan = bridgeCoordinator.buildBridgePlan(
            mappings: activeMappings,
            swiftAST: swiftAST,
            clangAST: clangAST,
            context: context,
            options: plan.options,
            systemSymbols: systemSymbols
        )

        // Ensure Swift method names also recognize `@objc` selector format (`tallyOrchard:` <-> `tallyOrchard`)
        for entry in activeMappings where entry.language == .swift && entry.symbolKind == .method {
            let base = entry.originalName.split(separator: "(").first.map { String($0).replacingOccurrences(of: ":", with: "") } ?? entry.originalName
            let obfBase = entry.obfuscatedName.split(separator: "(").first.map { String($0).replacingOccurrences(of: ":", with: "") } ?? entry.obfuscatedName
            if !base.isEmpty && !obfBase.isEmpty && plan.options.renameMethods {
                bridgePlan.swiftMethodRenameMap[base] = obfBase
            }
        }

        // Exclude workspace SwiftPM package/module names from type renames so module qualifiers never break
        var protectedModuleNames = Set<String>([context.moduleName])
        for fileURL in allFiles where Self.isSwiftPackageManifest(fileURL) {
            if let manifest = try? String(contentsOf: fileURL, encoding: .utf8) {
                protectedModuleNames.formUnion(Self.extractSwiftPMTargetNames(from: manifest))
            }
        }
        for modName in protectedModuleNames {
            bridgePlan.swiftTypeRenameMap.removeValue(forKey: modName)
        }

        // Exclude any property/method name that collides with an enum case name across the workspace
        // (protects raw-value Codable enum cases like `.kelp` from colliding with `var kelp`)
        var allEnumCases = Set<String>()
        for t in swiftAST.types {
            allEnumCases.formUnion(t.enumCases)
        }
        for caseName in allEnumCases {
            bridgePlan.swiftPropertyRenameMap.removeValue(forKey: caseName)
            bridgePlan.swiftMethodRenameMap.removeValue(forKey: caseName)
        }

        // Sync property-wrapper backing storage (`_store` -> `_newStore`) when wrapped property is renamed
        let declaredPropNames = Set(swiftAST.types.flatMap { $0.properties.map(\.name) })
        for t in swiftAST.types {
            for prop in t.properties where prop.hasPropertyWrapper {
                if let renamed = bridgePlan.swiftPropertyRenameMap[prop.name], renamed != prop.name {
                    let backingOrig = "_\(prop.name)"
                    let backingNew = "_\(renamed)"
                    if !declaredPropNames.contains(backingOrig) && bridgePlan.swiftPropertyRenameMap[backingOrig] == nil {
                        bridgePlan.swiftPropertyRenameMap[backingOrig] = backingNew
                    }
                }
            }
        }

        // Build struct stored properties map for memberwise initializer argument label syncing
        // ONLY for structs WITHOUT an explicit `init` in their primary declaration body.
        var structStoredProps: [String: Set<String>] = [:]
        var memberwiseCallLinesByFile: [String: [Int: String]] = [:]
        for t in swiftAST.types where t.isStruct && !t.hasExplicitInit {
            let stored = Set(t.properties.filter { $0.isStored && !$0.isStatic }.map(\.name))
            if !stored.isEmpty {
                structStoredProps[t.name] = stored
                if let mappedType = bridgePlan.swiftTypeRenameMap[t.name] {
                    structStoredProps[mappedType] = stored
                }
            }
        }
        for call in swiftAST.memberwiseInitCalls {
            let normFile = URL(fileURLWithPath: call.sourceFile).standardizedFileURL.path
            var lineMap = memberwiseCallLinesByFile[normFile] ?? [:]
            lineMap[call.line] = call.typeName
            memberwiseCallLinesByFile[normFile] = lineMap
        }

        var typesByFile: [String: [SwiftTypeInfo]] = [:]
        for t in swiftAST.types {
            let normFile = URL(fileURLWithPath: t.sourceFile).standardizedFileURL.path
            typesByFile[normFile, default: []].append(t)
        }

        var transformedFiles: [String] = []
        var codableTypesPatched: [String] = []
        var warnings: [String] = []

        // Build asset catalog set rename lookup (`Image("OldName")`, `UIImage(named: "OldName")`, etc.)
        var assetSetRenames: [String: String] = [:]
        for rm in plan.resourceMappings where rm.resourceKind == .xcasset && rm.originalPath != rm.obfuscatedPath {
            let oldStem = (rm.originalPath as NSString).deletingPathExtension
            let newStem = (rm.obfuscatedPath as NSString).deletingPathExtension
            if !oldStem.isEmpty && !newStem.isEmpty && oldStem != newStem {
                assetSetRenames[oldStem] = newStem
            }
        }

        // 1. Rewrite Swift files (including reference-only sync for whitelisted files when enabled)
        let swiftRewriter = SwiftSourceRewriter()
        for swiftURL in swiftFiles {
            let relPath = LanguageEngineUtilities.relativePath(of: swiftURL, from: projectRoot)
            let isWhitelisted = whitelist.isPathWhitelisted(relPath)
            if isWhitelisted && !plan.options.syncReferencesInWhitelistedFiles { continue }
            guard let original = try? String(contentsOf: swiftURL, encoding: .utf8) else { continue }
            let normPath = swiftURL.standardizedFileURL.path
            let fileTypes = isWhitelisted ? [] : (typesByFile[normPath] ?? [])
            let rewriteInput = SwiftRewriteInput(
                typeRenameMap: bridgePlan.swiftTypeRenameMap,
                methodRenameMap: bridgePlan.swiftMethodRenameMap,
                propertyRenameMap: bridgePlan.swiftPropertyRenameMap,
                localVarRenameMap: isWhitelisted ? [:] : bridgePlan.swiftLocalVarRenameMap,
                objcExplicitMap: bridgePlan.swiftObjCExplicitMap,
                structStoredProperties: structStoredProps,
                memberwiseInitCallLines: memberwiseCallLinesByFile[normPath] ?? [:],
                stripComments: isWhitelisted ? false : plan.options.stripComments,
                syncCodableCodingKeys: isWhitelisted ? false : plan.options.syncCodableCodingKeys
            )
            let result = swiftRewriter.rewrite(
                source: original,
                typesInFile: fileTypes,
                input: rewriteInput,
                systemSymbols: systemSymbols
            )
            codableTypesPatched.append(contentsOf: result.patchedCodableTypes)
            var finalCode = result.code
            if !assetSetRenames.isEmpty {
                finalCode = Self.replaceAssetSetReferences(in: finalCode, renames: assetSetRenames)
            }
            if finalCode != original {
                try finalCode.write(to: swiftURL, atomically: true, encoding: .utf8)
                transformedFiles.append(relPath)
            }
        }

        // 2. Rewrite OC / C / C++ files (including reference-only sync for whitelisted files when enabled)
        let objccRewriter = ObjCCSourceRewriter()
        let objccInput = ObjCCRewriteInput(
            classRenameMap: bridgePlan.objcClassRenameMap,
            selectorRenameMap: bridgePlan.objcSelectorRenameMap,
            propertyRenameMap: bridgePlan.objcPropertyRenameMap,
            cFunctionRenameMap: bridgePlan.cFunctionRenameMap,
            localVarRenameMap: bridgePlan.objcLocalVarRenameMap,
            macroRenameMap: bridgePlan.macroRenameMap,
            stripComments: plan.options.stripComments
        )
        let objccRefOnlyInput = ObjCCRewriteInput(
            classRenameMap: bridgePlan.objcClassRenameMap,
            selectorRenameMap: bridgePlan.objcSelectorRenameMap,
            propertyRenameMap: bridgePlan.objcPropertyRenameMap,
            cFunctionRenameMap: bridgePlan.cFunctionRenameMap,
            localVarRenameMap: [:],
            macroRenameMap: [:],
            stripComments: false
        )
        for cURL in clangFiles {
            let relPath = LanguageEngineUtilities.relativePath(of: cURL, from: projectRoot)
            let isWhitelisted = whitelist.isPathWhitelisted(relPath)
            if isWhitelisted && !plan.options.syncReferencesInWhitelistedFiles { continue }
            guard let original = try? String(contentsOf: cURL, encoding: .utf8) else { continue }
            var rewritten = objccRewriter.rewrite(
                source: original,
                input: isWhitelisted ? objccRefOnlyInput : objccInput,
                systemSymbols: systemSymbols
            )
            if !assetSetRenames.isEmpty {
                rewritten = Self.replaceAssetSetReferences(in: rewritten, renames: assetSetRenames)
            }
            if rewritten != original {
                try rewritten.write(to: cURL, atomically: true, encoding: .utf8)
                transformedFiles.append(relPath)
            }
        }

        // 3. Sync generated *-Swift.h if present
        let syncedSwiftHeaders = bridgeCoordinator.syncSwiftGeneratedHeaderIfPresent(
            in: projectRoot,
            plan: bridgePlan,
            systemSymbols: systemSymbols
        )
        transformedFiles.append(contentsOf: syncedSwiftHeaders)

        // 4. Sync embedded .json references (e.g. references.json)
        if !bridgePlan.embeddedStringReplacements.isEmpty {
            for jsonURL in jsonFiles {
                let relPath = LanguageEngineUtilities.relativePath(of: jsonURL, from: projectRoot)
                if whitelist.isPathWhitelisted(relPath) { continue }
                if bridgeCoordinator.updateJSONReferenceFile(at: jsonURL, replacements: bridgePlan.embeddedStringReplacements) {
                    transformedFiles.append(relPath)
                }
            }
        }

        // 5. Obfuscate embedded .js files when enabled
        if plan.options.obfuscateJS {
            let jsObfuscator = PureSwiftJSObfuscator()
            for jsURL in jsFiles {
                let relPath = LanguageEngineUtilities.relativePath(of: jsURL, from: projectRoot)
                if whitelist.isPathWhitelisted(relPath) { continue }
                guard var originalJS = try? String(contentsOf: jsURL, encoding: .utf8) else { continue }

                // Sync any bridge selector strings referenced in JS before encrypting string literals
                for (oldStr, newStr) in bridgePlan.embeddedStringReplacements {
                    originalJS = originalJS.replacingOccurrences(of: "\"\(oldStr)\"", with: "\"\(newStr)\"")
                    originalJS = originalJS.replacingOccurrences(of: "'\(oldStr)'", with: "'\(newStr)'")
                }

                let jsConfig = JSObfuscationConfig(
                    renameIdentifiers: plan.options.renameMethods || plan.options.renameLocalVariables,
                    encryptStrings: plan.options.encryptStrings,
                    stripComments: plan.options.stripComments,
                    minify: plan.options.compressHTMLCSSJS,
                    seed: plan.obfuscationSeed + ":" + relPath,
                    explicitSymbolMap: [:],
                    preservedIdentifiers: [],
                    preservedStrings: [],
                    useExternalCLIIfAvailable: plan.options.preferExternalJSObfuscator,
                    validateWithJavaScriptCore: true
                )
                do {
                    let jsResult = try jsObfuscator.obfuscate(source: originalJS, config: jsConfig, systemSymbols: systemSymbols)
                    try jsResult.code.write(to: jsURL, atomically: true, encoding: .utf8)
                    transformedFiles.append(relPath)
                } catch {
                    warnings.append("JS obfuscation warning for \(relPath): \(error.localizedDescription)")
                }
            }
        }

        for hit in clangAST.dynamicReflectionHits {
            let rel = LanguageEngineUtilities.relativePath(of: URL(fileURLWithPath: hit.file), from: projectRoot)
            warnings.append("Dynamic reflection/KVC '\(hit.symbol)' detected at \(rel):\(hit.line)")
        }

        return SourceTransformResult(
            transformedFiles: Array(Set(transformedFiles)).sorted(),
            symbolMappingsApplied: activeMappings,
            codableTypesPatched: Array(Set(codableTypesPatched)).sorted(),
            bridgedSymbolsSynced: bridgePlan.bridgedSymbolsSynced,
            warnings: warnings
        )
    }

    private func swiftMethodObjCSelectorName(_ method: SwiftMethodInfo) -> String {
        if method.parameterLabels.isEmpty {
            return method.baseName
        }
        var parts: [String] = []
        for (idx, label) in method.parameterLabels.enumerated() {
            if idx == 0 {
                if label == "_" {
                    parts.append("\(method.baseName):")
                } else {
                    let cap = label.first.map { String($0).uppercased() + label.dropFirst() } ?? label
                    parts.append("\(method.baseName)\(cap):")
                }
            } else {
                parts.append(label == "_" ? ":" : "\(label):")
            }
        }
        return parts.joined()
    }

    static func isSwiftPackageManifest(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name == "Package.swift" || (name.hasPrefix("Package@swift-") && name.hasSuffix(".swift"))
    }

    static func extractSwiftPMTargetNames(from manifestContent: String) -> Set<String> {
        var names = Set<String>()
        let pattern = #"name\s*:\s*"([A-Za-z_][A-Za-z0-9_]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return names }
        let ns = manifestContent as NSString
        for match in regex.matches(in: manifestContent, range: NSRange(location: 0, length: ns.length)) {
            if match.range(at: 1).location != NSNotFound {
                names.insert(ns.substring(with: match.range(at: 1)))
            }
        }
        return names
    }

    static func replaceAssetSetReferences(in source: String, renames: [String: String]) -> String {
        var updated = source
        for (oldName, newName) in renames where !oldName.isEmpty && oldName != newName {
            let patterns = [
                ("Image(\"\(oldName)\")", "Image(\"\(newName)\")"),
                ("Image(\"\(oldName)\",", "Image(\"\(newName)\","),
                ("UIImage(named: \"\(oldName)\")", "UIImage(named: \"\(newName)\")"),
                ("UIImage(named: \"\(oldName)\",", "UIImage(named: \"\(newName)\","),
                ("NSImage(named: \"\(oldName)\")", "NSImage(named: \"\(newName)\")"),
                ("SKTexture(imageNamed: \"\(oldName)\")", "SKTexture(imageNamed: \"\(newName)\")"),
                ("imageNamed:@\"\(oldName)\"", "imageNamed:@\"\(newName)\""),
                ("imageNamed: @\"\(oldName)\"", "imageNamed: @\"\(newName)\"")
            ]
            for (from, to) in patterns where updated.contains(from) {
                updated = updated.replacingOccurrences(of: from, with: to)
            }
        }
        return updated
    }
}
