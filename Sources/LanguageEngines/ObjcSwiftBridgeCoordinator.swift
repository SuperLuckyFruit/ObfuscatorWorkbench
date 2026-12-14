import Foundation
import WorkbenchModels

public struct BridgeCoordinationPlan: Sendable {
    public var swiftTypeRenameMap: [String: String]
    public var swiftMethodRenameMap: [String: String]
    public var swiftPropertyRenameMap: [String: String]
    public var swiftLocalVarRenameMap: [String: String]
    public var swiftObjCExplicitMap: [String: String]

    public var objcClassRenameMap: [String: String]
    public var objcSelectorRenameMap: [String: String]
    public var objcPropertyRenameMap: [String: String]
    public var cFunctionRenameMap: [String: String]
    public var objcLocalVarRenameMap: [String: String]
    public var macroRenameMap: [String: String]

    public var bridgedSymbolsSynced: [String]
    public var embeddedStringReplacements: [String: String]

    public init(
        swiftTypeRenameMap: [String: String] = [:],
        swiftMethodRenameMap: [String: String] = [:],
        swiftPropertyRenameMap: [String: String] = [:],
        swiftLocalVarRenameMap: [String: String] = [:],
        swiftObjCExplicitMap: [String: String] = [:],
        objcClassRenameMap: [String: String] = [:],
        objcSelectorRenameMap: [String: String] = [:],
        objcPropertyRenameMap: [String: String] = [:],
        cFunctionRenameMap: [String: String] = [:],
        objcLocalVarRenameMap: [String: String] = [:],
        macroRenameMap: [String: String] = [:],
        bridgedSymbolsSynced: [String] = [],
        embeddedStringReplacements: [String: String] = [:]
    ) {
        self.swiftTypeRenameMap = swiftTypeRenameMap
        self.swiftMethodRenameMap = swiftMethodRenameMap
        self.swiftPropertyRenameMap = swiftPropertyRenameMap
        self.swiftLocalVarRenameMap = swiftLocalVarRenameMap
        self.swiftObjCExplicitMap = swiftObjCExplicitMap
        self.objcClassRenameMap = objcClassRenameMap
        self.objcSelectorRenameMap = objcSelectorRenameMap
        self.objcPropertyRenameMap = objcPropertyRenameMap
        self.cFunctionRenameMap = cFunctionRenameMap
        self.objcLocalVarRenameMap = objcLocalVarRenameMap
        self.macroRenameMap = macroRenameMap
        self.bridgedSymbolsSynced = bridgedSymbolsSynced
        self.embeddedStringReplacements = embeddedStringReplacements
    }
}

public struct ObjcSwiftBridgeCoordinator: Sendable {
    public init() {}

