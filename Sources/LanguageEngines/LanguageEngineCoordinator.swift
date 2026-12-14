import Foundation
import ProfileStore
import WorkbenchModels

public struct LanguageEngineCoordinator: Sendable {
    public init() {}

    public func detectWorkspaceKind(in rawProjectRoot: URL) -> ProjectKind {
        let projectRoot = ResourceLocator.resolveWorkspaceRoot(for: rawProjectRoot)
        let flutter = FlutterAdapter()
        if flutter.detect(in: projectRoot) {
            return .flutter
        }

        let uniapp = UniAppH5Adapter()
        if uniapp.detect(in: projectRoot) {
            return .uniapp
        }

        let rn = ReactNativeAdapter()
        if rn.detect(in: projectRoot) {
            return .reactNative
        }

        let unityCocos = UnityCocosAdapter()
        if unityCocos.detect(in: projectRoot) {
            return UnityCocosAdapter.detectSpecificKind(in: projectRoot)
        }

        return .iosNative
    }

    public func adapter(for kind: ProjectKind) -> any LanguageAdapter {
        switch kind {
        case .iosNative, .ipaOnly:
            return IOSNativeAdapter()
        case .flutter:
            return FlutterAdapter()
        case .uniapp:
            return UniAppH5Adapter()
        case .unity:
            return UnityCocosAdapter(stackKind: .unity)
        case .cocos:
            return UnityCocosAdapter(stackKind: .cocos)
        case .reactNative:
            return ReactNativeAdapter()
        }
    }

    public func scan(
        in rawProjectRoot: URL,
        systemSymbols: SystemSymbolFilter = .shared
    ) async throws -> ScanResult {
        let projectRoot = ResourceLocator.resolveWorkspaceRoot(for: rawProjectRoot)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: projectRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }

        let kind = detectWorkspaceKind(in: projectRoot)
        let selectedAdapter = adapter(for: kind)
        let symbols = try await selectedAdapter.scanSymbols(in: projectRoot, systemSymbols: systemSymbols)
        let resources = scanResources(in: projectRoot)

