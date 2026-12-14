import BinaryIPAPipeline
import CryptoKit
import Foundation
import ProjectAndAssetSync
import WorkbenchModels

struct AuditSymbolLists: Sendable {
    let appleObjCClasses: Set<String>
    let appleObjCSelectors: Set<String>
    let appleSwiftSymbols: Set<String>
    let thirdPartySDKPrefixes: [String]

    static let shared: AuditSymbolLists = {
        let classes = loadLineSet(fileName: "apple_objc_classes.txt")
        let selectors = loadLineSet(fileName: "apple_objc_selectors.txt")
        let swiftSyms = loadLineSet(fileName: "apple_swift_symbols.txt")
        let sdkPrefixes = loadLineArray(fileName: "third_party_sdk_prefixes.txt")
        return AuditSymbolLists(
            appleObjCClasses: classes,
            appleObjCSelectors: selectors,
            appleSwiftSymbols: swiftSyms,
            thirdPartySDKPrefixes: sdkPrefixes
        )
    }()

    private static func loadLineSet(fileName: String) -> Set<String> {
        Set(loadLineArray(fileName: fileName))
    }

    private static func loadLineArray(fileName: String) -> [String] {
        guard let url = try? ResourceLocator.systemSymbolListURL(named: fileName),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return content
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private static let applePrefixes: [String] = [
        "NS", "UI", "CG", "CF", "CA", "CI", "SK", "WK", "AV", "CL",
        "MK", "UN", "CN", "EK", "CK", "MTL", "PH", "LA", "OS_", "_NS", "_UI"
    ]

    private static let runtimeGlueSymbols: Set<String> = [
        "main", "_main", "__mh_execute_header", "mh_execute_header",
        ".cxx_destruct", ".cxx_construct", "window", "setWindow:",
        "application:didFinishLaunchingWithOptions:",
        "applicationWillResignActive:", "applicationDidEnterBackground:",
        "applicationWillEnterForeground:", "applicationDidBecomeActive:",
        "applicationWillTerminate:", "scene:willConnectToSession:options:"
    ]

    func isSystemOrRuntimeSymbol(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count >= 2 else { return true }

        let normalized = trimmed.hasPrefix("_") ? String(trimmed.dropFirst()) : trimmed

        if Self.runtimeGlueSymbols.contains(trimmed) || Self.runtimeGlueSymbols.contains(normalized) {
            return true
        }
        if trimmed.hasPrefix("_OBJC_") || trimmed.hasPrefix("OBJC_") ||
           trimmed.hasPrefix("___swift_") || trimmed.hasPrefix("__swift_") ||
           trimmed.hasPrefix("_$s") || trimmed.hasPrefix("$s") ||
           trimmed.hasPrefix("_$S") || trimmed.hasPrefix("$S") ||
           trimmed.hasPrefix("__Z") || trimmed.hasPrefix("_Z") ||
           trimmed.hasPrefix("l_OBJC_") || trimmed.hasPrefix("radr://") {
            return true
        }
        if appleObjCClasses.contains(normalized) || appleObjCSelectors.contains(normalized) || appleSwiftSymbols.contains(normalized) {
            return true
        }
        for prefix in Self.applePrefixes where normalized.hasPrefix(prefix) {
            if normalized.count > prefix.count {
                return true
            }
        }
        return false
    }

    func isThirdPartySDKSymbol(_ raw: String) -> Bool {
        let normalized = raw.hasPrefix("_") ? String(raw.dropFirst()) : raw
        let lower = normalized.lowercased()
        for prefix in thirdPartySDKPrefixes where !prefix.isEmpty {
            if normalized.hasPrefix(prefix) || lower.hasPrefix(prefix.lowercased()) {
                return true
            }
        }
        return false
    }
}

enum DiffAndRiskAnalyzer {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]
    private static let sourceExtensions: Set<String> = ["swift", "m", "mm", "h", "c", "cpp", "cc", "cxx", "js", "ts", "tsx", "dart", "cs", "lua"]
    private static let textScanExtensions: Set<String> = ["js", "json", "strings", "txt", "plist", "swift", "m", "mm", "h", "c", "cpp", "dart", "cs", "lua"]

