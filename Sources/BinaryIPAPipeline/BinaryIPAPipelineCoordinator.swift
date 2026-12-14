import CryptoKit
import Foundation
import LanguageEngines
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels

public struct BinaryIPAPipelineOptions: Codable, Sendable, Equatable, Hashable {
    public var profileId: String?
    public var codesignIdentity: String?
    public var seed: String
    public var symbolMappings: [String: String]
    public var autoGenerateEqualLengthMappings: Bool
    public var patchMachO: Bool
    public var stripDWARF: Bool
    public var syncNIBs: Bool
    public var syncPlists: Bool
    public var syncJSONAndText: Bool
    public var obfuscateJS: Bool
    public var mutateImages: Bool
    public var mutateMediaFiles: Bool
    public var imageMutationMode: ImageMutationMode
    public var lsbWatermarkText: String?
    public var pixelStdDev: Double
    public var whitelistRules: [WhitelistRule]
    public var bundleIdOverride: String?
    public var displayNameOverride: String?
    public var shortVersionOverride: String?
    public var buildVersionOverride: String?
    public var minimumOSVersionOverride: String?
    public var provisioningProfilePath: String?
    public var entitlementsPlistPath: String?
    public var p12CertificatePath: String?
    public var p12Password: String?
    public var compressHTMLCSSJS: Bool
    public var preferExternalJSObfuscator: Bool
    public var renameResourcesAndPandoraWWW: Bool
    public var encryptOfflineWebResources: Bool

    public init(
        profileId: String? = nil,
        codesignIdentity: String? = "-",
        seed: String = "ipa-default-seed",
        symbolMappings: [String: String] = [:],
        autoGenerateEqualLengthMappings: Bool = true,
        patchMachO: Bool = true,
        stripDWARF: Bool = false,
        syncNIBs: Bool = true,
        syncPlists: Bool = true,
        syncJSONAndText: Bool = true,
        obfuscateJS: Bool = true,
        mutateImages: Bool = true,
        mutateMediaFiles: Bool = false,
        imageMutationMode: ImageMutationMode = .containerMetadata,
        lsbWatermarkText: String? = nil,
        pixelStdDev: Double = 2.0,
        whitelistRules: [WhitelistRule] = [],
        bundleIdOverride: String? = nil,
        displayNameOverride: String? = nil,
        shortVersionOverride: String? = nil,
        buildVersionOverride: String? = nil,
        minimumOSVersionOverride: String? = nil,
        provisioningProfilePath: String? = nil,
        entitlementsPlistPath: String? = nil,
        p12CertificatePath: String? = nil,
        p12Password: String? = nil,
        compressHTMLCSSJS: Bool = false,
        preferExternalJSObfuscator: Bool = false,
        renameResourcesAndPandoraWWW: Bool = false,
        encryptOfflineWebResources: Bool = false
    ) {
        self.profileId = profileId
        self.codesignIdentity = codesignIdentity
        self.seed = seed
        self.symbolMappings = symbolMappings
        self.autoGenerateEqualLengthMappings = autoGenerateEqualLengthMappings
        self.patchMachO = patchMachO
        self.stripDWARF = stripDWARF
        self.syncNIBs = syncNIBs
        self.syncPlists = syncPlists
        self.syncJSONAndText = syncJSONAndText
        self.obfuscateJS = obfuscateJS
        self.mutateImages = mutateImages
        self.mutateMediaFiles = mutateMediaFiles
        self.imageMutationMode = imageMutationMode
        self.lsbWatermarkText = lsbWatermarkText
        self.pixelStdDev = pixelStdDev
        self.whitelistRules = whitelistRules
        self.bundleIdOverride = bundleIdOverride
        self.displayNameOverride = displayNameOverride
        self.shortVersionOverride = shortVersionOverride
        self.buildVersionOverride = buildVersionOverride
        self.minimumOSVersionOverride = minimumOSVersionOverride
        self.provisioningProfilePath = provisioningProfilePath
        self.entitlementsPlistPath = entitlementsPlistPath
        self.p12CertificatePath = p12CertificatePath
        self.p12Password = p12Password
        self.compressHTMLCSSJS = compressHTMLCSSJS
        self.preferExternalJSObfuscator = preferExternalJSObfuscator
        self.renameResourcesAndPandoraWWW = renameResourcesAndPandoraWWW
        self.encryptOfflineWebResources = encryptOfflineWebResources
    }
}

public struct BinaryIPAPipelineResult: Codable, Sendable, Equatable, Hashable {
    public var inputIPAPath: String
    public var outputIPAPath: String
    public var appName: String
    public var bundleIdentifier: String?
    public var appliedSymbolMappings: [String: String]
    public var machOPatchesCount: Int
    public var patchedNIBFiles: [String]
    public var patchedPlistFiles: [String]
    public var patchedTextFiles: [String]
    public var obfuscatedJSFiles: [String]
    public var mutatedImageFiles: [String]
    public var mutatedMediaFiles: [String]
    public var minifiedWebFiles: [String]
    public var renamedResourceFiles: [String: String]
    public var encryptedResourceFiles: [String]
    public var embeddedProvisioningProfileName: String?
    public var codesignApplied: Bool
    public var codesignIdentity: String?
    public var warnings: [String]

    public init(
        inputIPAPath: String,
        outputIPAPath: String,
        appName: String,
        bundleIdentifier: String?,
        appliedSymbolMappings: [String: String],
        machOPatchesCount: Int,
        patchedNIBFiles: [String],
        patchedPlistFiles: [String],
        patchedTextFiles: [String],
        obfuscatedJSFiles: [String],
        mutatedImageFiles: [String],
        mutatedMediaFiles: [String] = [],
        minifiedWebFiles: [String] = [],
        renamedResourceFiles: [String: String] = [:],
        encryptedResourceFiles: [String] = [],
        embeddedProvisioningProfileName: String? = nil,
        codesignApplied: Bool,
        codesignIdentity: String?,
        warnings: [String]
    ) {
        self.inputIPAPath = inputIPAPath
        self.outputIPAPath = outputIPAPath
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.appliedSymbolMappings = appliedSymbolMappings
        self.machOPatchesCount = machOPatchesCount
        self.patchedNIBFiles = patchedNIBFiles
        self.patchedPlistFiles = patchedPlistFiles
        self.patchedTextFiles = patchedTextFiles
        self.obfuscatedJSFiles = obfuscatedJSFiles
        self.mutatedImageFiles = mutatedImageFiles
        self.mutatedMediaFiles = mutatedMediaFiles
        self.minifiedWebFiles = minifiedWebFiles
        self.renamedResourceFiles = renamedResourceFiles
        self.encryptedResourceFiles = encryptedResourceFiles
        self.embeddedProvisioningProfileName = embeddedProvisioningProfileName
        self.codesignApplied = codesignApplied
        self.codesignIdentity = codesignIdentity
        self.warnings = warnings
    }
}

public struct BinaryIPAPipelineCoordinator: Sendable {
    private let database: ProfileDatabase?
    private let systemSymbols: SystemSymbolFilter

    public init(database: ProfileDatabase? = nil, systemSymbols: SystemSymbolFilter = .shared) {
        self.database = database
        self.systemSymbols = systemSymbols
    }

