import Foundation
import ProfileStore
import WorkbenchModels

enum CrashSymbolicator {
    private struct BinaryImageInfo {
        let name: String
        let baseAddress: UInt64
        let arch: String
        let uuid: String?
    }

    static func symbolicate(
        crashLogURL: URL,
        profileId: String = "",
        dsymURL: URL? = nil,
        mappingJSONURL: URL? = nil,
        database: ProfileDatabase? = nil
    ) throws -> SymbolicationResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: crashLogURL.path) else {
            throw WorkbenchError.fileNotFound(crashLogURL.path)
        }

        let rawContent = try String(contentsOf: crashLogURL, encoding: .utf8)
        var symbolMappings: [SymbolMappingEntry] = []
        var resourceMappings: [ResourceMappingEntry] = []

        if let mappingJSONURL {
            let loaded = try loadMappingsFromJSON(
                at: mappingJSONURL,
                fallbackProfileId: profileId.isEmpty ? "standalone" : profileId
            )
            symbolMappings.append(contentsOf: loaded.symbols)
            resourceMappings.append(contentsOf: loaded.resources)
        }

        if !profileId.isEmpty, let database {
            let dbSymbols = try database.listSymbolMappings(profileId: profileId, includeExcluded: true)
            let dbResources = try database.listResourceMappings(profileId: profileId)
            let existingObf = Set(symbolMappings.map(\.obfuscatedName))
            symbolMappings.append(contentsOf: dbSymbols.filter { !existingObf.contains($0.obfuscatedName) })
            let existingRes = Set(resourceMappings.map(\.obfuscatedPath))
            resourceMappings.append(contentsOf: dbResources.filter { !existingRes.contains($0.obfuscatedPath) })
        }

        let resolver = MappingResolver(symbolMappings: symbolMappings, resourceMappings: resourceMappings)
        let effectiveProfileId = profileId.isEmpty ? (mappingJSONURL?.lastPathComponent ?? "standalone") : profileId

        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") {
            return try symbolicateIPS(
                content: rawContent,
                crashFilePath: crashLogURL.path,
                profileId: effectiveProfileId,
                dsymURL: dsymURL,
                resolver: resolver
            )
        } else {
            return try symbolicateClassicCrash(
                content: rawContent,
                crashFilePath: crashLogURL.path,
                profileId: effectiveProfileId,
                dsymURL: dsymURL,
                resolver: resolver
            )
        }
    }

    static func loadMappingsFromJSON(
        at url: URL,
        fallbackProfileId: String = "standalone"
    ) throws -> (symbols: [SymbolMappingEntry], resources: [ResourceMappingEntry]) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw WorkbenchError.fileNotFound(url.path)
        }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()

        struct ExportedMappingPayload: Decodable {
            let profileId: String?
            let symbols: [SymbolMappingEntry]
            let resources: [ResourceMappingEntry]?
        }

        if let payload = try? decoder.decode(ExportedMappingPayload.self, from: data) {
            return (payload.symbols, payload.resources ?? [])
        }
        if let bundle = try? decoder.decode(PortableProfileBundle.self, from: data) {
            return (bundle.symbolMappings, bundle.resourceMappings)
        }
        if let entries = try? decoder.decode([SymbolMappingEntry].self, from: data) {
            return (entries, [])
        }
        if let dict = try? decoder.decode([String: String].self, from: data) {
            let entries = dict.compactMap { orig, obf -> SymbolMappingEntry? in
                let cleanOrig = orig.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanObf = obf.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanOrig.isEmpty, !cleanObf.isEmpty, cleanOrig != cleanObf else { return nil }
                return SymbolMappingEntry(
                    profileId: fallbackProfileId,
                    language: .objc,
                    symbolKind: cleanOrig.contains(":") ? .method : .class,
                    originalName: cleanOrig,
                    obfuscatedName: cleanObf,
                    excluded: false
                )
            }
            return (entries, [])
        }

        throw WorkbenchError.unsupportedFormat("Unsupported mapping JSON format at \(url.path)")
    }

    // MARK: - Classic .crash Format

    private static func symbolicateClassicCrash(
        content: String,
        crashFilePath: String,
        profileId: String,
        dsymURL: URL?,
        resolver: MappingResolver
    ) throws -> SymbolicationResult {
        let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let images = parseClassicBinaryImages(lines: lines)
        let primaryUUID = images.first(where: { $0.uuid != nil })?.uuid

        let frameRegex = try? NSRegularExpression(
            pattern: #"^\s*(\d+)\s+(\S+)\s+(0x[0-9a-fA-F]+)\s+(.+?)\s*$"#
        )

        struct ParsedLine {
            let lineIndex: Int
            let frameIndex: Int
            let binaryName: String
            let address: String
            let rawTail: String
            let rawSymbol: String
        }

        var parsedLines: [ParsedLine] = []
        for (idx, line) in lines.enumerated() {
            guard let frameRegex else { continue }
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = frameRegex.firstMatch(in: line, range: range),
                  let idxRange = Range(match.range(at: 1), in: line),
                  let binRange = Range(match.range(at: 2), in: line),
                  let addrRange = Range(match.range(at: 3), in: line),
                  let tailRange = Range(match.range(at: 4), in: line),
                  let frameIdx = Int(line[idxRange]) else {
                continue
            }
            let binName = String(line[binRange])
            let addr = String(line[addrRange])
            let tail = String(line[tailRange])
            let sym = stripTrailingOffset(tail)
            parsedLines.append(ParsedLine(
                lineIndex: idx,
                frameIndex: frameIdx,
                binaryName: binName,
                address: addr,
                rawTail: tail,
                rawSymbol: sym
            ))
        }

        // Batch atos lookups when dSYM is provided
        var atosResultsByLine: [Int: AtosResolvedFrame] = [:]
        if let dsymURL {
            var queriesByBinary: [String: [(lineIdx: Int, addr: String)]] = [:]
            for item in parsedLines {
                queriesByBinary[item.binaryName, default: []].append((item.lineIndex, item.address))
            }
            for (binName, queries) in queriesByBinary {
                if let img = images.first(where: { $0.name == binName }) ?? images.first,
                   let dwarfURL = resolveDwarfBinaryURL(dsymURL: dsymURL, binaryName: binName) {
                    let loadHex = String(format: "0x%llx", img.baseAddress)
                    let resolved = runAtos(
                        dwarfURL: dwarfURL,
                        arch: img.arch,
                        loadAddressHex: loadHex,
                        addresses: queries.map(\.addr)
                    )
                    for (offset, query) in queries.enumerated() where offset < resolved.count {
                        atosResultsByLine[query.lineIdx] = resolved[offset]
                    }
                }
            }
        }

        var frames: [StackFrameResult] = []
        var restoredLines = lines
        let parsedByLine = Dictionary(uniqueKeysWithValues: parsedLines.map { ($0.lineIndex, $0) })

        for lineIdx in lines.indices {
            guard let parsed = parsedByLine[lineIdx] else { continue }
            let atosInfo = atosResultsByLine[lineIdx]
            let effectiveObfSymbol: String
            if let atosSym = atosInfo?.symbol, !atosSym.isEmpty, !atosSym.hasPrefix("0x") {
                effectiveObfSymbol = atosSym
            } else {
                effectiveObfSymbol = parsed.rawSymbol
            }

            let restored = resolver.restore(
                obfuscatedSymbol: effectiveObfSymbol,
                atosFile: atosInfo?.file,
                atosLine: atosInfo?.line
            )

            let frame = StackFrameResult(
                rawLine: lines[lineIdx],
                frameIndex: parsed.frameIndex,
                binaryName: parsed.binaryName,
                address: parsed.address,
                obfuscatedSymbol: effectiveObfSymbol,
                restoredSymbol: restored.symbol,
                originalFile: restored.file,
                originalLine: restored.line
            )
            frames.append(frame)

            if let restoredSym = restored.symbol {
                var rebuilt = "\(String(format: "%-3d", parsed.frameIndex)) \(parsed.binaryName.padding(toLength: 28, withPad: " ", startingAt: 0)) \(parsed.address) \(restoredSym)"
                if let file = restored.file {
                    if let lineNum = restored.line {
                        rebuilt += " (\(file):\(lineNum))"
                    } else {
                        rebuilt += " (\(file))"
                    }
                }
                restoredLines[lineIdx] = rebuilt
            }
        }

        return SymbolicationResult(
            crashFilePath: crashFilePath,
            profileId: profileId,
            binaryUUID: primaryUUID,
            frames: frames,
            restoredText: restoredLines.joined(separator: "\n")
        )
    }

    private static func parseClassicBinaryImages(lines: [String]) -> [BinaryImageInfo] {
        var inSection = false
        var images: [BinaryImageInfo] = []
        let regex = try? NSRegularExpression(
            pattern: #"^\s*(0x[0-9a-fA-F]+)\s*-\s*0x[0-9a-fA-F]+\s+[+]?(\S+)\s+(\S+)\s+<([0-9a-fA-F-]+)>"#
        )

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("Binary Images:") {
                inSection = true
                continue
            }
            guard inSection, let regex else { continue }
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, range: range),
               let baseRange = Range(match.range(at: 1), in: line),
               let nameRange = Range(match.range(at: 2), in: line),
               let archRange = Range(match.range(at: 3), in: line),
               let uuidRange = Range(match.range(at: 4), in: line),
               let baseAddr = parseHexUInt64(String(line[baseRange])) {
                images.append(BinaryImageInfo(
                    name: String(line[nameRange]),
                    baseAddress: baseAddr,
                    arch: String(line[archRange]),
                    uuid: String(line[uuidRange])
                ))
            }
        }
        return images
    }

    // MARK: - Apple JSON .ips Format (v1 / v2)

    private static func symbolicateIPS(
        content: String,
        crashFilePath: String,
        profileId: String,
        dsymURL: URL?,
        resolver: MappingResolver
    ) throws -> SymbolicationResult {
        let nonEmptyLines = content
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var headerDict: [String: Any] = [:]
        var bodyDict: [String: Any] = [:]

        // Apple IPS v2 has 2 JSON documents: line 1 header, rest body. IPS v1 or single-doc is 1 JSON object.
        if nonEmptyLines.count >= 2,
           let line1Data = nonEmptyLines[0].data(using: .utf8),
           let h = try? JSONSerialization.jsonObject(with: line1Data) as? [String: Any],
           let restData = nonEmptyLines.dropFirst().joined(separator: "\n").data(using: .utf8),
           let b = try? JSONSerialization.jsonObject(with: restData) as? [String: Any] {
            headerDict = h
            bodyDict = b
        } else if let fullData = content.data(using: .utf8),
                  let single = try? JSONSerialization.jsonObject(with: fullData) as? [String: Any] {
            bodyDict = single
        } else {
            throw WorkbenchError.unsupportedFormat("Invalid .ips JSON crash log at \(crashFilePath)")
        }

        let usedImagesRaw = bodyDict["usedImages"] as? [[String: Any]] ?? []
        let usedImages: [BinaryImageInfo] = usedImagesRaw.map { dict in
            let name = (dict["name"] as? String) ?? (dict["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "<unknown>"
            let base: UInt64
            if let num = dict["base"] as? NSNumber {
                base = num.uint64Value
            } else if let hex = dict["base"] as? String, let parsed = parseHexUInt64(hex) {
                base = parsed
            } else {
                base = 0
            }
            let arch = (dict["arch"] as? String) ?? "arm64"
            let uuid = dict["uuid"] as? String
            return BinaryImageInfo(name: name, baseAddress: base, arch: arch, uuid: uuid)
        }

        let procName = (bodyDict["procName"] as? String) ?? (headerDict["app_name"] as? String)
        let primaryUUID = usedImages.first(where: { procName == nil || $0.name == procName })?.uuid
            ?? usedImages.first(where: { $0.uuid != nil })?.uuid

        struct RawIPSFrame {
            let threadLabel: String
            let frameIndex: Int
            let imageIndex: Int
            let imageName: String
            let baseAddress: UInt64
            let frameAddressHex: String
            let symbol: String
            let sourceFile: String?
            let sourceLine: Int?
        }

        var rawFrames: [RawIPSFrame] = []

        func collectFrames(from frameArray: [[String: Any]], threadLabel: String) {
            for (idx, f) in frameArray.enumerated() {
                let imgIdx = (f["imageIndex"] as? Int) ?? 0
                let imgInfo = (imgIdx >= 0 && imgIdx < usedImages.count) ? usedImages[imgIdx] : nil
                let imgName = imgInfo?.name ?? procName ?? "<unknown>"
                let baseAddr = imgInfo?.baseAddress ?? 0
                let imgOffset = (f["imageOffset"] as? NSNumber)?.uint64Value ?? 0
                let absAddr = baseAddr &+ imgOffset
                let addrHex = String(format: "0x%llx", absAddr)
                let sym = (f["symbol"] as? String) ?? addrHex
                let srcFile = f["sourceFile"] as? String
                let srcLine = f["sourceLine"] as? Int
                rawFrames.append(RawIPSFrame(
                    threadLabel: threadLabel,
                    frameIndex: idx,
                    imageIndex: imgIdx,
                    imageName: imgName,
                    baseAddress: baseAddr,
                    frameAddressHex: addrHex,
                    symbol: sym,
                    sourceFile: srcFile,
                    sourceLine: srcLine
                ))
            }
        }

        if let threads = bodyDict["threads"] as? [[String: Any]] {
            for (tIdx, thread) in threads.enumerated() {
                let triggered = (thread["triggered"] as? Bool) ?? false
                let label = triggered ? "Thread \(tIdx) Crashed" : "Thread \(tIdx)"
                if let tFrames = thread["frames"] as? [[String: Any]] {
                    collectFrames(from: tFrames, threadLabel: label)
                }
            }
        }
        if let excFrames = bodyDict["lastExceptionBacktrace"] as? [[String: Any]], !excFrames.isEmpty {
            collectFrames(from: excFrames, threadLabel: "Last Exception Backtrace")
        }

        // Batch atos lookups for IPS frames if dSYM is supplied
        var atosResultsByFramePos: [Int: AtosResolvedFrame] = [:]
        if let dsymURL {
            var queriesByImage: [Int: [(pos: Int, addr: String)]] = [:]
            for (pos, rf) in rawFrames.enumerated() where rf.baseAddress > 0 {
                queriesByImage[rf.imageIndex, default: []].append((pos, rf.frameAddressHex))
            }
            for (imgIdx, queries) in queriesByImage {
                let imgInfo = (imgIdx >= 0 && imgIdx < usedImages.count) ? usedImages[imgIdx] : nil
                let binName = imgInfo?.name ?? procName ?? ""
                if let imgInfo,
                   let dwarfURL = resolveDwarfBinaryURL(dsymURL: dsymURL, binaryName: binName) {
                    let loadHex = String(format: "0x%llx", imgInfo.baseAddress)
                    let resolved = runAtos(
                        dwarfURL: dwarfURL,
                        arch: imgInfo.arch,
                        loadAddressHex: loadHex,
                        addresses: queries.map(\.addr)
                    )
                    for (offset, q) in queries.enumerated() where offset < resolved.count {
                        atosResultsByFramePos[q.pos] = resolved[offset]
                    }
                }
            }
        }

        var frames: [StackFrameResult] = []
        var textLines: [String] = []
        if let appName = procName {
            textLines.append("Process: \(appName)")
        }
        if let primaryUUID {
            textLines.append("Binary UUID: \(primaryUUID)")
        }

        var currentLabel = ""
        for (pos, rf) in rawFrames.enumerated() {
            if rf.threadLabel != currentLabel {
                currentLabel = rf.threadLabel
                textLines.append("")
                textLines.append("\(currentLabel):")
            }
            let atosInfo = atosResultsByFramePos[pos]
            let effectiveObfSymbol: String
            if let atosSym = atosInfo?.symbol, !atosSym.isEmpty, !atosSym.hasPrefix("0x") {
                effectiveObfSymbol = atosSym
            } else {
                effectiveObfSymbol = rf.symbol
            }

            let restored = resolver.restore(
                obfuscatedSymbol: effectiveObfSymbol,
                atosFile: atosInfo?.file ?? rf.sourceFile,
                atosLine: atosInfo?.line ?? rf.sourceLine
            )

            let rawLine = "\(rf.frameIndex)   \(rf.imageName)   \(rf.frameAddressHex) \(rf.symbol)"
            frames.append(StackFrameResult(
                rawLine: rawLine,
                frameIndex: rf.frameIndex,
                binaryName: rf.imageName,
                address: rf.frameAddressHex,
                obfuscatedSymbol: effectiveObfSymbol,
                restoredSymbol: restored.symbol,
                originalFile: restored.file,
                originalLine: restored.line
            ))

            var formatted = "\(String(format: "%-3d", rf.frameIndex)) \(rf.imageName.padding(toLength: 24, withPad: " ", startingAt: 0)) \(rf.frameAddressHex) \(restored.symbol ?? effectiveObfSymbol)"
            if let file = restored.file {
                if let lineNum = restored.line {
                    formatted += " (\(file):\(lineNum))"
                } else {
                    formatted += " (\(file))"
                }
            }
            textLines.append(formatted)
        }

        return SymbolicationResult(
            crashFilePath: crashFilePath,
            profileId: profileId,
            binaryUUID: primaryUUID,
            frames: frames,
            restoredText: textLines.joined(separator: "\n")
        )
    }

    // MARK: - atos & Swift Demangle Helpers

    private struct AtosResolvedFrame {
        let symbol: String
        let file: String?
        let line: Int?
    }

    private static func resolveDwarfBinaryURL(dsymURL: URL, binaryName: String) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dsymURL.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue {
            return dsymURL
        }
        let dwarfDir = dsymURL.appendingPathComponent("Contents/Resources/DWARF", isDirectory: true)
        let exact = dwarfDir.appendingPathComponent(binaryName, isDirectory: false)
        if fm.fileExists(atPath: exact.path) {
            return exact
        }
        if let children = try? fm.contentsOfDirectory(at: dwarfDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
           let first = children.first {
            return first
        }
        return nil
    }

    private static func runAtos(
        dwarfURL: URL,
        arch: String,
        loadAddressHex: String,
        addresses: [String]
    ) -> [AtosResolvedFrame] {
        guard !addresses.isEmpty else { return [] }
        let normalizedArch = arch.isEmpty ? "arm64" : arch
        let args = ["-arch", normalizedArch, "-o", dwarfURL.path, "-l", loadAddressHex] + addresses
        guard let out = try? AuditProcessRunner.run("/usr/bin/atos", arguments: args),
              out.exitCode == 0 else {
            return []
        }

        let lines = out.stdout
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

        return lines.prefix(addresses.count).map { parseAtosLine($0) }
    }

    private static func parseAtosLine(_ line: String) -> AtosResolvedFrame {
        // Examples:
        // -[MeadowRegistry countGardensPebbles:] (in OrchardProbe) (OrchardCatalog.m:18)
        // main (in TestBin) (main.swift:5)
        var working = line
        var parsedFile: String?
        var parsedLine: Int?

        if working.hasSuffix(")"), let openIdx = working.lastIndex(of: "(") {
            let inner = String(working[working.index(after: openIdx)..<working.index(before: working.endIndex)])
            if !inner.hasPrefix("in "), let colonIdx = inner.lastIndex(of: ":") {
                let filePart = String(inner[..<colonIdx])
                let linePart = String(inner[inner.index(after: colonIdx)...])
                if let ln = Int(linePart) {
                    parsedFile = filePart
                    parsedLine = ln
                    working = String(working[..<openIdx]).trimmingCharacters(in: .whitespaces)
                }
            }
        }

        if working.hasSuffix(")"), let openIdx = working.lastIndex(of: "(") {
            let inner = String(working[working.index(after: openIdx)..<working.index(before: working.endIndex)])
            if inner.hasPrefix("in ") {
                working = String(working[..<openIdx]).trimmingCharacters(in: .whitespaces)
            }
        }

        return AtosResolvedFrame(symbol: working, file: parsedFile, line: parsedLine)
    }

    private static func demangleSwiftIfNeeded(_ symbol: String) -> String {
        let trimmed = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("$s") || trimmed.hasPrefix("_$s") || trimmed.hasPrefix("$S") || trimmed.hasPrefix("_$S") else {
            return trimmed
        }
        if let out = try? AuditProcessRunner.run("/usr/bin/xcrun", arguments: ["swift-demangle", "--compact", trimmed]),
           out.exitCode == 0 {
            let demangled = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !demangled.isEmpty {
                return demangled
            }
        }
        return trimmed
    }

    // MARK: - ProfileDatabase Mapping Restoration

    private struct MappingResolver {
        let orderedPairs: [(obfuscated: String, original: String, entry: SymbolMappingEntry)]
        let fileMap: [String: String]

        init(symbolMappings: [SymbolMappingEntry], resourceMappings: [ResourceMappingEntry]) {
            var pairs: [(String, String, SymbolMappingEntry)] = []
            for entry in symbolMappings where !entry.obfuscatedName.isEmpty && entry.obfuscatedName != entry.originalName {
                pairs.append((entry.obfuscatedName, entry.originalName, entry))
            }
            // Replace longer tokens first so partial prefixes don't corrupt longer symbols
            self.orderedPairs = pairs.sorted { $0.0.count > $1.0.count }

            var files: [String: String] = [:]
            for res in resourceMappings where !res.obfuscatedPath.isEmpty {
                files[res.obfuscatedPath] = res.originalPath
                let base = URL(fileURLWithPath: res.obfuscatedPath).lastPathComponent
                if files[base] == nil {
                    files[base] = res.originalPath
                }
            }
            self.fileMap = files
        }

        func restore(
            obfuscatedSymbol: String,
            atosFile: String?,
            atosLine: Int?
        ) -> (symbol: String?, file: String?, line: Int?) {
            let demangled = demangleSwiftIfNeeded(obfuscatedSymbol)
            var restored = demangled
            var matchedEntry: SymbolMappingEntry?

            for pair in orderedPairs {
                if restored == pair.obfuscated {
                    restored = pair.original
                    matchedEntry = pair.entry
                    break
                }
                if let replaced = replaceIdentifierToken(pair.obfuscated, with: pair.original, in: restored), replaced != restored {
                    restored = replaced
                    if matchedEntry == nil {
                        matchedEntry = pair.entry
                    }
                }
            }

            var finalFile = atosFile
            if let file = atosFile {
                if let orig = fileMap[file] {
                    finalFile = orig
                } else {
                    let base = URL(fileURLWithPath: file).lastPathComponent
                    if let orig = fileMap[base] {
                        finalFile = orig
                    }
                }
            } else if let entryFile = matchedEntry?.sourceFile {
                finalFile = entryFile
            }

            let finalLine = atosLine ?? matchedEntry.flatMap { $0.sourceLine.map(Int.init) }
            return (restored, finalFile, finalLine)
        }

        private func replaceIdentifierToken(_ token: String, with replacement: String, in text: String) -> String? {
            guard text.contains(token) else { return nil }
            let escaped = NSRegularExpression.escapedPattern(for: token)
            // ObjC selectors may end with ':' which is not a word char, so handle trailing ':' cleanly
            let pattern: String
            if token.hasSuffix(":") {
                pattern = "(?<![A-Za-z0-9_])\(escaped)"
            } else {
                pattern = "(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
            }
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                return text.replacingOccurrences(of: token, with: replacement)
            }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            let safeRep = NSRegularExpression.escapedTemplate(for: replacement)
            return regex.stringByReplacingMatches(in: text, range: range, withTemplate: safeRep)
        }
    }

    // MARK: - String Helpers

    private static func stripTrailingOffset(_ tail: String) -> String {
        if let plusRange = tail.range(of: " + ", options: .backwards) {
            let suffix = tail[plusRange.upperBound...].trimmingCharacters(in: .whitespaces)
            if Int(suffix) != nil {
                return String(tail[..<plusRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        return tail.trimmingCharacters(in: .whitespaces)
    }

    private static func parseHexUInt64(_ hex: String) -> UInt64? {
        let clean = hex.lowercased().hasPrefix("0x") ? String(hex.dropFirst(2)) : hex
        return UInt64(clean, radix: 16)
    }
}