    static func compare(
        baseline baselineInput: ResolvedAuditInput,
        target targetInput: ResolvedAuditInput,
        options: AuditCompareOptions
    ) throws -> (metrics: DiffMetrics, residualRisks: [ResidualRiskItem]) {
        let lists = AuditSymbolLists.shared

        // 1. File Tree Diff (D_file)
        let baseFiles = collectRegularFileHashes(under: baselineInput.rootURL, kind: baselineInput.kind)
        let targetFiles = collectRegularFileHashes(under: targetInput.rootURL, kind: targetInput.kind)

        let allPaths = Set(baseFiles.keys).union(targetFiles.keys).sorted()
        var fileEntries: [FileDiffEntry] = []
        fileEntries.reserveCapacity(allPaths.count)
        var changedFilesCount = 0

        for relPath in allPaths {
            let bHash = baseFiles[relPath]
            let tHash = targetFiles[relPath]
            let status: String
            let changed: Bool
            if let bHash, let tHash {
                if bHash == tHash {
                    status = "unchanged"
                    changed = false
                } else {
                    status = "modified"
                    changed = true
                }
            } else if bHash == nil {
                status = "added"
                changed = true
            } else {
                status = "removed"
                changed = true
            }
            if changed {
                changedFilesCount += 1
            }
            fileEntries.append(FileDiffEntry(
                relativePath: relPath,
                baselineSHA256: bHash,
                targetSHA256: tHash,
                changed: changed,
                status: status
            ))
        }

        let baseKeySet = Set(baseFiles.keys)
        let targetKeySet = Set(targetFiles.keys)
        let pathUnionCount = baseKeySet.union(targetKeySet).count
        let pathIntersectionCount = baseKeySet.intersection(targetKeySet).count
        let pathJaccardDist = pathUnionCount == 0 ? 0.0 : 1.0 - Double(pathIntersectionCount) / Double(pathUnionCount)
        let contentMismatchRatio = pathUnionCount == 0 ? 0.0 : Double(changedFilesCount) / Double(pathUnionCount)
        let fileDiffScore = clamp01(0.3 * pathJaccardDist + 0.7 * contentMismatchRatio)

        // 2. Symbol Diff (D_sym) & CFG Diff (D_cfg)
        let baseMachOs = try inspectMachOs(for: baselineInput)
        let targetMachOs = try inspectMachOs(for: targetInput)

        let baseSymData: ExtractedSymbolInfo
        let targetSymData: ExtractedSymbolInfo
        if !baseMachOs.isEmpty || !targetMachOs.isEmpty {
            baseSymData = extractBusinessSymbols(
                from: baseMachOs,
                rootURL: baselineInput.rootURL,
                lists: lists,
                excludeThirdParty: options.excludeThirdPartySDK
            )
            targetSymData = extractBusinessSymbols(
                from: targetMachOs,
                rootURL: targetInput.rootURL,
                lists: lists,
                excludeThirdParty: options.excludeThirdPartySDK
            )
        } else {
            baseSymData = extractSourceSymbols(
                under: baselineInput.rootURL,
                lists: lists,
                excludeThirdParty: options.excludeThirdPartySDK
            )
            targetSymData = extractSourceSymbols(
                under: targetInput.rootURL,
                lists: lists,
                excludeThirdParty: options.excludeThirdPartySDK
            )
        }

        let baseSymSet = baseSymData.allSymbols
        let targetSymSet = targetSymData.allSymbols
        let symUnionCount = baseSymSet.union(targetSymSet).count
        let symInterCount = baseSymSet.intersection(targetSymSet).count
        let symbolDiffScore = symUnionCount == 0 ? 0.0 : clamp01(1.0 - Double(symInterCount) / Double(symUnionCount))
        let matchedSymbolsCount = baseSymSet.count
        let changedSymbolsCount = baseSymSet.subtracting(targetSymSet).count

        // 3. CFG Diff (D_cfg)
        let cfgDiffScore: Double
        if !baseMachOs.isEmpty || !targetMachOs.isEmpty {
            cfgDiffScore = computeMachOCFGDiffScore(baseline: baseMachOs, target: targetMachOs)
        } else {
            cfgDiffScore = computeSourceCFGDiffScore(baselineRoot: baselineInput.rootURL, targetRoot: targetInput.rootURL)
        }

        // 4. Image Diff (D_img)
        let imageDiffScore = computeImageDiffScore(
            baselineRoot: baselineInput.rootURL,
            baseFiles: baseFiles,
            targetRoot: targetInput.rootURL,
            targetFiles: targetFiles
        )

        let overall = min(100.0, max(0.0, 100.0 * (
            0.25 * fileDiffScore +
            0.35 * symbolDiffScore +
            0.25 * cfgDiffScore +
            0.15 * imageDiffScore
        )))

        let symbolEntries = buildSymbolDiffEntries(baseline: baseSymData, target: targetSymData)

        let metrics = DiffMetrics(
            fileDiffScore: fileDiffScore,
            symbolDiffScore: symbolDiffScore,
            cfgDiffScore: cfgDiffScore,
            imageDiffScore: imageDiffScore,
            overallDiffScore: overall,
            totalBaselineFiles: baseFiles.count,
            changedFilesCount: changedFilesCount,
            fileEntries: fileEntries,
            symbolEntries: symbolEntries,
            matchedSymbolsCount: matchedSymbolsCount,
            changedSymbolsCount: changedSymbolsCount
        )

        // 5. Residual Risks
        let residualRisks = detectResidualRisks(
            baselineSymbols: baseSymData,
            targetSymbols: targetSymData,
            baseFiles: baseFiles,
            targetFiles: targetFiles,
            targetRoot: targetInput.rootURL,
            knownOldPrefixes: options.knownOldPrefixes
        )

        return (metrics, residualRisks)
    }