        var detectedSDKs = Set<String>()
        let codeFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["swift", "h", "m", "mm", "c", "cpp", "cc", "cxx", "hpp"]
        )
        for fileURL in codeFiles {
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                for sdk in systemSymbols.detectThirdPartySDKs(in: text) {
                    detectedSDKs.insert(sdk)
                }
            }
        }
        // Also detect embedded .framework / .xcframework / Podfile / Package.resolved SDKs
        let sdkPrefixSet = Set(systemSymbols.thirdPartySDKPrefixes)
        if let enumerator = FileManager.default.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            while let url = enumerator.nextObject() as? URL {
                let ext = url.pathExtension.lowercased()
                if ext == "framework" || ext == "xcframework" {
                    let stem = url.deletingPathExtension().lastPathComponent
                    if sdkPrefixSet.contains(stem) {
                        detectedSDKs.insert(stem)
                    }
                    enumerator.skipDescendants()
                }
            }
        }

        var warnings: [String] = []
        for sym in symbols {
            if sym.riskFlags.contains(.plusLoadMethod) {
                warnings.append("High-risk +load/+initialize method '\(sym.originalName)' in \(sym.sourceFile ?? "<unknown>")")
            }
            if sym.riskFlags.contains(.kvcOrReflection) {
                warnings.append("KVC/Reflection reference for '\(sym.originalName)' in \(sym.sourceFile ?? "<unknown>")")
            }
            if sym.riskFlags.contains(.ibOutletOrAction) {
                warnings.append("Interface Builder outlet/action '\(sym.originalName)' in \(sym.sourceFile ?? "<unknown>")")
            }
        }

        return ScanResult(
            inputPath: projectRoot.path,
            projectKind: kind,
            channel: .source,
            symbols: symbols,
            resources: resources,
            highRiskWarnings: warnings,
            detectedThirdPartySDKs: detectedSDKs.sorted()
        )
    }

    public func buildTransformPlan(
        for profile: ObfuscationProfile,
        scanResult: ScanResult,
        existingMappings: [SymbolMappingEntry] = [],
        whitelistRules: [WhitelistRule] = [],
        vocabularyEngine: VocabularyEngine = VocabularyEngine(),
        systemSymbols: SystemSymbolFilter = .shared
    ) throws -> SourceTransformPlan {
        let whitelist = WhitelistEngine(rules: whitelistRules)
        var prng = SeededPRNG(seed: profile.randomSeed)

        var existingLookup: [String: SymbolMappingEntry] = [:]
        var usedIdentifiers = Set<String>()
        for entry in existingMappings {
            let key = "\(entry.language.rawValue):\(entry.symbolKind.rawValue):\(entry.originalName)"
            existingLookup[key] = entry
            usedIdentifiers.insert(entry.obfuscatedName)
        }
        for sym in scanResult.symbols {
            usedIdentifiers.insert(sym.originalName)
        }

        var mappings: [SymbolMappingEntry] = []
        var assignedByLanguageAndOrig: [String: String] = [:]

        for sym in scanResult.symbols {
            let lookupKey = "\(sym.language.rawValue):\(sym.kind.rawValue):\(sym.originalName)"
            let baseOrigName = sym.originalName
                .split(separator: "(")
                .first
                .map { String($0).replacingOccurrences(of: ":", with: "") } ?? sym.originalName
            let sharedOrigKey = "\(sym.language.rawValue):\(baseOrigName)"

            let isWhitelisted = whitelist.isSymbolWhitelisted(name: sym.originalName, kind: sym.kind, sourceFile: sym.sourceFile)
            let shouldSkipKind: Bool
            switch sym.kind {
            case .class, .protocol, .enum: shouldSkipKind = !profile.options.renameClasses
            case .method: shouldSkipKind = !profile.options.renameMethods
            case .property: shouldSkipKind = !profile.options.renameProperties
            case .localVar: shouldSkipKind = !profile.options.renameLocalVariables
            case .macro: shouldSkipKind = false
            }

            if sym.excluded || isWhitelisted || shouldSkipKind || systemSymbols.isSystemSymbol(sym.originalName, language: sym.language) {
                continue
            }

            if profile.reuseFixedMapping, let existing = existingLookup[lookupKey] {
                mappings.append(existing)
                assignedByLanguageAndOrig[sharedOrigKey] = existing.obfuscatedName
                continue
            }

            let obfName: String
            if let alreadyAssigned = assignedByLanguageAndOrig[sharedOrigKey] {
                obfName = alreadyAssigned
            } else {
                obfName = try vocabularyEngine.generateIdentifier(
                    for: sym.originalName,
                    kind: sym.kind,
                    language: sym.language,
                    strategy: profile.options.namingStrategy,
                    packName: profile.options.vocabularyPackName,
                    customPrefix: profile.options.customPrefix,
                    prng: &prng,
                    usedIdentifiers: &usedIdentifiers
                )
                assignedByLanguageAndOrig[sharedOrigKey] = obfName
            }

            mappings.append(SymbolMappingEntry(
                profileId: profile.id,
                language: sym.language,
                symbolKind: sym.kind,
                originalName: sym.originalName,
                obfuscatedName: obfName,
                riskFlags: sym.riskFlags,
                excluded: false,
                sourceFile: sym.sourceFile,
                sourceLine: sym.sourceLine.map(Int64.init)
            ))
        }

        return SourceTransformPlan(
            profile: profile,
            symbolMappings: mappings,
            resourceMappings: [],
            excludedPatterns: whitelistRules,
            options: profile.options,
            obfuscationSeed: profile.randomSeed
        )
    }

    public func applyTransform(plan: SourceTransformPlan, in projectRoot: URL) async throws -> SourceTransformResult {
        let kind = detectWorkspaceKind(in: projectRoot)
        let selectedAdapter = adapter(for: kind)
        return try await selectedAdapter.applyTransform(plan: plan, in: projectRoot)
    }

    // MARK: - Resource Discovery

    private func scanResources(in projectRoot: URL) -> [ScannedResource] {
        let files = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot)
        var resources: [ScannedResource] = []
        for fileURL in files {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            let ext = fileURL.pathExtension.lowercased()
            let kind: ResourceKind
            switch ext {
            case "swift", "h", "m", "mm", "c", "cpp", "cc", "hpp", "dart", "cs", "lua", "ts", "tsx", "jsx", "vue":
                kind = .sourceFile
            case "js", "jsbundle":
                kind = .js
            case "png", "jpg", "jpeg", "gif", "webp", "svg":
                kind = .image
            case "xib":
                kind = .xib
            case "storyboard":
                kind = .storyboard
            case "sks":
                kind = .sks
            case "plist":
                kind = .plist
            case "strings", "stringsdict":
                kind = .strings
            default:
                if rel.contains(".xcassets/") {
                    kind = .xcasset
                } else {
                    kind = .sourceFile
                }
            }
            let data = (try? Data(contentsOf: fileURL)) ?? Data()
            resources.append(ScannedResource(
                relativePath: rel,
                kind: kind,
                sha256: LanguageEngineUtilities.sha256Hex(of: data),
                sizeBytes: Int64(data.count),
                referencedBy: []
            ))
        }
        return resources
    }
}