    public func inspectIPA(at ipaURL: URL) throws -> ScanResult {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("ipa-scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let context = try IPAPackageHelper.unpackIPA(at: ipaURL, to: tempDir)
        let inspection = try MachOInspector.inspect(at: context.executableURL)

        var symbols: [SymbolCandidate] = []
        var seenSymbols = Set<String>()

        for cls in inspection.allObjCClasses where !isProtectedObjCClass(cls) {
            if seenSymbols.insert("objc:class:\(cls)").inserted {
                symbols.append(SymbolCandidate(
                    id: "ipa:objc:class:\(cls)",
                    language: .objc,
                    kind: .class,
                    originalName: cls,
                    sourceFile: context.executableURL.lastPathComponent
                ))
            }
        }

        let candidateSelectors = inspection.hasObjCClassListSection
            ? inspection.allUserDefinedObjCSelectors
            : inspection.allObjCSelectors
        for sel in candidateSelectors where !isProtectedObjCSelector(sel) {
            if seenSymbols.insert("objc:method:\(sel)").inserted {
                symbols.append(SymbolCandidate(
                    id: "ipa:objc:method:\(sel)",
                    language: .objc,
                    kind: .method,
                    originalName: sel,
                    sourceFile: context.executableURL.lastPathComponent
                ))
            }
        }

        for arch in inspection.architectures {
            for entry in arch.swiftNominalTypeEntries where !isProtectedSwiftType(entry.name) {
                if seenSymbols.insert("swift:class:\(entry.name)").inserted {
                    symbols.append(SymbolCandidate(
                        id: "ipa:swift:class:\(entry.name)",
                        language: .swift,
                        kind: .class,
                        originalName: entry.name,
                        sourceFile: context.executableURL.lastPathComponent
                    ))
                }
            }
        }

        var resources: [ScannedResource] = []
        let appBasePath = context.appBundleURL.path
        let resourceCandidates = context.nibFiles + context.plistFiles + context.jsFiles + context.jsonAndTextFiles + context.imageFiles + context.mediaFiles
        for fileURL in resourceCandidates {
            let relPath = relativePath(of: fileURL, fromBasePath: appBasePath)
            let data = (try? Data(contentsOf: fileURL)) ?? Data()
            let sha = sha256Hex(data)
            let kind = resourceKind(for: fileURL)
            resources.append(ScannedResource(
                relativePath: relPath,
                kind: kind,
                sha256: sha,
                sizeBytes: Int64(data.count)
            ))
        }

        var highRiskWarnings: [String] = []
        if inspection.isEncrypted {
            highRiskWarnings.append("Binary contains FairPlay encryption (cryptid != 0) and cannot be patched in-place.")
        }

        let detectedSDKs = detectThirdPartySDKs(in: inspection)

        return ScanResult(
            inputPath: ipaURL.path,
            projectKind: .ipaOnly,
            channel: .ipa,
            symbols: symbols,
            resources: resources,
            highRiskWarnings: highRiskWarnings,
            detectedThirdPartySDKs: detectedSDKs
        )
    }

    public func run(
        inputIPA: URL,
        outputIPA: URL,
        options: BinaryIPAPipelineOptions = BinaryIPAPipelineOptions()
    ) throws -> BinaryIPAPipelineResult {
        try run(inputIPA: inputIPA, outputIPA: outputIPA, options: options, onProgress: nil)
    }

    public func run(
        inputIPA: URL,
        outputIPA: URL,
        options: BinaryIPAPipelineOptions,
        replaceExistingOutput: Bool = true,
        onProgress: (@Sendable (ExecutionProgressEvent) -> Void)?
    ) throws -> BinaryIPAPipelineResult {
        var activeStageId = "ipa.unpack"
        var filesProcessed = 0
        var symbolsProcessed = 0
        var resourcesProcessed = 0
        var artifactsProduced = 0

        func emit(
            stageId: String,
            status: ExecutionStageStatus,
            progress: Double,
            detail: String? = nil,
            metrics: String? = nil,
            logMessage: String? = nil,
            logLevel: ExecutionLogLevel? = nil
        ) {
            onProgress?(ExecutionProgressEvent(
                pipeline: .ipaObfuscation,
                stageId: stageId,
                status: status,
                stageProgress: progress,
                detailText: detail,
                metricsSummary: metrics,
                filesProcessed: filesProcessed,
                symbolsProcessed: symbolsProcessed,
                resourcesProcessed: resourcesProcessed,
                artifactsProduced: artifactsProduced,
                logMessage: logMessage,
                logLevel: logLevel
            ))
        }

        do {
            emit(
                stageId: "ipa.unpack",
                status: .running,
                progress: 0.1,
                detail: "Validating mappings & unpacking \(inputIPA.lastPathComponent)...",
                logMessage: "Stage 1/5 [ipa.unpack]: Unpacking \(inputIPA.lastPathComponent)",
                logLevel: .stage
            )

            // 1. Validate explicit symbol mappings up front.
            try MachOPatcher.validateMappings(options.symbolMappings)

            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("ipa-obf-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: workDir) }

            // 2. Unpack IPA cleanly.
            let context = try IPAPackageHelper.unpackIPA(at: inputIPA, to: workDir)
            filesProcessed = 1

            emit(
                stageId: "ipa.unpack",
                status: .running,
                progress: 0.6,
                detail: "Inspecting Mach-O binaries in \(context.appBundleURL.lastPathComponent)...",
                logMessage: "Unpacked \(context.appBundleURL.lastPathComponent) (\(context.machOExecutables.count) Mach-O executable(s))",
                logLevel: .info
            )

            // 3. Inspect Mach-O & check FairPlay encryption.
            let inspection = try MachOInspector.inspect(at: context.executableURL)
            if inspection.isEncrypted {
                throw WorkbenchError.encryptedBinaryUnsupported(context.executableURL.path)
            }

            let totalBundleResources = context.nibFiles.count
                + context.plistFiles.count
                + context.jsFiles.count
                + context.jsonAndTextFiles.count
                + context.imageFiles.count

            emit(
                stageId: "ipa.unpack",
                status: .completed,
                progress: 1.0,
                detail: "Unpacked \(context.appBundleURL.lastPathComponent) (\(context.machOExecutables.count) Mach-O)",
                metrics: "\(context.machOExecutables.count) Mach-O · \(totalBundleResources) resources",
                logMessage: "Inspection complete: \(inspection.allObjCClasses.count) ObjC classes, \(inspection.allObjCSelectors.count) selectors, \(inspection.allSwiftTypeNames.count) Swift types",
                logLevel: .success
            )

            // 4. Resolve profile / whitelist / fixed mappings if DB + profileId provided.
            activeStageId = "ipa.mapping"
            emit(
                stageId: "ipa.mapping",
                status: .running,
                progress: 0.2,
                detail: "Resolving whitelist & generating equal-length symbol mappings...",
                logMessage: "Stage 2/5 [ipa.mapping]: Building equal-length symbol mappings",
                logLevel: .stage
            )

            var effectiveSeed = options.seed
            var reuseFixedMapping = true
            var dbWhitelistRules: [WhitelistRule] = []
            var existingFixedMap: [String: String] = [:]

            if let database, let profileId = options.profileId, !profileId.isEmpty {
                let (_, profile) = try database.ensureProjectAndProfile(
                    profileId: profileId,
                    projectPath: inputIPA.path,
                    projectKind: .ipaOnly,
                    channel: .ipa,
                    seed: options.seed
                )
                if options.seed == "ipa-default-seed" && !profile.randomSeed.isEmpty {
                    effectiveSeed = profile.randomSeed
                }
                reuseFixedMapping = profile.reuseFixedMapping
                dbWhitelistRules = try database.listWhitelistRules(profileId: profile.id)
                if reuseFixedMapping {
                    let stored = try database.listSymbolMappings(profileId: profile.id, includeExcluded: false)
                    for row in stored where row.originalName.utf8.count == row.obfuscatedName.utf8.count {
                        existingFixedMap[row.originalName] = row.obfuscatedName
                    }
                }
            }

            let whitelist = WhitelistEngine(rules: options.whitelistRules + dbWhitelistRules)

            // 5. Build complete equal-length symbol mapping dictionary.
            var resolvedMappings = options.symbolMappings
            var symbolRecordsToPersist: [SymbolMappingEntry] = []

            if options.autoGenerateEqualLengthMappings {
                resolvedMappings = try generateEqualLengthMappings(
                    inspection: inspection,
                    explicitMappings: resolvedMappings,
                    existingFixedMap: existingFixedMap,
                    whitelist: whitelist,
                    seed: effectiveSeed
                )
            }

            try MachOPatcher.validateMappings(resolvedMappings)
            symbolsProcessed = resolvedMappings.count

            emit(
                stageId: "ipa.mapping",
                status: .completed,
                progress: 1.0,
                detail: "Validated \(resolvedMappings.count) equal-length symbol mappings",
                metrics: "\(resolvedMappings.count) mappings",
                logMessage: "Mapping generation complete: \(resolvedMappings.count) equal-length symbol mappings validated",
                logLevel: .success
            )

            // 6. Patch main Mach-O executable and non-SDK embedded Mach-O binaries in-place.
            activeStageId = "ipa.macho"
            var machOPatchesCount = 0
            var appliedMappings = resolvedMappings
            var warnings: [String] = []

            if !options.patchMachO {
                emit(
                    stageId: "ipa.macho",
                    status: .skipped,
                    progress: 1.0,
                    detail: "Mach-O binary patching skipped (disabled)",
                    metrics: "Skipped",
                    logMessage: "Stage 3/5 [ipa.macho]: Skipped because patchMachO is disabled",
                    logLevel: .info
                )
            } else if resolvedMappings.isEmpty && !options.stripDWARF {
                emit(
                    stageId: "ipa.macho",
                    status: .skipped,
                    progress: 1.0,
                    detail: "No Mach-O symbol mappings or DWARF strip requested",
                    metrics: "0 patches",
                    logMessage: "Stage 3/5 [ipa.macho]: Skipped (no mappings and stripDWARF disabled)",
                    logLevel: .info
                )
            } else {
                emit(
                    stageId: "ipa.macho",
                    status: .running,
                    progress: 0.1,
                    detail: "Patching \(context.machOExecutables.count) Mach-O executable(s) in-place...",
                    logMessage: "Stage 3/5 [ipa.macho]: Patching Mach-O binaries in-place",
                    logLevel: .stage
                )

                let patchRequest = MachOPatchRequest(
                    symbolMappings: resolvedMappings,
                    patchObjCClasses: true,
                    patchObjCSelectors: true,
                    patchSwiftTypeNames: true,
                    patchCStrings: true,
                    syncObjCGetterSetterPairs: true,
                    stripDWARF: options.stripDWARF
                )
                let totalBinaries = max(1, context.machOExecutables.count)
                for (index, binURL) in context.machOExecutables.enumerated() {
                    if binURL != context.executableURL {
                        let binName = binURL.deletingPathExtension().lastPathComponent
                        if systemSymbols.detectThirdPartySDKPrefix(for: binName) != nil {
                            continue
                        }
                        if let subInspect = try? MachOInspector.inspect(at: binURL), subInspect.isEncrypted {
                            let warn = "Skipped FairPlay-encrypted embedded binary: \(binURL.lastPathComponent)"
                            warnings.append(warn)
                            emit(
                                stageId: "ipa.macho",
                                status: .running,
                                progress: Double(index + 1) / Double(totalBinaries),
                                logMessage: warn,
                                logLevel: .warning
                            )
                            continue
                        }
                    }
                    let patchResult = try MachOPatcher.patch(binaryURL: binURL, request: patchRequest)
                    machOPatchesCount += patchResult.patchedLocationsCount
                    filesProcessed += 1
                    symbolsProcessed = max(symbolsProcessed, machOPatchesCount)
                    for (k, v) in patchResult.appliedMappings {
                        appliedMappings[k] = v
                    }
                    emit(
                        stageId: "ipa.macho",
                        status: .running,
                        progress: min(0.95, Double(index + 1) / Double(totalBinaries)),
                        detail: "Patched \(binURL.lastPathComponent) (\(patchResult.patchedLocationsCount) locations)",
                        metrics: "\(machOPatchesCount) patches",
                        logMessage: "Patched \(binURL.lastPathComponent): \(patchResult.patchedLocationsCount) Mach-O locations",
                        logLevel: .info
                    )
                }

                emit(
                    stageId: "ipa.macho",
                    status: .completed,
                    progress: 1.0,
                    detail: "Applied \(machOPatchesCount) Mach-O patches",
                    metrics: "\(machOPatchesCount) patches",
                    logMessage: "Mach-O patching complete: \(machOPatchesCount) locations patched",
                    logLevel: .success
                )
            }

            let appBasePath = context.appBundleURL.path

            // 7-11. Resource synchronization & mutation
            activeStageId = "ipa.resources"
            var patchedNIBFiles: [String] = []
            var patchedPlistFiles: [String] = []
            var patchedTextFiles: [String] = []
            var obfuscatedJSFiles: [String] = []
            var mutatedImageFiles: [String] = []
            var mutatedMediaFiles: [String] = []
            var minifiedWebFiles: [String] = []
            var renamedResourceFiles: [String: String] = [:]
            var encryptedResourceFiles: [String] = []
            var effectiveBundleIdentifier = context.bundleIdentifier
            var effectiveAppName = context.bundleName ?? context.appBundleURL.deletingPathExtension().lastPathComponent

            let hasBundleInfoOverride = [
                options.bundleIdOverride,
                options.displayNameOverride,
                options.shortVersionOverride,
                options.buildVersionOverride,
                options.minimumOSVersionOverride
            ].contains { $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }

            let anyResourceStepEnabled = options.syncNIBs
                || options.syncPlists
                || options.syncJSONAndText
                || options.obfuscateJS
                || options.mutateImages
                || options.mutateMediaFiles
                || options.compressHTMLCSSJS
                || options.renameResourcesAndPandoraWWW
                || options.encryptOfflineWebResources
                || hasBundleInfoOverride

            if !anyResourceStepEnabled {
                emit(
                    stageId: "ipa.resources",
                    status: .skipped,
                    progress: 1.0,
                    detail: "Resource synchronization & mutation skipped (disabled)",
                    metrics: "Skipped",
                    logMessage: "Stage 4/5 [ipa.resources]: Skipped because all resource options are disabled",
                    logLevel: .info
                )
            } else {
                emit(
                    stageId: "ipa.resources",
                    status: .running,
                    progress: 0.1,
                    detail: "Synchronizing NIBs, plists, JSON/text & JS assets...",
                    logMessage: "Stage 4/5 [ipa.resources]: Processing NIB, plist, JSON/text, JS & image resources",
                    logLevel: .stage
                )

                // 7. Sync compiled .nib files (NIBArchive & NSKeyedArchiver).
                if options.syncNIBs && !appliedMappings.isEmpty {
                    for nibURL in context.nibFiles {
                        if try CompiledNIBSynchronizer.synchronize(at: nibURL, symbolMappings: appliedMappings) {
                            patchedNIBFiles.append(relativePath(of: nibURL, fromBasePath: appBasePath))
                        }
                    }
                    resourcesProcessed += patchedNIBFiles.count
                    filesProcessed += patchedNIBFiles.count
                }
                emit(
                    stageId: "ipa.resources",
                    status: .running,
                    progress: 0.25,
                    detail: "Synced \(patchedNIBFiles.count) compiled NIB(s); processing plists..."
                )

                // 8. Sync .plist files safely via PropertyListSerialization.
                if options.syncPlists && !appliedMappings.isEmpty {
                    for plistURL in context.plistFiles {
                        if try syncPlistFile(at: plistURL, symbolMappings: appliedMappings) {
                            patchedPlistFiles.append(relativePath(of: plistURL, fromBasePath: appBasePath))
                        }
                    }
                    resourcesProcessed += patchedPlistFiles.count
                    filesProcessed += patchedPlistFiles.count
                }
                emit(
                    stageId: "ipa.resources",
                    status: .running,
                    progress: 0.4,
                    detail: "Synced \(patchedPlistFiles.count) plist(s); processing JSON & text..."
                )

                // 9. Sync .json / .strings / .txt references.
                if options.syncJSONAndText && !appliedMappings.isEmpty {
                    for textURL in context.jsonAndTextFiles {
                        if try syncTextOrJSONFile(at: textURL, symbolMappings: appliedMappings) {
                            patchedTextFiles.append(relativePath(of: textURL, fromBasePath: appBasePath))
                        }
                    }
                    resourcesProcessed += patchedTextFiles.count
                    filesProcessed += patchedTextFiles.count
                }
                emit(
                    stageId: "ipa.resources",
                    status: .running,
                    progress: 0.6,
                    detail: "Synced \(patchedTextFiles.count) JSON/text file(s); obfuscating JS..."
                )

                // 10. Obfuscate .js files via PureSwiftJSObfuscator + JavaScriptCore validation.
                if options.obfuscateJS {
                    let jsObfuscator = PureSwiftJSObfuscator()
                    for jsURL in context.jsFiles {
                        let rawJS = try String(contentsOf: jsURL, encoding: .utf8)
                        let syncedJS = replaceSymbolTokens(in: rawJS, mappings: appliedMappings)
                        let jsConfig = JSObfuscationConfig(
                            renameIdentifiers: true,
                            encryptStrings: true,
                            stripComments: true,
                            minify: options.compressHTMLCSSJS || true,
                            seed: "\(effectiveSeed)::\(jsURL.lastPathComponent)",
                            explicitSymbolMap: [:],
                            preservedIdentifiers: [],
                            preservedStrings: [],
                            useExternalCLIIfAvailable: options.preferExternalJSObfuscator,
                            validateWithJavaScriptCore: true
                        )
                        let jsResult = try jsObfuscator.obfuscate(source: syncedJS, config: jsConfig, systemSymbols: systemSymbols)
                        if jsResult.code != rawJS {
                            try jsResult.code.write(to: jsURL, atomically: true, encoding: .utf8)
                            obfuscatedJSFiles.append(relativePath(of: jsURL, fromBasePath: appBasePath))
                        }
                    }
                    resourcesProcessed += obfuscatedJSFiles.count
                    filesProcessed += obfuscatedJSFiles.count
                }
                emit(
                    stageId: "ipa.resources",
                    status: .running,
                    progress: 0.8,
                    detail: "Obfuscated \(obfuscatedJSFiles.count) JS file(s); mutating images..."
                )

                // 11. Mutate images (PNG CgBI tEXt+CRC32 / JPEG COM / GIF / LSB / pixel perturbation).
                if options.mutateImages {
                    for imageURL in context.imageFiles {
                        let relPath = relativePath(of: imageURL, fromBasePath: appBasePath)
                        if whitelist.isPathWhitelisted(relPath) {
                            continue
                        }
                        do {
                            let mutated = try ImageMutator.mutateFile(
                                at: imageURL,
                                mode: options.imageMutationMode,
                                seed: "\(effectiveSeed)::\(relPath)",
                                watermarkText: options.lsbWatermarkText,
                                pixelStdDev: options.pixelStdDev
                            )
                            if mutated {
                                mutatedImageFiles.append(relPath)
                            }
                        } catch {
                            let warn = "Image mutation skipped for \(relPath): \(error.localizedDescription)"
                            warnings.append(warn)
                            emit(
                                stageId: "ipa.resources",
                                status: .running,
                                progress: 0.9,
                                logMessage: warn,
                                logLevel: .warning
                            )
                        }
                    }
                    resourcesProcessed += mutatedImageFiles.count
                    filesProcessed += mutatedImageFiles.count
                }

                // 11a-2. Audio / Video media container hash perturbation (.wav, .caf, .mp4, .m4a, .mov, .mp3)
                if options.mutateMediaFiles {
                    if let enumerator = fm.enumerator(
                        at: context.appBundleURL,
                        includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                        options: []
                    ) {
                        var mediaURLs: [URL] = []
                        while let item = enumerator.nextObject() as? URL {
                            let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                            if vals?.isSymbolicLink == true { continue }
                            guard vals?.isRegularFile == true else { continue }
                            if MediaMutator.supportedExtensions.contains(item.pathExtension.lowercased()) {
                                mediaURLs.append(item)
                            }
                        }
                        for mediaURL in mediaURLs.sorted(by: { $0.path < $1.path }) {
                            let relPath = relativePath(of: mediaURL, fromBasePath: appBasePath)
                            if whitelist.isPathWhitelisted(relPath) { continue }
                            do {
                                let changed = try MediaMutator.mutateFile(
                                    at: mediaURL,
                                    seed: "\(effectiveSeed)::\(relPath)"
                                )
                                if changed {
                                    mutatedMediaFiles.append(relPath)
                                }
                            } catch {
                                warnings.append("Media mutation skipped for \(relPath): \(error.localizedDescription)")
                            }
                        }
                    }
                    resourcesProcessed += mutatedMediaFiles.count
                    filesProcessed += mutatedMediaFiles.count
                }

                // 11b. HTML & CSS minification inside IPA (`IpaHtmlCssJsCompress`)
                if options.compressHTMLCSSJS && !context.htmlAndCSSFiles.isEmpty {
                    for webURL in context.htmlAndCSSFiles {
                        let relPath = relativePath(of: webURL, fromBasePath: appBasePath)
                        if whitelist.isPathWhitelisted(relPath) { continue }
                        guard let raw = try? String(contentsOf: webURL, encoding: .utf8) else { continue }
                        let ext = webURL.pathExtension.lowercased()
                        let minified: String
                        if ext == "css" {
                            minified = UniAppH5Adapter.minifyCSS(raw)
                        } else {
                            minified = UniAppH5Adapter.minifyHTMLAndInlineStyles(raw)
                        }
                        if minified != raw {
                            try minified.write(to: webURL, atomically: true, encoding: .utf8)
                            minifiedWebFiles.append(relPath)
                        }
                    }
                    resourcesProcessed += minifiedWebFiles.count
                    filesProcessed += minifiedWebFiles.count
                }

                // 11c. Non-hidden web/media resource renaming + Uni-app Pandora/apps/*/www path sync
                if options.renameResourcesAndPandoraWWW {
                    renamedResourceFiles = try renameIPAPandoraAndWebResources(
                        in: context.appBundleURL,
                        seed: effectiveSeed,
                        whitelist: whitelist
                    )
                    resourcesProcessed += renamedResourceFiles.count
                    filesProcessed += renamedResourceFiles.count
                }

                // 11d. Optional offline web asset AES-256-GCM encryption
                if options.encryptOfflineWebResources {
                    let encRes = try OfflineResourceEncryptor.encryptWebAssets(
                        in: context.appBundleURL,
                        seed: effectiveSeed,
                        generateNativeStub: false
                    )
                    encryptedResourceFiles = encRes.encryptedFiles
                    resourcesProcessed += encryptedResourceFiles.count
                    filesProcessed += encryptedResourceFiles.count
                }

                // 11e. Bundle Info.plist metadata overrides (Bundle ID / Display Name / Version / Build / MinOS)
                if hasBundleInfoOverride {
                    let metaUpdate = try applyBundleInfoOverrides(
                        in: context.appBundleURL,
                        options: options,
                        originalBundleId: context.bundleIdentifier
                    )
                    if let updatedBID = metaUpdate.bundleIdentifier {
                        effectiveBundleIdentifier = updatedBID
                    }
                    if let updatedName = metaUpdate.displayName {
                        effectiveAppName = updatedName
                    }
                    for rel in metaUpdate.modifiedPlistRelPaths where !patchedPlistFiles.contains(rel) {
                        patchedPlistFiles.append(rel)
                    }
                }

                emit(
                    stageId: "ipa.resources",
                    status: .completed,
                    progress: 1.0,
                    detail: "Updated \(resourcesProcessed) resource(s) (NIB:\(patchedNIBFiles.count) Plist:\(patchedPlistFiles.count) Text:\(patchedTextFiles.count) JS:\(obfuscatedJSFiles.count) Img:\(mutatedImageFiles.count))",
                    metrics: "\(resourcesProcessed) resources",
                    logMessage: "Resource stage complete: \(patchedNIBFiles.count) NIBs, \(patchedPlistFiles.count) plists, \(patchedTextFiles.count) text/JSON, \(obfuscatedJSFiles.count) JS, \(mutatedImageFiles.count) images",
                    logLevel: .success
                )
            }

            // 12. Codesign sealing (supports .mobileprovision, Entitlements.plist, .p12 temp keychain, Keychain identity, or ad-hoc "-")
            activeStageId = "ipa.codesign"
            var codesignApplied = false
            var embeddedProfileName: String?
            var effectiveIdentity = options.codesignIdentity?.trimmingCharacters(in: .whitespacesAndNewlines)

            var tempEntitlementsURL: URL?
            defer {
                if let tempEntitlementsURL {
                    try? fm.removeItem(at: tempEntitlementsURL)
                }
            }

            if let mpPath = options.provisioningProfilePath?.trimmingCharacters(in: .whitespacesAndNewlines), !mpPath.isEmpty {
                let mpURL = URL(fileURLWithPath: mpPath).standardizedFileURL
                let profileInfo = try IPASigningAndDeviceService.inspectProvisioningProfile(at: mpURL)
                embeddedProfileName = profileInfo.name
                let dstMP = context.appBundleURL.appendingPathComponent("embedded.mobileprovision", isDirectory: false)
                if fm.fileExists(atPath: dstMP.path) {
                    try fm.removeItem(at: dstMP)
                }
                try fm.copyItem(at: mpURL, to: dstMP)

                if options.entitlementsPlistPath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                    let entData = try IPASigningAndDeviceService.buildEffectiveEntitlementsData(
                        from: profileInfo,
                        effectiveBundleIdentifier: effectiveBundleIdentifier
                    )
                    if !entData.isEmpty {
                        let tmpEnt = fm.temporaryDirectory.appendingPathComponent("obf-ent-\(UUID().uuidString).plist")
                        try entData.write(to: tmpEnt, options: [.atomic])
                        tempEntitlementsURL = tmpEnt
                    }
                }
            }

            let explicitEntitlementsURL: URL? = {
                if let p = options.entitlementsPlistPath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
                    return URL(fileURLWithPath: p).standardizedFileURL
                }
                return tempEntitlementsURL
            }()

            if let p12Path = options.p12CertificatePath?.trimmingCharacters(in: .whitespacesAndNewlines), !p12Path.isEmpty {
                let p12URL = URL(fileURLWithPath: p12Path).standardizedFileURL
                emit(
                    stageId: "ipa.codesign",
                    status: .running,
                    progress: 0.25,
                    detail: "Importing .p12 into isolated temporary keychain & signing \(context.appBundleURL.lastPathComponent)...",
                    logMessage: "Stage 5/5 [ipa.codesign]: Signing bundle with .p12 certificate \(p12URL.lastPathComponent)",
                    logLevel: .stage
                )
                effectiveIdentity = try IPASigningAndDeviceService.withTemporaryP12Keychain(
                    p12URL: p12URL,
                    password: options.p12Password ?? ""
                ) { importedIdentity, keychainPath in
                    try IPAPackageHelper.codesign(
                        appBundleURL: context.appBundleURL,
                        identity: importedIdentity,
                        entitlementsURL: explicitEntitlementsURL,
                        keychainPath: keychainPath
                    )
                    return importedIdentity
                }
                codesignApplied = true
            } else if let identity = effectiveIdentity, !identity.isEmpty {
                emit(
                    stageId: "ipa.codesign",
                    status: .running,
                    progress: 0.25,
                    detail: "Codesigning \(context.appBundleURL.lastPathComponent) with identity '\(identity)'...",
                    logMessage: "Stage 5/5 [ipa.codesign]: Sealing bundle with identity '\(identity)'",
                    logLevel: .stage
                )
                try IPAPackageHelper.codesign(
                    appBundleURL: context.appBundleURL,
                    identity: identity,
                    entitlementsURL: explicitEntitlementsURL
                )
                codesignApplied = true
            } else {
                emit(
                    stageId: "ipa.codesign",
                    status: .running,
                    progress: 0.25,
                    detail: "Codesign bypassed; repacking unsigned IPA...",
                    logMessage: "Stage 5/5 [ipa.codesign]: Codesigning bypassed; repacking unsigned IPA",
                    logLevel: .stage
                )
                let codeSigDir = context.appBundleURL.appendingPathComponent("_CodeSignature", isDirectory: true)
                if fm.fileExists(atPath: codeSigDir.path) {
                    try? fm.removeItem(at: codeSigDir)
                }
            }

            emit(
                stageId: "ipa.codesign",
                status: .running,
                progress: 0.65,
                detail: "Repacking \(outputIPA.lastPathComponent) via ditto...",
                logMessage: "Repacking IPA archive to \(outputIPA.lastPathComponent)",
                logLevel: .info
            )

            // 13. Repack IPA via ditto.
            try IPAPackageHelper.repackIPA(fromExtractRoot: context.extractRootURL, to: outputIPA, replaceExisting: replaceExistingOutput)
            artifactsProduced += 1
            filesProcessed += 1

            // 14. Persist mappings to ProfileStore when configured.
            if let database, let profileId = options.profileId, !profileId.isEmpty {
                let classSet = Set(inspection.allObjCClasses)
                let swiftSet = Set(inspection.allSwiftTypeNames)
                for (orig, mapped) in appliedMappings.sorted(by: { $0.key < $1.key }) where orig != mapped {
                    let isSwift = swiftSet.contains(orig) && !classSet.contains(orig)
                    let lang: SymbolLanguage = isSwift ? .swift : .objc
                    let kind: SymbolKind = (classSet.contains(orig) || swiftSet.contains(orig)) ? .class : .method
                    symbolRecordsToPersist.append(SymbolMappingEntry(
                        profileId: profileId,
                        language: lang,
                        symbolKind: kind,
                        originalName: orig,
                        obfuscatedName: mapped,
                        sourceFile: context.executableURL.lastPathComponent
                    ))
                }
                if !symbolRecordsToPersist.isEmpty {
                    try database.upsertSymbolMappings(symbolRecordsToPersist)
                }
            }

            if codesignApplied {
                emit(
                    stageId: "ipa.codesign",
                    status: .completed,
                    progress: 1.0,
                    detail: "Signed & repacked \(outputIPA.lastPathComponent)",
                    metrics: "Signed (\(effectiveIdentity ?? "-")) · \(artifactsProduced) IPA",
                    logMessage: "IPA pipeline completed: signed & repacked \(outputIPA.lastPathComponent)",
                    logLevel: .success
                )
            } else {
                emit(
                    stageId: "ipa.codesign",
                    status: .skipped,
                    progress: 1.0,
                    detail: "Codesign skipped; repacked unsigned \(outputIPA.lastPathComponent)",
                    metrics: "Unsigned · \(artifactsProduced) IPA",
                    logMessage: "IPA pipeline completed: repacked unsigned \(outputIPA.lastPathComponent) (codesign skipped)",
                    logLevel: .info
                )
            }

            return BinaryIPAPipelineResult(
                inputIPAPath: inputIPA.path,
                outputIPAPath: outputIPA.path,
                appName: effectiveAppName,
                bundleIdentifier: effectiveBundleIdentifier,
                appliedSymbolMappings: appliedMappings,
                machOPatchesCount: machOPatchesCount,
                patchedNIBFiles: patchedNIBFiles,
                patchedPlistFiles: patchedPlistFiles,
                patchedTextFiles: patchedTextFiles,
                obfuscatedJSFiles: obfuscatedJSFiles,
                mutatedImageFiles: mutatedImageFiles,
                mutatedMediaFiles: mutatedMediaFiles,
                minifiedWebFiles: minifiedWebFiles,
                renamedResourceFiles: renamedResourceFiles,
                encryptedResourceFiles: encryptedResourceFiles,
                embeddedProvisioningProfileName: embeddedProfileName,
                codesignApplied: codesignApplied,
                codesignIdentity: codesignApplied ? effectiveIdentity : nil,
                warnings: warnings
            )
        } catch {
            emit(
                stageId: activeStageId,
                status: .failed,
                progress: 0.0,
                detail: error.localizedDescription,
                logMessage: "IPA pipeline failed in \(activeStageId): \(error.localizedDescription)",
                logLevel: .error
            )
            throw error
        }
    }