    // MARK: - File Enumeration

    static func collectRegularFileHashes(under rootURL: URL, kind: AuditInputKind) -> [String: String] {
        let fm = FileManager.default
        var results: [String: String] = [:]
        let standardizedRoot = rootURL.standardizedFileURL

        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return results
        }

        while let itemURL = enumerator.nextObject() as? URL {
            let name = itemURL.lastPathComponent
            if name == ".DS_Store" {
                continue
            }
            if kind == .sourceDirectory && (name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata") {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isRegularFile == true else { continue }

            let relPath = relativePath(of: itemURL, from: standardizedRoot)
            if !relPath.isEmpty, let data = try? Data(contentsOf: itemURL, options: [.mappedIfSafe]) {
                results[relPath] = sha256Hex(of: data)
            }
        }
        return results
    }

    // MARK: - Symbol Extraction

    struct ExtractedSymbolInfo {
        var classes: [String: String] = [:]      // symbol -> location
        var selectors: [String: String] = [:]    // symbol -> location
        var swiftTypes: [String: String] = [:]   // symbol -> location
        var cstrings: [String: String] = [:]     // string -> location
        var definedSymbols: [String: String] = [:]

        var allSymbols: Set<String> {
            var set = Set<String>()
            set.formUnion(classes.keys)
            set.formUnion(selectors.keys)
            set.formUnion(swiftTypes.keys)
            set.formUnion(definedSymbols.keys)
            set.formUnion(cstrings.keys)
            return set
        }
    }

    private struct InspectedMachO {
        let relativePath: String
        let result: MachOInspectionResult
    }

    private static func inspectMachOs(for input: ResolvedAuditInput) throws -> [InspectedMachO] {
        var out: [InspectedMachO] = []
        for exeURL in input.machOExecutables {
            let inspection = try MachOInspector.inspect(at: exeURL)
            let rel = relativePath(of: exeURL, from: input.rootURL)
            out.append(InspectedMachO(relativePath: rel.isEmpty ? exeURL.lastPathComponent : rel, result: inspection))
        }
        return out
    }

