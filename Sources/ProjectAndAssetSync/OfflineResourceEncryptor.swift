import CryptoKit
import Foundation
import ProfileStore
import WorkbenchModels

public struct OfflineEncryptionResult: Codable, Sendable, Equatable, Hashable {
    public var encryptedFiles: [String]
    public var manifestRelativePath: String?
    public var generatedHelperRelativePath: String?
    public var keyFingerprintSHA256: String

    public init(
        encryptedFiles: [String] = [],
        manifestRelativePath: String? = nil,
        generatedHelperRelativePath: String? = nil,
        keyFingerprintSHA256: String = ""
    ) {
        self.encryptedFiles = encryptedFiles
        self.manifestRelativePath = manifestRelativePath
        self.generatedHelperRelativePath = generatedHelperRelativePath
        self.keyFingerprintSHA256 = keyFingerprintSHA256
    }
}

public struct OfflineResourceEncryptor: Sendable {
    public static let magicHeader = Data("OWGCM1".utf8)

    public init() {}

    public static func deriveKey(from passphraseOrSeed: String) -> SymmetricKey {
        let digest = SHA256.hash(data: Data("\(passphraseOrSeed)::offline-aes-gcm".utf8))
        return SymmetricKey(data: Data(digest))
    }

    public static func keyHex(from passphraseOrSeed: String) -> String {
        let digest = SHA256.hash(data: Data("\(passphraseOrSeed)::offline-aes-gcm".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func encryptData(_ plaintext: Data, passphraseOrSeed: String) throws -> Data {
        try encryptData(plaintext, key: deriveKey(from: passphraseOrSeed))
    }

    public static func decryptData(_ packet: Data, passphraseOrSeed: String) throws -> Data {
        try decryptData(packet, key: deriveKey(from: passphraseOrSeed))
    }

    public static func encryptData(_ plaintext: Data, key: SymmetricKey, nonce: AES.GCM.Nonce? = nil) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce)
        var out = Data()
        out.append(magicHeader)
        out.append(contentsOf: sealed.nonce)
        out.append(sealed.ciphertext)
        out.append(sealed.tag)
        return out
    }

    public static func decryptData(_ packet: Data, key: SymmetricKey) throws -> Data {
        let headerLen = magicHeader.count
        guard packet.count >= headerLen + 12 + 16,
              packet.prefix(headerLen) == magicHeader else {
            throw WorkbenchError.unsupportedFormat("Invalid OWGCM1 encrypted asset header")
        }
        let payload = packet.dropFirst(headerLen)
        let nonceBytes = payload.prefix(12)
        let tagBytes = payload.suffix(16)
        let cipherBytes = payload.dropFirst(12).dropLast(16)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: cipherBytes, tag: tagBytes)
        return try AES.GCM.open(box, using: key)
    }

    public static func isEncryptedPacket(_ data: Data) -> Bool {
        data.count >= magicHeader.count + 28 && data.prefix(magicHeader.count) == magicHeader
    }

