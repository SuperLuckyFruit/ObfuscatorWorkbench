import Foundation
import ProfileStore
import WorkbenchModels

public struct UniAppH5Adapter: LanguageAdapter {
    public let stackKind: ProjectKind = .uniapp
    public let supportedLanguages: [SymbolLanguage] = [.jsTs]

    private let jsObfuscator = PureSwiftJSObfuscator()

    public init() {}

    public func detect(in projectRoot: URL) -> Bool {
        let fm = FileManager.default
        let manifest = projectRoot.appendingPathComponent("manifest.json")
        let pandora = projectRoot.appendingPathComponent("Pandora")
        if fm.fileExists(atPath: pandora.path) {
            return true
        }
        if fm.fileExists(atPath: manifest.path) {
            let webFiles = LanguageEngineUtilities.enumerateRegularFiles(
                in: projectRoot,
                extensions: ["html", "vue", "js"]
            )
            return !webFiles.isEmpty
        }
        let wwwDir = projectRoot.appendingPathComponent("www")
        if fm.fileExists(atPath: wwwDir.path) {
            return true
        }
        return false
    }

    public func scanSymbols(in projectRoot: URL, systemSymbols: SystemSymbolFilter) async throws -> [SymbolCandidate] {
        var candidates: [SymbolCandidate] = []
        var seenIDs = Set<String>()

        let jsFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["js", "ts"])
        for fileURL in jsFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for var cand in jsObfuscator.scanSymbols(in: content, relativeFilePath: rel, systemSymbols: systemSymbols) {
                if Self.uniAppLifecycleHooks.contains(cand.originalName) {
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

        let htmlVueFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["html", "vue"])
        for fileURL in htmlVueFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for script in extractScriptBlocks(from: content) {
                for var cand in jsObfuscator.scanSymbols(in: script, relativeFilePath: rel, systemSymbols: systemSymbols) {
                    if Self.uniAppLifecycleHooks.contains(cand.originalName) {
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
        }

        return candidates
    }

    public func applyTransform(plan: SourceTransformPlan, in projectRoot: URL) async throws -> SourceTransformResult {
        let systemSymbols = SystemSymbolFilter.shared
        let whitelist = WhitelistEngine(rules: plan.excludedPatterns)

        var explicitJSMap: [String: String] = [:]
        var appliedMappings: [SymbolMappingEntry] = []
        for entry in plan.symbolMappings where entry.language == .jsTs && !entry.excluded {
            guard !whitelist.isSymbolWhitelisted(name: entry.originalName, kind: entry.symbolKind, sourceFile: entry.sourceFile),
                  !Self.uniAppLifecycleHooks.contains(entry.originalName),
                  !systemSymbols.isSystemSymbol(entry.originalName, language: .jsTs) else {
                continue
            }
            explicitJSMap[entry.originalName] = entry.obfuscatedName
            appliedMappings.append(entry)
        }

        var transformedFiles: [String] = []
        var warnings: [String] = []

        // 1. Obfuscate standalone .js / .ts files
        let jsFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["js", "ts"])
        for fileURL in jsFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(rel) { continue }
            guard var source = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            source = applyResourcePathReplacements(source, resourceMappings: plan.resourceMappings)
            if plan.options.obfuscateJS {
                let isJS = fileURL.pathExtension.lowercased() == "js"
                let config = JSObfuscationConfig(
                    renameIdentifiers: plan.options.renameMethods || plan.options.renameLocalVariables || plan.options.renameClasses,
                    encryptStrings: plan.options.encryptStrings,
                    stripComments: plan.options.stripComments,
                    minify: plan.options.compressHTMLCSSJS,
                    seed: plan.obfuscationSeed + ":" + rel,
                    explicitSymbolMap: explicitJSMap,
                    preservedIdentifiers: Self.uniAppLifecycleHooks,
                    preservedStrings: Self.protectedStrings(in: source),
                    useExternalCLIIfAvailable: plan.options.preferExternalJSObfuscator,
                    validateWithJavaScriptCore: isJS
                )
                do {
                    let result = try jsObfuscator.obfuscate(source: source, config: config, systemSymbols: systemSymbols)
                    source = result.code
                } catch {
                    warnings.append("JS obfuscation warning for \(rel): \(error.localizedDescription)")
                }
            }
            try source.write(to: fileURL, atomically: true, encoding: .utf8)
            transformedFiles.append(rel)
        }

        // 2. Transform .html and .vue files (sync relative paths, obfuscate <script>, minify HTML/CSS)
        let markupFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["html", "vue"])
        for fileURL in markupFiles {
            let rel = LanguageEngineUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(rel) { continue }
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            var updated = applyResourcePathReplacements(original, resourceMappings: plan.resourceMappings)
            if plan.options.obfuscateJS {
                updated = transformScriptBlocks(in: updated, relPath: rel, plan: plan, explicitJSMap: explicitJSMap, systemSymbols: systemSymbols, warnings: &warnings)
            }
            if plan.options.compressHTMLCSSJS {
                updated = Self.minifyHTMLAndInlineStyles(updated)
            }
            if updated != original {
                try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                transformedFiles.append(rel)
            }
        }

