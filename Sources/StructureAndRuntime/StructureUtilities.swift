import CryptoKit
import Foundation
import WorkbenchModels

public struct ProcessRunResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

enum StructureUtilities {
    static let ignoredDirectoryNames: Set<String> = [
        ".git", ".build", ".swiftpm", "DerivedData", "node_modules", "Pods",
        "Carthage", "build", ".dart_tool", ".gradle", ".idea", ".vscode",
        "xcuserdata"
    ]

    static func enumerateRegularFiles(
        in root: URL,
        extensions: Set<String>? = nil,
        skipDirectories: Set<String> = ignoredDirectoryNames
    ) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [URL] = []
        while let itemURL = enumerator.nextObject() as? URL {
            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                let name = itemURL.lastPathComponent
                if skipDirectories.contains(name)
                    || name.hasSuffix(".xcarchive")
                    || name.hasSuffix(".xcodeproj")
                    || name.hasSuffix(".xcworkspace")
                    || name.hasSuffix(".framework")
                    || name.hasSuffix(".xcframework")
                    || name.hasSuffix(".dSYM")
                    || name.hasSuffix(".xcassets") {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            if let extensions {
                guard extensions.contains(itemURL.pathExtension.lowercased()) else { continue }
            }
            files.append(itemURL)
        }
        return files.sorted { $0.path < $1.path }
    }

    static func relativePath(of fileURL: URL, from rootURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath == rootPath {
            return "."
        }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if filePath.hasPrefix(prefix) {
            return String(filePath.dropFirst(prefix.count))
        }
        return fileURL.lastPathComponent
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFile url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return sha256Hex(of: data)
    }

    static func runProcess(
        executablePath: String,
        arguments: [String],
        currentDirectory: URL? = nil
    ) throws -> ProcessRunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        DeveloperToolchain.apply(to: process)
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let stdout = String(data: outBox.data, encoding: .utf8) ?? ""
        let stderr = String(data: errBox.data, encoding: .utf8) ?? ""
        return ProcessRunResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    static func resolveSDKPath(sdk: String) throws -> String {
        let out = try runProcess(
            executablePath: "/usr/bin/xcrun",
            arguments: ["--sdk", sdk, "--show-sdk-path"]
        )
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard out.exitCode == 0, !trimmed.isEmpty else {
            throw WorkbenchError.compilerInvocationFailed(tool: "xcrun --sdk \(sdk)", exitCode: out.exitCode, stderr: out.stderr)
        }
        return trimmed
    }