    public func bridgingHeaderImportedHeaders(from bridgingHeaderURL: URL?) -> [String] {
        guard let bridgingHeaderURL,
              let content = try? String(contentsOf: bridgingHeaderURL, encoding: .utf8) else {
            return []
        }
        guard let regex = try? NSRegularExpression(pattern: #"^\s*#\s*(?:import|include)\s+[<"]([^>"]+)[>"]"#) else {
            return []
        }
        var headers: [String] = []
        for line in content.components(separatedBy: .newlines) {
            let ns = line as NSString
            if let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                headers.append(ns.substring(with: m.range(at: 1)))
            }
        }
        return headers
    }

    public func buildBridgePlan(
        mappings: [SymbolMappingEntry],
        swiftAST: SwiftASTModule,
        clangAST: ClangASTResult,
        context: PbxprojCompileContext,
        options: ObfuscationOptions,
        systemSymbols: SystemSymbolFilter = .shared
    ) -> BridgeCoordinationPlan {
        var plan = BridgeCoordinationPlan()
        var syncedSet = Set<String>()

        let bridgingHeaders = Set(bridgingHeaderImportedHeaders(from: context.bridgingHeader)
            .map { URL(fileURLWithPath: $0).lastPathComponent })

        // Index Swift @objc metadata
        var swiftTypesByName: [String: SwiftTypeInfo] = [:]
        for t in swiftAST.types {
            swiftTypesByName[t.name] = t
        }

        for entry in mappings where !entry.excluded {
            let orig = entry.originalName
            let obf = entry.obfuscatedName
            guard !orig.isEmpty, !obf.isEmpty, orig != obf else { continue }
            guard !systemSymbols.isSystemSymbol(orig, language: entry.language) else { continue }

            switch entry.language {
            case .swift:
                switch entry.symbolKind {
                case .class, .protocol, .enum:
                    if options.renameClasses {
                        plan.swiftTypeRenameMap[orig] = obf
                        if let t = swiftTypesByName[orig], t.isObjC {
                            let explicit = t.explicitObjCName ?? orig
                            plan.swiftObjCExplicitMap[explicit] = obf
                            plan.objcClassRenameMap[explicit] = obf
                            plan.objcClassRenameMap[orig] = obf
                            syncedSet.insert("\(explicit)->\(obf)")
                        }
                        plan.embeddedStringReplacements[orig] = obf
                    }

                case .method:
                    if options.renameMethods {
                        let baseName = orig.split(separator: "(").first.map(String.init) ?? orig
                        let obfBase = obf.split(separator: "(").first.map(String.init) ?? obf
                        plan.swiftMethodRenameMap[baseName] = obfBase

                        // Check if this Swift method is @objc-bridged
                        for t in swiftAST.types {
                            if let matchMethod = t.methods.first(where: { $0.fullName == orig || $0.baseName == baseName }),
                               matchMethod.isObjC {
                                let objcSel = swiftMethodToObjCSelector(matchMethod)
                                let newObjCSel = matchMethod.parameterLabels.isEmpty
                                    ? obfBase
                                    : ([obfBase] + matchMethod.parameterLabels.dropFirst().map { $0 == "_" ? "" : $0 }).joined(separator: ":") + ":"
                                if !systemSymbols.isSystemSelector(objcSel) {
                                    plan.objcSelectorRenameMap[objcSel] = newObjCSel
                                    syncedSet.insert("\(objcSel)->\(newObjCSel)")
                                }
                            }
                        }
                    }

                case .property:
                    if options.renameProperties {
                        plan.swiftPropertyRenameMap[orig] = obf
                        for t in swiftAST.types {
                            if let prop = t.properties.first(where: { $0.name == orig }), prop.isObjC {
                                plan.objcPropertyRenameMap[orig] = obf
                                syncedSet.insert("\(orig)->\(obf)")
                            }
                        }
                    }

                case .localVar:
                    if options.renameLocalVariables {
                        plan.swiftLocalVarRenameMap[orig] = obf
                    }

                case .macro:
                    break
                }

            case .objc:
                switch entry.symbolKind {
                case .class, .protocol, .enum:
                    if options.renameClasses {
                        plan.objcClassRenameMap[orig] = obf
                        // If declared in bridging header or any .h imported into Swift, propagate to Swift rewriter
                        let fileName = entry.sourceFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                        if bridgingHeaders.contains(fileName) || entry.riskFlags.contains(.objcBridged) || fileName.hasSuffix(".h") {
                            plan.swiftTypeRenameMap[orig] = obf
                            syncedSet.insert("\(orig)->\(obf)")
                        }
                        plan.embeddedStringReplacements[orig] = obf
                    }

                case .method:
                    if options.renameMethods && !systemSymbols.isSystemSelector(orig) {
                        plan.objcSelectorRenameMap[orig] = obf
                        let firstSeg = orig.split(separator: ":").first.map(String.init) ?? orig
                        let obfFirst = obf.split(separator: ":").first.map(String.init) ?? obf
                        let fileName = entry.sourceFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                        if bridgingHeaders.contains(fileName) || entry.riskFlags.contains(.objcBridged) {
                            plan.swiftMethodRenameMap[firstSeg] = obfFirst
                            syncedSet.insert("\(orig)->\(obf)")
                        }
                        plan.embeddedStringReplacements[orig] = obf
                    }

                case .property:
                    if options.renameProperties {
                        plan.objcPropertyRenameMap[orig] = obf
                        let fileName = entry.sourceFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                        if bridgingHeaders.contains(fileName) || entry.riskFlags.contains(.objcBridged) {
                            plan.swiftPropertyRenameMap[orig] = obf
                            syncedSet.insert("\(orig)->\(obf)")
                        }
                    }

                case .localVar:
                    if options.renameLocalVariables {
                        plan.objcLocalVarRenameMap[orig] = obf
                    }

                case .macro:
                    plan.macroRenameMap[orig] = obf
                }

            case .cCpp:
                switch entry.symbolKind {
                case .class, .enum, .protocol:
                    if options.renameClasses {
                        plan.objcClassRenameMap[orig] = obf
                    }
                case .method:
                    if options.renameMethods {
                        plan.cFunctionRenameMap[orig] = obf
                    }
                case .property:
                    if options.renameProperties {
                        plan.objcPropertyRenameMap[orig] = obf
                    }
                case .localVar:
                    if options.renameLocalVariables {
                        plan.objcLocalVarRenameMap[orig] = obf
                    }
                case .macro:
                    plan.macroRenameMap[orig] = obf
                }

            default:
                break
            }
        }

        // Also update any Swift generated `*-Swift.h` files if present on disk
        _ = clangAST
        plan.bridgedSymbolsSynced = syncedSet.sorted()
        return plan
    }

    public func syncSwiftGeneratedHeaderIfPresent(
        in projectRoot: URL,
        plan: BridgeCoordinationPlan,
        systemSymbols: SystemSymbolFilter = .shared
    ) -> [String] {
        let allFiles = LanguageEngineUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["h"])
        let rewriter = ObjCCSourceRewriter()
        var touched: [String] = []
        let input = ObjCCRewriteInput(
            classRenameMap: plan.objcClassRenameMap,
            selectorRenameMap: plan.objcSelectorRenameMap,
            propertyRenameMap: plan.objcPropertyRenameMap,
            cFunctionRenameMap: plan.cFunctionRenameMap,
            localVarRenameMap: [:],
            macroRenameMap: [:],
            stripComments: false
        )

        for headerURL in allFiles where headerURL.lastPathComponent.hasSuffix("-Swift.h") {
            guard let original = try? String(contentsOf: headerURL, encoding: .utf8) else { continue }
            let updated = rewriter.rewrite(source: original, input: input, systemSymbols: systemSymbols)
            if updated != original {
                try? updated.write(to: headerURL, atomically: true, encoding: .utf8)
                touched.append(LanguageEngineUtilities.relativePath(of: headerURL, from: projectRoot))
            }
        }
        return touched
    }

    public func updateJSONReferenceFile(
        at url: URL,
        replacements: [String: String]
    ) -> Bool {
        guard !replacements.isEmpty,
              let data = try? Data(contentsOf: url),
              let jsonObj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return false
        }

        let updatedObj = replaceJSONStrings(in: jsonObj, replacements: replacements)
        guard JSONSerialization.isValidJSONObject(updatedObj),
              let newData = try? JSONSerialization.data(withJSONObject: updatedObj, options: [.prettyPrinted, .sortedKeys]),
              newData != data else {
            return false
        }
        do {
            try newData.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func replaceJSONStrings(in value: Any, replacements: [String: String]) -> Any {
        if let str = value as? String {
            return replacements[str] ?? str
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                out[k] = replaceJSONStrings(in: v, replacements: replacements)
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map { replaceJSONStrings(in: $0, replacements: replacements) }
        }
        return value
    }

    private func swiftMethodToObjCSelector(_ method: SwiftMethodInfo) -> String {
        if method.parameterLabels.isEmpty {
            return method.baseName
        }
        if method.parameterLabels.count == 1 {
            let label = method.parameterLabels[0]
            if label == "_" {
                return "\(method.baseName):"
            }
            return "\(method.baseName)\(capitalizeFirst(label)):"
        }
        var parts: [String] = []
        for (idx, label) in method.parameterLabels.enumerated() {
            if idx == 0 {
                if label == "_" {
                    parts.append("\(method.baseName):")
                } else {
                    parts.append("\(method.baseName)\(capitalizeFirst(label)):")
                }
            } else {
                parts.append(label == "_" ? ":" : "\(label):")
            }
        }
        return parts.joined()
    }

    private func capitalizeFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return String(first).uppercased() + s.dropFirst()
    }
}