    // MARK: - Equal-Length Mapping Generation

    private func generateEqualLengthMappings(
        inspection: MachOInspectionResult,
        explicitMappings: [String: String],
        existingFixedMap: [String: String],
        whitelist: WhitelistEngine,
        seed: String
    ) throws -> [String: String] {
        var result = explicitMappings
        var prng = SeededPRNG(seed: "\(seed)::ipa-macho")
        var usedNames = Set<String>(explicitMappings.values)
        usedNames.formUnion(inspection.allObjCClasses)
        usedNames.formUnion(inspection.allObjCSelectors)
        usedNames.formUnion(inspection.allSwiftTypeNames)

        // 1. Classes (ObjC + Swift nominal types)
        let swiftNominalNames = inspection.architectures.flatMap { arch in
            arch.swiftNominalTypeEntries.map(\.name)
        }
        let candidateClasses = uniqueOrdered(inspection.allObjCClasses + swiftNominalNames)
        for cls in candidateClasses {
            guard result[cls] == nil else { continue }
            guard !isProtectedObjCClass(cls),
                  !isProtectedSwiftType(cls),
                  !whitelist.isSymbolWhitelisted(name: cls, kind: .class) else {
                continue
            }
            if let reused = existingFixedMap[cls],
               reused.utf8.count == cls.utf8.count,
               !usedNames.contains(reused) {
                result[cls] = reused
                usedNames.insert(reused)
                continue
            }
            let generated = try VocabularyEngine.generateEqualLengthIdentifier(
                matching: cls,
                language: .objc,
                kind: .class,
                prng: &prng,
                usedIdentifiers: &usedNames
            )
            result[cls] = generated
        }

        // 2. Selectors (strictly user-defined selectors when __objc_classlist is present; sync getter/setter pairs together)
        let selectors = inspection.hasObjCClassListSection
            ? inspection.allUserDefinedObjCSelectors
            : inspection.allObjCSelectors
        let selectorSet = Set(selectors)

        for sel in selectors {
            guard result[sel] == nil else { continue }
            guard !isProtectedObjCSelector(sel),
                  !whitelist.isSymbolWhitelisted(name: sel, kind: .method) else {
                continue
            }

            // Skip setter here if its getter exists and hasn't been mapped yet;
            // we will map setter together with getter (or map standalone if getter doesn't exist).
            if let getter = getterName(forSetter: sel), selectorSet.contains(getter) {
                continue
            }

            let generatedGetter: String
            if let reused = existingFixedMap[sel],
               reused.utf8.count == sel.utf8.count,
               !usedNames.contains(reused) {
                generatedGetter = reused
                usedNames.insert(reused)
            } else {
                generatedGetter = try VocabularyEngine.generateEqualLengthIdentifier(
                    matching: sel,
                    language: .objc,
                    kind: .method,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )
            }
            result[sel] = generatedGetter

            if !sel.contains(":"),
               let setterOrig = setterName(forGetter: sel),
               selectorSet.contains(setterOrig),
               result[setterOrig] == nil,
               let setterMapped = setterName(forGetter: generatedGetter),
               setterOrig.utf8.count == setterMapped.utf8.count {
                result[setterOrig] = setterMapped
                usedNames.insert(setterMapped)
            }
        }

        // Handle any remaining standalone setters whose getter wasn't in the binary
        for sel in selectors where result[sel] == nil {
            guard !isProtectedObjCSelector(sel),
                  !whitelist.isSymbolWhitelisted(name: sel, kind: .method) else {
                continue
            }
            if let reused = existingFixedMap[sel],
               reused.utf8.count == sel.utf8.count,
               !usedNames.contains(reused) {
                result[sel] = reused
                usedNames.insert(reused)
            } else {
                let generated = try VocabularyEngine.generateEqualLengthIdentifier(
                    matching: sel,
                    language: .objc,
                    kind: .method,
                    prng: &prng,
                    usedIdentifiers: &usedNames
                )
                result[sel] = generated
            }
        }

        return result
    }

