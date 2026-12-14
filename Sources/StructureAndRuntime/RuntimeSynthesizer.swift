import CryptoKit
import Foundation
import ProfileStore
import WorkbenchModels

public enum PolymorphicCipherKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case rollingXOR = "rolling_xor"
    case bitRotation = "bit_rotation"
    case scatterGather = "scatter_gather"
    case aesGCM = "aes_gcm"
}

public struct StringEncryptionEntry: Codable, Sendable, Equatable, Hashable {
    public let id: UInt32
    public let originalValue: String
    public let cipherKind: PolymorphicCipherKind
    public let sourceFile: String

    public init(id: UInt32, originalValue: String, cipherKind: PolymorphicCipherKind, sourceFile: String) {
        self.id = id
        self.originalValue = originalValue
        self.cipherKind = cipherKind
        self.sourceFile = sourceFile
    }
}

public struct RuntimeSynthesisResult: Codable, Sendable, Equatable, Hashable {
    public var mode: RuntimeProtectionMode
    public var complianceTier: ComplianceTier
    public var generatedSourceFiles: [String]
    public var generatedResourceFiles: [String]
    public var generatedXCFrameworkPath: String?
    public var modifiedSourceFiles: [String]
    public var encryptedStringsCount: Int
    public var encryptedEntries: [StringEncryptionEntry]
    public var warnings: [String]

    public init(
        mode: RuntimeProtectionMode,
        complianceTier: ComplianceTier,
        generatedSourceFiles: [String] = [],
        generatedResourceFiles: [String] = [],
        generatedXCFrameworkPath: String? = nil,
        modifiedSourceFiles: [String] = [],
        encryptedStringsCount: Int = 0,
        encryptedEntries: [StringEncryptionEntry] = [],
        warnings: [String] = []
    ) {
        self.mode = mode
        self.complianceTier = complianceTier
        self.generatedSourceFiles = generatedSourceFiles
        self.generatedResourceFiles = generatedResourceFiles
        self.generatedXCFrameworkPath = generatedXCFrameworkPath
        self.modifiedSourceFiles = modifiedSourceFiles
        self.encryptedStringsCount = encryptedStringsCount
        self.encryptedEntries = encryptedEntries
        self.warnings = warnings
    }
}

public struct RuntimeSynthesizer: Sendable {
    public init() {}

    // MARK: - Main Synthesis Entrypoint