    static func sanitizeCSymbol(_ raw: String) -> String {
        let scalars = raw.unicodeScalars.map { s -> Character in
            let v = s.value
            if (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || v == 95 {
                return Character(s)
            }
            return "_"
        }
        let str = String(scalars)
        if str.isEmpty { return "sym" }
        if let first = str.first, first.isNumber {
            return "S_\(str)"
        }
        return str
    }

    static func findMatchingBrace(in chars: [Character], openIndex: Int) -> Int? {
        guard openIndex >= 0 && openIndex < chars.count && chars[openIndex] == "{" else { return nil }
        var depth = 0
        var i = openIndex
        while i < chars.count {
            let c = chars[i]
            if c == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    i += 2
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2
                    continue
                }
            }
            if c == "\"" {
                i = skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if c == "'" {
                i = skipSingleQuoted(in: chars, startIndex: i)
                continue
            }
            if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    static func skipQuotedString(in chars: [Character], startIndex: Int) -> Int {
        // Handles "..." and Swift multiline """..."""
        if startIndex + 2 < chars.count && chars[startIndex] == "\"" && chars[startIndex + 1] == "\"" && chars[startIndex + 2] == "\"" {
            var i = startIndex + 3
            while i + 2 < chars.count {
                if chars[i] == "\\" {
                    i += 2
                    continue
                }
                if chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                    return i + 3
                }
                i += 1
            }
            return chars.count
        }
        var i = startIndex + 1
        while i < chars.count {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == "\"" {
                return i + 1
            }
            i += 1
        }
        return chars.count
    }

    static func skipSingleQuoted(in chars: [Character], startIndex: Int) -> Int {
        var i = startIndex + 1
        while i < chars.count {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == "'" {
                return i + 1
            }
            if chars[i] == "\n" {
                return i + 1
            }
            i += 1
        }
        return chars.count
    }

    static func matchWord(in chars: [Character], at index: Int, word: String) -> Bool {
        let wordChars = Array(word)
        guard index >= 0 && index + wordChars.count <= chars.count else { return false }
        for k in 0..<wordChars.count where chars[index + k] != wordChars[k] {
            return false
        }
        if index > 0 && (chars[index - 1].isLetter || chars[index - 1].isNumber || chars[index - 1] == "_") {
            return false
        }
        let after = index + wordChars.count
        if after < chars.count && (chars[after].isLetter || chars[after].isNumber || chars[after] == "_") {
            return false
        }
        return true
    }

    /// Returns closed brace ranges `[openBraceIndex ..< closeBraceIndex + 1]` for Swift `protocol` bodies.
    static func swiftProtocolBodyRanges(in chars: [Character]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "\"" {
                i = skipQuotedString(in: chars, startIndex: i)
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
            if matchWord(in: chars, at: i, word: "protocol") {
                var scan = i + 8
                while scan < chars.count && chars[scan] != "{" && chars[scan] != ";" && chars[scan] != "}" {
                    if chars[scan] == "\"" {
                        scan = skipQuotedString(in: chars, startIndex: scan)
                        continue
                    }
                    scan += 1
                }
                if scan < chars.count && chars[scan] == "{" {
                    if let close = findMatchingBrace(in: chars, openIndex: scan) {
                        ranges.append(scan..<(close + 1))
                        i = close + 1
                        continue
                    }
                }
            }
            i += 1
        }
        return ranges
    }

    /// Scans forward from a `func` keyword to find the function body's opening `{`,
    /// returning `nil` for bodyless protocol/interface declarations (stopping at `}`, `;`, or next declaration).
    static func findSwiftFunctionBodyOpenBrace(in chars: [Character], funcKeywordIndex: Int) -> Int? {
        guard matchWord(in: chars, at: funcKeywordIndex, word: "func") else { return nil }
        var i = funcKeywordIndex + 4
        var parenDepth = 0
        var bracketDepth = 0
        var sawParamList = false

        let declStopKeywords: Set<String> = [
            "func", "var", "let", "init", "deinit", "subscript", "typealias", "associatedtype",
            "class", "struct", "enum", "protocol", "extension", "import"
        ]
        let signatureContinuationKeywords: Set<String> = [
            "where", "async", "throws", "rethrows"
        ]

        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                i = skipQuotedString(in: chars, startIndex: i)
                continue
            }
            if c == "/" && i + 1 < chars.count {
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

            if c == "(" {
                parenDepth += 1
                sawParamList = true
                i += 1
                continue
            }
            if c == ")" {
                parenDepth = max(0, parenDepth - 1)
                i += 1
                continue
            }
            if c == "[" {
                bracketDepth += 1
                i += 1
                continue
            }
            if c == "]" {
                bracketDepth = max(0, bracketDepth - 1)
                i += 1
                continue
            }

            if parenDepth == 0 && bracketDepth == 0 {
                if c == "{" {
                    return sawParamList ? i : nil
                }
                if c == "}" || c == ";" {
                    return nil
                }
                if sawParamList && (c.isLetter || c == "_") {
                    var end = i + 1
                    while end < chars.count && (chars[end].isLetter || chars[end].isNumber || chars[end] == "_") {
                        end += 1
                    }
                    let word = String(chars[i..<end])
                    if declStopKeywords.contains(word) {
                        return nil
                    }
                    i = end
                    continue
                }
                if sawParamList && c == "\n" {
                    // Look ahead past whitespace/comments to see if signature continues on the next line
                    var look = i + 1
                    while look < chars.count {
                        if chars[look].isWhitespace {
                            look += 1
                            continue
                        }
                        if chars[look] == "/" && look + 1 < chars.count && chars[look + 1] == "/" {
                            while look < chars.count && chars[look] != "\n" { look += 1 }
                            continue
                        }
                        if chars[look] == "/" && look + 1 < chars.count && chars[look + 1] == "*" {
                            look += 2
                            while look + 1 < chars.count && !(chars[look] == "*" && chars[look + 1] == "/") { look += 1 }
                            look += 2
                            continue
                        }
                        break
                    }
                    if look >= chars.count { return nil }
                    let nextChar = chars[look]
                    if nextChar == "{" {
                        i = look
                        continue
                    }
                    if nextChar == "-" && look + 1 < chars.count && chars[look + 1] == ">" {
                        i = look + 2
                        continue
                    }
                    if nextChar.isLetter || nextChar == "_" {
                        var end = look + 1
                        while end < chars.count && (chars[end].isLetter || chars[end].isNumber || chars[end] == "_") {
                            end += 1
                        }
                        let nextWord = String(chars[look..<end])
                        if signatureContinuationKeywords.contains(nextWord) {
                            i = look
                            continue
                        }
                    }
                    return nil
                }
            }
            i += 1
        }
        return nil
    }

