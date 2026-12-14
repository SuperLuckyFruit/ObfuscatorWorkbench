import Foundation
import WorkbenchModels

public struct WhitelistEngine: Sendable, Equatable {
    private var exactSets: [WhitelistScope: Set<String>] = [:]
    private var wildcardLists: [WhitelistScope: [String]] = [:]

    public init(rules: [WhitelistRule] = []) {
        for rule in rules {
            add(rule)
        }
    }

    public mutating func add(_ rule: WhitelistRule) {
        let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if rule.isWildcard {
            var list = wildcardLists[rule.scope] ?? []
            if !list.contains(trimmed) {
                list.append(trimmed)
                wildcardLists[rule.scope] = list
            }
        } else {
            var set = exactSets[rule.scope] ?? []
            set.insert(trimmed)
            exactSets[rule.scope] = set
        }
    }

    public mutating func add(scope: WhitelistScope, pattern: String, isWildcard: Bool? = nil) {
        let detectedWildcard = isWildcard ?? pattern.contains("*")
        add(WhitelistRule(profileId: "", scope: scope, pattern: pattern, isWildcard: detectedWildcard))
    }

    public func exactPatterns(for scope: WhitelistScope) -> Set<String> {
        exactSets[scope] ?? []
    }

    public func wildcardPatterns(for scope: WhitelistScope) -> [String] {
        wildcardLists[scope] ?? []
    }

    public func isWhitelisted(_ value: String, scope: WhitelistScope) -> Bool {
        if let exact = exactSets[scope], exact.contains(value) {
            return true
        }
        if let patterns = wildcardLists[scope] {
            for pattern in patterns where Self.matchesGlob(value, pattern: pattern) {
                return true
            }
        }
        return false
    }

    public func isSymbolWhitelisted(name: String, kind: SymbolKind, sourceFile: String? = nil) -> Bool {
        let scope: WhitelistScope
        switch kind {
        case .class, .protocol, .enum:
            scope = .class
        case .method:
            scope = .method
        case .property, .localVar, .macro:
            scope = .property
        }
        if isWhitelisted(name, scope: scope) {
            return true
        }
        if let sourceFile, isPathWhitelisted(sourceFile) {
            return true
        }
        return false
    }

    public func isPathWhitelisted(_ relativePath: String) -> Bool {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        let fileName = URL(fileURLWithPath: normalized).lastPathComponent

        if isWhitelisted(normalized, scope: .file) || isWhitelisted(fileName, scope: .file) {
            return true
        }

        if isWhitelisted(normalized, scope: .resource) || isWhitelisted(fileName, scope: .resource) {
            return true
        }

        let components = normalized.split(separator: "/").map(String.init)
        if components.count > 1 {
            // Check directory segments and cumulative directory prefixes (excluding the file name itself).
            var prefix = ""
            for segment in components.dropLast() {
                prefix = prefix.isEmpty ? segment : "\(prefix)/\(segment)"
                if isWhitelisted(segment, scope: .dir) || isWhitelisted(prefix, scope: .dir) {
                    return true
                }
            }
        } else if isWhitelisted(normalized, scope: .dir) {
            return true
        }

        return false
    }

    public static func matchesGlob(_ text: String, pattern: String) -> Bool {
        // Anchored regex semantics for `*` glob (matching any sequence of characters including newline).
        if pattern == "*" {
            return true
        }
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        let regexPattern = "^\(escaped)$"
        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: [.dotMatchesLineSeparators]) else {
            return text == pattern
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