    private static func extractBusinessSymbols(
        from binaries: [InspectedMachO],
        rootURL: URL,
        lists: AuditSymbolLists,
        excludeThirdParty: Bool
    ) -> ExtractedSymbolInfo {
        var info = ExtractedSymbolInfo()

        func keep(_ sym: String) -> Bool {
            if lists.isSystemOrRuntimeSymbol(sym) { return false }
            if excludeThirdParty && lists.isThirdPartySDKSymbol(sym) { return false }
            return true
        }

        for binary in binaries {
            let loc = binary.relativePath
            for cls in binary.result.allObjCClasses where keep(cls) {
                info.classes[cls] = loc
            }
            for sel in binary.result.allObjCSelectors where keep(sel) {
                info.selectors[sel] = loc
            }
            for sw in binary.result.allSwiftTypeNames where keep(sw) {
                info.swiftTypes[sw] = loc
            }
            for def in binary.result.allDefinedSymbols {
                let normalized = def.hasPrefix("_") ? String(def.dropFirst()) : def
                if keep(normalized) {
                    info.definedSymbols[normalized] = loc
                }
            }
            for cstr in binary.result.allCStrings {
                if isMeaningfulBusinessCString(cstr), keep(cstr) {
                    info.cstrings[cstr] = loc
                }
            }
        }
        return info
    }

    private static func isMeaningfulBusinessCString(_ s: String) -> Bool {
        guard s.count >= 3, s.count <= 256 else { return false }
        if s.contains("%@") || s.contains("%d") || s.contains("%s") || s.contains("%ld") {
            return false
        }
        if s.hasPrefix("@\"") || s.hasPrefix("T@\"") || s.hasPrefix("v16@0:8") || s.hasPrefix("v24@0:8") {
            return false
        }
        return s.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    private static func extractSourceSymbols(
        under rootURL: URL,
        lists: AuditSymbolLists,
        excludeThirdParty: Bool
    ) -> ExtractedSymbolInfo {
        var info = ExtractedSymbolInfo()
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return info
        }
        let classRegex = try? NSRegularExpression(pattern: #"\b(?:class|struct|enum|protocol|@interface|@implementation)\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        let funcRegex = try? NSRegularExpression(pattern: #"\b(?:func)\s+([A-Za-z_][A-Za-z0-9_]*)"#)

        while let fileURL = enumerator.nextObject() as? URL {
            let name = fileURL.lastPathComponent
            if name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata" {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isRegularFile == true else { continue }
            guard sourceExtensions.contains(fileURL.pathExtension.lowercased()),
                  let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                continue
            }
            let rel = relativePath(of: fileURL, from: rootURL)
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let classRegex {
                for match in classRegex.matches(in: text, range: range) {
                    if let r = Range(match.range(at: 1), in: text) {
                        let sym = String(text[r])
                        if !lists.isSystemOrRuntimeSymbol(sym) && (!excludeThirdParty || !lists.isThirdPartySDKSymbol(sym)) {
                            info.classes[sym] = rel
                        }
                    }
                }
            }
            if let funcRegex {
                for match in funcRegex.matches(in: text, range: range) {
                    if let r = Range(match.range(at: 1), in: text) {
                        let sym = String(text[r])
                        if !lists.isSystemOrRuntimeSymbol(sym) && (!excludeThirdParty || !lists.isThirdPartySDKSymbol(sym)) {
                            info.selectors[sym] = rel
                        }
                    }
                }
            }
        }
        return info
    }

    // MARK: - CFG Diff (D_cfg)

    private static func computeMachOCFGDiffScore(baseline: [InspectedMachO], target: [InspectedMachO]) -> Double {
        let baseArchs = baseline.compactMap(\.result.primaryArchitecture)
        let targetArchs = target.compactMap(\.result.primaryArchitecture)

        if baseArchs.isEmpty && targetArchs.isEmpty {
            return 0.0
        }
        if baseArchs.isEmpty || targetArchs.isEmpty {
            return 1.0
        }

        // 1. __TEXT,__text size ratio delta
        let baseTextSize = baseArchs.reduce(UInt64(0)) { $0 + $1.textSectionSize }
        let targetTextSize = targetArchs.reduce(UInt64(0)) { $0 + $1.textSectionSize }
        let maxText = max(baseTextSize, targetTextSize)
        let sizeDelta = maxText == 0 ? 0.0 : Double(abs(Int64(baseTextSize) - Int64(targetTextSize))) / Double(maxText)

        // 2. LC_FUNCTION_STARTS size histogram + function count delta
        let baseFuncSizes = extractFunctionSizes(from: baseArchs)
        let targetFuncSizes = extractFunctionSizes(from: targetArchs)
        let funcHistDist = computeFunctionHistogramDistance(baseSizes: baseFuncSizes, targetSizes: targetFuncSizes)

        // 3. 4-byte instruction word 3-gram Jaccard distance
        let baseNGrams = extractInstructionNGrams(from: baseArchs)
        let targetNGrams = extractInstructionNGrams(from: targetArchs)
        let ngramUnion = baseNGrams.union(targetNGrams).count
        let ngramInter = baseNGrams.intersection(targetNGrams).count
        let ngramDist = ngramUnion == 0 ? 0.0 : 1.0 - Double(ngramInter) / Double(ngramUnion)

        return clamp01(0.25 * sizeDelta + 0.25 * funcHistDist + 0.50 * ngramDist)
    }

