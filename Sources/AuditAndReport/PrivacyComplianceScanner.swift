import BinaryIPAPipeline
import Foundation
import ProjectAndAssetSync
import WorkbenchModels

enum PrivacyComplianceScanner {
    private struct PrivateAPIsSpec: Decodable {
        struct Entry: Decodable {
            let name: String
            let kind: String
            let severity: String
            let appStoreRejected: Bool
            let reason: String
        }
        let symbols: [Entry]
        let privateFrameworkPathPatterns: [String]
    }

    private struct RequiredReasonsSpec: Decodable {
        struct Category: Decodable {
            let category: String
            let displayName: String
            let symbols: [String]
            let validReasons: [String]
        }
        let categories: [Category]
    }

    private static let textExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cpp", "cc", "cxx",
        "js", "ts", "tsx", "dart", "cs", "lua", "json", "strings", "txt", "plist"
    ]
    private static let codeExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cpp", "cc", "cxx",
        "js", "ts", "tsx", "dart", "cs", "lua"
    ]

    private static let usageDescriptionTriggers: [(frameworkOrSymbol: String, plistKey: String)] = [
        ("AVCaptureDevice", "NSCameraUsageDescription"),
        ("AVAudioRecorder", "NSMicrophoneUsageDescription"),
        ("AVAudioSessionCategoryRecord", "NSMicrophoneUsageDescription"),
        ("AVAudioSessionCategoryPlayAndRecord", "NSMicrophoneUsageDescription"),
        ("requestRecordPermission", "NSMicrophoneUsageDescription"),
        ("CLLocationManager", "NSLocationWhenInUseUsageDescription"),
        ("PHPhotoLibrary", "NSPhotoLibraryUsageDescription"),
        ("CNContactStore", "NSContactsUsageDescription"),
        ("CBCentralManager", "NSBluetoothAlwaysUsageDescription"),
        ("LAContext", "NSFaceIDUsageDescription")
    ]

    private static let sensitiveKeywords: [String] = [
        "jailbreak", "cydia", "frida", "mobilesubstrate", "cycript",
        "debug_backdoor", "staging_secret", "internal_admin_token", "bypass_auth"
    ]

    static func scan(
        target targetInput: ResolvedAuditInput,
        tier: ComplianceTier,
        knownOldPrefixes: [String]
    ) throws -> PrivacyAuditResult {
        let privateSpec = loadPrivateAPIsSpec()
        let requiredReasonsSpec = loadRequiredReasonsSpec()
        let sdkPrefixes = AuditSymbolLists.shared.thirdPartySDKPrefixes

        var findings: [PrivacyFinding] = []
        var seenFindingKeys = Set<String>()
        var detectedSDKs = Set<String>()
        var checkedUsageDescriptions = Set<String>()
        var checkedRequiredReasonAPIs = Set<String>()

        func addFinding(_ finding: PrivacyFinding) {
            let key = "\(finding.category.rawValue)::\(finding.severity.rawValue)::\(finding.identifier)::\(finding.filePath)"
            if seenFindingKeys.insert(key).inserted {
                findings.append(finding)
            }
        }

        // Collect all Mach-O symbols & strings if bundle
        var allSymbolsAndImports: [(symbol: String, location: String)] = []
        var allCStrings: [(value: String, location: String)] = []

        for exeURL in targetInput.machOExecutables {
            let rel = DiffAndRiskAnalyzer.relativePath(of: exeURL, from: targetInput.rootURL)
            let loc = rel.isEmpty ? exeURL.lastPathComponent : rel
            if let info = try? MachOInspector.inspect(at: exeURL) {
                for sym in info.allImportedSymbols {
                    let clean = sym.hasPrefix("_") ? String(sym.dropFirst()) : sym
                    allSymbolsAndImports.append((clean, loc))
                }
                for sym in info.allDefinedSymbols {
                    let clean = sym.hasPrefix("_") ? String(sym.dropFirst()) : sym
                    allSymbolsAndImports.append((clean, loc))
                }
                for cls in info.allObjCClasses {
                    allSymbolsAndImports.append((cls, loc))
                }
                for sel in info.allObjCSelectors {
                    allSymbolsAndImports.append((sel, loc))
                }
                for sw in info.allSwiftTypeNames {
                    allSymbolsAndImports.append((sw, loc))
                }
                for cstr in info.allCStrings {
                    allCStrings.append((cstr, loc))
                }
            }
        }

        // Scan Frameworks/ directory for 3rd-party SDKs
        let frameworksDir = targetInput.rootURL.appendingPathComponent("Frameworks", isDirectory: true)
        if let fwItems = try? FileManager.default.contentsOfDirectory(at: frameworksDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for fw in fwItems {
                let stem = fw.deletingPathExtension().lastPathComponent
                for sdkPrefix in sdkPrefixes where stem.localizedCaseInsensitiveContains(sdkPrefix) {
                    detectedSDKs.insert(sdkPrefix)
                    addFinding(PrivacyFinding(
                        category: .thirdPartySDK,
                        severity: .info,
                        identifier: sdkPrefix,
                        filePath: DiffAndRiskAnalyzer.relativePath(of: fw, from: targetInput.rootURL),
                        message: "Detected embedded third-party SDK '\(fw.lastPathComponent)'."
                    ))
                }
            }
        }

        // Collect Info.plist usage descriptions & PrivacyInfo.xcprivacy declarations
        var declaredUsageKeys = Set<String>()
        var declaredPrivacyTypes: [String: Set<String>] = [:] // category -> set of reasons
        var privacyManifestPaths: [String] = []

        if targetInput.kind == .sourceDirectory,
           let pbx = try? PbxprojSynchronizer.resolvePbxprojURL(targetInput.rootURL),
           let pbxText = try? String(contentsOf: pbx, encoding: .utf8) {
            // Capture Xcode 13+ INFOPLIST_KEY_NS*UsageDescription settings when GENERATE_INFOPLIST_FILE = YES
            if let regex = try? NSRegularExpression(pattern: #"INFOPLIST_KEY_(NS[A-Za-z]+UsageDescription)"#) {
                let range = NSRange(pbxText.startIndex..<pbxText.endIndex, in: pbxText)
                for match in regex.matches(in: pbxText, range: range) {
                    if let r = Range(match.range(at: 1), in: pbxText) {
                        let key = String(pbxText[r])
                        declaredUsageKeys.insert(key)
                        checkedUsageDescriptions.insert(key)
                    }
                }
            }
        }

        let allFiles = enumerateFiles(under: targetInput.rootURL, kind: targetInput.kind)
        var codeContents: [(relPath: String, content: String)] = []
        var textContents: [(relPath: String, content: String)] = []

        for fileURL in allFiles {
            let relPath = DiffAndRiskAnalyzer.relativePath(of: fileURL, from: targetInput.rootURL)
            let fileName = fileURL.lastPathComponent
            let ext = fileURL.pathExtension.lowercased()

            if fileName == "Info.plist" || ext == "plist" {
                if let data = try? Data(contentsOf: fileURL),
                   let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                    for (k, v) in dict where k.hasPrefix("NS") && k.hasSuffix("UsageDescription") {
                        checkedUsageDescriptions.insert(k)
                        if let str = v as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            declaredUsageKeys.insert(k)
                        } else {
                            addFinding(PrivacyFinding(
                                category: .missingUsageDescription,
                                severity: .warning,
                                identifier: k,
                                filePath: relPath,
                                message: "Usage description key '\(k)' in \(relPath) is empty."
                            ))
                        }
                    }
                }
            }

            if fileName == "PrivacyInfo.xcprivacy" {
                privacyManifestPaths.append(relPath)
                if let data = try? Data(contentsOf: fileURL),
                   let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                   let apiTypes = dict["NSPrivacyAccessedAPITypes"] as? [[String: Any]] {
                    for entry in apiTypes {
                        if let cat = entry["NSPrivacyAccessedAPIType"] as? String, !cat.isEmpty {
                            let reasons = (entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [])
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            declaredPrivacyTypes[cat, default: []].formUnion(reasons)
                        }
                    }
                }
            }

            if textExtensions.contains(ext), let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                textContents.append((relPath, content))
                if codeExtensions.contains(ext) {
                    codeContents.append((relPath, content))
                }
            }
        }

        // 1. Old Prefix Residues
        let cleanPrefixes = knownOldPrefixes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for prefix in cleanPrefixes {
            for (sym, loc) in allSymbolsAndImports where sym.hasPrefix(prefix) || sym.localizedCaseInsensitiveContains(prefix) {
                addFinding(PrivacyFinding(
                    category: .residualPrefix,
                    severity: .warning,
                    identifier: sym,
                    filePath: loc,
                    message: "Symbol '\(sym)' still matches old prefix '\(prefix)'."
                ))
            }
            for (cstr, loc) in allCStrings where cstr.contains(prefix) {
                addFinding(PrivacyFinding(
                    category: .residualPrefix,
                    severity: .warning,
                    identifier: cstr,
                    filePath: loc,
                    message: "String '\(cstr)' still contains old prefix '\(prefix)'."
                ))
            }
            for (relPath, content) in textContents where content.contains(prefix) {
                addFinding(PrivacyFinding(
                    category: .residualPrefix,
                    severity: .warning,
                    identifier: prefix,
                    filePath: relPath,
                    message: "File '\(relPath)' contains residual old prefix '\(prefix)'."
                ))
            }
        }

        // 2. Private APIs (Mach-O symbols, cstrings, private framework paths, source code)
        if let privateSpec {
            let symbolLookup = Dictionary(uniqueKeysWithValues: privateSpec.symbols.map { ($0.name, $0) })
            let hasSuspiciousDynamicLookupTarget = allCStrings.contains { pair in
                pair.value == "ptrace" || privateSpec.privateFrameworkPathPatterns.contains { pair.value.contains($0) }
            }

            for (sym, loc) in allSymbolsAndImports {
                if let entry = symbolLookup[sym] {
                    // Swift/Darwin runtime links `dlsym` by default in normal App Store binaries;
                    // only flag Mach-O imported `dlsym` when paired with suspicious private targets.
                    if entry.name == "dlsym" && !hasSuspiciousDynamicLookupTarget {
                        continue
                    }
                    let sev = resolvePrivateAPISeverity(entry: entry, tier: tier)
                    addFinding(PrivacyFinding(
                        category: .privateAPI,
                        severity: sev,
                        identifier: entry.name,
                        filePath: loc,
                        message: entry.reason
                    ))
                }
            }

            for (cstr, loc) in allCStrings {
                if let entry = symbolLookup[cstr], entry.appStoreRejected {
                    let sev = resolvePrivateAPISeverity(entry: entry, tier: tier)
                    addFinding(PrivacyFinding(
                        category: .privateAPI,
                        severity: sev,
                        identifier: entry.name,
                        filePath: loc,
                        message: "Binary string literal references private API '\(entry.name)': \(entry.reason)"
                    ))
                }
                for pattern in privateSpec.privateFrameworkPathPatterns where cstr.contains(pattern) {
                    addFinding(PrivacyFinding(
                        category: .privateAPI,
                        severity: tier == .appstoreCompliant ? .critical : .warning,
                        identifier: pattern,
                        filePath: loc,
                        message: "References private framework path pattern '\(pattern)'."
                    ))
                }
            }

            for (relPath, content) in codeContents {
                for entry in privateSpec.symbols where entry.appStoreRejected || entry.name == "ptrace" || entry.name == "sysctl" {
                    if containsWord(entry.name, in: content) {
                        let sev = resolvePrivateAPISeverity(entry: entry, tier: tier)
                        addFinding(PrivacyFinding(
                            category: .privateAPI,
                            severity: sev,
                            identifier: entry.name,
                            filePath: relPath,
                            message: entry.reason
                        ))
                    }
                }
                if content.contains("PT_DENY_ATTACH") {
                    addFinding(PrivacyFinding(
                        category: .privateAPI,
                        severity: tier == .appstoreCompliant ? .critical : .warning,
                        identifier: "PT_DENY_ATTACH",
                        filePath: relPath,
                        message: "PT_DENY_ATTACH anti-debug constant triggers App Store rejection."
                    ))
                }
                for pattern in privateSpec.privateFrameworkPathPatterns where content.contains(pattern) {
                    addFinding(PrivacyFinding(
                        category: .privateAPI,
                        severity: tier == .appstoreCompliant ? .critical : .warning,
                        identifier: pattern,
                        filePath: relPath,
                        message: "Source references private framework path '\(pattern)'."
                    ))
                }
            }
        }

        // 3. Hardcoded Secrets, Private Keys, Hardcoded IPs & Sensitive Keywords
        let secretPatterns: [(label: String, pattern: String, severity: PrivacySeverity)] = [
            ("PrivateKey", #"-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----"#, .critical),
            ("AWSAccessKey", #"\bAKIA[0-9A-Z]{16}\b"#, .critical),
            ("GitHubToken", #"\bghp_[A-Za-z0-9]{36}\b"#, .critical),
            ("HardcodedSecretAssignment", #"(?i)\b(?:api_secret|client_secret|private_token|secret_key)\b\s*[:=]\s*["'][^"']{8,}["']"#, .critical),
            ("HardcodedHTTPURL", #"http://\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?"#, .warning)
        ]

        let compiledSecretRegexes = secretPatterns.compactMap { spec -> (String, NSRegularExpression, PrivacySeverity)? in
            guard let regex = try? NSRegularExpression(pattern: spec.pattern) else { return nil }
            return (spec.label, regex, spec.severity)
        }
        let ipv4Regex = try? NSRegularExpression(pattern: #"^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$"#)

        for (cstr, loc) in allCStrings {
            for (label, regex, sev) in compiledSecretRegexes {
                let range = NSRange(cstr.startIndex..<cstr.endIndex, in: cstr)
                if regex.firstMatch(in: cstr, range: range) != nil {
                    addFinding(PrivacyFinding(
                        category: .hardcodedSecret,
                        severity: sev,
                        identifier: label,
                        filePath: loc,
                        message: "Hardcoded secret/endpoint pattern (\(label)) detected in binary string."
                    ))
                }
            }
            if let ipv4Regex {
                let range = NSRange(cstr.startIndex..<cstr.endIndex, in: cstr)
                if ipv4Regex.firstMatch(in: cstr, range: range) != nil,
                   cstr != "127.0.0.1", cstr != "0.0.0.0", cstr != "255.255.255.255" {
                    addFinding(PrivacyFinding(
                        category: .hardcodedSecret,
                        severity: .warning,
                        identifier: cstr,
                        filePath: loc,
                        message: "Hardcoded IPv4 address '\(cstr)' found in binary strings."
                    ))
                }
            }
            let lower = cstr.lowercased()
            for kw in sensitiveKeywords where lower.contains(kw) {
                addFinding(PrivacyFinding(
                    category: .sensitiveKeyword,
                    severity: .warning,
                    identifier: kw,
                    filePath: loc,
                    message: "Sensitive/anti-analysis keyword '\(kw)' detected in binary string."
                ))
            }
        }

        for (relPath, content) in textContents {
            let range = NSRange(content.startIndex..<content.endIndex, in: content)
            for (label, regex, sev) in compiledSecretRegexes {
                if regex.firstMatch(in: content, range: range) != nil {
                    addFinding(PrivacyFinding(
                        category: .hardcodedSecret,
                        severity: sev,
                        identifier: label,
                        filePath: relPath,
                        message: "Hardcoded secret/endpoint pattern (\(label)) detected in \(relPath)."
                    ))
                }
            }
            let lower = content.lowercased()
            for kw in sensitiveKeywords where lower.contains(kw) {
                addFinding(PrivacyFinding(
                    category: .sensitiveKeyword,
                    severity: .warning,
                    identifier: kw,
                    filePath: relPath,
                    message: "Sensitive keyword '\(kw)' detected in \(relPath)."
                ))
            }
        }

        // 4. Third-Party SDK Detection (Mach-O symbols & explicit source imports)
        let importRegex = try? NSRegularExpression(
            pattern: #"(?:^|\n)\s*(?:@testable\s+)?(?:import|@import)\s+([A-Za-z0-9_]+)|#import\s*<([A-Za-z0-9_]+)/"#
        )
        for (sym, loc) in allSymbolsAndImports {
            for sdkPrefix in sdkPrefixes where sdkPrefix.count >= 4 && sym.hasPrefix(sdkPrefix) {
                detectedSDKs.insert(sdkPrefix)
                addFinding(PrivacyFinding(
                    category: .thirdPartySDK,
                    severity: .info,
                    identifier: sdkPrefix,
                    filePath: loc,
                    message: "Detected third-party SDK symbol prefix '\(sdkPrefix)'."
                ))
            }
        }
        let sdkPrefixSet = Set(sdkPrefixes)
        for (relPath, content) in codeContents {
            if let importRegex {
                let ns = content as NSString
                let matches = importRegex.matches(in: content, range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    let modName: String
                    if m.range(at: 1).location != NSNotFound {
                        modName = ns.substring(with: m.range(at: 1))
                    } else if m.range(at: 2).location != NSNotFound {
                        modName = ns.substring(with: m.range(at: 2))
                    } else {
                        continue
                    }
                    if sdkPrefixSet.contains(modName) {
                        detectedSDKs.insert(modName)
                        addFinding(PrivacyFinding(
                            category: .thirdPartySDK,
                            severity: .info,
                            identifier: modName,
                            filePath: relPath,
                            message: "Detected third-party SDK import '\(modName)' in \(relPath)."
                        ))
                    }
                }
            }
        }

        // 5. Usage Descriptions Completeness
        for trigger in usageDescriptionTriggers {
            let triggeredInBinary = allSymbolsAndImports.contains { $0.symbol.contains(trigger.frameworkOrSymbol) }
            let triggeredInCode = codeContents.contains { containsWord(trigger.frameworkOrSymbol, in: $0.content) }
            if triggeredInBinary || triggeredInCode {
                checkedUsageDescriptions.insert(trigger.plistKey)
                if !declaredUsageKeys.contains(trigger.plistKey) {
                    addFinding(PrivacyFinding(
                        category: .missingUsageDescription,
                        severity: tier == .appstoreCompliant ? .critical : .warning,
                        identifier: trigger.plistKey,
                        filePath: "Info.plist",
                        message: "Uses '\(trigger.frameworkOrSymbol)' without '\(trigger.plistKey)' in Info.plist."
                    ))
                }
            }
        }

        // 6. PrivacyInfo.xcprivacy Required Reason APIs
        if let requiredReasonsSpec {
            let importedSet = Set(allSymbolsAndImports.map(\.symbol))
            for cat in requiredReasonsSpec.categories {
                var matchedSymbols: [String] = []
                for sym in cat.symbols {
                    if importedSet.contains(sym) || importedSet.contains("\(sym):") {
                        matchedSymbols.append(sym)
                    } else if codeContents.contains(where: { containsWord(sym, in: $0.content) }) {
                        matchedSymbols.append(sym)
                    }
                }
                if !matchedSymbols.isEmpty {
                    checkedRequiredReasonAPIs.insert(cat.category)
                    let declaredReasons = declaredPrivacyTypes[cat.category] ?? []
                    let validSet = Set(cat.validReasons)
                    let hasValidReason = !declaredReasons.intersection(validSet).isEmpty || (!declaredReasons.isEmpty && validSet.isEmpty)
                    if !hasValidReason {
                        let manifestLoc = privacyManifestPaths.first ?? "PrivacyInfo.xcprivacy"
                        let detailReason = privacyManifestPaths.isEmpty
                            ? "PrivacyInfo.xcprivacy is missing"
                            : "PrivacyInfo.xcprivacy does not declare a valid reason for \(cat.category)"
                        addFinding(PrivacyFinding(
                            category: .missingPrivacyManifest,
                            severity: tier == .appstoreCompliant ? .critical : .warning,
                            identifier: cat.category,
                            filePath: manifestLoc,
                            message: "Detected Required Reason API (\(matchedSymbols.joined(separator: ", "))) — \(detailReason)."
                        ))
                    }
                }
            }
        }

        let sortedFindings = findings.sorted {
            if $0.severity != $1.severity {
                return severityRank($0.severity) > severityRank($1.severity)
            }
            if $0.category != $1.category {
                return $0.category.rawValue < $1.category.rawValue
            }
            return $0.identifier < $1.identifier
        }

        return PrivacyAuditResult(
            warningCount: sortedFindings.filter { $0.severity == .warning }.count,
            criticalCount: sortedFindings.filter { $0.severity == .critical }.count,
            findings: sortedFindings,
            detectedThirdPartySDKs: detectedSDKs.sorted(),
            checkedUsageDescriptions: checkedUsageDescriptions.sorted(),
            checkedRequiredReasonAPIs: checkedRequiredReasonAPIs.sorted()
        )
    }

    // MARK: - Helpers

    private static func resolvePrivateAPISeverity(entry: PrivateAPIsSpec.Entry, tier: ComplianceTier) -> PrivacySeverity {
        if tier == .enterpriseHardened {
            switch entry.name {
            case "ptrace", "dlsym", "dlopen":
                return .warning
            case "sysctl":
                return .info
            default:
                return entry.appStoreRejected ? .warning : .info
            }
        }
        switch entry.severity.lowercased() {
        case "critical": return .critical
        case "warning": return .warning
        default: return .info
        }
    }

    private static func severityRank(_ severity: PrivacySeverity) -> Int {
        switch severity {
        case .critical: return 3
        case .warning: return 2
        case .info: return 1
        }
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        guard let regex = try? NSRegularExpression(pattern: "\\b\(escaped)\\b") else {
            return text.contains(word)
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func loadPrivateAPIsSpec() -> PrivateAPIsSpec? {
        guard let url = try? ResourceLocator.systemSymbolListURL(named: "private_apis.json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(PrivateAPIsSpec.self, from: data)
    }

    private static func loadRequiredReasonsSpec() -> RequiredReasonsSpec? {
        guard let url = try? ResourceLocator.systemSymbolListURL(named: "privacy_required_reasons.json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(RequiredReasonsSpec.self, from: data)
    }

    private static func enumerateFiles(under rootURL: URL, kind: AuditInputKind) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }
        var urls: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == ".DS_Store" { continue }
            if kind == .sourceDirectory && (name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata") {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals?.isRegularFile == true {
                urls.append(url)
            }
        }
        return urls.sorted { $0.path < $1.path }
    }
}