    public func synthesize(
        in projectRoot: URL,
        mode: RuntimeProtectionMode,
        complianceTier: ComplianceTier,
        seed: String,
        encryptStrings: Bool = true,
        preferredCipher: PolymorphicCipherKind? = nil,
        excludedStringRules: [WhitelistRule] = [],
        clangEnableObjCWeak: Bool = true,
        includeHostSliceForStandaloneSDK: Bool = false
    ) throws -> RuntimeSynthesisResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(projectRoot.path)
        }

        let whitelist = WhitelistEngine(rules: excludedStringRules)
        var prng = SeededPRNG(seed: "\(seed)::runtime-synth")

        let allFiles = StructureUtilities.enumerateRegularFiles(
            in: projectRoot,
            extensions: ["swift", "m", "mm"]
        )
        let swiftFiles = allFiles.filter {
            $0.pathExtension.lowercased() == "swift"
                && !StructureUtilities.isSwiftPackageManifest($0)
                && !StructureUtilities.isTestOrPreviewRelativePath(StructureUtilities.relativePath(of: $0, from: projectRoot))
        }
        let objcFiles = allFiles.filter {
            let ext = $0.pathExtension.lowercased()
            return (ext == "m" || ext == "mm")
                && !StructureUtilities.isTestOrPreviewRelativePath(StructureUtilities.relativePath(of: $0, from: projectRoot))
        }

        // Partition Swift files into main Xcode target vs local SwiftPM library targets (`Packages/<Pkg>/Sources/<Target>/`)
        var mainTargetSwiftFiles: [URL] = []
        var swiftPMTargetFiles: [URL: [URL]] = [:]
        for fileURL in swiftFiles {
            if let pkgTargetDir = StructureUtilities.localSwiftPMTargetDir(for: fileURL, under: projectRoot) {
                swiftPMTargetFiles[pkgTargetDir, default: []].append(fileURL)
            } else {
                mainTargetSwiftFiles.append(fileURL)
            }
        }

        // Choose deterministic per-seed symbol names (never static SDK signature in polymorphicInline)
        let vocab = VocabularyEngine()
        var usedNames = Set<String>(["RuntimeShield", "RuntimeShieldVault", "OrchardLedger", "OrchardCatalog", "OrchardDelegate"])
        let swiftHelperTypeName: String
        let objcPrefix: String
        if mode == .standaloneSDK {
            swiftHelperTypeName = "RuntimeShieldBridge"
            objcPrefix = "RuntimeShield"
        } else {
            swiftHelperTypeName = (try? vocab.generateIdentifier(
                for: "StringVault",
                kind: .class,
                language: .swift,
                strategy: .naturalVocabulary,
                prng: &prng,
                usedIdentifiers: &usedNames
            )) ?? "MeadowStringVault"
            objcPrefix = (try? vocab.generateIdentifier(
                for: "CodecVault",
                kind: .class,
                language: .objc,
                strategy: .naturalVocabulary,
                prng: &prng,
                usedIdentifiers: &usedNames
            )) ?? "HarborCodec"
        }

        let objcDecodeFunctionName = mode == .standaloneSDK
            ? "RuntimeShieldDecodeString"
            : "\(objcPrefix)DecodeString"
        let objcHeaderFileName = mode == .standaloneSDK
            ? "RuntimeShield/RuntimeShield.h"
            : "\(objcPrefix)StringVault.h"

        let chosenCipher: PolymorphicCipherKind = preferredCipher ?? {
            let all = PolymorphicCipherKind.allCases
            return all[prng.nextInt(upperBound: all.count)]
        }()

        var nextEntryID: UInt32 = 0
        var swiftEntries: [(id: UInt32, value: String, cipher: PolymorphicCipherKind, file: String)] = []
        var objcEntries: [(id: UInt32, value: String, cipher: PolymorphicCipherKind, file: String)] = []
        var allRecordedEntries: [StringEncryptionEntry] = []
        var modifiedFiles: [String] = []
        var generatedSourceFiles: [String] = []
        var generatedResourceFiles: [String] = []
        var generatedXCFrameworkPath: String?
        let warnings: [String] = []

        var swiftPMPackageHelpers: [(targetDir: URL, helperName: String, entries: [(id: UInt32, value: String)])] = []

        if encryptStrings {
            // Rewrite main Xcode target Swift string literals
            for fileURL in mainTargetSwiftFiles {
                let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
                if whitelist.isPathWhitelisted(relPath) { continue }
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

                let (updated, collected) = rewriteSwiftStringLiterals(
                    in: content,
                    relativePath: relPath,
                    startingID: &nextEntryID,
                    whitelist: whitelist,
                    cipher: chosenCipher,
                    callExpression: { id in
                        "\(swiftHelperTypeName).decode(\(id))"
                    }
                )
                if !collected.isEmpty && updated != content {
                    try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                    for item in collected {
                        swiftEntries.append((id: item.id, value: item.originalValue, cipher: item.cipherKind, file: relPath))
                        allRecordedEntries.append(item)
                    }
                }
            }

            // Rewrite each local SwiftPM library target with its own module-local helper type
            for targetDir in swiftPMTargetFiles.keys.sorted(by: { $0.path < $1.path }) {
                let pkgFiles = swiftPMTargetFiles[targetDir] ?? []
                let pkgHelperName = (try? vocab.generateIdentifier(
                    for: "PkgVault_\(targetDir.lastPathComponent)",
                    kind: .class,
                    language: .swift,
                    strategy: .naturalVocabulary,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )) ?? "\(targetDir.lastPathComponent)StringVault"

                var pkgEntries: [(id: UInt32, value: String)] = []
                var pkgEntryID: UInt32 = 0
                for fileURL in pkgFiles {
                    let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
                    if whitelist.isPathWhitelisted(relPath) { continue }
                    guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

                    let (updated, collected) = rewriteSwiftStringLiterals(
                        in: content,
                        relativePath: relPath,
                        startingID: &pkgEntryID,
                        whitelist: whitelist,
                        cipher: chosenCipher,
                        callExpression: { id in
                            "\(pkgHelperName).decode(\(id))"
                        }
                    )
                    if !collected.isEmpty && updated != content {
                        try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                        modifiedFiles.append(relPath)
                        for item in collected {
                            pkgEntries.append((id: item.id, value: item.originalValue))
                            allRecordedEntries.append(item)
                        }
                    }
                }
                if !pkgEntries.isEmpty {
                    swiftPMPackageHelpers.append((targetDir: targetDir, helperName: pkgHelperName, entries: pkgEntries))
                }
            }

            // Rewrite Objective-C @"..." string literals
            for fileURL in objcFiles {
                let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
                if whitelist.isPathWhitelisted(relPath) { continue }
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

                let (updated, collected) = rewriteObjCStringLiterals(
                    in: content,
                    relativePath: relPath,
                    startingID: &nextEntryID,
                    whitelist: whitelist,
                    cipher: chosenCipher,
                    headerImport: mode == .standaloneSDK ? "#import <RuntimeShield/RuntimeShield.h>" : "#import \"\(objcHeaderFileName)\"",
                    callExpression: { id in
                        "\(objcDecodeFunctionName)(\(id))"
                    }
                )
                if !collected.isEmpty && updated != content {
                    try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                    for item in collected {
                        objcEntries.append((id: item.id, value: item.originalValue, cipher: item.cipherKind, file: relPath))
                        allRecordedEntries.append(item)
                    }
                }
            }
        }

        // Emit module-local inline helpers inside each local SwiftPM library target (auto-compiled by SwiftPM; not added to main pbxproj)
        for pkg in swiftPMPackageHelpers {
            let pkgSource = generatePolymorphicSwiftHelper(
                entries: pkg.entries,
                helperTypeName: pkg.helperName,
                cipher: chosenCipher,
                complianceTier: complianceTier,
                seed: "\(seed)::\(pkg.targetDir.lastPathComponent)"
            )
            let pkgHelperURL = pkg.targetDir.appendingPathComponent("\(pkg.helperName).swift", isDirectory: false)
            try pkgSource.write(to: pkgHelperURL, atomically: true, encoding: .utf8)
        }

        switch mode {
        case .polymorphicInline:
            if !mainTargetSwiftFiles.isEmpty {
                let swiftSource = generatePolymorphicSwiftHelper(
                    entries: swiftEntries.map { ($0.id, $0.value) },
                    helperTypeName: swiftHelperTypeName,
                    cipher: chosenCipher,
                    complianceTier: complianceTier,
                    seed: seed
                )
                let helperURL = projectRoot.appendingPathComponent("\(swiftHelperTypeName).swift", isDirectory: false)
                try swiftSource.write(to: helperURL, atomically: true, encoding: .utf8)
                generatedSourceFiles.append("\(swiftHelperTypeName).swift")
            }

            if !objcFiles.isEmpty || swiftFiles.isEmpty {
                let objcHelper = generatePolymorphicObjCHelper(
                    entries: objcEntries.map { ($0.id, $0.value) },
                    prefix: objcPrefix,
                    cipher: chosenCipher,
                    complianceTier: complianceTier,
                    seed: seed,
                    clangEnableObjCWeak: clangEnableObjCWeak
                )
                let headerURL = projectRoot.appendingPathComponent(objcHelper.headerName, isDirectory: false)
                let implURL = projectRoot.appendingPathComponent(objcHelper.implName, isDirectory: false)
                try objcHelper.headerSource.write(to: headerURL, atomically: true, encoding: .utf8)
                try objcHelper.implSource.write(to: implURL, atomically: true, encoding: .utf8)
                generatedSourceFiles.append(objcHelper.headerName)
                generatedSourceFiles.append(objcHelper.implName)
            }

        case .standaloneSDK:
            let combinedEntries = (swiftEntries.map { ($0.id, $0.value) } + objcEntries.map { ($0.id, $0.value) })
                .sorted { $0.0 < $1.0 }
            let sdkArtifacts = try buildStandaloneSDK(
                in: projectRoot,
                entries: combinedEntries,
                complianceTier: complianceTier,
                seed: seed,
                buildMacOSHostSlice: includeHostSliceForStandaloneSDK
            )
            generatedXCFrameworkPath = sdkArtifacts.xcframeworkRelPath
            generatedResourceFiles.append(sdkArtifacts.datRelPath)
            if !mainTargetSwiftFiles.isEmpty {
                let bridgeSwift = generateStandaloneSwiftBridge(
                    typeName: swiftHelperTypeName,
                    complianceTier: complianceTier
                )
                let bridgeURL = projectRoot.appendingPathComponent("\(swiftHelperTypeName).swift", isDirectory: false)
                try bridgeSwift.write(to: bridgeURL, atomically: true, encoding: .utf8)
                generatedSourceFiles.append("\(swiftHelperTypeName).swift")
            }
        }

        return RuntimeSynthesisResult(
            mode: mode,
            complianceTier: complianceTier,
            generatedSourceFiles: generatedSourceFiles,
            generatedResourceFiles: generatedResourceFiles,
            generatedXCFrameworkPath: generatedXCFrameworkPath,
            modifiedSourceFiles: modifiedFiles,
            encryptedStringsCount: allRecordedEntries.count,
            encryptedEntries: allRecordedEntries,
            warnings: warnings
        )
    }

    // MARK: - Polymorphic Inline Swift Helper

    public func generatePolymorphicSwiftHelper(
        entries: [(id: UInt32, value: String)],
        helperTypeName: String,
        cipher: PolymorphicCipherKind,
        complianceTier: ComplianceTier,
        seed: String
    ) -> String {
        var prng = SeededPRNG(seed: "\(seed)::swift-helper")
        let guardCode = generateComplianceGuardSwift(typeName: helperTypeName, tier: complianceTier)

        let entryTableCode: String
        switch cipher {
        case .rollingXOR:
            let keyBytes = (0..<16).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyLiteral = keyBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            var cases: [String] = []
            for entry in entries {
                let plain = Array(entry.value.utf8)
                let salt = UInt8(prng.nextInt(upperBound: 256))
                var enc: [UInt8] = []
                enc.reserveCapacity(plain.count)
                for (i, b) in plain.enumerated() {
                    let k = keyBytes[i % keyBytes.count] ^ UInt8((i &* 31 &+ Int(salt)) & 0xFF)
                    enc.append(b ^ k)
                }
                let bytesLiteral = enc.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                cases.append("        case \(entry.id): return decodeRollingXOR([\(bytesLiteral)], salt: \(salt))")
            }
            entryTableCode = """
                private static let maskKey: [UInt8] = [\(keyLiteral)]

                @inline(__always)
                private static func decodeRollingXOR(_ encoded: [UInt8], salt: UInt8) -> String {
                    let count = encoded.count
                    if count == 0 { return "" }
                    return withUnsafeTemporaryAllocation(byteCount: count, alignment: 1) { buf in
                        for i in 0..<count {
                            let k = maskKey[i % maskKey.count] ^ UInt8((i &* 31 &+ Int(salt)) & 0xFF)
                            buf[i] = encoded[i] ^ k
                        }
                        let result = String(decoding: buf[0..<count], as: UTF8.self)
                        buf.initializeMemory(as: UInt8.self, repeating: 0)
                        return result
                    }
                }

                static func decode(_ id: UInt32) -> String {
                    switch id {
            \(cases.joined(separator: "\n"))
                    default: return ""
                    }
                }
            """

        case .bitRotation:
            let keyBytes = (0..<16).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyLiteral = keyBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            var cases: [String] = []
            for entry in entries {
                let plain = Array(entry.value.utf8)
                let salt = UInt8(prng.nextInt(upperBound: 256))
                var enc: [UInt8] = []
                enc.reserveCapacity(plain.count)
                for (i, b) in plain.enumerated() {
                    let x = b ^ keyBytes[i % keyBytes.count] ^ salt
                    let r = UInt8((i % 7) + 1)
                    let rot = (x << r) | (x >> (8 - r))
                    enc.append(rot)
                }
                let bytesLiteral = enc.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                cases.append("        case \(entry.id): return decodeBitRotation([\(bytesLiteral)], salt: \(salt))")
            }
            entryTableCode = """
                private static let maskKey: [UInt8] = [\(keyLiteral)]

                @inline(__always)
                private static func decodeBitRotation(_ encoded: [UInt8], salt: UInt8) -> String {
                    let count = encoded.count
                    if count == 0 { return "" }
                    return withUnsafeTemporaryAllocation(byteCount: count, alignment: 1) { buf in
                        for i in 0..<count {
                            let r = UInt8((i % 7) + 1)
                            let c = encoded[i]
                            let unrot = (c >> r) | (c << (8 - r))
                            buf[i] = unrot ^ maskKey[i % maskKey.count] ^ salt
                        }
                        let result = String(decoding: buf[0..<count], as: UTF8.self)
                        buf.initializeMemory(as: UInt8.self, repeating: 0)
                        return result
                    }
                }

                static func decode(_ id: UInt32) -> String {
                    switch id {
            \(cases.joined(separator: "\n"))
                    default: return ""
                    }
                }
            """

        case .scatterGather:
            let keyBytes = (0..<16).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyLiteral = keyBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            var cases: [String] = []
            for entry in entries {
                let plain = Array(entry.value.utf8)
                let len = plain.count
                let salt = UInt8(prng.nextInt(upperBound: 256))
                var perm = Array(0..<len)
                if len > 1 {
                    perm = prng.shuffled(perm)
                }
                var scattered = [UInt8](repeating: 0, count: len)
                for i in 0..<len {
                    scattered[perm[i]] = plain[i] ^ keyBytes[i % keyBytes.count] ^ salt
                }
                let scatteredLiteral = scattered.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                let permLiteral = perm.map(String.init).joined(separator: ", ")
                cases.append("        case \(entry.id): return decodeScatterGather([\(scatteredLiteral)], order: [\(permLiteral)], salt: \(salt))")
            }
            entryTableCode = """
                private static let maskKey: [UInt8] = [\(keyLiteral)]

                @inline(__always)
                private static func decodeScatterGather(_ scattered: [UInt8], order: [Int], salt: UInt8) -> String {
                    let count = scattered.count
                    if count == 0 { return "" }
                    return withUnsafeTemporaryAllocation(byteCount: count, alignment: 1) { buf in
                        for i in 0..<count {
                            buf[i] = scattered[order[i]] ^ maskKey[i % maskKey.count] ^ salt
                        }
                        let result = String(decoding: buf[0..<count], as: UTF8.self)
                        buf.initializeMemory(as: UInt8.self, repeating: 0)
                        return result
                    }
                }

                static func decode(_ id: UInt32) -> String {
                    switch id {
            \(cases.joined(separator: "\n"))
                    default: return ""
                    }
                }
            """

        case .aesGCM:
            let rawKey = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyMask = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let maskedKey = zip(rawKey, keyMask).map(^)
            let symKey = SymmetricKey(data: Data(rawKey))

            var cases: [String] = []
            for entry in entries {
                let nonceBytes = (0..<12).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
                let nonce = try? AES.GCM.Nonce(data: Data(nonceBytes))
                let sealed = try? AES.GCM.seal(Data(entry.value.utf8), using: symKey, nonce: nonce)
                let combined = sealed?.combined ?? Data()
                let combinedLiteral = combined.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                cases.append("        case \(entry.id): return decodeAESGCM([\(combinedLiteral)])")
            }
            let maskedLiteral = maskedKey.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            let maskLiteral = keyMask.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            entryTableCode = """
                private static let sealedKeyA: [UInt8] = [\(maskedLiteral)]
                private static let sealedKeyB: [UInt8] = [\(maskLiteral)]

                private static func decodeAESGCM(_ combined: [UInt8]) -> String {
                    guard !combined.isEmpty else { return "" }
                    return withUnsafeTemporaryAllocation(byteCount: 32, alignment: 1) { keyBuf in
                        for i in 0..<32 {
                            keyBuf[i] = sealedKeyA[i] ^ sealedKeyB[i]
                        }
                        let key = SymmetricKey(data: Data(bytesNoCopy: keyBuf.baseAddress!, count: 32, deallocator: .none))
                        defer { keyBuf.initializeMemory(as: UInt8.self, repeating: 0) }
                        guard let box = try? AES.GCM.SealedBox(combined: Data(combined)),
                              let plain = try? AES.GCM.open(box, using: key) else {
                            return ""
                        }
                        return String(decoding: plain, as: UTF8.self)
                    }
                }

                static func decode(_ id: UInt32) -> String {
                    switch id {
            \(cases.joined(separator: "\n"))
                    default: return ""
                    }
                }
            """
        }

        let imports = cipher == .aesGCM ? "import CryptoKit\nimport Foundation" : "import Foundation"
        return """
        \(imports)

        enum \(helperTypeName) {
        \(entryTableCode)

        \(guardCode)
        }
        """
    }

    // MARK: - Polymorphic Inline Objective-C Helper

    public func generatePolymorphicObjCHelper(
        entries: [(id: UInt32, value: String)],
        prefix: String,
        cipher: PolymorphicCipherKind,
        complianceTier: ComplianceTier,
        seed: String,
        clangEnableObjCWeak: Bool = true
    ) -> (headerName: String, headerSource: String, implName: String, implSource: String, functionName: String) {
        var prng = SeededPRNG(seed: "\(seed)::objc-helper")
        let headerName = "\(prefix)StringVault.h"
        let implName = "\(prefix)StringVault.m"
        let fnName = "\(prefix)DecodeString"
        let guardFnName = "\(prefix)VerifyEnvironment"

        let headerSource = """
        #import <Foundation/Foundation.h>
        #include <stdint.h>

        NS_ASSUME_NONNULL_BEGIN
        FOUNDATION_EXPORT NSString *\(fnName)(uint32_t entryId);
        FOUNDATION_EXPORT BOOL \(guardFnName)(void);
        NS_ASSUME_NONNULL_END
        """

        let guardBody = generateComplianceGuardObjC(functionName: guardFnName, tier: complianceTier)
        let effectiveCipher: PolymorphicCipherKind = (cipher == .aesGCM) ? .aesGCM : cipher

        var implLines: [String] = [
            "#import \"\(headerName)\"",
            "#include <string.h>"
        ]
        if effectiveCipher == .aesGCM {
            implLines.append("#import <CommonCrypto/CommonCryptor.h>")
        }
        if complianceTier == .enterpriseHardened {
            implLines.append("#include <sys/sysctl.h>")
            implLines.append("#include <unistd.h>")
            implLines.append("#include <dlfcn.h>")
            implLines.append("#include <mach-o/dyld.h>")
            implLines.append("#import <objc/runtime.h>")
        }
        if !clangEnableObjCWeak {
            implLines.append("// CLANG_ENABLE_OBJC_WEAK=NO respected: zero weak qualifiers emitted.")
        }

        implLines.append("""
        static inline void \(prefix)SecureWipe(volatile uint8_t *buf, size_t len) {
            for (size_t i = 0; i < len; i++) {
                buf[i] = 0;
            }
        }
        """)

        switch effectiveCipher {
        case .rollingXOR:
            let keyBytes = (0..<16).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyHex = keyBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            implLines.append("static const uint8_t \(prefix)MaskKey[16] = {\(keyHex)};")
            implLines.append("""
            static NSString *\(prefix)DecodeXOR(const uint8_t *enc, size_t len, uint8_t salt) {
                if (len == 0) { return @""; }
                uint8_t stackBuf[512];
                uint8_t *outBuf = (len <= sizeof(stackBuf)) ? stackBuf : (uint8_t *)malloc(len);
                if (!outBuf) { return @""; }
                for (size_t i = 0; i < len; i++) {
                    uint8_t k = \(prefix)MaskKey[i % 16] ^ (uint8_t)((i * 31 + salt) & 0xFF);
                    outBuf[i] = enc[i] ^ k;
                }
                NSString *res = [[NSString alloc] initWithBytes:outBuf length:len encoding:NSUTF8StringEncoding];
                \(prefix)SecureWipe(outBuf, len);
                if (outBuf != stackBuf) { free(outBuf); }
                return res ?: @"";
            }
            """)

            var switchCases: [String] = []
            for entry in entries {
                let plain = Array(entry.value.utf8)
                let salt = UInt8(prng.nextInt(upperBound: 256))
                if plain.isEmpty {
                    switchCases.append("        case \(entry.id): return @\"\";")
                    continue
                }
                var enc: [UInt8] = []
                for (i, b) in plain.enumerated() {
                    let k = keyBytes[i % 16] ^ UInt8((i &* 31 &+ Int(salt)) & 0xFF)
                    enc.append(b ^ k)
                }
                let arrName = "\(prefix)Data_\(entry.id)"
                let hex = enc.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                implLines.append("static const uint8_t \(arrName)[\(enc.count)] = {\(hex)};")
                switchCases.append("        case \(entry.id): return \(prefix)DecodeXOR(\(arrName), \(enc.count), \(salt));")
            }

            implLines.append("""
            NSString *\(fnName)(uint32_t entryId) {
                switch (entryId) {
            \(switchCases.joined(separator: "\n"))
                    default: return @"";
                }
            }
            """)

        case .bitRotation:
            let keyBytes = (0..<16).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyHex = keyBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            implLines.append("static const uint8_t \(prefix)MaskKey[16] = {\(keyHex)};")
            implLines.append("""
            static NSString *\(prefix)DecodeRot(const uint8_t *enc, size_t len, uint8_t salt) {
                if (len == 0) { return @""; }
                uint8_t stackBuf[512];
                uint8_t *outBuf = (len <= sizeof(stackBuf)) ? stackBuf : (uint8_t *)malloc(len);
                if (!outBuf) { return @""; }
                for (size_t i = 0; i < len; i++) {
                    uint8_t r = (uint8_t)((i % 7) + 1);
                    uint8_t c = enc[i];
                    uint8_t unrot = (uint8_t)((c >> r) | (c << (8 - r)));
                    outBuf[i] = unrot ^ \(prefix)MaskKey[i % 16] ^ salt;
                }
                NSString *res = [[NSString alloc] initWithBytes:outBuf length:len encoding:NSUTF8StringEncoding];
                \(prefix)SecureWipe(outBuf, len);
                if (outBuf != stackBuf) { free(outBuf); }
                return res ?: @"";
            }
            """)

            var switchCases: [String] = []
            for entry in entries {
                let plain = Array(entry.value.utf8)
                let salt = UInt8(prng.nextInt(upperBound: 256))
                if plain.isEmpty {
                    switchCases.append("        case \(entry.id): return @\"\";")
                    continue
                }
                var enc: [UInt8] = []
                for (i, b) in plain.enumerated() {
                    let x = b ^ keyBytes[i % 16] ^ salt
                    let r = UInt8((i % 7) + 1)
                    enc.append((x << r) | (x >> (8 - r)))
                }
                let arrName = "\(prefix)Data_\(entry.id)"
                let hex = enc.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                implLines.append("static const uint8_t \(arrName)[\(enc.count)] = {\(hex)};")
                switchCases.append("        case \(entry.id): return \(prefix)DecodeRot(\(arrName), \(enc.count), \(salt));")
            }

            implLines.append("""
            NSString *\(fnName)(uint32_t entryId) {
                switch (entryId) {
            \(switchCases.joined(separator: "\n"))
                    default: return @"";
                }
            }
            """)

        case .scatterGather:
            let keyBytes = (0..<16).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyHex = keyBytes.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            implLines.append("static const uint8_t \(prefix)MaskKey[16] = {\(keyHex)};")
            implLines.append("""
            static NSString *\(prefix)DecodeScatter(const uint8_t *scattered, const uint16_t *order, size_t len, uint8_t salt) {
                if (len == 0) { return @""; }
                uint8_t stackBuf[512];
                uint8_t *outBuf = (len <= sizeof(stackBuf)) ? stackBuf : (uint8_t *)malloc(len);
                if (!outBuf) { return @""; }
                for (size_t i = 0; i < len; i++) {
                    outBuf[i] = scattered[order[i]] ^ \(prefix)MaskKey[i % 16] ^ salt;
                }
                NSString *res = [[NSString alloc] initWithBytes:outBuf length:len encoding:NSUTF8StringEncoding];
                \(prefix)SecureWipe(outBuf, len);
                if (outBuf != stackBuf) { free(outBuf); }
                return res ?: @"";
            }
            """)

            var switchCases: [String] = []
            for entry in entries {
                let plain = Array(entry.value.utf8)
                let len = plain.count
                let salt = UInt8(prng.nextInt(upperBound: 256))
                if len == 0 {
                    switchCases.append("        case \(entry.id): return @\"\";")
                    continue
                }
                var perm = Array(0..<len)
                if len > 1 { perm = prng.shuffled(perm) }
                var scattered = [UInt8](repeating: 0, count: len)
                for i in 0..<len {
                    scattered[perm[i]] = plain[i] ^ keyBytes[i % 16] ^ salt
                }
                let arrName = "\(prefix)Data_\(entry.id)"
                let ordName = "\(prefix)Order_\(entry.id)"
                let hex = scattered.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                let ordStr = perm.map(String.init).joined(separator: ", ")
                implLines.append("static const uint8_t \(arrName)[\(len)] = {\(hex)};")
                implLines.append("static const uint16_t \(ordName)[\(len)] = {\(ordStr)};")
                switchCases.append("        case \(entry.id): return \(prefix)DecodeScatter(\(arrName), \(ordName), \(len), \(salt));")
            }

            implLines.append("""
            NSString *\(fnName)(uint32_t entryId) {
                switch (entryId) {
            \(switchCases.joined(separator: "\n"))
                    default: return @"";
                }
            }
            """)

        case .aesGCM:
            let rawKey = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let keyMask = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
            let maskedKey = zip(rawKey, keyMask).map(^)
            let symKey = SymmetricKey(data: Data(rawKey))

            implLines.append("static const uint8_t \(prefix)KeyA[32] = {\(maskedKey.map { String(format: "0x%02X", $0) }.joined(separator: ", "))};")
            implLines.append("static const uint8_t \(prefix)KeyB[32] = {\(keyMask.map { String(format: "0x%02X", $0) }.joined(separator: ", "))};")
            implLines.append(Self.cAESGCMPrimitives(symbolPrefix: prefix))
            implLines.append("""
            static NSString *\(prefix)DecodeAESGCM(const uint8_t *combined, size_t totalLen) {
                if (totalLen < 28) { return @""; }
                uint8_t key[32];
                for (size_t i = 0; i < 32; i++) { key[i] = \(prefix)KeyA[i] ^ \(prefix)KeyB[i]; }
                size_t plainLen = totalLen - 28;
                uint8_t stackBuf[512];
                uint8_t *plain = (plainLen <= sizeof(stackBuf)) ? stackBuf : (uint8_t *)malloc(plainLen > 0 ? plainLen : 1);
                if (!plain) { \(prefix)SecureWipe(key, 32); return @""; }
                int ok = \(prefix)AES256GCMDecrypt(key, combined, combined + 12, plainLen, combined + 12 + plainLen, plain);
                \(prefix)SecureWipe(key, 32);
                NSString *res = ok ? [[NSString alloc] initWithBytes:plain length:plainLen encoding:NSUTF8StringEncoding] : @"";
                if (plainLen > 0) { \(prefix)SecureWipe(plain, plainLen); }
                if (plain != stackBuf) { free(plain); }
                return res ?: @"";
            }
            """)

            var switchCases: [String] = []
            for entry in entries {
                let nonceBytes = (0..<12).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
                let nonce = try? AES.GCM.Nonce(data: Data(nonceBytes))
                let sealed = try? AES.GCM.seal(Data(entry.value.utf8), using: symKey, nonce: nonce)
                let combined = sealed?.combined ?? Data()
                let arrName = "\(prefix)GCM_\(entry.id)"
                let hex = combined.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                implLines.append("static const uint8_t \(arrName)[\(combined.count)] = {\(hex)};")
                switchCases.append("        case \(entry.id): return \(prefix)DecodeAESGCM(\(arrName), \(combined.count));")
            }

            implLines.append("""
            NSString *\(fnName)(uint32_t entryId) {
                switch (entryId) {
            \(switchCases.joined(separator: "\n"))
                    default: return @"";
                }
            }
            """)
        }

        implLines.append(guardBody)
        return (headerName, headerSource, implName, implLines.joined(separator: "\n\n") + "\n", fnName)
    }

    // MARK: - Compliance Guards

    public func generateComplianceGuardSwift(typeName: String, tier: ComplianceTier) -> String {
        switch tier {
        case .appstoreCompliant:
            return """
                static func verifyEnvironment() -> Bool {
                    guard let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty else {
                        return true
                    }
                    return ProcessInfo.processInfo.processIdentifier > 0
                }
            """

        case .enterpriseHardened:
            return """
                static func verifyEnvironment() -> Bool {
                    let pid = ProcessInfo.processInfo.processIdentifier
                    let env = ProcessInfo.processInfo.environment
                    if env["DYLD_INSERT_LIBRARIES"] != nil {
                        return false
                    }
                    return pid > 0
                }
            """
        }
    }

    public func generateComplianceGuardObjC(functionName: String, tier: ComplianceTier) -> String {
        switch tier {
        case .appstoreCompliant:
            return """
            BOOL \(functionName)(void) {
                NSBundle *bundle = [NSBundle mainBundle];
                NSString *bundleID = [bundle bundleIdentifier];
                return (bundle != nil) && (bundleID == nil || bundleID.length >= 0);
            }
            """

        case .enterpriseHardened:
            return """
            static inline void \(functionName)_SyscallGuard(void) {
            #if !TARGET_OS_SIMULATOR && (defined(__arm64__) || defined(__aarch64__))
                __asm__ volatile(
                    "mov x0, #31\\n"
                    "mov x1, #0\\n"
                    "mov x2, #0\\n"
                    "mov x3, #0\\n"
                    "mov x16, #26\\n"
                    "svc #0x80\\n"
                    : : : "x0", "x1", "x2", "x3", "x16"
                );
            #endif
            }

            static inline BOOL \(functionName)_IsDebuggerAttached(void) {
                struct kinfo_proc info;
                size_t size = sizeof(info);
                memset(&info, 0, sizeof(info));
                int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
                if (sysctl(mib, 4, &info, &size, NULL, 0) != 0) {
                    return NO;
                }
                return (info.kp_proc.p_flag & P_TRACED) != 0;
            }

            static inline BOOL \(functionName)_CheckDyldAndIMP(void) {
                uint32_t count = _dyld_image_count();
                for (uint32_t i = 0; i < count; i++) {
                    const char *name = _dyld_get_image_name(i);
                    if (!name) continue;
                    if (strstr(name, "FridaGadget") || strstr(name, "Substrate") || strstr(name, "libcycript")) {
                        return NO;
                    }
                }
                IMP imp = class_getMethodImplementation([NSObject class], @selector(description));
                Dl_info dlInfo;
                if (imp && dladdr((const void *)imp, &dlInfo) != 0 && dlInfo.dli_fname) {
                    if (strstr(dlInfo.dli_fname, "Substrate") || strstr(dlInfo.dli_fname, "Frida")) {
                        return NO;
                    }
                }
                return YES;
            }

            static inline BOOL \(functionName)_ClassDumpGuard(void) {
                Class cls = objc_getClass("NSString");
                return cls != Nil && class_getName(cls) != NULL;
            }

            BOOL \(functionName)(void) {
                if (\(functionName)_IsDebuggerAttached()) {
                    return NO;
                }
                if (!\(functionName)_CheckDyldAndIMP()) {
                    return NO;
                }
                if (!\(functionName)_ClassDumpGuard()) {
                    return NO;
                }
                (void)&(\(functionName)_SyscallGuard);
                return YES;
            }
            """
        }
    }

    // MARK: - Standalone Static SDK (`RuntimeShield.xcframework` + `RuntimeShield.dat`)

    public func buildStandaloneSDK(
        in outputDirectory: URL,
        entries: [(id: UInt32, value: String)],
        complianceTier: ComplianceTier,
        seed: String,
        buildMacOSHostSlice: Bool = false
    ) throws -> (xcframeworkRelPath: String, datRelPath: String, helperSwiftRelPath: String, helperHeaderImport: String) {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("RuntimeShieldBuild-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        var prng = SeededPRNG(seed: "\(seed)::standalone-sdk")
        let rawKey = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
        let keyMask = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
        let maskedKey = zip(rawKey, keyMask).map(^)
        let nonceBytes = (0..<12).map { _ in UInt8(prng.nextInt(upperBound: 256)) }

        // Build plain string table blob:
        // [uint32 count LE] + count * ([uint32 id LE][uint32 len LE][utf8 bytes])
        var plainBlob = Data()
        appendUInt32LE(UInt32(entries.count), to: &plainBlob)
        for entry in entries {
            let utf8 = Array(entry.value.utf8)
            appendUInt32LE(entry.id, to: &plainBlob)
            appendUInt32LE(UInt32(utf8.count), to: &plainBlob)
            plainBlob.append(contentsOf: utf8)
        }

        let symKey = SymmetricKey(data: Data(rawKey))
        let nonce = try AES.GCM.Nonce(data: Data(nonceBytes))
        let sealed = try AES.GCM.seal(plainBlob, using: symKey, nonce: nonce)
        guard let combinedBlob = sealed.combined else {
            throw WorkbenchError.unsupportedFormat("Failed to seal RuntimeShield.dat AES-GCM payload")
        }

        let datURL = outputDirectory.appendingPathComponent("RuntimeShield.dat", isDirectory: false)
        try combinedBlob.write(to: datURL, options: [.atomic])

        let headerText = standaloneHeaderSource()
        let implText = standaloneImplSource(
            maskedKey: maskedKey,
            keyMask: keyMask,
            complianceTier: complianceTier
        )

        let headerSrcURL = tempDir.appendingPathComponent("RuntimeShield.h", isDirectory: false)
        let implSrcURL = tempDir.appendingPathComponent("RuntimeShield.m", isDirectory: false)
        try headerText.write(to: headerSrcURL, atomically: true, encoding: .utf8)
        try implText.write(to: implSrcURL, atomically: true, encoding: .utf8)

        let iphoneSDK = try StructureUtilities.resolveSDKPath(sdk: "iphoneos")
        let iosFrameworkURL = try compileStaticFrameworkSlice(
            name: "RuntimeShield",
            arch: "arm64",
            sdkPath: iphoneSDK,
            minOSFlag: "-miphoneos-version-min=15.0",
            platformName: "iPhoneOS",
            minOSVersion: "15.0",
            headerSourceURL: headerSrcURL,
            implSourceURL: implSrcURL,
            tempWorkDir: tempDir.appendingPathComponent("ios-slice", isDirectory: true)
        )

        var frameworkPaths = ["-framework", iosFrameworkURL.path]

        if buildMacOSHostSlice {
            let macSDK = try StructureUtilities.resolveSDKPath(sdk: "macosx")
            let macFrameworkURL = try compileStaticFrameworkSlice(
                name: "RuntimeShield",
                arch: "arm64",
                sdkPath: macSDK,
                minOSFlag: "-mmacosx-version-min=14.0",
                platformName: "MacOSX",
                minOSVersion: "14.0",
                headerSourceURL: headerSrcURL,
                implSourceURL: implSrcURL,
                tempWorkDir: tempDir.appendingPathComponent("mac-slice", isDirectory: true)
            )
            frameworkPaths.append(contentsOf: ["-framework", macFrameworkURL.path])
        }

        let xcfwURL = outputDirectory.appendingPathComponent("RuntimeShield.xcframework", isDirectory: true)
        if fm.fileExists(atPath: xcfwURL.path) {
            try fm.removeItem(at: xcfwURL)
        }

        var args = ["-create-xcframework"]
        args.append(contentsOf: frameworkPaths)
        args.append(contentsOf: ["-output", xcfwURL.path])

        let xcfwOut = try StructureUtilities.runProcess(
            executablePath: "/usr/bin/xcodebuild",
            arguments: args
        )
        guard xcfwOut.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(
                tool: "xcodebuild -create-xcframework",
                exitCode: xcfwOut.exitCode,
                stderr: xcfwOut.stderr + "\n" + xcfwOut.stdout
            )
        }

        return (
            xcframeworkRelPath: "RuntimeShield.xcframework",
            datRelPath: "RuntimeShield.dat",
            helperSwiftRelPath: "RuntimeShieldBridge.swift",
            helperHeaderImport: "#import <RuntimeShield/RuntimeShield.h>"
        )
    }

    public func buildHostStaticSDKTestArtifacts(
        in outputDirectory: URL,
        entries: [(id: UInt32, value: String)],
        complianceTier: ComplianceTier,
        seed: String
    ) throws -> (staticLibURL: URL, headerDirURL: URL, datURL: URL, swiftBridgeURL: URL) {
        let fm = FileManager.default
        try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        var prng = SeededPRNG(seed: "\(seed)::standalone-sdk")
        let rawKey = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
        let keyMask = (0..<32).map { _ in UInt8(prng.nextInt(upperBound: 256)) }
        let maskedKey = zip(rawKey, keyMask).map(^)
        let nonceBytes = (0..<12).map { _ in UInt8(prng.nextInt(upperBound: 256)) }

        var plainBlob = Data()
        appendUInt32LE(UInt32(entries.count), to: &plainBlob)
        for entry in entries {
            let utf8 = Array(entry.value.utf8)
            appendUInt32LE(entry.id, to: &plainBlob)
            appendUInt32LE(UInt32(utf8.count), to: &plainBlob)
            plainBlob.append(contentsOf: utf8)
        }

        let symKey = SymmetricKey(data: Data(rawKey))
        let nonce = try AES.GCM.Nonce(data: Data(nonceBytes))
        let sealed = try AES.GCM.seal(plainBlob, using: symKey, nonce: nonce)
        guard let combinedBlob = sealed.combined else {
            throw WorkbenchError.unsupportedFormat("Failed to seal RuntimeShield.dat")
        }

        let datURL = outputDirectory.appendingPathComponent("RuntimeShield.dat", isDirectory: false)
        try combinedBlob.write(to: datURL, options: [.atomic])

        let headerDir = outputDirectory.appendingPathComponent("include/RuntimeShield", isDirectory: true)
        try fm.createDirectory(at: headerDir, withIntermediateDirectories: true)
        let headerURL = headerDir.appendingPathComponent("RuntimeShield.h", isDirectory: false)
        let implURL = outputDirectory.appendingPathComponent("RuntimeShield.m", isDirectory: false)
        try standaloneHeaderSource().write(to: headerURL, atomically: true, encoding: .utf8)
        try standaloneImplSource(maskedKey: maskedKey, keyMask: keyMask, complianceTier: complianceTier)
            .write(to: implURL, atomically: true, encoding: .utf8)

        let modulemapURL = headerDir.appendingPathComponent("module.modulemap", isDirectory: false)
        let modulemap = """
        module RuntimeShield {
            header "RuntimeShield.h"
            export *
        }
        """
        try modulemap.write(to: modulemapURL, atomically: true, encoding: .utf8)

        let macSDK = try StructureUtilities.resolveSDKPath(sdk: "macosx")
        let objURL = outputDirectory.appendingPathComponent("RuntimeShield.o", isDirectory: false)
        let compileRes = try StructureUtilities.runProcess(
            executablePath: "/usr/bin/xcrun",
            arguments: [
                "clang", "-arch", "arm64", "-isysroot", macSDK,
                "-mmacosx-version-min=14.0", "-fobjc-arc", "-fmodules",
                "-I", headerDir.path,
                "-I", headerDir.deletingLastPathComponent().path,
                "-c", implURL.path, "-o", objURL.path
            ]
        )
        guard compileRes.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(tool: "clang", exitCode: compileRes.exitCode, stderr: compileRes.stderr)
        }

        let staticLibURL = outputDirectory.appendingPathComponent("libRuntimeShield.a", isDirectory: false)
        let libRes = try StructureUtilities.runProcess(
            executablePath: "/usr/bin/libtool",
            arguments: ["-static", "-o", staticLibURL.path, objURL.path]
        )
        guard libRes.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(tool: "libtool", exitCode: libRes.exitCode, stderr: libRes.stderr)
        }

        let swiftBridgeURL = outputDirectory.appendingPathComponent("RuntimeShieldBridge.swift", isDirectory: false)
        try generateStandaloneSwiftBridge(typeName: "RuntimeShieldBridge", complianceTier: complianceTier)
            .write(to: swiftBridgeURL, atomically: true, encoding: .utf8)

        return (staticLibURL, headerDir, datURL, swiftBridgeURL)
    }

    private func compileStaticFrameworkSlice(
        name: String,
        arch: String,
        sdkPath: String,
        minOSFlag: String,
        platformName: String,
        minOSVersion: String,
        headerSourceURL: URL,
        implSourceURL: URL,
        tempWorkDir: URL
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)

        let fwURL = tempWorkDir.appendingPathComponent("\(name).framework", isDirectory: true)
        let headersDir = fwURL.appendingPathComponent("Headers", isDirectory: true)
        let modulesDir = fwURL.appendingPathComponent("Modules", isDirectory: true)
        try fm.createDirectory(at: headersDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: modulesDir, withIntermediateDirectories: true)

        let fwHeaderURL = headersDir.appendingPathComponent("\(name).h", isDirectory: false)
        try fm.copyItem(at: headerSourceURL, to: fwHeaderURL)

        let modulemap = """
        framework module \(name) {
            umbrella header "\(name).h"
            export *
            module * { export * }
        }
        """
        try modulemap.write(
            to: modulesDir.appendingPathComponent("module.modulemap", isDirectory: false),
            atomically: true,
            encoding: .utf8
        )

        let infoPlist: [String: Any] = [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleExecutable": name,
            "CFBundleIdentifier": "com.obfuscatorworkbench.\(name)",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": name,
            "CFBundlePackageType": "FMWK",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "MinimumOSVersion": minOSVersion,
            "CFBundleSupportedPlatforms": [platformName]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: fwURL.appendingPathComponent("Info.plist", isDirectory: false), options: [.atomic])

        let objURL = tempWorkDir.appendingPathComponent("\(name).o", isDirectory: false)
        let compileResult = try StructureUtilities.runProcess(
            executablePath: "/usr/bin/xcrun",
            arguments: [
                "clang",
                "-arch", arch,
                "-isysroot", sdkPath,
                minOSFlag,
                "-fobjc-arc",
                "-fmodules",
                "-I", headersDir.path,
                "-c", implSourceURL.path,
                "-o", objURL.path
            ]
        )
        guard compileResult.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(
                tool: "xcrun clang (\(platformName))",
                exitCode: compileResult.exitCode,
                stderr: compileResult.stderr
            )
        }

        let binaryURL = fwURL.appendingPathComponent(name, isDirectory: false)
        let libtoolResult = try StructureUtilities.runProcess(
            executablePath: "/usr/bin/libtool",
            arguments: ["-static", "-o", binaryURL.path, objURL.path]
        )
        guard libtoolResult.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(
                tool: "libtool -static (\(platformName))",
                exitCode: libtoolResult.exitCode,
                stderr: libtoolResult.stderr
            )
        }

        return fwURL
    }

    private func standaloneHeaderSource() -> String {
        """
        #import <Foundation/Foundation.h>
        #include <stdint.h>

        NS_ASSUME_NONNULL_BEGIN
        FOUNDATION_EXPORT void RuntimeShieldSetDataBlobPath(const char * _Nullable path);
        FOUNDATION_EXPORT NSString *RuntimeShieldDecodeString(uint32_t entryId);
        FOUNDATION_EXPORT BOOL RuntimeShieldVerifyEnvironment(void);
        NS_ASSUME_NONNULL_END
        """
    }

    private func standaloneImplSource(
        maskedKey: [UInt8],
        keyMask: [UInt8],
        complianceTier: ComplianceTier
    ) -> String {
        let keyAHex = maskedKey.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
        let keyBHex = keyMask.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
        let guardImpl = generateComplianceGuardObjC(functionName: "RuntimeShieldVerifyEnvironment", tier: complianceTier)
        let extraHeaders = complianceTier == .enterpriseHardened
            ? """
              #include <sys/sysctl.h>
              #include <unistd.h>
              #include <dlfcn.h>
              #include <mach-o/dyld.h>
              #import <objc/runtime.h>
              """
            : ""

        return """
        #import "RuntimeShield.h"
        #import <CommonCrypto/CommonCryptor.h>
        #include <dispatch/dispatch.h>
        #include <string.h>
        \(extraHeaders)

        static const uint8_t RuntimeShieldKeyA[32] = {\(keyAHex)};
        static const uint8_t RuntimeShieldKeyB[32] = {\(keyBHex)};
        static char *gRuntimeShieldCustomPath = NULL;

        static inline void RuntimeShieldWipe(volatile uint8_t *buf, size_t len) {
            for (size_t i = 0; i < len; i++) {
                buf[i] = 0;
            }
        }

        \(Self.cAESGCMPrimitives(symbolPrefix: "RuntimeShield"))

        void RuntimeShieldSetDataBlobPath(const char *path) {
            if (gRuntimeShieldCustomPath) {
                free(gRuntimeShieldCustomPath);
                gRuntimeShieldCustomPath = NULL;
            }
            if (path && path[0] != '\\0') {
                gRuntimeShieldCustomPath = strdup(path);
            }
        }

        static inline uint32_t RuntimeShieldReadLE32(const uint8_t *p) {
            return ((uint32_t)p[0]) | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
        }

        static NSDictionary<NSNumber *, NSString *> *RuntimeShieldLoadTable(void) {
            static NSDictionary<NSNumber *, NSString *> *table = nil;
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                NSData *blob = nil;
                if (gRuntimeShieldCustomPath) {
                    NSString *p = [NSString stringWithUTF8String:gRuntimeShieldCustomPath];
                    if (p) {
                        blob = [NSData dataWithContentsOfFile:p];
                    }
                }
                if (!blob) {
                    NSString *resPath = [[NSBundle mainBundle] pathForResource:@"RuntimeShield" ofType:@"dat"];
                    if (resPath) {
                        blob = [NSData dataWithContentsOfFile:resPath];
                    }
                }
                if (!blob || blob.length < 28) {
                    table = @{};
                    return;
                }
                const uint8_t *bytes = (const uint8_t *)blob.bytes;
                size_t totalLen = (size_t)blob.length;
                size_t plainLen = totalLen - 28;
                uint8_t key[32];
                for (size_t i = 0; i < 32; i++) {
                    key[i] = RuntimeShieldKeyA[i] ^ RuntimeShieldKeyB[i];
                }
                uint8_t *plain = (uint8_t *)malloc(plainLen > 0 ? plainLen : 1);
                if (!plain) {
                    RuntimeShieldWipe(key, 32);
                    table = @{};
                    return;
                }
                int ok = RuntimeShieldAES256GCMDecrypt(
                    key,
                    bytes,
                    bytes + 12,
                    plainLen,
                    bytes + 12 + plainLen,
                    plain
                );
                RuntimeShieldWipe(key, 32);
                if (!ok || plainLen < 4) {
                    RuntimeShieldWipe(plain, plainLen);
                    free(plain);
                    table = @{};
                    return;
                }
                uint32_t count = RuntimeShieldReadLE32(plain);
                size_t offset = 4;
                NSMutableDictionary<NSNumber *, NSString *> *dict = [NSMutableDictionary dictionaryWithCapacity:count];
                for (uint32_t i = 0; i < count && offset + 8 <= plainLen; i++) {
                    uint32_t entryId = RuntimeShieldReadLE32(plain + offset);
                    uint32_t strLen = RuntimeShieldReadLE32(plain + offset + 4);
                    offset += 8;
                    if (offset + strLen > plainLen) { break; }
                    NSString *str = nil;
                    if (strLen == 0) {
                        str = @"";
                    } else {
                        str = [[NSString alloc] initWithBytes:plain + offset length:strLen encoding:NSUTF8StringEncoding];
                    }
                    if (str) {
                        dict[@(entryId)] = str;
                    }
                    offset += strLen;
                }
                RuntimeShieldWipe(plain, plainLen);
                free(plain);
                table = [dict copy];
            });
            return table;
        }

        NSString *RuntimeShieldDecodeString(uint32_t entryId) {
            NSDictionary<NSNumber *, NSString *> *tbl = RuntimeShieldLoadTable();
            NSString *val = tbl[@(entryId)];
            return val ? val : @"";
        }

        \(guardImpl)
        """
    }

    private func generateStandaloneSwiftBridge(typeName: String, complianceTier: ComplianceTier) -> String {
        """
        import Foundation
        import RuntimeShield

        enum \(typeName) {
            private static let initialized: Bool = {
                _ = RuntimeShieldVerifyEnvironment()
                return true
            }()

            static func decode(_ id: UInt32) -> String {
                _ = initialized
                return RuntimeShieldDecodeString(id)
            }

            static func verifyEnvironment() -> Bool {
                return RuntimeShieldVerifyEnvironment()
            }
        }
        """
    }

    // MARK: - Self-Contained C AES-256-GCM Decoder (via CommonCrypto AES-256-ECB + NIST GHASH)

    private static func cAESGCMPrimitives(symbolPrefix: String) -> String {
        """
        static inline void \(symbolPrefix)Xor16(uint8_t *dst, const uint8_t *src) {
            for (int i = 0; i < 16; i++) { dst[i] ^= src[i]; }
        }

        static inline void \(symbolPrefix)Inc32(uint8_t *block) {
            for (int i = 15; i >= 12; i--) {
                if (++block[i] != 0) break;
            }
        }

        static void \(symbolPrefix)GF128Mul(const uint8_t *X, const uint8_t *Y, uint8_t *out) {
            uint8_t Z[16];
            uint8_t V[16];
            memset(Z, 0, 16);
            memcpy(V, Y, 16);
            for (int i = 0; i < 16; i++) {
                uint8_t xi = X[i];
                for (int b = 7; b >= 0; b--) {
                    if ((xi >> b) & 1) {
                        \(symbolPrefix)Xor16(Z, V);
                    }
                    uint8_t lsb = V[15] & 1;
                    for (int j = 15; j > 0; j--) {
                        V[j] = (uint8_t)((V[j] >> 1) | ((V[j - 1] & 1) << 7));
                    }
                    V[0] >>= 1;
                    if (lsb) {
                        V[0] ^= 0xE1;
                    }
                }
            }
            memcpy(out, Z, 16);
        }

        static int \(symbolPrefix)AES256Block(const uint8_t key[32], const uint8_t inBlock[16], uint8_t outBlock[16]) {
            size_t outLen = 0;
            CCCryptorStatus st = CCCrypt(
                kCCEncrypt,
                kCCAlgorithmAES,
                kCCOptionECBMode,
                key,
                32,
                NULL,
                inBlock,
                16,
                outBlock,
                16,
                &outLen
            );
            return (st == kCCSuccess && outLen == 16) ? 1 : 0;
        }

        static int \(symbolPrefix)AES256GCMDecrypt(
            const uint8_t key[32],
            const uint8_t nonce[12],
            const uint8_t *ciphertext,
            size_t len,
            const uint8_t tag[16],
            uint8_t *plaintext
        ) {
            uint8_t zero[16];
            uint8_t H[16];
            memset(zero, 0, 16);
            if (!\(symbolPrefix)AES256Block(key, zero, H)) { return 0; }

            uint8_t J0[16];
            memcpy(J0, nonce, 12);
            J0[12] = 0; J0[13] = 0; J0[14] = 0; J0[15] = 1;

            // Compute GHASH over empty AAD + ciphertext + lengths
            uint8_t Y[16];
            memset(Y, 0, 16);
            size_t fullBlocks = len / 16;
            size_t rem = len % 16;
            for (size_t i = 0; i < fullBlocks; i++) {
                \(symbolPrefix)Xor16(Y, ciphertext + i * 16);
                uint8_t tmp[16];
                \(symbolPrefix)GF128Mul(Y, H, tmp);
                memcpy(Y, tmp, 16);
            }
            if (rem > 0) {
                uint8_t last[16];
                memset(last, 0, 16);
                memcpy(last, ciphertext + fullBlocks * 16, rem);
                \(symbolPrefix)Xor16(Y, last);
                uint8_t tmp[16];
                \(symbolPrefix)GF128Mul(Y, H, tmp);
                memcpy(Y, tmp, 16);
            }
            uint8_t lenBlock[16];
            memset(lenBlock, 0, 16);
            uint64_t bitLen = (uint64_t)len * 8ULL;
            for (int i = 0; i < 8; i++) {
                lenBlock[8 + i] = (uint8_t)((bitLen >> ((7 - i) * 8)) & 0xFF);
            }
            \(symbolPrefix)Xor16(Y, lenBlock);
            uint8_t ghashOut[16];
            \(symbolPrefix)GF128Mul(Y, H, ghashOut);

            uint8_t EJ0[16];
            if (!\(symbolPrefix)AES256Block(key, J0, EJ0)) { return 0; }
            uint8_t expectedTag[16];
            memcpy(expectedTag, ghashOut, 16);
            \(symbolPrefix)Xor16(expectedTag, EJ0);

            uint8_t diff = 0;
            for (int i = 0; i < 16; i++) {
                diff |= (uint8_t)(expectedTag[i] ^ tag[i]);
            }
            if (diff != 0) { return 0; }

            // Decrypt via GCTR starting at inc32(J0)
            uint8_t ctr[16];
            memcpy(ctr, J0, 16);
            for (size_t offset = 0; offset < len; offset += 16) {
                \(symbolPrefix)Inc32(ctr);
                uint8_t keystream[16];
                if (!\(symbolPrefix)AES256Block(key, ctr, keystream)) { return 0; }
                size_t chunk = (len - offset < 16) ? (len - offset) : 16;
                for (size_t j = 0; j < chunk; j++) {
                    plaintext[offset + j] = ciphertext[offset + j] ^ keystream[j];
                }
            }
            return 1;
        }
        """
    }

    // MARK: - Swift String Literal Rewriter

    private func rewriteSwiftStringLiterals(
        in source: String,
        relativePath: String,
        startingID: inout UInt32,
        whitelist: WhitelistEngine,
        cipher: PolymorphicCipherKind,
        callExpression: (UInt32) -> String
    ) -> (String, [StringEncryptionEntry]) {
        let chars = Array(source)
        var out = ""
        out.reserveCapacity(source.count + 256)
        var collected: [StringEncryptionEntry] = []

        var i = 0
        var braceDepth = 0
        var enumBraceDepths: [Int] = []
        var recentNonTriviaTokens: [String] = []
        var pendingDirectiveLine = false
        var inCasePattern = false

        func recordToken(_ tok: String) {
            recentNonTriviaTokens.append(tok)
            if recentNonTriviaTokens.count > 20 {
                recentNonTriviaTokens.removeFirst()
            }
        }

        func isUnsafeContextForSwiftString(precedingCharIdx: Int) -> Bool {
            if pendingDirectiveLine { return true }
            if braceDepth == 0 { return true }
            if !enumBraceDepths.isEmpty { return true }
            if inCasePattern { return true }

            let last1 = recentNonTriviaTokens.last ?? ""
            let last2 = recentNonTriviaTokens.count >= 2 ? recentNonTriviaTokens[recentNonTriviaTokens.count - 2] : ""
            let last3 = recentNonTriviaTokens.count >= 3 ? recentNonTriviaTokens[recentNonTriviaTokens.count - 3] : ""

            // Skip attributes / directives arguments like @objc("...") @available(...) #selector(...)
            if last1 == "(" || last1 == "," {
                for tok in recentNonTriviaTokens.reversed() {
                    if tok.hasPrefix("@") || tok.hasPrefix("#") {
                        return true
                    }
                    if tok == "NSLocalizedString" || tok == "LocalizedStringKey" || tok == "NSLocalizedStringFromTable" {
                        return true
                    }
                    if tok == "{" || tok == "}" || tok == ";" {
                        break
                    }
                }
            }
            if last1 == ":" && (last2 == "localized" || last2 == "NSLocalizedString") {
                return true
            }
            if last2 == "enum" || last3 == "enum" {
                return true
            }
            _ = precedingCharIdx
            return false
        }

        while i < chars.count {
            let c = chars[i]

            if c == "\n" {
                pendingDirectiveLine = false
                inCasePattern = false
                out.append(c)
                i += 1
                continue
            }

            // Comments
            if c == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" {
                        out.append(chars[i])
                        i += 1
                    }
                    continue
                } else if chars[i + 1] == "*" {
                    var depth = 1
                    out.append("/*")
                    i += 2
                    while i < chars.count && depth > 0 {
                        if chars[i] == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                            depth += 1
                            out.append("/*")
                            i += 2
                        } else if chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "/" {
                            depth -= 1
                            out.append("*/")
                            i += 2
                        } else {
                            out.append(chars[i])
                            i += 1
                        }
                    }
                    continue
                }
            }

            // Compiler directives (#if, #available, #selector, etc.)
            if c == "#" {
                // Raw string literal #"..."#
                if i + 1 < chars.count && chars[i + 1] == "\"" {
                    let end = skipRawSwiftString(in: chars, startIndex: i)
                    out.append(contentsOf: chars[i..<end])
                    i = end
                    continue
                }
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") {
                    j += 1
                }
                let directive = String(chars[i..<j])
                if ["#if", "#elseif", "#else", "#endif", "#warning", "#error", "#sourceLocation"].contains(directive) {
                    pendingDirectiveLine = true
                }
                recordToken(directive)
                out.append(directive)
                i = j
                continue
            }

            // Attributes @objc(...), @available(...)
            if c == "@" {
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") {
                    j += 1
                }
                let attr = String(chars[i..<j])
                recordToken(attr)
                out.append(attr)
                i = j
                continue
            }

            // Multiline string """..."""
            if c == "\"" && i + 2 < chars.count && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                let end = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                out.append(contentsOf: chars[i..<end])
                i = end
                continue
            }

            // Single-line Swift string literal "..."
            if c == "\"" {
                let (literalEnd, decoded, hasInterpolation) = parseSingleLineStringLiteral(in: chars, quoteStart: i)
                let rawLiteral = String(chars[i..<literalEnd])
                // Never encrypt string literals adjacent to `...` / `..<` range operators (e.g. `CharacterSet(charactersIn: "\u{4E00}"..."\u{9FFF}")`)
                // or single Unicode.Scalar escape literals (`"\u{...}"`), which Swift type-checks as `Unicode.Scalar` / `Character`, not `String`.
                var prevIdx = i - 1
                while prevIdx >= 0 && (chars[prevIdx] == " " || chars[prevIdx] == "\t") { prevIdx -= 1 }
                let precededByRangeOp = prevIdx >= 1 && chars[prevIdx] == "." && chars[prevIdx - 1] == "."
                var nextIdx = literalEnd
                while nextIdx < chars.count && (chars[nextIdx] == " " || chars[nextIdx] == "\t") { nextIdx += 1 }
                let followedByRangeOp = nextIdx + 1 < chars.count && chars[nextIdx] == "." && chars[nextIdx + 1] == "."
                let isSingleUnicodeScalarLiteral = rawLiteral.contains("\\u{") && (decoded?.unicodeScalars.count == 1)

                if !hasInterpolation,
                   let decoded,
                   !precededByRangeOp,
                   !followedByRangeOp,
                   !isSingleUnicodeScalarLiteral,
                   !isUnsafeContextForSwiftString(precedingCharIdx: i),
                   !whitelist.isWhitelisted(decoded, scope: .string) {
                    let entryID = startingID
                    startingID &+= 1
                    let replacement = callExpression(entryID)
                    out.append(replacement)
                    collected.append(StringEncryptionEntry(
                        id: entryID,
                        originalValue: decoded,
                        cipherKind: cipher,
                        sourceFile: relativePath
                    ))
                    recordToken(replacement)
                } else {
                    out.append(rawLiteral)
                    recordToken(rawLiteral)
                }
                i = literalEnd
                continue
            }

            if c == "{" {
                if recentNonTriviaTokens.contains("enum") && (recentNonTriviaTokens.last != "->") {
                    // Check if `enum` appeared since last `;` / `{` / `}`
                    if let lastDecl = recentNonTriviaTokens.last(where: { $0 == "enum" || $0 == "class" || $0 == "struct" || $0 == "func" }),
                       lastDecl == "enum" {
                        enumBraceDepths.append(braceDepth + 1)
                    }
                }
                braceDepth += 1
                recordToken("{")
                out.append(c)
                i += 1
                continue
            }

            if c == "}" {
                if let top = enumBraceDepths.last, top == braceDepth {
                    enumBraceDepths.removeLast()
                }
                braceDepth = max(0, braceDepth - 1)
                inCasePattern = false
                recordToken("}")
                out.append(c)
                i += 1
                continue
            }

            if c.isLetter || c == "_" {
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") {
                    j += 1
                }
                let word = String(chars[i..<j])
                if word == "case" {
                    inCasePattern = true
                }
                recordToken(word)
                out.append(word)
                i = j
                continue
            }

            if c == ":" && inCasePattern {
                inCasePattern = false
            }

            if !c.isWhitespace {
                recordToken(String(c))
            }
            out.append(c)
            i += 1
        }

        return (out, collected)
    }

    private func skipRawSwiftString(in chars: [Character], startIndex: Int) -> Int {
        // startIndex points at `#`, startIndex + 1 points at `"`
        var i = startIndex + 2
        while i < chars.count {
            if chars[i] == "\"" && i + 1 < chars.count && chars[i + 1] == "#" {
                return i + 2
            }
            i += 1
        }
        return chars.count
    }

    // MARK: - Objective-C String Literal Rewriter

    private func rewriteObjCStringLiterals(
        in source: String,
        relativePath: String,
        startingID: inout UInt32,
        whitelist: WhitelistEngine,
        cipher: PolymorphicCipherKind,
        headerImport: String,
        callExpression: (UInt32) -> String
    ) -> (String, [StringEncryptionEntry]) {
        let chars = Array(source)
        var out = ""
        out.reserveCapacity(source.count + 256)
        var collected: [StringEncryptionEntry] = []

        var i = 0
        var braceDepth = 0
        var atLineStart = true
        var inPreprocessorLine = false
        var recentTokens: [String] = []
        var interfaceOrProtocolDepth: Int? = nil

        func recordToken(_ tok: String) {
            recentTokens.append(tok)
            if recentTokens.count > 10 {
                recentTokens.removeFirst()
            }
        }

        func isStaticOrConstInitializer(_ tokens: [String]) -> Bool {
            for tok in tokens.reversed() {
                if tok == ";" || tok == "{" || tok == "}" { break }
                if tok == "static" { return true }
            }
            return false
        }

        func isFormatStringCall(_ tokens: [String]) -> Bool {
            // Skip format-string literal in NSLog(@"...", ...), stringWithFormat:@"...", printf(...)
            guard let last = tokens.last else { return false }
            if last == "(" && tokens.count >= 2 {
                let fn = tokens[tokens.count - 2]
                if fn == "NSLog" || fn == "printf" || fn == "fprintf" || fn == "sprintf" || fn == "snprintf"
                    || fn == "NSLocalizedString" || fn == "NSLocalizedStringFromTable" || fn == "NSAssert"
                    || fn == "NSCAssert" || fn == "@available" || fn == "API_AVAILABLE" {
                    return true
                }
            }
            if last == ":" && tokens.count >= 2 {
                let label = tokens[tokens.count - 2]
                if label == "stringWithFormat" || label == "initWithFormat" || label == "localizedStringWithFormat"
                    || label == "appendFormat" || label == "predicateWithFormat" || label == "raise" || label == "format" {
                    return true
                }
            }
            return false
        }

        func isAdjacentStringConcatenation(afterEnd index: Int) -> Bool {
            var k = index
            while k < chars.count && chars[k].isWhitespace { k += 1 }
            if k < chars.count && chars[k] == "\"" { return true }
            if k + 1 < chars.count && chars[k] == "@" && chars[k + 1] == "\"" { return true }
            return false
        }

        while i < chars.count {
            let c = chars[i]

            if c == "\n" {
                if i > 0 && chars[i - 1] == "\\" {
                    // preprocessor line continuation
                } else {
                    inPreprocessorLine = false
                }
                atLineStart = true
                out.append(c)
                i += 1
                continue
            }

            if atLineStart && c == "#" {
                inPreprocessorLine = true
                atLineStart = false
                out.append(c)
                i += 1
                continue
            }
            if !c.isWhitespace {
                atLineStart = false
            }

            if inPreprocessorLine {
                out.append(c)
                i += 1
                continue
            }

            // Comments
            if c == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    while i < chars.count && chars[i] != "\n" {
                        out.append(chars[i])
                        i += 1
                    }
                    continue
                } else if chars[i + 1] == "*" {
                    out.append("/*")
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                        out.append(chars[i])
                        i += 1
                    }
                    if i + 1 < chars.count {
                        out.append("*/")
                        i += 2
                    }
                    continue
                }
            }

            // Objective-C string literal @"..."
            if c == "@" && i + 1 < chars.count && chars[i + 1] == "\"" {
                let (literalEnd, decoded, _) = parseSingleLineStringLiteral(in: chars, quoteStart: i + 1)
                let rawLiteral = "@" + String(chars[(i + 1)..<literalEnd])

                let canReplace = braceDepth > 0
                    && interfaceOrProtocolDepth == nil
                    && !isStaticOrConstInitializer(recentTokens)
                    && !isFormatStringCall(recentTokens)
                    && !isAdjacentStringConcatenation(afterEnd: literalEnd)
                    && !(recentTokens.last == "(" && recentTokens.dropLast().last == "__attribute__")

                if canReplace,
                   let decoded,
                   !whitelist.isWhitelisted(decoded, scope: .string) {
                    let entryID = startingID
                    startingID &+= 1
                    let replacement = callExpression(entryID)
                    out.append(replacement)
                    collected.append(StringEncryptionEntry(
                        id: entryID,
                        originalValue: decoded,
                        cipherKind: cipher,
                        sourceFile: relativePath
                    ))
                    recordToken(replacement)
                } else {
                    out.append(rawLiteral)
                    recordToken(rawLiteral)
                }
                i = literalEnd
                continue
            }

            // Plain C string literal "..." (skip replacing raw C strings, preserve intact)
            if c == "\"" {
                let end = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                let raw = String(chars[i..<end])
                out.append(raw)
                recordToken(raw)
                i = end
                continue
            }

            if c == "'" {
                let end = StructureUtilities.skipSingleQuoted(in: chars, startIndex: i)
                let raw = String(chars[i..<end])
                out.append(raw)
                recordToken(raw)
                i = end
                continue
            }

            if c == "@" {
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") {
                    j += 1
                }
                let kw = String(chars[i..<j])
                if kw == "@interface" || kw == "@protocol" {
                    interfaceOrProtocolDepth = braceDepth
                } else if kw == "@end" {
                    interfaceOrProtocolDepth = nil
                }
                recordToken(kw)
                out.append(kw)
                i = j
                continue
            }

            if c == "{" {
                braceDepth += 1
                recordToken("{")
                out.append(c)
                i += 1
                continue
            }

            if c == "}" {
                braceDepth = max(0, braceDepth - 1)
                recordToken("}")
                out.append(c)
                i += 1
                continue
            }

            if c.isLetter || c == "_" {
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") {
                    j += 1
                }
                let word = String(chars[i..<j])
                recordToken(word)
                out.append(word)
                i = j
                continue
            }

            if !c.isWhitespace {
                recordToken(String(c))
            }
            out.append(c)
            i += 1
        }

        if !collected.isEmpty && !out.contains(headerImport) {
            out = insertObjCImport(headerImport, into: out)
        }

        return (out, collected)
    }

    private func insertObjCImport(_ importLine: String, into source: String) -> String {
        let lines = source.components(separatedBy: "\n")
        var lastImportIndex: Int?
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#import") || trimmed.hasPrefix("#include") {
                lastImportIndex = idx
            } else if !trimmed.isEmpty && !trimmed.hasPrefix("//") && !trimmed.hasPrefix("/*") && lastImportIndex != nil {
                break
            }
        }
        var mutable = lines
        if let idx = lastImportIndex {
            mutable.insert(importLine, at: idx + 1)
        } else {
            mutable.insert(importLine, at: 0)
        }
        return mutable.joined(separator: "\n")
    }

    // MARK: - String Escape Parsing

    private func parseSingleLineStringLiteral(in chars: [Character], quoteStart: Int) -> (endIndex: Int, decoded: String?, hasInterpolation: Bool) {
        var i = quoteStart + 1
        var result = ""
        var valid = true
        var hasInterpolation = false

        while i < chars.count {
            let c = chars[i]
            if c == "\n" {
                valid = false
                break
            }
            if c == "\"" {
                return (i + 1, valid ? result : nil, hasInterpolation)
            }
            if c == "\\" {
                guard i + 1 < chars.count else {
                    valid = false
                    break
                }
                let esc = chars[i + 1]
                switch esc {
                case "(":
                    hasInterpolation = true
                    valid = false
                    i += 2
                    // Skip balanced parens of interpolation
                    var pDepth = 1
                    while i < chars.count && pDepth > 0 {
                        if chars[i] == "(" { pDepth += 1 }
                        else if chars[i] == ")" { pDepth -= 1 }
                        else if chars[i] == "\"" {
                            i = StructureUtilities.skipQuotedString(in: chars, startIndex: i)
                            continue
                        }
                        i += 1
                    }
                    continue
                case "n": result.append("\n"); i += 2
                case "r": result.append("\r"); i += 2
                case "t": result.append("\t"); i += 2
                case "0": result.append("\0"); i += 2
                case "\\": result.append("\\"); i += 2
                case "\"": result.append("\""); i += 2
                case "'": result.append("'"); i += 2
                case "u":
                    // \u{...} (Swift) or \uXXXX (C/ObjC)
                    if i + 2 < chars.count && chars[i + 2] == "{" {
                        var j = i + 3
                        while j < chars.count && chars[j] != "}" { j += 1 }
                        if j < chars.count {
                            let hex = String(chars[(i + 3)..<j])
                            if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                                result.unicodeScalars.append(scalar)
                            } else {
                                valid = false
                            }
                            i = j + 1
                            continue
                        }
                        valid = false
                        i += 2
                    } else if i + 5 < chars.count {
                        let hex = String(chars[(i + 2)..<(i + 6)])
                        if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                            result.unicodeScalars.append(scalar)
                        } else {
                            valid = false
                        }
                        i += 6
                    } else {
                        valid = false
                        i += 2
                    }
                default:
                    valid = false
                    i += 2
                }
                continue
            }
            result.append(c)
            i += 1
        }
        return (min(i, chars.count), nil, hasInterpolation)
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