    /// Splits a Swift function body into brace/paren/bracket/string-balanced top-level statements.
    static func splitSwiftTopLevelStatements(_ body: String) -> [String] {
        var statements: [String] = []
        var current = ""
        var braceDepth = 0
        var parenDepth = 0
        var bracketDepth = 0
        let chars = Array(body)
        var i = 0

        func peekNextNonWhitespaceToken(from idx: Int) -> (char: Character?, word: String?) {
            var k = idx
            while k < chars.count {
                if chars[k].isWhitespace { k += 1; continue }
                if chars[k] == "/" && k + 1 < chars.count && chars[k + 1] == "/" {
                    while k < chars.count && chars[k] != "\n" { k += 1 }
                    continue
                }
                if chars[k] == "/" && k + 1 < chars.count && chars[k + 1] == "*" {
                    k += 2
                    while k + 1 < chars.count && !(chars[k] == "*" && chars[k + 1] == "/") { k += 1 }
                    k += 2
                    continue
                }
                break
            }
            guard k < chars.count else { return (nil, nil) }
            if chars[k].isLetter || chars[k] == "_" {
                var end = k + 1
                while end < chars.count && (chars[end].isLetter || chars[end].isNumber || chars[end] == "_") {
                    end += 1
                }
                return (chars[k], String(chars[k..<end]))
            }
            return (chars[k], nil)
        }

        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                let end = skipQuotedString(in: chars, startIndex: i)
                current.append(contentsOf: chars[i..<end])
                i = end
                continue
            }
            if c == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" {
                        current.append(chars[i])
                        i += 1
                    }
                    continue
                } else if chars[i + 1] == "*" {
                    current.append("/*")
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                        current.append(chars[i])
                        i += 1
                    }
                    if i + 1 < chars.count {
                        current.append("*/")
                        i += 2
                    }
                    continue
                }
            }
            if c == "{" { braceDepth += 1 }
            else if c == "}" { braceDepth = max(0, braceDepth - 1) }
            else if c == "(" { parenDepth += 1 }
            else if c == ")" { parenDepth = max(0, parenDepth - 1) }
            else if c == "[" { bracketDepth += 1 }
            else if c == "]" { bracketDepth = max(0, bracketDepth - 1) }

            if (c == "\n" || c == ";") && braceDepth == 0 && parenDepth == 0 && bracketDepth == 0 {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let nextTok = peekNextNonWhitespaceToken(from: i + 1)
                    // Keep `if ... { ... } else { ... }` or chained `.method` together as one balanced statement
                    if nextTok.word == "else" || nextTok.char == "." {
                        current.append(c)
                        i += 1
                        continue
                    }
                    statements.append(trimmed)
                }
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(c)
            }
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            statements.append(tail)
        }
        return statements
    }

    // MARK: - Multi-Module SwiftPM, Test Target & Swift Function Signature Helpers

    static func isSwiftPackageManifest(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name == "Package.swift" || (name.hasPrefix("Package@swift-") && name.hasSuffix(".swift"))
    }

    static func isTestOrPreviewRelativePath(_ relPath: String) -> Bool {
        let comps = relPath.split(separator: "/").map(String.init)
        for comp in comps.dropLast() {
            if comp == "Tests" || comp == "Preview" || comp.hasSuffix("Tests") || comp.hasSuffix("UITests") {
                return true
            }
        }
        if let last = comps.last, (last.hasSuffix("Tests.swift") || last.hasSuffix("UITests.swift")) {
            return true
        }
        return false
    }

    /// If `fileURL` resides inside a local SwiftPM library target (`<Pkg>/Sources/<Target>/...` where `<Pkg>/Package.swift` exists),
    /// returns the `<Pkg>/Sources/<Target>` directory URL; otherwise returns `nil` (main Xcode target).
    static func localSwiftPMTargetDir(for fileURL: URL, under projectRoot: URL) -> URL? {
        let fm = FileManager.default
        let stdRoot = projectRoot.standardizedFileURL.path
        var cur = fileURL.standardizedFileURL.deletingLastPathComponent()
        var lastChild: URL?
        while cur.path.hasPrefix(stdRoot) && cur.path != stdRoot {
            if cur.lastPathComponent == "Sources", let targetDir = lastChild {
                let pkgRoot = cur.deletingLastPathComponent()
                let manifest = pkgRoot.appendingPathComponent("Package.swift", isDirectory: false)
                if fm.fileExists(atPath: manifest.path) {
                    return targetDir
                }
            }
            lastChild = cur
            let parent = cur.deletingLastPathComponent()
            if parent.path == cur.path { break }
            cur = parent
        }
        return nil
    }

    /// Returns true iff the Swift `func` signature declares a top-level return arrow `->` AFTER its parameter list `(...)`
    /// with a non-Void return type (ignoring `->` inside closure parameter types like `_ f: (A) -> Double`).
    static func functionSignatureHasNonVoidReturn(_ signature: String) -> Bool {
        let chars = Array(signature)
        var i = 0
        // Advance to opening `(` of parameter list (skipping generic `<...>`)
        var angleDepth = 0
        while i < chars.count {
            let c = chars[i]
            if c == "<" { angleDepth += 1 }
            else if c == ">" && angleDepth > 0 { angleDepth -= 1 }
            else if c == "(" && angleDepth == 0 { break }
            i += 1
        }
        guard i < chars.count && chars[i] == "(" else { return false }
        var parenDepth = 0
        while i < chars.count {
            if chars[i] == "(" { parenDepth += 1 }
            else if chars[i] == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    i += 1
                    break
                }
            }
            i += 1
        }
        guard i < chars.count else { return false }
        let trailing = String(chars[i..<chars.count])
        guard let arrowRange = trailing.range(of: "->") else { return false }
        let afterArrow = trailing[arrowRange.upperBound...]
            .split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if afterArrow == "Void" || afterArrow == "()" {
            return false
        }
        return true
    }

    static func isResultBuilderOrOpaqueViewFunction(chars: [Character], funcIndex: Int, signature: String) -> Bool {
        let opaqueMarkers = [
            "some View", "some Scene", "some ToolbarContent", "some Commands",
            "some TableColumnContent", "some ChartContent", "some Shape"
        ]
        if opaqueMarkers.contains(where: { signature.contains($0) }) {
            return true
        }
        // Inspect preceding attributes up to previous `{`, `}`, or `;`
        let start = max(0, funcIndex - 240)
        var scan = funcIndex - 1
        while scan >= start {
            let ch = chars[scan]
            if ch == "{" || ch == "}" || ch == ";" {
                break
            }
            scan -= 1
        }
        let prefix = String(chars[(scan + 1)..<funcIndex])
        let builderAttrs = ["@ViewBuilder", "@SceneBuilder", "@ToolbarContentBuilder", "@CommandsBuilder", "@TableColumnBuilder"]
        return builderAttrs.contains(where: { prefix.contains($0) })
    }
}
