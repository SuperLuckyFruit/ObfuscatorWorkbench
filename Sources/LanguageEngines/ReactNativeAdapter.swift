import Foundation
import ProfileStore
import WorkbenchModels

public struct ReactNativeAdapter: LanguageAdapter {
    public let stackKind: ProjectKind = .reactNative
    public let supportedLanguages: [SymbolLanguage] = [.jsTs, .objc, .swift, .cCpp]

    private let jsObfuscator = PureSwiftJSObfuscator()

    public init() {}

    public func detect(in projectRoot: URL) -> Bool {
        let fm = FileManager.default
        let pkgJSON = projectRoot.appendingPathComponent("package.json")
        if fm.fileExists(atPath: pkgJSON.path) {
            if let text = try? String(contentsOf: pkgJSON, encoding: .utf8),
               text.contains("react-native") || fm.fileExists(atPath: projectRoot.appendingPathComponent("ios").path) {
                return true
            }
        }
        if fm.fileExists(atPath: projectRoot.appendingPathComponent("main.jsbundle").path) {
            return true
        }
        return false
    }

    public func scanSymbols(in projectRoot: URL, systemSymbols: SystemSymbolFilter) async throws -> [SymbolCandidate] {
        var candidates: [SymbolCandidate] = []
        var seenIDs = Set<String>()

        let jsFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["js", "jsx", "ts", "tsx", "jsbundle"]
        )
        let jsBridgeKeys = collectJSNativeModuleKeys(in: jsFiles)

        // Scan ios/ native project and flag RCT_EXPORT_* / RCT_EXTERN_* bridge exports
        let iosDir = projectRoot.appendingPathComponent("ios")
        let rctExports = (FileManager.default.fileExists(atPath: iosDir.path) ? collectRCTExportedSymbols(in: iosDir) : []).union(jsBridgeKeys)

