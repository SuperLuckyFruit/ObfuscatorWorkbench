import Foundation
import ObjectiveC
import SpriteKit
import WorkbenchModels

public struct SpriteKitSyncResult: Codable, Sendable, Equatable, Hashable {
    public var filePath: String
    public var updatedTextures: Int
    public var updatedNodeNames: Int
    public var discoveredTextureNames: [String]

    public init(
        filePath: String,
        updatedTextures: Int = 0,
        updatedNodeNames: Int = 0,
        discoveredTextureNames: [String] = []
    ) {
        self.filePath = filePath
        self.updatedTextures = updatedTextures
        self.updatedNodeNames = updatedNodeNames
        self.discoveredTextureNames = discoveredTextureNames
    }
}

public struct SpriteKitSynchronizer: Sendable {
    public init() {}

    public static func inspectTextureNames(at fileURL: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw WorkbenchError.fileNotFound(fileURL.path)
        }
        let data = try Data(contentsOf: fileURL)
        return try runOnMainSync {
            let rootObject = try unarchiveRoot(from: data, fileURL: fileURL)
            guard let rootNode = rootObject as? SKNode else {
                throw WorkbenchError.unsupportedFormat("SpriteKit archive root is not an SKNode at \(fileURL.path)")
            }

            var names: [String] = []
            walkNodes(rootNode) { node in
                if let sprite = node as? SKSpriteNode {
                    if let tex = sprite.texture, let name = extractTextureName(tex), !names.contains(name) {
                        names.append(name)
                    }
                    if let norm = sprite.normalTexture, let name = extractTextureName(norm), !names.contains(name) {
                        names.append(name)
                    }
                }
                if let shape = node as? SKShapeNode {
                    if let tex = shape.fillTexture, let name = extractTextureName(tex), !names.contains(name) {
                        names.append(name)
                    }
                    if let tex = shape.strokeTexture, let name = extractTextureName(tex), !names.contains(name) {
                        names.append(name)
                    }
                }
                if let emitter = node as? SKEmitterNode,
                   let tex = emitter.particleTexture,
                   let name = extractTextureName(tex),
                   !names.contains(name) {
                    names.append(name)
                }
                if let tileMap = node as? SKTileMapNode {
                    let tileSet = tileMap.tileSet
                    for group in tileSet.tileGroups {
                        for rule in group.rules {
                            for def in rule.tileDefinitions {
                                for tex in def.textures {
                                    if let name = extractTextureName(tex), !names.contains(name) {
                                        names.append(name)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            return names
        }
    }

    @discardableResult
    public static func synchronize(
        at fileURL: URL,
        textureRenames: [String: String],
        nodeRenames: [String: String] = [:]
    ) throws -> SpriteKitSyncResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw WorkbenchError.fileNotFound(fileURL.path)
        }

        let data = try Data(contentsOf: fileURL)
        var normalizedTextures = textureRenames
        for (oldKey, newVal) in textureRenames {
            let oldStem = URL(fileURLWithPath: oldKey).deletingPathExtension().lastPathComponent
            let newStem = URL(fileURLWithPath: newVal).deletingPathExtension().lastPathComponent
            if normalizedTextures[oldStem] == nil {
                normalizedTextures[oldStem] = newStem
            }
        }
        let immutableTextureMap = normalizedTextures

        let (rearchived, result): (Data, SpriteKitSyncResult) = try runOnMainSync {
            let rootObject = try unarchiveRoot(from: data, fileURL: fileURL)
            guard let rootNode = rootObject as? SKNode else {
                throw WorkbenchError.unsupportedFormat("SpriteKit archive root is not an SKNode at \(fileURL.path)")
            }

            var updatedTextures = 0
            var updatedNodeNames = 0
            var discovered: [String] = []

            walkNodes(rootNode) { node in
                if let oldName = node.name, let newName = nodeRenames[oldName], newName != oldName {
                    node.name = newName
                    updatedNodeNames += 1
                }

                if let sprite = node as? SKSpriteNode {
                    let preservedSize = sprite.size
                    if let tex = sprite.texture, let name = extractTextureName(tex) {
                        if !discovered.contains(name) { discovered.append(name) }
                        if let replacementName = resolveTextureRename(name, map: immutableTextureMap), replacementName != name {
                            let newTex = SKTexture(imageNamed: replacementName)
                            newTex.filteringMode = tex.filteringMode
                            sprite.texture = newTex
                            sprite.size = preservedSize
                            updatedTextures += 1
                        }
                    }
                    if let norm = sprite.normalTexture, let name = extractTextureName(norm) {
                        if !discovered.contains(name) { discovered.append(name) }
                        if let replacementName = resolveTextureRename(name, map: immutableTextureMap), replacementName != name {
                            let newTex = SKTexture(imageNamed: replacementName)
                            newTex.filteringMode = norm.filteringMode
                            sprite.normalTexture = newTex
                            updatedTextures += 1
                        }
                    }
                }

                if let shape = node as? SKShapeNode {
                    if let tex = shape.fillTexture, let name = extractTextureName(tex) {
                        if !discovered.contains(name) { discovered.append(name) }
                        if let replacementName = resolveTextureRename(name, map: immutableTextureMap), replacementName != name {
                            let newTex = SKTexture(imageNamed: replacementName)
                            newTex.filteringMode = tex.filteringMode
                            shape.fillTexture = newTex
                            updatedTextures += 1
                        }
                    }
                    if let tex = shape.strokeTexture, let name = extractTextureName(tex) {
                        if !discovered.contains(name) { discovered.append(name) }
                        if let replacementName = resolveTextureRename(name, map: immutableTextureMap), replacementName != name {
                            let newTex = SKTexture(imageNamed: replacementName)
                            newTex.filteringMode = tex.filteringMode
                            shape.strokeTexture = newTex
                            updatedTextures += 1
                        }
                    }
                }

                if let emitter = node as? SKEmitterNode,
                   let tex = emitter.particleTexture,
                   let name = extractTextureName(tex) {
                    if !discovered.contains(name) { discovered.append(name) }
                    if let replacementName = resolveTextureRename(name, map: immutableTextureMap), replacementName != name {
                        let newTex = SKTexture(imageNamed: replacementName)
                        newTex.filteringMode = tex.filteringMode
                        emitter.particleTexture = newTex
                        updatedTextures += 1
                    }
                }

                if let tileMap = node as? SKTileMapNode {
                    let tileSet = tileMap.tileSet
                    for group in tileSet.tileGroups {
                        for rule in group.rules {
                            for def in rule.tileDefinitions {
                                var replacedAny = false
                                var updatedList: [SKTexture] = []
                                for tex in def.textures {
                                    if let name = extractTextureName(tex) {
                                        if !discovered.contains(name) { discovered.append(name) }
                                        if let replacementName = resolveTextureRename(name, map: immutableTextureMap), replacementName != name {
                                            let newTex = SKTexture(imageNamed: replacementName)
                                            newTex.filteringMode = tex.filteringMode
                                            updatedList.append(newTex)
                                            replacedAny = true
                                            updatedTextures += 1
                                            continue
                                        }
                                    }
                                    updatedList.append(tex)
                                }
                                if replacedAny {
                                    def.textures = updatedList
                                }
                            }
                        }
                    }
                }
            }

            let archivedData = try NSKeyedArchiver.archivedData(withRootObject: rootNode, requiringSecureCoding: false)
            let syncResult = SpriteKitSyncResult(
                filePath: fileURL.path,
                updatedTextures: updatedTextures,
                updatedNodeNames: updatedNodeNames,
                discoveredTextureNames: discovered
            )
            return (archivedData, syncResult)
        }

        try rearchived.write(to: fileURL, options: [.atomic])
        return result
    }

    // MARK: - Helpers

    private static func runOnMainSync<T: Sendable>(_ body: @MainActor () throws -> T) throws -> T {
        if Thread.isMainThread {
            return try MainActor.assumeIsolated {
                try body()
            }
        }
        return try DispatchQueue.main.sync {
            try MainActor.assumeIsolated {
                try body()
            }
        }
    }

    private static func unarchiveRoot(from data: Data, fileURL: URL) throws -> Any {
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        guard let root = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) else {
            throw WorkbenchError.unsupportedFormat("Unable to decode root object from .sks at \(fileURL.path)")
        }
        return root
    }

    @MainActor
    private static func walkNodes(_ node: SKNode, visit: (SKNode) -> Void) {
        visit(node)
        for child in node.children {
            walkNodes(child, visit: visit)
        }
    }

    public static func extractTextureName(_ texture: SKTexture) -> String? {
        if class_getInstanceVariable(SKTexture.self, "_imgName") != nil,
           let imgName = texture.value(forKey: "_imgName") as? String,
           !imgName.isEmpty {
            return imgName
        }
        let desc = texture.description
        if let firstQuote = desc.firstIndex(of: "'") {
            let afterFirst = desc.index(after: firstQuote)
            if let secondQuote = desc[afterFirst...].firstIndex(of: "'") {
                let candidate = String(desc[afterFirst..<secondQuote])
                if !candidate.isEmpty {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func resolveTextureRename(_ name: String, map: [String: String]) -> String? {
        if let exact = map[name] {
            return exact
        }
        let stem = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        if let mapped = map[stem] {
            let ext = URL(fileURLWithPath: name).pathExtension
            if ext.isEmpty {
                return URL(fileURLWithPath: mapped).deletingPathExtension().lastPathComponent
            }
            let mappedStem = URL(fileURLWithPath: mapped).deletingPathExtension().lastPathComponent
            return "\(mappedStem).\(ext)"
        }
        return nil
    }
}