    public static func encryptWebAssets(
        in rootURL: URL,
        seed: String,
        generateNativeStub: Bool
    ) throws -> OfflineEncryptionResult {
        let fm = FileManager.default
        let key = deriveKey(from: seed)
        let keyHexString = keyHex(from: seed)
        let stdRoot = rootURL.standardizedFileURL.path

        func relPath(of url: URL) -> String {
            let p = url.standardizedFileURL.path
            return p.hasPrefix(stdRoot + "/") ? String(p.dropFirst(stdRoot.count + 1)) : url.lastPathComponent
        }

        // Locate offline web directories (`www`, `WebAssets`, `Pandora/apps/*/www`, `H5`)
        var webFiles: [URL] = []
        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) {
            while let item = enumerator.nextObject() as? URL {
                let name = item.lastPathComponent
                if name == ".git" || name == ".build" || name == "DerivedData" || name == "Pods"
                    || name.hasSuffix(".xcframework") || name.hasSuffix(".xcodeproj") {
                    enumerator.skipDescendants()
                    continue
                }
                let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }
                guard vals?.isRegularFile == true else { continue }
                let rel = relPath(of: item)
                let lowerRel = rel.lowercased()
                let isInWebDir = lowerRel.contains("www/") || lowerRel.hasPrefix("www/")
                    || lowerRel.contains("webassets/") || lowerRel.hasPrefix("webassets/")
                    || lowerRel.contains("h5/") || lowerRel.hasPrefix("h5/")
                guard isInWebDir else { continue }

                let ext = item.pathExtension.lowercased()
                guard ["html", "htm", "css", "js", "json"].contains(ext) else { continue }
                if name == "manifest.json" || name == "ow_encrypted_manifest.json" { continue }
                webFiles.append(item)
            }
        }

        guard !webFiles.isEmpty else {
            return OfflineEncryptionResult(keyFingerprintSHA256: keyHexString)
        }

        var prng = SeededPRNG(seed: "\(seed)::offline-gcm-nonces")
        var encryptedRelPaths: [String] = []

        for fileURL in webFiles.sorted(by: { $0.path < $1.path }) {
            let raw = try Data(contentsOf: fileURL)
            if isEncryptedPacket(raw) { continue }
            var nonceBytes = [UInt8](repeating: 0, count: 12)
            for idx in 0..<12 {
                nonceBytes[idx] = UInt8(prng.nextInt(upperBound: 256))
            }
            let nonce = try AES.GCM.Nonce(data: Data(nonceBytes))
            let encrypted = try encryptData(raw, key: key, nonce: nonce)
            try encrypted.write(to: fileURL, options: [.atomic])
            encryptedRelPaths.append(relPath(of: fileURL))
        }

        guard !encryptedRelPaths.isEmpty else {
            return OfflineEncryptionResult(keyFingerprintSHA256: keyHexString)
        }

        // Write manifest listing encrypted web assets
        let manifestURL = rootURL.appendingPathComponent("ow_encrypted_manifest.json", isDirectory: false)
        let manifestObj: [String: Any] = [
            "format": "OWGCM1",
            "algorithm": "AES-256-GCM",
            "files": encryptedRelPaths
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifestObj, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: manifestURL, options: [.atomic])
        let manifestRel = relPath(of: manifestURL)

        var helperRel: String?
        if generateNativeStub {
            let runtimeDir = rootURL.appendingPathComponent("ObfuscatedRuntime", isDirectory: true)
            try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
            let helperURL = runtimeDir.appendingPathComponent("OWOfflineAssetDecryptor.swift", isDirectory: false)
            let keyBytesArray = keyHexBytesLiteral(fromHex: keyHexString)
            let stubCode = """
            import CryptoKit
            import Foundation
            #if canImport(WebKit)
            import WebKit
            #endif

            public enum OWOfflineAssetDecryptor {
                private static let magic = Data("OWGCM1".utf8)
                private static let keyBytes: [UInt8] = [\(keyBytesArray)]

                public static func decrypt(_ packet: Data) throws -> Data {
                    guard packet.count >= magic.count + 28, packet.prefix(magic.count) == magic else {
                        return packet
                    }
                    let payload = packet.dropFirst(magic.count)
                    let nonce = try AES.GCM.Nonce(data: payload.prefix(12))
                    let tag = payload.suffix(16)
                    let ciphertext = payload.dropFirst(12).dropLast(16)
                    let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
                    return try AES.GCM.open(box, using: SymmetricKey(data: Data(keyBytes)))
                }
            }
            """
            try stubCode.write(to: helperURL, atomically: true, encoding: .utf8)
            helperRel = relPath(of: helperURL)
        }

        return OfflineEncryptionResult(
            encryptedFiles: encryptedRelPaths,
            manifestRelativePath: manifestRel,
            generatedHelperRelativePath: helperRel,
            keyFingerprintSHA256: keyHexString
        )
    }

    private static func keyHexBytesLiteral(fromHex hex: String) -> String {
        var bytes: [String] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            bytes.append("0x" + String(hex[idx..<next]))
            idx = next
        }
        return bytes.joined(separator: ", ")
    }
}