        for fileURL in jsFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            guard let src = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for var cand in jsObfuscator.scanSymbols(in: src, relativeFilePath: rel, systemSymbols: systemSymbols) {
                if rctExports.contains(cand.originalName) {
                    if !cand.riskFlags.contains(.crossPlatformBridge) {
                        cand.riskFlags.append(.crossPlatformBridge)
                    }
                    cand.excluded = true
                }
                if seenIDs.insert(cand.id).inserted {
                    candidates.append(cand)
                }
            }
        }

        if FileManager.default.fileExists(atPath: iosDir.path) {
            let nativeCandidates = try await IOSNativeAdapter().scanSymbols(in: iosDir, systemSymbols: systemSymbols)
            for var nc in nativeCandidates {
                if let sf = nc.sourceFile {
                    nc.sourceFile = "ios/\(sf)"
                }
                nc.referencedInFiles = nc.referencedInFiles.map { "ios/\($0)" }

                let clean = nc.originalName.split(separator: ":").first.map(String.init) ?? nc.originalName
                if rctExports.contains(nc.originalName) || rctExports.contains(clean) {
                    if !nc.riskFlags.contains(.crossPlatformBridge) {
                        nc.riskFlags.append(.crossPlatformBridge)
                    }
                    nc.excluded = true
                }
                if seenIDs.insert(nc.id).inserted {
                    candidates.append(nc)
                }
            }
        }

        return candidates
    }

    public func applyTransform(plan: SourceTransformPlan, in projectRoot: URL) async throws -> SourceTransformResult {
        let systemSymbols = SystemSymbolFilter.shared
        let whitelist = WhitelistEngine(rules: plan.excludedPatterns)

        let jsFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["js", "jsx", "ts", "tsx", "jsbundle"]
        )
        let jsBridgeKeys = collectJSNativeModuleKeys(in: jsFiles)

        let iosDir = projectRoot.appendingPathComponent("ios")
        let rctExports = (FileManager.default.fileExists(atPath: iosDir.path) ? collectRCTExportedSymbols(in: iosDir) : []).union(jsBridgeKeys)

        var explicitJSMap: [String: String] = [:]
        var applied: [SymbolMappingEntry] = []

        for entry in plan.symbolMappings where entry.language == .jsTs && !entry.excluded {
            guard !whitelist.isSymbolWhitelisted(name: entry.originalName, kind: entry.symbolKind, sourceFile: entry.sourceFile),
                  !rctExports.contains(entry.originalName),
                  !systemSymbols.isSystemSymbol(entry.originalName, language: .jsTs) else {
                continue
            }
            explicitJSMap[entry.originalName] = entry.obfuscatedName
            applied.append(entry)
        }

        var transformedFiles: [String] = []
        var warnings: [String] = []

        for fileURL in jsFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(rel) { continue }
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            if plan.options.obfuscateJS {
                let ext = fileURL.pathExtension.lowercased()
                let isVanillaJS = (ext == "js" || ext == "jsbundle")
                let config = JSObfuscationConfig(
                    renameIdentifiers: plan.options.renameMethods || plan.options.renameLocalVariables || plan.options.renameClasses,
                    encryptStrings: plan.options.encryptStrings,
                    stripComments: plan.options.stripComments,
                    minify: plan.options.compressHTMLCSSJS,
                    seed: plan.obfuscationSeed + ":" + rel,
                    explicitSymbolMap: explicitJSMap,
                    preservedIdentifiers: rctExports,
                    preservedStrings: rctExports,
                    useExternalCLIIfAvailable: plan.options.preferExternalJSObfuscator,
                    validateWithJavaScriptCore: isVanillaJS
                )
                do {
                    let result = try jsObfuscator.obfuscate(source: original, config: config, systemSymbols: systemSymbols)
                    if result.code != original {
                        try result.code.write(to: fileURL, atomically: true, encoding: .utf8)
                        transformedFiles.append(rel)
                    }
                } catch {
                    warnings.append("RN JS obfuscation warning for \(rel): \(error.localizedDescription)")
                }
            }
        }

        var codablePatched: [String] = []
        var bridgedSynced: [String] = []
        if FileManager.default.fileExists(atPath: iosDir.path) {
            let nativeMappings = plan.symbolMappings.filter { entry in
                guard [.swift, .objc, .cCpp].contains(entry.language) else { return false }
                let clean = entry.originalName.split(separator: ":").first.map(String.init) ?? entry.originalName
                return !rctExports.contains(entry.originalName)
                    && !rctExports.contains(clean)
                    && !SystemSymbolFilter.reactNativeBridgeMacros.contains(entry.originalName)
            }
            if !nativeMappings.isEmpty || plan.options.stripComments {
                var iosPlan = plan
                iosPlan.symbolMappings = nativeMappings
                for exportName in rctExports.sorted() {
                    iosPlan.excludedPatterns.append(WhitelistRule(profileId: plan.profile.id, scope: .class, pattern: exportName))
                    iosPlan.excludedPatterns.append(WhitelistRule(profileId: plan.profile.id, scope: .method, pattern: exportName))
                    iosPlan.excludedPatterns.append(WhitelistRule(profileId: plan.profile.id, scope: .property, pattern: exportName))
                }
                let nativeResult = try await IOSNativeAdapter().applyTransform(plan: iosPlan, in: iosDir)
                transformedFiles.append(contentsOf: nativeResult.transformedFiles.map { "ios/\($0)" })
                applied.append(contentsOf: nativeResult.symbolMappingsApplied)
                codablePatched.append(contentsOf: nativeResult.codableTypesPatched)
                bridgedSynced.append(contentsOf: nativeResult.bridgedSymbolsSynced)
                warnings.append(contentsOf: nativeResult.warnings)
            }
        }

        return SourceTransformResult(
            transformedFiles: Array(Set(transformedFiles)).sorted(),
            symbolMappingsApplied: applied,
            codableTypesPatched: codablePatched,
            bridgedSymbolsSynced: bridgedSynced,
            warnings: warnings
        )
    }

    private func collectJSNativeModuleKeys(in jsFiles: [URL]) -> Set<String> {
        var keys = Set<String>()
        guard let regex = try? NSRegularExpression(pattern: #"NativeModules\.([A-Za-z_][A-Za-z0-9_]*)(?:\.([A-Za-z_][A-Za-z0-9_]*))?"#) else {
            return keys
        }
        for file in jsFiles {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let ns = text as NSString
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                if m.range(at: 1).location != NSNotFound {
                    keys.insert(ns.substring(with: m.range(at: 1)))
                }
                if m.numberOfRanges > 2 && m.range(at: 2).location != NSNotFound {
                    keys.insert(ns.substring(with: m.range(at: 2)))
                }
            }
        }
        return keys
    }

    private func collectRCTExportedSymbols(in iosDir: URL) -> Set<String> {
        var exports = Set<String>()
        let nativeFiles = LanguageEngineUtilities.enumerateRegularFiles(
            in: iosDir,
            extensions: ["h", "m", "mm", "swift"]
        )
        let singleCapturePatterns = [
            #"RCT_EXPORT_MODULE\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)?\s*\)"#,
            #"RCT_EXTERN_MODULE\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*,"#,
            #"RCT_EXPORT_METHOD\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)"#,
            #"RCT_EXTERN_METHOD\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)"#,
            #"RCT_EXPORT_BLOCKING_SYNCHRONOUS_METHOD\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)"#,
            #"RCT_EXPORT_VIEW_PROPERTY\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)"#,
            #"RCT_CUSTOM_VIEW_PROPERTY\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)"#
        ]
        let remapPatterns = [
            #"RCT_REMAP_METHOD\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*,\s*([A-Za-z_][A-Za-z0-9_]*)"#,
            #"RCT_REMAP_BLOCKING_SYNCHRONOUS_METHOD\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*,\s*([A-Za-z_][A-Za-z0-9_]*)"#,
            #"RCT_EXTERN_REMAP_METHOD\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*,\s*([A-Za-z_][A-Za-z0-9_]*)"#
        ]
        let singleRegexes = singleCapturePatterns.compactMap { try? NSRegularExpression(pattern: $0) }
        let remapRegexes = remapPatterns.compactMap { try? NSRegularExpression(pattern: $0) }
        let implRegex = try? NSRegularExpression(pattern: #"@implementation\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        let emptyExportModuleRegex = try? NSRegularExpression(pattern: #"RCT_EXPORT_MODULE\s*\(\s*\)"#)
        let nonEmptyExportModuleRegex = try? NSRegularExpression(pattern: #"RCT_EXPORT_MODULE\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)"#)

        for file in nativeFiles {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let ns = text as NSString
            for regex in singleRegexes {
                for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    if m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound {
                        let name = ns.substring(with: m.range(at: 1))
                        if !name.isEmpty { exports.insert(name) }
                    }
                }
            }
            for regex in remapRegexes {
                for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    for grp in 1..<m.numberOfRanges where m.range(at: grp).location != NSNotFound {
                        let name = ns.substring(with: m.range(at: grp))
                        if !name.isEmpty { exports.insert(name) }
                    }
                }
            }

            // Track enclosing @implementation ClassName whenever RCT_EXPORT_MODULE(...) appears in that block
            let lines = text.components(separatedBy: .newlines)
            var currentImplClass: String?
            for line in lines {
                let lns = line as NSString
                if let implRegex, let m = implRegex.firstMatch(in: line, range: NSRange(location: 0, length: lns.length)) {
                    currentImplClass = lns.substring(with: m.range(at: 1))
                } else if line.contains("@end") {
                    currentImplClass = nil
                }
                if let cls = currentImplClass {
                    let hasEmpty = emptyExportModuleRegex?.firstMatch(in: line, range: NSRange(location: 0, length: lns.length)) != nil
                    let hasExplicit = nonEmptyExportModuleRegex?.firstMatch(in: line, range: NSRange(location: 0, length: lns.length)) != nil
                    if hasEmpty || hasExplicit {
                        exports.insert(cls)
                    }
                }
            }
        }
        return exports
    }
}