    // MARK: - Symbol Protection Filters

    private func isProtectedObjCClass(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix("_") || name.hasPrefix(".") {
            return true
        }
        if systemSymbols.isSystemSymbol(name, language: .objc) {
            return true
        }
        if Self.appleSystemDelegateOrProtocolClasses.contains(name) {
            return true
        }
        if systemSymbols.detectThirdPartySDKPrefix(for: name) != nil {
            return true
        }
        return false
    }

    private func isProtectedSwiftType(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix("_") {
            return true
        }
        if systemSymbols.isSystemSymbol(name, language: .swift) {
            return true
        }
        if systemSymbols.detectThirdPartySDKPrefix(for: name) != nil {
            return true
        }
        return false
    }

    private func isProtectedObjCSelector(_ selector: String) -> Bool {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        // Skip clang ObjC property type encodings (`T@"NSString",C,N,V_...`, `T#,R`, `TQ,R`), ivars (`_...`), and `.cxx_destruct`
        if trimmed.hasPrefix(".") || trimmed.hasPrefix("_") || isObjCPropertyEncoding(trimmed) {
            return true
        }
        // Only patch valid ObjC selector identifiers (`[A-Za-z][A-Za-z0-9_:]*`)
        guard let first = trimmed.first, first.isASCII, first.isLetter else {
            return true
        }
        guard trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == ":") }) else {
            return true
        }
        if systemSymbols.isSystemSymbol(trimmed, language: .objc) || systemSymbols.isSystemSelector(trimmed) {
            return true
        }
        if Self.appleAppDelegateSelectors.contains(trimmed) {
            return true
        }
        if Self.appleDelegateSelectorPrefixes.contains(where: { trimmed.hasPrefix($0) }) {
            return true
        }
        // Check setter form of protected property (e.g. `setWindow:` -> `window`)
        if let getter = getterName(forSetter: trimmed) {
            if systemSymbols.isSystemSymbol(getter, language: .objc)
                || systemSymbols.isSystemSelector(getter)
                || Self.appleAppDelegateSelectors.contains(getter) {
                return true
            }
        }
        return false
    }

    private func isObjCPropertyEncoding(_ value: String) -> Bool {
        guard value.hasPrefix("T") && value.count >= 2 else { return false }
        let second = value[value.index(after: value.startIndex)]
        return second == "@" || second == "#" || second == "Q" || second == "B"
            || second == "q" || second == "i" || second == "d" || second == "f"
            || second == "{" || second == "^" || second == ":" || second == "*"
            || value.contains(",")
    }

    private func detectThirdPartySDKs(in inspection: MachOInspectionResult) -> [String] {
        var found = Set<String>()
        for cls in inspection.allObjCClasses {
            if let sdk = systemSymbols.detectThirdPartySDKPrefix(for: cls) {
                found.insert(sdk)
            }
        }
        for sym in inspection.allDefinedSymbols {
            if let sdk = systemSymbols.detectThirdPartySDKPrefix(for: sym) {
                found.insert(sdk)
            }
        }
        return found.sorted()
    }

    // MARK: - Plist & Text Sync

    private func syncPlistFile(at plistURL: URL, symbolMappings: [String: String]) throws -> Bool {
        let data = try Data(contentsOf: plistURL)
        var format: PropertyListSerialization.PropertyListFormat = .binary
        guard let root = try? PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: &format
        ) else {
            return false
        }

        var changed = false
        let updated = replaceInPlistValue(root, currentKey: nil, symbolMappings: symbolMappings, changed: &changed)
        if changed {
            let out = try PropertyListSerialization.data(fromPropertyList: updated, format: format, options: 0)
            try out.write(to: plistURL, options: [.atomic])
        }
        return changed
    }

    private func replaceInPlistValue(
        _ value: Any,
        currentKey: String?,
        symbolMappings: [String: String],
        changed: inout Bool
    ) -> Any {
        if let str = value as? String {
            if let currentKey, Self.protectedPlistKeys.contains(currentKey) {
                return str
            }
            if let mapped = symbolMappings[str], mapped != str {
                changed = true
                return mapped
            }
            return str
        }
        if let array = value as? [Any] {
            return array.map { replaceInPlistValue($0, currentKey: currentKey, symbolMappings: symbolMappings, changed: &changed) }
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = replaceInPlistValue(v, currentKey: k, symbolMappings: symbolMappings, changed: &changed)
            }
            return out
        }
        return value
    }

    private func syncTextOrJSONFile(at fileURL: URL, symbolMappings: [String: String]) throws -> Bool {
        // Never mutate localization bundles or .lproj strings tables
        let pathLower = fileURL.path.lowercased()
        let fileNameLower = fileURL.lastPathComponent.lowercased()
        if pathLower.contains(".lproj/")
            || pathLower.contains("languages.bundle/")
            || pathLower.contains("localization.bundle/")
            || fileNameLower == "localizable.strings"
            || fileNameLower == "infoplist.strings" {
            return false
        }

        let rawData = try Data(contentsOf: fileURL)
        guard let original = String(data: rawData, encoding: .utf8) else {
            return false
        }

        if fileURL.pathExtension.lowercased() == "json",
           let jsonObj = try? JSONSerialization.jsonObject(with: rawData, options: [.fragmentsAllowed]) {
            var changed = false
            let updatedObj = replaceInJSONValue(jsonObj, symbolMappings: symbolMappings, changed: &changed)
            if changed,
               let outData = try? JSONSerialization.data(withJSONObject: updatedObj, options: [.prettyPrinted, .sortedKeys]) {
                try outData.write(to: fileURL, options: [.atomic])
                return true
            }
            return false
        }

        let replaced = replaceSymbolTokens(in: original, mappings: symbolMappings)
        if replaced != original {
            try replaced.write(to: fileURL, atomically: true, encoding: .utf8)
            return true
        }
        return false
    }

    private func replaceInJSONValue(
        _ value: Any,
        symbolMappings: [String: String],
        changed: inout Bool
    ) -> Any {
        if let str = value as? String {
            // Only replace exact full-string identifier values in JSON to avoid corrupting prose/localization text
            if let mapped = symbolMappings[str], mapped != str {
                changed = true
                return mapped
            }
            return str
        }
        if let arr = value as? [Any] {
            return arr.map { replaceInJSONValue($0, symbolMappings: symbolMappings, changed: &changed) }
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = replaceInJSONValue(v, symbolMappings: symbolMappings, changed: &changed)
            }
            return out
        }
        return value
    }

    private func replaceSymbolTokens(in text: String, mappings: [String: String]) -> String {
        guard !mappings.isEmpty else { return text }
        var current = text
        let sortedKeys = mappings.keys.sorted { $0.count > $1.count }

        for key in sortedKeys {
            guard let mapped = mappings[key], mapped != key, !key.isEmpty else { continue }
            guard current.contains(key) else { continue }
            let escaped = NSRegularExpression.escapedPattern(for: key)
            let suffixGuard = key.hasSuffix(":") ? "(?![A-Za-z0-9_:])" : "(?![A-Za-z0-9_])"
            let pattern = "(?<![A-Za-z0-9_])\(escaped)\(suffixGuard)"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let nsRange = NSRange(current.startIndex..<current.endIndex, in: current)
                let template = NSRegularExpression.escapedTemplate(for: mapped)
                current = regex.stringByReplacingMatches(in: current, options: [], range: nsRange, withTemplate: template)
            }
        }
        return current
    }

    // MARK: - IPA Bundle Metadata Overrides & Pandora/Web Resource Renaming

    private func applyBundleInfoOverrides(
        in appBundleURL: URL,
        options: BinaryIPAPipelineOptions,
        originalBundleId: String?
    ) throws -> (bundleIdentifier: String?, displayName: String?, modifiedPlistRelPaths: [String]) {
        let fm = FileManager.default
        let appBasePath = appBundleURL.path
        let infoPlistURL = appBundleURL.appendingPathComponent("Info.plist", isDirectory: false)
        guard fm.fileExists(atPath: infoPlistURL.path) else {
            return (nil, nil, [])
        }

        let data = try Data(contentsOf: infoPlistURL)
        var format: PropertyListSerialization.PropertyListFormat = .binary
        guard var dict = try PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: &format
        ) as? [String: Any] else {
            return (nil, nil, [])
        }

        var modifiedRels: [String] = []
        var changed = false
        var finalBundleID = originalBundleId
        var finalDisplayName: String?

        if let bid = options.bundleIdOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !bid.isEmpty {
            dict["CFBundleIdentifier"] = bid
            finalBundleID = bid
            changed = true
        }
        if let name = options.displayNameOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            dict["CFBundleDisplayName"] = name
            dict["CFBundleName"] = name
            finalDisplayName = name
            changed = true
        }
        if let shortVer = options.shortVersionOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !shortVer.isEmpty {
            dict["CFBundleShortVersionString"] = shortVer
            changed = true
        }
        if let buildVer = options.buildVersionOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !buildVer.isEmpty {
            dict["CFBundleVersion"] = buildVer
            changed = true
        }
        if let minOS = options.minimumOSVersionOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !minOS.isEmpty {
            dict["MinimumOSVersion"] = minOS
            changed = true
        }

        if changed {
            let outData = try PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)
            try outData.write(to: infoPlistURL, options: [.atomic])
            modifiedRels.append(relativePath(of: infoPlistURL, fromBasePath: appBasePath))
        }

        // Synchronize nested PlugIns/*.appex bundle ID prefix if main CFBundleIdentifier changed
        if let oldBID = originalBundleId, !oldBID.isEmpty,
           let newBID = options.bundleIdOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !newBID.isEmpty, newBID != oldBID {
            let pluginsDir = appBundleURL.appendingPathComponent("PlugIns", isDirectory: true)
            if let extensions = try? fm.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for extBundle in extensions where extBundle.pathExtension.lowercased() == "appex" {
                    let extPlist = extBundle.appendingPathComponent("Info.plist", isDirectory: false)
                    guard let extData = try? Data(contentsOf: extPlist) else { continue }
                    var extFmt: PropertyListSerialization.PropertyListFormat = .binary
                    guard var extDict = (try? PropertyListSerialization.propertyList(
                        from: extData,
                        options: [.mutableContainersAndLeaves],
                        format: &extFmt
                    )) as? [String: Any],
                          let extBID = extDict["CFBundleIdentifier"] as? String,
                          extBID.hasPrefix(oldBID + ".") else {
                        continue
                    }
                    extDict["CFBundleIdentifier"] = newBID + String(extBID.dropFirst(oldBID.count))
                    if let updatedData = try? PropertyListSerialization.data(fromPropertyList: extDict, format: extFmt, options: 0) {
                        try updatedData.write(to: extPlist, options: [.atomic])
                        modifiedRels.append(relativePath(of: extPlist, fromBasePath: appBasePath))
                    }
                }
            }
        }

        return (finalBundleID, finalDisplayName, modifiedRels)
    }

    private func renameIPAPandoraAndWebResources(
        in appBundleURL: URL,
        seed: String,
        whitelist: WhitelistEngine
    ) throws -> [String: String] {
        let fm = FileManager.default
        let appBasePath = appBundleURL.path
        var prng = SeededPRNG(seed: "\(seed)::ipa-web-rename")

        // Collect candidate web/media assets inside Pandora/apps/*/www/ or www/ or H5/
        var targetFiles: [URL] = []
        var referenceFiles: [URL] = []

        if let enumerator = fm.enumerator(
            at: appBundleURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let rel = relativePath(of: fileURL, fromBasePath: appBasePath)
                let lowerRel = rel.lowercased()
                let inWebTree = lowerRel.contains("pandora/") || lowerRel.contains("www/") || lowerRel.contains("webassets/") || lowerRel.contains("h5/")
                guard inWebTree else { continue }
                let ext = fileURL.pathExtension.lowercased()
                if ["html", "htm", "css", "js", "json"].contains(ext) {
                    referenceFiles.append(fileURL)
                }
                if ["png", "jpg", "jpeg", "gif", "webp", "css", "js"].contains(ext) {
                    let name = fileURL.lastPathComponent
                    if name != "manifest.json" && name != "index.html" && !whitelist.isPathWhitelisted(rel) {
                        targetFiles.append(fileURL)
                    }
                }
            }
        }

        guard !targetFiles.isEmpty else { return [:] }

        var renamedMap: [String: String] = [:]
        var basenameRenames: [String: String] = [:]

        for srcURL in targetFiles.sorted(by: { $0.path < $1.path }) {
            let oldRel = relativePath(of: srcURL, fromBasePath: appBasePath)
            let ext = srcURL.pathExtension
            let token = String(format: "%06x", prng.nextInt(upperBound: 0xFFFFFF))
            let newName = "res_\(token)" + (ext.isEmpty ? "" : ".\(ext)")
            let dstURL = srcURL.deletingLastPathComponent().appendingPathComponent(newName, isDirectory: false)
            guard !fm.fileExists(atPath: dstURL.path) else { continue }

            try fm.moveItem(at: srcURL, to: dstURL)
            let newRel = relativePath(of: dstURL, fromBasePath: appBasePath)
            renamedMap[oldRel] = newRel
            basenameRenames[srcURL.lastPathComponent] = newName
        }

        guard !renamedMap.isEmpty else { return [:] }

        // Synchronize references inside HTML, CSS, JS & manifest.json (including Pandora/apps/*/www relative paths)
        var allPathPairs: [(String, String)] = []
        for (oldRel, newRel) in renamedMap {
            allPathPairs.append((oldRel, newRel))
            if let wwwRange = oldRel.range(of: "/www/"), let newWwwRange = newRel.range(of: "/www/") {
                allPathPairs.append((String(oldRel[wwwRange.upperBound...]), String(newRel[newWwwRange.upperBound...])))
            }
        }
        for (oldBase, newBase) in basenameRenames {
            allPathPairs.append((oldBase, newBase))
        }
        let sortedPairs = allPathPairs.sorted { $0.0.count > $1.0.count }

        // Re-scan reference files because some .css/.js files were moved above
        var updatedReferenceFiles: [URL] = []
        for refURL in referenceFiles {
            let rel = relativePath(of: refURL, fromBasePath: appBasePath)
            if let movedRel = renamedMap[rel] {
                updatedReferenceFiles.append(appBundleURL.appendingPathComponent(movedRel, isDirectory: false))
            } else if fm.fileExists(atPath: refURL.path) {
                updatedReferenceFiles.append(refURL)
            }
        }

        for refURL in updatedReferenceFiles {
            guard let original = try? String(contentsOf: refURL, encoding: .utf8) else { continue }
            var updated = original
            for (oldStr, newStr) in sortedPairs where oldStr != newStr && updated.contains(oldStr) {
                updated = updated.replacingOccurrences(of: oldStr, with: newStr)
            }
            if updated != original {
                try updated.write(to: refURL, atomically: true, encoding: .utf8)
            }
        }

        return renamedMap
    }

    // MARK: - Helpers

    private func getterName(forSetter selector: String) -> String? {
        guard selector.hasPrefix("set"), selector.hasSuffix(":"), selector.count > 4 else { return nil }
        let inner = String(selector.dropFirst(3).dropLast())
        guard !inner.contains(":"), let first = inner.first, first.isASCII, first.isLetter else { return nil }
        return first.lowercased() + inner.dropFirst()
    }

    private func setterName(forGetter getter: String) -> String? {
        guard !getter.contains(":"), let first = getter.first, first.isASCII, first.isLetter else { return nil }
        return "set" + first.uppercased() + getter.dropFirst() + ":"
    }

    private func relativePath(of fileURL: URL, fromBasePath basePath: String) -> String {
        let stdBase = URL(fileURLWithPath: basePath).standardizedFileURL.path
        let stdFile = fileURL.standardizedFileURL.path
        if stdFile.hasPrefix(stdBase + "/") {
            return String(stdFile.dropFirst(stdBase.count + 1))
        }
        return fileURL.lastPathComponent
    }

    private func resourceKind(for url: URL) -> ResourceKind {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp":
            return .image
        case "nib":
            return .xib
        case "plist":
            return .plist
        case "js":
            return .js
        case "strings":
            return .strings
        default:
            return .sourceFile
        }
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func uniqueOrdered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where seen.insert(value).inserted {
            result.append(value)
        }
        return result
    }

    private static let protectedPlistKeys: Set<String> = [
        "CFBundleExecutable",
        "CFBundleIdentifier",
        "CFBundleName",
        "CFBundleDisplayName",
        "CFBundlePackageType",
        "CFBundleInfoDictionaryVersion",
        "CFBundleVersion",
        "CFBundleShortVersionString",
        "CFBundleDevelopmentRegion",
        "CFBundleSupportedPlatforms",
        "MinimumOSVersion",
        "DTPlatformName",
        "DTSDKName",
        "UIDeviceFamily",
        "UIRequiredDeviceCapabilities"
    ]

    private static let appleSystemDelegateOrProtocolClasses: Set<String> = [
        "UIApplicationDelegate", "UISceneDelegate", "UIWindowSceneDelegate",
        "NSObject", "NSCoding", "NSSecureCoding", "NSCopying",
        "UITableViewDataSource", "UITableViewDelegate",
        "UICollectionViewDataSource", "UICollectionViewDelegate"
    ]

    private static let appleDelegateSelectorPrefixes: [String] = [
        "application:",
        "applicationDid",
        "applicationWill",
        "applicationProtectedData",
        "applicationShould",
        "applicationSignificant",
        "scene:",
        "sceneDid",
        "sceneWill",
        "windowScene:"
    ]

    private static let appleAppDelegateSelectors: Set<String> = [
        // UIApplicationDelegate / UISceneDelegate / UIWindowSceneDelegate
        "window", "setWindow:", "bounds", "mainScreen", "makeKeyAndVisible",
        "rootViewController", "setRootViewController:", "title", "setTitle:",
        "stringWithFormat:",
        "applicationProtectedDataDidBecomeAvailable:",
        "applicationProtectedDataWillBecomeUnavailable:",
        "applicationShouldAutomaticallyLocalizeKeyCommands:",
        "applicationShouldRequestHealthAuthorization:",
        "applicationSignificantTimeChange:",
        "application:configurationForConnectingSceneSession:options:",
        "application:didDiscardSceneSessions:",
        // NSObject / ARC / ObjC runtime / NSCoding / KVC
        "init", "initWithFrame:", "initWithCoder:", "encodeWithCoder:", "supportsSecureCoding",
        "new", "alloc", "allocWithZone:", "copy", "copyWithZone:",
        "mutableCopy", "mutableCopyWithZone:", "dealloc",
        "retain", "release", "autorelease", "retainCount",
        "self", "class", "superclass", "hash", "isEqual:", "isProxy", "zone",
        "description", "debugDescription", "conformsToProtocol:",
        "isKindOfClass:", "isMemberOfClass:", "respondsToSelector:",
        "performSelector:", "performSelector:withObject:", "performSelector:withObject:withObject:",
        "doesNotRecognizeSelector:", "forwardingTargetForSelector:",
        "methodSignatureForSelector:", "forwardInvocation:",
        "load", "initialize", "resolveInstanceMethod:", "resolveClassMethod:",
        "observeValueForKeyPath:ofObject:change:context:",
        "willChangeValueForKey:", "didChangeValueForKey:",
        "valueForKey:", "setValue:forKey:",
        "valueForUndefinedKey:", "setValue:forUndefinedKey:", "setNilValueForKey:",
        // Common Foundation / AVFoundation / UIKit selectors that must never be renamed in-place
        "URLsForDirectory:inDomains:", "URLForResource:withExtension:subdirectory:",
        "URLForResource:withExtension:", "addObserverForName:object:queue:usingBlock:",
        "removeObserver:", "setCategory:mode:options:error:", "setActive:error:",
        "setActive:withOptions:error:", "stringFromDate:", "dateFromString:",
        "setCurrentTime:", "currentTime", "prepareToPlay", "play", "pause", "stop",
        "volume", "setVolume:", "numberOfLoops", "setNumberOfLoops:", "isPlaying",
        "sharedInstance", "defaultManager", "mainBundle", "processInfo",
        "standardUserDefaults", "key", "keys", "value", "values", "count",
        "objectForKey:", "setObject:forKey:", "systemLanguages", "resumePermitted"
    ]
}
