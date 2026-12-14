import Foundation
import ProfileStore
import WorkbenchModels

public struct IBSyncResult: Codable, Sendable, Equatable, Hashable {
    public var filePath: String
    public var updatedClasses: Int
    public var updatedImages: Int
    public var updatedIDs: Int
    public var updatedReferences: Int

    public init(
        filePath: String,
        updatedClasses: Int = 0,
        updatedImages: Int = 0,
        updatedIDs: Int = 0,
        updatedReferences: Int = 0
    ) {
        self.filePath = filePath
        self.updatedClasses = updatedClasses
        self.updatedImages = updatedImages
        self.updatedIDs = updatedIDs
        self.updatedReferences = updatedReferences
    }
}

public struct InterfaceBuilderSynchronizer: Sendable {
    public init() {}

    private static let referenceAttributeNames: [String] = [
        "destination",
        "firstItem",
        "secondItem",
        "initialViewController",
        "rootViewController",
        "outlet",
        "action",
        "segue",
        "placeholder",
        "reference"
    ]

    private static let imageAttributeNames: [String] = [
        "image",
        "backgroundImage",
        "selectedImage",
        "highlightedImage",
        "disabledImage"
    ]

    @discardableResult
    public static func synchronize(
        at fileURL: URL,
        classMappings: [String: String] = [:],
        imageMappings: [String: String] = [:],
        idMappings: [String: String] = [:],
        outletPropertyMappings: [String: String] = [:],
        actionSelectorMappings: [String: String] = [:],
        regenerateIDsWithSeed seed: String? = nil
    ) throws -> IBSyncResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw WorkbenchError.fileNotFound(fileURL.path)
        }

        // Synchronous local-stack Foundation.XMLDocument processing (Swift 6 strict-concurrency clean).
        let doc = try XMLDocument(contentsOf: fileURL, options: [.nodePreserveAll])
        guard let root = doc.rootElement() else {
            throw WorkbenchError.unsupportedFormat("Empty Interface Builder XML at \(fileURL.path)")
        }

        var effectiveIDMap = idMappings
        if let seed {
            var existingIDs = Set<String>()
            var orderedRemappableIDs: [String] = []
            walkElements(root) { el in
                if let idVal = el.attribute(forName: "id")?.stringValue, !idVal.isEmpty {
                    existingIDs.insert(idVal)
                    // Preserve negative IB placeholder IDs (-1, -2, -3).
                    if !idVal.hasPrefix("-"), effectiveIDMap[idVal] == nil {
                        orderedRemappableIDs.append(idVal)
                    }
                }
            }
            var prng = SeededPRNG(seed: "\(seed)::\(fileURL.lastPathComponent)")
            var usedIDs = existingIDs.union(effectiveIDMap.values)
            for oldID in orderedRemappableIDs {
                var candidate: String
                repeat {
                    candidate = generateIBIdentifier(prng: &prng)
                } while !usedIDs.insert(candidate).inserted
                effectiveIDMap[oldID] = candidate
            }
        }

        // Normalize imageMappings to support both "pebble.png" and "pebble" keys.
        var normalizedImageMap: [String: String] = imageMappings
        for (oldKey, newVal) in imageMappings {
            let oldStem = URL(fileURLWithPath: oldKey).deletingPathExtension().lastPathComponent
            let newStem = URL(fileURLWithPath: newVal).deletingPathExtension().lastPathComponent
            if normalizedImageMap[oldStem] == nil {
                normalizedImageMap[oldStem] = newStem
            }
        }

        var updatedClasses = 0
        var updatedImages = 0
        var updatedIDs = 0
        var updatedReferences = 0

        walkElements(root) { el in
            // 1. Update customClass
            if let classAttr = el.attribute(forName: "customClass"),
               let oldClass = classAttr.stringValue,
               let newClass = classMappings[oldClass],
               newClass != oldClass {
                classAttr.stringValue = newClass
                updatedClasses += 1
            }

            // 2. Update image references
            for attrName in imageAttributeNames {
                if let imgAttr = el.attribute(forName: attrName),
                   let oldImg = imgAttr.stringValue,
                   let newImg = resolveImageMapping(oldImg, map: normalizedImageMap),
                   newImg != oldImg {
                    imgAttr.stringValue = newImg
                    updatedImages += 1
                }
            }
            if el.name == "image",
               let nameAttr = el.attribute(forName: "name"),
               let oldName = nameAttr.stringValue,
               let newName = resolveImageMapping(oldName, map: normalizedImageMap),
               newName != oldName {
                nameAttr.stringValue = newName
                updatedImages += 1
            }
            if el.name == "userDefinedRuntimeAttribute",
               el.attribute(forName: "type")?.stringValue == "image",
               let valAttr = el.attribute(forName: "value"),
               let oldVal = valAttr.stringValue,
               let newVal = resolveImageMapping(oldVal, map: normalizedImageMap),
               newVal != oldVal {
                valAttr.stringValue = newVal
                updatedImages += 1
            }

            // 3. Update element id
            if let idAttr = el.attribute(forName: "id"),
               let oldID = idAttr.stringValue,
               let newID = effectiveIDMap[oldID],
               newID != oldID {
                idAttr.stringValue = newID
                updatedIDs += 1
            }

            // 4. Update all reference attributes atomically
            for refAttrName in referenceAttributeNames {
                if let refAttr = el.attribute(forName: refAttrName),
                   let oldTarget = refAttr.stringValue,
                   let newTarget = effectiveIDMap[oldTarget],
                   newTarget != oldTarget {
                    refAttr.stringValue = newTarget
                    updatedReferences += 1
                }
            }

            // 5. Optional outlet property & action selector mappings
            if (el.name == "outlet" || el.name == "outletCollection"),
               let propAttr = el.attribute(forName: "property"),
               let oldProp = propAttr.stringValue,
               let newProp = outletPropertyMappings[oldProp],
               newProp != oldProp {
                propAttr.stringValue = newProp
            }
            if el.name == "action",
               let selAttr = el.attribute(forName: "selector"),
               let oldSel = selAttr.stringValue,
               let newSel = actionSelectorMappings[oldSel],
               newSel != oldSel {
                selAttr.stringValue = newSel
            }
        }

        let xmlData = doc.xmlData(options: [.nodePrettyPrint])
        try xmlData.write(to: fileURL, options: [.atomic])

        return IBSyncResult(
            filePath: fileURL.path,
            updatedClasses: updatedClasses,
            updatedImages: updatedImages,
            updatedIDs: updatedIDs,
            updatedReferences: updatedReferences
        )
    }

    /// Gate 2 validation: verifies every `destination`, `firstItem`, `secondItem`, `outlet`, `action`, `segue`, `placeholder`,
    /// `initialViewController`, and `reference` target ID exists in the XML document.
    public static func validateInterfaceBuilderXML(at fileURL: URL) -> [String] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return ["Interface Builder file not found: \(fileURL.path)"]
        }

        let doc: XMLDocument
        do {
            doc = try XMLDocument(contentsOf: fileURL, options: [])
        } catch {
            return ["Invalid XML in \(fileURL.path): \(error.localizedDescription)"]
        }

        guard let root = doc.rootElement() else {
            return ["Empty XML document at \(fileURL.path)"]
        }

        var declaredIDs = Set<String>()
        var duplicateIDs: [String] = []

        walkElements(root) { el in
            if let idVal = el.attribute(forName: "id")?.stringValue, !idVal.isEmpty {
                if !declaredIDs.insert(idVal).inserted && !duplicateIDs.contains(idVal) {
                    duplicateIDs.append(idVal)
                }
            }
        }

        var errors: [String] = []
        for dup in duplicateIDs {
            errors.append("Duplicate element id '\(dup)' in \(fileURL.path)")
        }

        let checkedRefAttributes = [
            "destination",
            "firstItem",
            "secondItem",
            "initialViewController",
            "rootViewController",
            "outlet",
            "action",
            "segue",
            "placeholder",
            "reference"
        ]

        walkElements(root) { el in
            let tag = el.name ?? "element"
            for attrName in checkedRefAttributes {
                guard let targetID = el.attribute(forName: attrName)?.stringValue, !targetID.isEmpty else {
                    continue
                }
                if !declaredIDs.contains(targetID) {
                    errors.append(
                        "Dangling \(attrName)='\(targetID)' on <\(tag)> in \(fileURL.lastPathComponent) (\(fileURL.path))"
                    )
                }
            }
            if (tag == "outlet" || tag == "outletCollection"),
               el.attribute(forName: "destination")?.stringValue?.isEmpty ?? true {
                let prop = el.attribute(forName: "property")?.stringValue ?? "<unknown>"
                errors.append("Outlet '\(prop)' missing destination in \(fileURL.lastPathComponent)")
            }
        }

        return errors
    }

    // MARK: - Helpers

    private static func walkElements(_ element: XMLElement, visit: (XMLElement) -> Void) {
        visit(element)
        for child in element.children ?? [] {
            if let el = child as? XMLElement {
                walkElements(el, visit: visit)
            }
        }
    }

    private static func resolveImageMapping(_ value: String, map: [String: String]) -> String? {
        if let exact = map[value] {
            return exact
        }
        let stem = URL(fileURLWithPath: value).deletingPathExtension().lastPathComponent
        if let mapped = map[stem] {
            let ext = URL(fileURLWithPath: value).pathExtension
            if ext.isEmpty {
                return URL(fileURLWithPath: mapped).deletingPathExtension().lastPathComponent
            } else {
                let mappedStem = URL(fileURLWithPath: mapped).deletingPathExtension().lastPathComponent
                return "\(mappedStem).\(ext)"
            }
        }
        return nil
    }

    private static func generateIBIdentifier(prng: inout SeededPRNG) -> String {
        let lower = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let upper = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        let digits = Array("0123456789")
        func pick(_ chars: [Character], count: Int) -> String {
            String((0..<count).map { _ in chars[prng.nextInt(upperBound: chars.count)] })
        }
        return "\(pick(lower, count: 3))-\(pick(upper, count: 2))-\(pick(digits, count: 3))"
    }
}