        // 3. Minify .css files
        if plan.options.compressHTMLCSSJS {
            let cssFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["css"])
            for cssURL in cssFiles {
                let rel = LanguageEngineUtilities.relativePath(of: cssURL, from: projectRoot)
                if whitelist.isPathWhitelisted(rel) { continue }
                guard let original = try? String(contentsOf: cssURL, encoding: .utf8) else { continue }
                let updated = Self.minifyCSS(applyResourcePathReplacements(original, resourceMappings: plan.resourceMappings))
                if updated != original {
                    try updated.write(to: cssURL, atomically: true, encoding: .utf8)
                    transformedFiles.append(rel)
                }
            }
        }

        // 4. Sync manifest.json relative asset/page references (preserving manifest.json entry keys)
        let jsonFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["json"])
        for jsonURL in jsonFiles where jsonURL.lastPathComponent == "manifest.json" {
            let rel = LanguageEngineUtilities.relativePath(of: jsonURL, from: projectRoot)
            guard !plan.resourceMappings.isEmpty,
                  let original = try? String(contentsOf: jsonURL, encoding: .utf8) else { continue }
            let updated = applyResourcePathReplacements(original, resourceMappings: plan.resourceMappings)
            if updated != original {
                try updated.write(to: jsonURL, atomically: true, encoding: .utf8)
                transformedFiles.append(rel)
            }
        }

        return SourceTransformResult(
            transformedFiles: Array(Set(transformedFiles)).sorted(),
            symbolMappingsApplied: appliedMappings,
            codableTypesPatched: [],
            bridgedSymbolsSynced: [],
            warnings: warnings
        )
    }

    // MARK: - Helpers

    private func extractScriptBlocks(from markup: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<script\b[^>]*>([\s\S]*?)</script>"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = markup as NSString
        return regex.matches(in: markup, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }

    private func transformScriptBlocks(
        in markup: String,
        relPath: String,
        plan: SourceTransformPlan,
        explicitJSMap: [String: String],
        systemSymbols: SystemSymbolFilter,
        warnings: inout [String]
    ) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(<script\b[^>]*>)([\s\S]*?)(</script>)"#,
            options: [.caseInsensitive]
        ) else {
            return markup
        }
        let ns = markup as NSString
        let matches = regex.matches(in: markup, range: NSRange(location: 0, length: ns.length))
        var result = markup
        for m in matches.reversed() {
            let bodyRange = m.range(at: 2)
            let body = ns.substring(with: bodyRange)
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let config = JSObfuscationConfig(
                renameIdentifiers: plan.options.renameMethods || plan.options.renameLocalVariables || plan.options.renameClasses,
                encryptStrings: plan.options.encryptStrings,
                stripComments: plan.options.stripComments,
                minify: plan.options.compressHTMLCSSJS,
                seed: plan.obfuscationSeed + ":" + relPath,
                explicitSymbolMap: explicitJSMap,
                preservedIdentifiers: Self.uniAppLifecycleHooks,
                preservedStrings: Self.protectedStrings(in: body),
                useExternalCLIIfAvailable: plan.options.preferExternalJSObfuscator,
                validateWithJavaScriptCore: !relPath.lowercased().hasSuffix(".vue")
            )
            do {
                let res = try jsObfuscator.obfuscate(source: body, config: config, systemSymbols: systemSymbols)
                if let swiftRange = Range(bodyRange, in: result) {
                    result.replaceSubrange(swiftRange, with: res.code)
                }
            } catch {
                warnings.append("Script block obfuscation warning in \(relPath): \(error.localizedDescription)")
            }
        }
        return result
    }

    public static func minifyCSS(_ css: String) -> String {
        var out = ""
        let chars = Array(css)
        var i = 0
        var lastWasSpace = false
        while i < chars.count {
            if chars[i] == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                i = min(chars.count, i + 2)
                continue
            }
            if chars[i] == "\"" || chars[i] == "'" {
                let q = chars[i]
                out.append(q)
                i += 1
                while i < chars.count {
                    out.append(chars[i])
                    if chars[i] == "\\" && i + 1 < chars.count {
                        out.append(chars[i + 1])
                        i += 2
                        continue
                    }
                    if chars[i] == q { i += 1; break }
                    i += 1
                }
                lastWasSpace = false
                continue
            }
            if chars[i].isWhitespace {
                lastWasSpace = true
                i += 1
                continue
            }
            if lastWasSpace, let prev = out.last, !"{}:;,>~+".contains(prev), !"{}:;,>~+".contains(chars[i]) {
                out.append(" ")
            }
            lastWasSpace = false
            out.append(chars[i])
            i += 1
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func minifyHTMLAndInlineStyles(_ html: String) -> String {
        // Strip HTML comments (keeping conditional comments) and collapse inter-tag whitespace outside <script>
        var result = html
        if let commentRegex = try? NSRegularExpression(pattern: #"<!--(?!\[if)[\s\S]*?-->"#) {
            let ns = result as NSString
            result = commentRegex.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        if let spaceBetweenTags = try? NSRegularExpression(pattern: #">\s+<"#) {
            let ns = result as NSString
            result = spaceBetweenTags.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: ns.length), withTemplate: "><")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func applyResourcePathReplacements(_ text: String, resourceMappings: [ResourceMappingEntry]) -> String {
        var updated = text
        for rm in resourceMappings where rm.originalPath != rm.obfuscatedPath {
            updated = updated.replacingOccurrences(of: rm.originalPath, with: rm.obfuscatedPath)
            let origName = URL(fileURLWithPath: rm.originalPath).lastPathComponent
            let newName = URL(fileURLWithPath: rm.obfuscatedPath).lastPathComponent
            if origName != newName {
                updated = updated.replacingOccurrences(of: "\"\(origName)\"", with: "\"\(newName)\"")
                updated = updated.replacingOccurrences(of: "'\(origName)'", with: "'\(newName)'")
            }
        }
        return updated
    }

    private static func protectedStrings(in jsSource: String) -> Set<String> {
        // Protect string literals passed to webkit.messageHandlers.*.postMessage or JSExport hooks
        var protected = Set<String>()
        if let regex = try? NSRegularExpression(pattern: #"messageHandlers\.([A-Za-z_][A-Za-z0-9_]*)"#) {
            let ns = jsSource as NSString
            for m in regex.matches(in: jsSource, range: NSRange(location: 0, length: ns.length)) {
                protected.insert(ns.substring(with: m.range(at: 1)))
            }
        }
        return protected
    }

    static let uniAppLifecycleHooks: Set<String> = [
        "onLaunch", "onShow", "onHide", "onLoad", "onReady", "onUnload",
        "onPullDownRefresh", "onReachBottom", "onShareAppMessage",
        "onPageScroll", "onResize", "onTabItemTap", "onBackPress",
        "JSExport", "postMessage"
    ]
}