    private static func extractFunctionSizes(from archs: [MachOArchitectureSummary]) -> [UInt64] {
        var sizes: [UInt64] = []
        for arch in archs {
            let starts = arch.functionStarts.sorted()
            guard !starts.isEmpty else { continue }
            for idx in 0..<(starts.count - 1) {
                let delta = starts[idx + 1] >= starts[idx] ? (starts[idx + 1] - starts[idx]) : 0
                if delta > 0 { sizes.append(delta) }
            }
            if let textSec = arch.sections.first(where: { $0.segmentName == "__TEXT" && $0.sectionName == "__text" }),
               let last = starts.last {
                let textEnd = textSec.vmAddress &+ textSec.size
                if textEnd > last {
                    sizes.append(textEnd - last)
                }
            }
        }
        return sizes
    }

    private static func computeFunctionHistogramDistance(baseSizes: [UInt64], targetSizes: [UInt64]) -> Double {
        let maxCount = max(baseSizes.count, targetSizes.count)
        if maxCount == 0 { return 0.0 }
        if baseSizes.isEmpty || targetSizes.isEmpty { return 1.0 }

        func histogram(_ sizes: [UInt64]) -> [Double] {
            var bins = [Int](repeating: 0, count: 8)
            for size in sizes {
                let idx: Int
                switch size {
                case 0...16: idx = 0
                case 17...32: idx = 1
                case 33...64: idx = 2
                case 65...128: idx = 3
                case 129...256: idx = 4
                case 257...512: idx = 5
                case 513...1024: idx = 6
                default: idx = 7
                }
                bins[idx] += 1
            }
            let total = Double(sizes.count)
            return bins.map { Double($0) / total }
        }

        let h1 = histogram(baseSizes)
        let h2 = histogram(targetSizes)
        var l1 = 0.0
        for i in 0..<8 {
            l1 += abs(h1[i] - h2[i])
        }
        let histDist = min(1.0, 0.5 * l1)
        let countDelta = Double(abs(baseSizes.count - targetSizes.count)) / Double(maxCount)
        return clamp01(0.5 * histDist + 0.5 * countDelta)
    }

    private struct InstructionNGram: Hashable {
        let w0: UInt32
        let w1: UInt32
        let w2: UInt32
    }

    private static func extractInstructionNGrams(from archs: [MachOArchitectureSummary]) -> Set<InstructionNGram> {
        var result = Set<InstructionNGram>()
        let maxSampleCount = 25_000
        for arch in archs {
            let words = arch.textInstructionWords
            guard !words.isEmpty else { continue }
            if words.count < 3 {
                result.insert(InstructionNGram(
                    w0: words[0],
                    w1: words.count > 1 ? words[1] : 0,
                    w2: 0
                ))
                continue
            }
            let totalWindows = words.count - 2
            let strideStep = max(1, totalWindows / maxSampleCount)
            var i = 0
            while i < totalWindows {
                result.insert(InstructionNGram(w0: words[i], w1: words[i + 1], w2: words[i + 2]))
                i += strideStep
            }
        }
        return result
    }

    private static func computeSourceCFGDiffScore(baselineRoot: URL, targetRoot: URL) -> Double {
        let baseTokens = collectControlFlowTokens(under: baselineRoot)
        let targetTokens = collectControlFlowTokens(under: targetRoot)
        let unionCount = baseTokens.union(targetTokens).count
        let interCount = baseTokens.intersection(targetTokens).count
        return unionCount == 0 ? 0.0 : clamp01(1.0 - Double(interCount) / Double(unionCount))
    }

    private static func collectControlFlowTokens(under rootURL: URL) -> Set<String> {
        let fm = FileManager.default
        var tokens = Set<String>()
        guard let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return tokens
        }
        while let fileURL = enumerator.nextObject() as? URL {
            let name = fileURL.lastPathComponent
            if name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata" {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isRegularFile == true,
                  sourceExtensions.contains(fileURL.pathExtension.lowercased()),
                  let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                continue
            }
            let rel = relativePath(of: fileURL, from: rootURL)
            for (idx, line) in text.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("if ") || trimmed.hasPrefix("for ") || trimmed.hasPrefix("while ") ||
                   trimmed.hasPrefix("switch ") || trimmed.hasPrefix("guard ") || trimmed.hasPrefix("return ") {
                    tokens.insert("\(rel):\(idx):\(trimmed)")
                }
            }
        }
        return tokens
    }

    // MARK: - Image Diff (D_img)

    private static func computeImageDiffScore(
        baselineRoot: URL,
        baseFiles: [String: String],
        targetRoot: URL,
        targetFiles: [String: String]
    ) -> Double {
        let baseImages = baseFiles.keys.filter { isImageFile($0) }
        let targetImages = targetFiles.keys.filter { isImageFile($0) }
        let allImages = Set(baseImages).union(targetImages).sorted()
        guard !allImages.isEmpty else { return 0.0 }

        var shaDiffSum = 0.0
        var dhashDiffSum = 0.0

        for relPath in allImages {
            let bSHA = baseFiles[relPath]
            let tSHA = targetFiles[relPath]

            if let bSHA, let tSHA {
                let shaChanged = (bSHA != tSHA) ? 1.0 : 0.0
                shaDiffSum += shaChanged

                if bSHA == tSHA {
                    dhashDiffSum += 0.0
                } else {
                    let bURL = baselineRoot.appendingPathComponent(relPath, isDirectory: false)
                    let tURL = targetRoot.appendingPathComponent(relPath, isDirectory: false)
                    if let bData = try? Data(contentsOf: bURL),
                       let tData = try? Data(contentsOf: tURL),
                       let bHash = ImageMutator.computeDHash(data: bData),
                       let tHash = ImageMutator.computeDHash(data: tData) {
                        let dist = Double((bHash ^ tHash).nonzeroBitCount) / 64.0
                        dhashDiffSum += dist
                    } else {
                        dhashDiffSum += shaChanged
                    }
                }
            } else {
                shaDiffSum += 1.0
                dhashDiffSum += 1.0
            }
        }

        let avgShaRatio = shaDiffSum / Double(allImages.count)
        let avgDHash = dhashDiffSum / Double(allImages.count)
        return clamp01(0.5 * avgShaRatio + 0.5 * avgDHash)
    }

    // MARK: - Residual Risks

    private static func detectResidualRisks(
        baselineSymbols: ExtractedSymbolInfo,
        targetSymbols: ExtractedSymbolInfo,
        baseFiles: [String: String],
        targetFiles: [String: String],
        targetRoot: URL,
        knownOldPrefixes: [String]
    ) -> [ResidualRiskItem] {
        var items: [ResidualRiskItem] = []
        var seen = Set<String>()

        func addItem(_ item: ResidualRiskItem) {
            let key = "\(item.kind)::\(item.identifier)::\(item.location)"
            if seen.insert(key).inserted {
                items.append(item)
            }
        }

        // Unchanged business classes & Swift types
        for (cls, loc) in baselineSymbols.classes where targetSymbols.classes[cls] != nil {
            addItem(ResidualRiskItem(
                kind: "symbol",
                identifier: cls,
                location: targetSymbols.classes[cls] ?? loc,
                reason: "Business class remained unchanged between baseline and target"
            ))
        }
        for (swType, loc) in baselineSymbols.swiftTypes where targetSymbols.swiftTypes[swType] != nil {
            addItem(ResidualRiskItem(
                kind: "symbol",
                identifier: swType,
                location: targetSymbols.swiftTypes[swType] ?? loc,
                reason: "Swift nominal type remained unchanged between baseline and target"
            ))
        }

        // Unchanged business selectors
        for (sel, loc) in baselineSymbols.selectors where targetSymbols.selectors[sel] != nil {
            addItem(ResidualRiskItem(
                kind: "symbol",
                identifier: sel,
                location: targetSymbols.selectors[sel] ?? loc,
                reason: "Business selector remained unchanged between baseline and target"
            ))
        }

        // Known old prefixes in target symbols/cstrings/text files
        let normalizedPrefixes = knownOldPrefixes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !normalizedPrefixes.isEmpty {
            let allTargetTokens: [(String, String)] =
                targetSymbols.classes.map { ($0.key, $0.value) } +
                targetSymbols.swiftTypes.map { ($0.key, $0.value) } +
                targetSymbols.selectors.map { ($0.key, $0.value) } +
                targetSymbols.cstrings.map { ($0.key, $0.value) }

            for (token, loc) in allTargetTokens {
                for prefix in normalizedPrefixes where token.hasPrefix(prefix) || token.localizedCaseInsensitiveContains(prefix) {
                    addItem(ResidualRiskItem(
                        kind: "string",
                        identifier: token,
                        location: loc,
                        reason: "Target retains known old prefix '\(prefix)'"
                    ))
                }
            }

            for relPath in targetFiles.keys.sorted() {
                let ext = URL(fileURLWithPath: relPath).pathExtension.lowercased()
                guard textScanExtensions.contains(ext) else { continue }
                let fileURL = targetRoot.appendingPathComponent(relPath, isDirectory: false)
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
                for prefix in normalizedPrefixes where content.contains(prefix) {
                    addItem(ResidualRiskItem(
                        kind: "string",
                        identifier: prefix,
                        location: relPath,
                        reason: "Text/resource file contains known old prefix '\(prefix)'"
                    ))
                }
            }
        }

        // Unchanged images
        for (relPath, bSHA) in baseFiles where isImageFile(relPath) {
            if let tSHA = targetFiles[relPath], bSHA == tSHA {
                addItem(ResidualRiskItem(
                    kind: "resource",
                    identifier: relPath,
                    location: relPath,
                    reason: "Image asset SHA-256 remained unchanged"
                ))
            }
        }

        return items.sorted {
            if $0.kind != $1.kind { return $0.kind < $1.kind }
            if $0.identifier != $1.identifier { return $0.identifier < $1.identifier }
            return $0.location < $1.location
        }
    }

    // MARK: - Symbol-Level Diff Matrix

    private static func buildSymbolDiffEntries(
        baseline: ExtractedSymbolInfo,
        target: ExtractedSymbolInfo
    ) -> [SymbolDiffEntry] {
        var entries: [SymbolDiffEntry] = []
        let categories: [(name: String, base: [String: String], tgt: [String: String])] = [
            ("objc_class", baseline.classes, target.classes),
            ("objc_selector", baseline.selectors, target.selectors),
            ("swift_type", baseline.swiftTypes, target.swiftTypes),
            ("c_symbol", baseline.definedSymbols, target.definedSymbols)
        ]

        for cat in categories {
            let allKeys = Set(cat.base.keys).union(cat.tgt.keys).sorted()
            for sym in allKeys {
                let inBase = cat.base[sym]
                let inTarget = cat.tgt[sym]
                if let loc = inBase, inTarget == nil {
                    entries.append(SymbolDiffEntry(symbolName: sym, category: cat.name, status: "removed", location: loc))
                } else if inBase == nil, let loc = inTarget {
                    entries.append(SymbolDiffEntry(symbolName: sym, category: cat.name, status: "added", location: loc))
                } else if let loc = inTarget ?? inBase {
                    entries.append(SymbolDiffEntry(symbolName: sym, category: cat.name, status: "unchanged", location: loc))
                }
            }
        }
        return entries
    }

    // MARK: - Helpers

    private static func isImageFile(_ path: String) -> Bool {
        imageExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
    }

    static func relativePath(of fileURL: URL, from rootURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath == rootPath { return "" }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if filePath.hasPrefix(prefix) {
            return String(filePath.dropFirst(prefix.count))
        }
        return fileURL.lastPathComponent
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1.0, max(0.0, value))
    }
}
