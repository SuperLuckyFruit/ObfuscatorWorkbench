import Foundation
import LanguageEngines
import ProfileStore
import ProjectAndAssetSync
import WorkbenchModels

public struct SourceObfuscationRequest: Sendable {
    public var sourceProjectPath: URL
    public var outputDirectory: URL?
    public var profileId: String?
    public var explicitProfile: ObfuscationProfile?
    public var workspaceMode: WorkspaceMode?
    public var complianceTier: ComplianceTier?
    public var runtimeMode: RuntimeProtectionMode?
    public var randomSeed: String?
    public var reuseFixedMapping: Bool?
    public var llvmPassConfig: LLVMPassConfig?
    public var options: ObfuscationOptions?
    public var snapshotBackupRoot: URL?
    public var replaceExistingOutput: Bool = true

    public init(
        sourceProjectPath: URL,
        outputDirectory: URL? = nil,
        profileId: String? = nil,
        explicitProfile: ObfuscationProfile? = nil,
        workspaceMode: WorkspaceMode? = nil,
        complianceTier: ComplianceTier? = nil,
        runtimeMode: RuntimeProtectionMode? = nil,
        randomSeed: String? = nil,
        reuseFixedMapping: Bool? = nil,
        llvmPassConfig: LLVMPassConfig? = nil,
        options: ObfuscationOptions? = nil,
        snapshotBackupRoot: URL? = nil
    ) {
        self.sourceProjectPath = sourceProjectPath
        self.outputDirectory = outputDirectory
        self.profileId = profileId
        self.explicitProfile = explicitProfile
        self.workspaceMode = workspaceMode
        self.complianceTier = complianceTier
        self.runtimeMode = runtimeMode
        self.randomSeed = randomSeed
        self.reuseFixedMapping = reuseFixedMapping
        self.llvmPassConfig = llvmPassConfig
        self.options = options
        self.snapshotBackupRoot = snapshotBackupRoot
    }
}

public struct SourceObfuscationSummary: Codable, Sendable, Equatable, Hashable {
    public var profileId: String
    public var snapshotId: String?
    public var outputPath: String
    public var symbolsRenamed: Int
    public var resourcesUpdated: Int
    public var appliedMappings: [SymbolMappingEntry]
    public var appliedResources: [ResourceMappingEntry]
    public var warnings: [String]

    public init(
        profileId: String,
        snapshotId: String? = nil,
        outputPath: String,
        symbolsRenamed: Int,
        resourcesUpdated: Int,
        appliedMappings: [SymbolMappingEntry] = [],
        appliedResources: [ResourceMappingEntry] = [],
        warnings: [String] = []
    ) {
        self.profileId = profileId
        self.snapshotId = snapshotId
        self.outputPath = outputPath
        self.symbolsRenamed = symbolsRenamed
        self.resourcesUpdated = resourcesUpdated
        self.appliedMappings = appliedMappings
        self.appliedResources = appliedResources
        self.warnings = warnings
    }
}

public struct SourceObfuscationCoordinator: Sendable {
    public let database: ProfileDatabase

    public init(database: ProfileDatabase) {
        self.database = database
    }

    public func obfuscateSource(_ request: SourceObfuscationRequest) async throws -> SourceObfuscationSummary {
        try await obfuscateSource(request, onProgress: nil)
    }

    public func obfuscateSource(
        _ request: SourceObfuscationRequest,
        onProgress: (@Sendable (ExecutionProgressEvent) -> Void)?
    ) async throws -> SourceObfuscationSummary {
        var activeStageId = "source.scan"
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
                pipeline: .sourceObfuscation,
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
                stageId: "source.scan",
                status: .running,
                progress: 0.1,
                detail: "Resolving profile & preparing workspace...",
                logMessage: "Stage 1/5 [source.scan]: Resolving profile & preparing source workspace",
                logLevel: .stage
            )

            let fm = FileManager.default
            let sourceURL = ResourceLocator.resolveWorkspaceRoot(for: request.sourceProjectPath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir), isDir.boolValue else {
                throw WorkbenchError.fileNotFound(sourceURL.path)
            }

            let languageCoordinator = LanguageEngineCoordinator()
            let detectedKind = languageCoordinator.detectWorkspaceKind(in: sourceURL)

            // 1. Resolve / ensure project and profile in SQLite
            var effectiveProfile: ObfuscationProfile
            let projectRecord: ProjectWorkspace
            if let explicit = request.explicitProfile {
                let existingProj = try database.fetchProject(id: explicit.projectId)
                if let existingProj {
                    projectRecord = existingProj
                } else {
                    let proj = ProjectWorkspace(
                        id: explicit.projectId,
                        name: sourceURL.lastPathComponent,
                        rootPath: sourceURL.path,
                        projectKind: detectedKind
                    )
                    try database.upsertProject(proj)
                    projectRecord = proj
                }
                effectiveProfile = explicit
                try database.upsertProfile(effectiveProfile)
            } else {
                let (proj, prof) = try database.ensureProjectAndProfile(
                    profileId: request.profileId,
                    projectPath: sourceURL.path,
                    projectKind: detectedKind,
                    channel: .source,
                    seed: request.randomSeed
                )
                projectRecord = proj
                effectiveProfile = prof
            }

            // Apply any explicit request overrides cleanly
            var profileChanged = false
            if let mode = request.workspaceMode, mode != effectiveProfile.workspaceMode {
                effectiveProfile.workspaceMode = mode
                profileChanged = true
            }
            if let tier = request.complianceTier, tier != effectiveProfile.complianceTier {
                effectiveProfile.complianceTier = tier
                profileChanged = true
            }
            if let runtimeMode = request.runtimeMode, runtimeMode != effectiveProfile.runtimeMode {
                effectiveProfile.runtimeMode = runtimeMode
                profileChanged = true
            }
            if let seed = request.randomSeed, !seed.isEmpty, seed != effectiveProfile.randomSeed {
                effectiveProfile.randomSeed = seed
                profileChanged = true
            }
            if let reuse = request.reuseFixedMapping, reuse != effectiveProfile.reuseFixedMapping {
                effectiveProfile.reuseFixedMapping = reuse
                profileChanged = true
            }
            if let llvmConfig = request.llvmPassConfig, llvmConfig != effectiveProfile.llvmPassConfig {
                effectiveProfile.llvmPassConfig = llvmConfig
                profileChanged = true
            }
            if let options = request.options, options != effectiveProfile.options {
                effectiveProfile.options = options
                profileChanged = true
            }
            if profileChanged {
                try database.upsertProfile(effectiveProfile)
            }

            // 2. Workspace clone or in-place snapshot
            let snapshotManager = SnapshotManager(database: database)
            let workingRootURL: URL
            let snapshotId: String?

            switch effectiveProfile.workspaceMode {
            case .clone:
                let destURL: URL
                if let out = request.outputDirectory {
                    destURL = out.standardizedFileURL
                } else {
                    let shortTag = StructureUtilities.sha256Hex(of: Data(effectiveProfile.randomSeed.utf8)).prefix(8)
                    destURL = sourceURL.deletingLastPathComponent()
                        .appendingPathComponent("\(sourceURL.lastPathComponent)-obf-\(shortTag)", isDirectory: true)
                }
                try snapshotManager.cloneWorkspace(source: sourceURL, destination: destURL, excludeBuildArtifacts: true, replaceExisting: request.replaceExistingOutput)
                workingRootURL = destURL
                snapshotId = nil

            case .inplaceWithSnapshot:
                let backupRoot = request.snapshotBackupRoot
                    ?? ResourceLocator.defaultDatabaseURL().deletingLastPathComponent().appendingPathComponent("Snapshots", isDirectory: true)
                let snap = try snapshotManager.createSnapshot(
                    projectDir: sourceURL,
                    projectId: projectRecord.id,
                    profileId: effectiveProfile.id,
                    backupRoot: backupRoot
                )
                workingRootURL = sourceURL
                snapshotId = snap.id
                artifactsProduced += 1
            }

            emit(
                stageId: "source.scan",
                status: .running,
                progress: 0.5,
                detail: "Scanning \(detectedKind.rawValue) workspace symbols & resources...",
                logMessage: "Workspace prepared (\(effectiveProfile.workspaceMode.rawValue)): \(workingRootURL.lastPathComponent)",
                logLevel: .info
            )

            var warnings: [String] = []
            let options = effectiveProfile.options

            // 3. Scan workspace & resolve deterministic / fixed symbol mappings
            let scanResult = try await languageCoordinator.scan(in: workingRootURL)
            warnings.append(contentsOf: scanResult.highRiskWarnings)
            for warn in scanResult.highRiskWarnings {
                emit(
                    stageId: "source.scan",
                    status: .running,
                    progress: 0.85,
                    logMessage: warn,
                    logLevel: .warning
                )
            }

            let scannedFileCount = Set(scanResult.symbols.compactMap(\.sourceFile)).count
            emit(
                stageId: "source.scan",
                status: .completed,
                progress: 1.0,
                detail: "Scanned \(scanResult.symbols.count) symbols & \(scanResult.resources.count) resources",
                metrics: "\(scanResult.symbols.count) symbols · \(scanResult.resources.count) resources · \(scannedFileCount) files",
                logMessage: "Scan complete: \(scanResult.symbols.count) symbol candidates, \(scanResult.resources.count) resources across \(scannedFileCount) source files",
                logLevel: .success
            )

            activeStageId = "source.plan"
            emit(
                stageId: "source.plan",
                status: .running,
                progress: 0.15,
                detail: "Loading whitelist & generating vocabulary transform plan...",
                logMessage: "Stage 2/5 [source.plan]: Building whitelist & vocabulary mapping plan",
                logLevel: .stage
            )

            let whitelistRules = try database.listWhitelistRules(profileId: effectiveProfile.id)
            let existingMappings = effectiveProfile.reuseFixedMapping
                ? try database.listSymbolMappings(profileId: effectiveProfile.id)
                : []
            let vocabEngine = VocabularyEngine(database: database)
            _ = try? vocabEngine.loadDefaultVocabulary()

            var transformPlan = try languageCoordinator.buildTransformPlan(
                for: effectiveProfile,
                scanResult: scanResult,
                existingMappings: existingMappings,
                whitelistRules: whitelistRules,
                vocabularyEngine: vocabEngine
            )

            let plannedActiveCount = transformPlan.symbolMappings.filter { !$0.excluded }.count
            emit(
                stageId: "source.plan",
                status: .running,
                progress: 0.55,
                detail: "Planned \(plannedActiveCount) symbol mappings; syncing asset catalogs...",
                metrics: "\(plannedActiveCount) planned",
                logMessage: "Planned \(plannedActiveCount) active symbol mappings (\(whitelistRules.count) whitelist rules)",
                logLevel: .info
            )

            // 3b. Pre-compute & apply asset/resource renames BEFORE language transforms so adapters
            // (Flutter pubspec/Dart, UniApp manifest/JS/HTML/CSS, etc.) rewrite references consistently.
            var resourceMappings: [ResourceMappingEntry] = []
            var imageRenameMap: [String: String] = [:]

            let xcassetDirs = findDirectories(in: workingRootURL, withExtension: "xcassets")
            for xcassetsURL in xcassetDirs {
                let syncRes = try AssetCatalogSynchronizer.syncAssetCatalog(
                    at: xcassetsURL,
                    autoRenameWithSeed: options.renameFilesAndDirectories ? effectiveProfile.randomSeed : nil,
                    profileId: effectiveProfile.id
                )
                for (k, v) in syncRes.renamedSets {
                    imageRenameMap[k] = v
                }
                for (k, v) in syncRes.renamedFiles {
                    imageRenameMap[k] = v
                }
                resourceMappings.append(contentsOf: syncRes.resourceMappings)
            }

            if options.renameFilesAndDirectories {
                let whitelist = WhitelistEngine(rules: whitelistRules)
                let existingResourceLookup: [String: ResourceMappingEntry]
                if effectiveProfile.reuseFixedMapping {
                    let stored = try database.listResourceMappings(profileId: effectiveProfile.id)
                    existingResourceLookup = Dictionary(
                        stored.map { ($0.originalPath, $0) },
                        uniquingKeysWith: { first, _ in first }
                    )
                } else {
                    existingResourceLookup = [:]
                }

                var usedRelPaths = Set(scanResult.resources.map(\.relativePath))
                var pbxFileRenames: [String: String] = [:]
                var resPrng = SeededPRNG(seed: "\(effectiveProfile.randomSeed)::resource-renames")

                for res in scanResult.resources where res.kind == .image || res.kind == .sks {
                    let relPath = res.relativePath
                    if relPath.contains(".xcassets/")
                        || relPath.contains(".bundle/")
                        || relPath.contains(".xcodeproj/")
                        || relPath.contains(".xcworkspace/")
                        || relPath.contains(".xcframework/")
                        || StructureUtilities.isTestOrPreviewRelativePath(relPath)
                        || whitelist.isPathWhitelisted(relPath) {
                        continue
                    }
                    let srcFileURL = workingRootURL.appendingPathComponent(relPath, isDirectory: false)
                    guard fm.fileExists(atPath: srcFileURL.path) else { continue }

                    let fileName = srcFileURL.lastPathComponent
                    let stem = srcFileURL.deletingPathExtension().lastPathComponent
                    if stem.hasPrefix("AppIcon") || stem.hasPrefix("LaunchImage") { continue }

                    let newRelPath: String
                    if let existing = existingResourceLookup[relPath],
                       existing.obfuscatedPath != relPath,
                       !usedRelPaths.contains(existing.obfuscatedPath) {
                        newRelPath = existing.obfuscatedPath
                    } else {
                        let ext = srcFileURL.pathExtension
                        let scaleTag = stem.hasSuffix("@3x") ? "@3x" : (stem.hasSuffix("@2x") ? "@2x" : "")
                        let dirRel = (relPath as NSString).deletingLastPathComponent
                        var candidateRel = relPath
                        for _ in 0..<64 {
                            let token = String(format: "%06x", resPrng.nextInt(upperBound: 0xFFFFFF))
                            let newBase = "media_\(token)\(scaleTag)" + (ext.isEmpty ? "" : ".\(ext)")
                            let proposed = (dirRel.isEmpty || dirRel == ".") ? newBase : "\(dirRel)/\(newBase)"
                            if proposed != relPath && !usedRelPaths.contains(proposed) {
                                candidateRel = proposed
                                break
                            }
                        }
                        newRelPath = candidateRel
                    }

                    guard newRelPath != relPath else { continue }
                    let dstFileURL = workingRootURL.appendingPathComponent(newRelPath, isDirectory: false)
                    try fm.createDirectory(at: dstFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let beforeSHA = StructureUtilities.sha256Hex(ofFile: srcFileURL)
                    try fm.moveItem(at: srcFileURL, to: dstFileURL)
                    let afterSHA = StructureUtilities.sha256Hex(ofFile: dstFileURL)

                    usedRelPaths.remove(relPath)
                    usedRelPaths.insert(newRelPath)

                    let newFileName = dstFileURL.lastPathComponent
                    imageRenameMap[fileName] = newFileName
                    imageRenameMap[relPath] = newRelPath
                    pbxFileRenames[relPath] = newRelPath

                    resourceMappings.append(ResourceMappingEntry(
                        profileId: effectiveProfile.id,
                        resourceKind: res.kind,
                        originalPath: relPath,
                        obfuscatedPath: newRelPath,
                        originalSHA256: beforeSHA,
                        obfuscatedSHA256: afterSHA
                    ))
                }

                if !pbxFileRenames.isEmpty, (try? PbxprojSynchronizer.resolvePbxprojURL(workingRootURL)) != nil {
                    try PbxprojSynchronizer.renameFileReferences(in: workingRootURL, renames: pbxFileRenames)
                }
            }

            var transformPlanResourceMappings = resourceMappings
            for rm in resourceMappings where rm.originalPath != rm.obfuscatedPath {
                if let wwwRange = rm.originalPath.range(of: "/www/"),
                   let newWwwRange = rm.obfuscatedPath.range(of: "/www/") {
                    let subOrig = String(rm.originalPath[wwwRange.upperBound...])
                    let subNew = String(rm.obfuscatedPath[newWwwRange.upperBound...])
                    if !subOrig.isEmpty && subOrig != subNew {
                        transformPlanResourceMappings.append(ResourceMappingEntry(
                            profileId: rm.profileId,
                            resourceKind: rm.resourceKind,
                            originalPath: subOrig,
                            obfuscatedPath: subNew,
                            originalSHA256: rm.originalSHA256,
                            obfuscatedSHA256: rm.obfuscatedSHA256
                        ))
                    }
                }
            }
            transformPlan.resourceMappings = transformPlanResourceMappings
            resourcesProcessed = resourceMappings.count

            emit(
                stageId: "source.plan",
                status: .completed,
                progress: 1.0,
                detail: "Plan ready (\(plannedActiveCount) symbols, \(resourceMappings.count) resource renames)",
                metrics: "\(plannedActiveCount) symbols · \(resourceMappings.count) resources",
                logMessage: "Mapping plan finalized: \(plannedActiveCount) symbol renames, \(resourceMappings.count) resource renames",
                logLevel: .success
            )

            // 4. Language-layer source transforms
            activeStageId = "source.transform"
            emit(
                stageId: "source.transform",
                status: .running,
                progress: 0.15,
                detail: "Applying language AST & Codable rewrites...",
                logMessage: "Stage 3/5 [source.transform]: Applying language AST & Codable transformations",
                logLevel: .stage
            )

            let langResult = try await languageCoordinator.applyTransform(plan: transformPlan, in: workingRootURL)
            warnings.append(contentsOf: langResult.warnings)
            for warn in langResult.warnings {
                emit(
                    stageId: "source.transform",
                    status: .running,
                    progress: 0.85,
                    logMessage: warn,
                    logLevel: .warning
                )
            }

            var processedFileSet = Set(langResult.transformedFiles)
            filesProcessed = processedFileSet.count
            let appliedSymbolSource = langResult.symbolMappingsApplied.isEmpty
                ? transformPlan.symbolMappings
                : langResult.symbolMappingsApplied
            symbolsProcessed = appliedSymbolSource.filter { !$0.excluded }.count

            emit(
                stageId: "source.transform",
                status: .completed,
                progress: 1.0,
                detail: "Transformed \(langResult.transformedFiles.count) source files (\(symbolsProcessed) symbols)",
                metrics: "\(filesProcessed) files · \(symbolsProcessed) symbols",
                logMessage: "Language transform complete: \(langResult.transformedFiles.count) files modified, \(symbolsProcessed) symbols renamed",
                logLevel: .success
            )

            // 5. StructureAndRuntime transforms
            activeStageId = "source.structure"
            emit(
                stageId: "source.structure",
                status: .running,
                progress: 0.1,
                detail: "Applying structural, runtime & project asset protection...",
                logMessage: "Stage 4/5 [source.structure]: Running function splitting, control flow, anti-DCE, runtime & asset sync",
                logLevel: .stage
            )

            let pbxBuildInfo = try? PbxprojSynchronizer.extractBuildInfo(from: workingRootURL)
            let clangEnableObjCWeak = pbxBuildInfo?.clangEnableObjcWeak ?? true

            var generatedSourcesToRegister: [String] = []
            var generatedResourcesToRegister: [String] = []
            var generatedXCFrameworksToRegister: [String] = []

            if options.functionSplitting {
                let splitRes = try FunctionSplitter().splitFunctions(
                    in: workingRootURL,
                    seed: effectiveProfile.randomSeed,
                    clangEnableObjCWeak: clangEnableObjCWeak,
                    excludedRules: whitelistRules
                )
                processedFileSet.formUnion(splitRes.modifiedFiles)
                filesProcessed = processedFileSet.count
                warnings.append(contentsOf: splitRes.warnings)
                for warn in splitRes.warnings {
                    emit(stageId: "source.structure", status: .running, progress: 0.25, logMessage: warn, logLevel: .warning)
                }
            }

            if options.controlFlowObfuscation || options.shuffleMethodOrder {
                let cfgRes = try ControlFlowTransformer().transform(
                    in: workingRootURL,
                    seed: effectiveProfile.randomSeed,
                    excludedRules: whitelistRules,
                    shuffleMethodsOnly: !options.controlFlowObfuscation
                )
                processedFileSet.formUnion(cfgRes.modifiedFiles)
                filesProcessed = processedFileSet.count
                warnings.append(contentsOf: cfgRes.warnings)
                for warn in cfgRes.warnings {
                    emit(stageId: "source.structure", status: .running, progress: 0.4, logMessage: warn, logLevel: .warning)
                }
            }

            if options.perturbUIColors {
                let colorRes = try UIColorPerturber().perturbColors(
                    in: workingRootURL,
                    seed: effectiveProfile.randomSeed,
                    excludedRules: whitelistRules
                )
                processedFileSet.formUnion(colorRes.modifiedFiles)
                filesProcessed = processedFileSet.count
                if colorRes.perturbedColorCount > 0 {
                    emit(
                        stageId: "source.structure",
                        status: .running,
                        progress: 0.42,
                        logMessage: "Perturbed \(colorRes.perturbedColorCount) UI color literals across \(colorRes.modifiedFiles.count) files",
                        logLevel: .info
                    )
                }
            }

            if options.obfuscateLocalizationKeys {
                let l10nRes = try LocalizationStringsSynchronizer.obfuscateLocalizableStrings(
                    in: workingRootURL,
                    seed: effectiveProfile.randomSeed,
                    excludedRules: whitelistRules
                )
                processedFileSet.formUnion(l10nRes.modifiedFiles)
                filesProcessed = processedFileSet.count
                if !l10nRes.keyMappings.isEmpty {
                    emit(
                        stageId: "source.structure",
                        status: .running,
                        progress: 0.44,
                        logMessage: "Obfuscated \(l10nRes.keyMappings.count) localization keys across \(l10nRes.modifiedFiles.count) files",
                        logLevel: .info
                    )
                }
            }

            if options.encryptOfflineWebResources {
                let webEncRes = try OfflineResourceEncryptor.encryptWebAssets(
                    in: workingRootURL,
                    seed: effectiveProfile.randomSeed,
                    generateNativeStub: true
                )
                if !webEncRes.encryptedFiles.isEmpty {
                    processedFileSet.formUnion(webEncRes.encryptedFiles)
                    if let manifestRel = webEncRes.manifestRelativePath {
                        generatedResourcesToRegister.append(manifestRel)
                    }
                    if let helperRel = webEncRes.generatedHelperRelativePath {
                        generatedSourcesToRegister.append(helperRel)
                    }
                    emit(
                        stageId: "source.structure",
                        status: .running,
                        progress: 0.46,
                        logMessage: "Encrypted \(webEncRes.encryptedFiles.count) offline web resources with AES-256-GCM",
                        logLevel: .info
                    )
                }
            }

            emit(
                stageId: "source.structure",
                status: .running,
                progress: 0.45,
                detail: "Injecting anti-DCE & runtime protection...",
                logMessage: "Structural passes updated \(processedFileSet.count) files",
                logLevel: .info
            )

            if options.antiDCEInjection && options.antiDCEClassCount > 0 {
                let dceRes = try AntiDCEGenerator().generateAndInject(
                    in: workingRootURL,
                    classCount: options.antiDCEClassCount,
                    seed: effectiveProfile.randomSeed,
                    vocabularyPackName: options.vocabularyPackName,
                    clangEnableObjCWeak: clangEnableObjCWeak,
                    excludedRules: whitelistRules
                )
                generatedSourcesToRegister.append(contentsOf: dceRes.generatedFiles)
                processedFileSet.formUnion(dceRes.modifiedFiles)
                filesProcessed = processedFileSet.count
                artifactsProduced = generatedSourcesToRegister.count + generatedResourcesToRegister.count + generatedXCFrameworksToRegister.count + (snapshotId != nil ? 1 : 0)
                warnings.append(contentsOf: dceRes.warnings)
                for warn in dceRes.warnings {
                    emit(stageId: "source.structure", status: .running, progress: 0.55, logMessage: warn, logLevel: .warning)
                }
            }

            if options.encryptStrings || effectiveProfile.runtimeMode == .standaloneSDK {
                let runtimeRes = try RuntimeSynthesizer().synthesize(
                    in: workingRootURL,
                    mode: effectiveProfile.runtimeMode,
                    complianceTier: effectiveProfile.complianceTier,
                    seed: effectiveProfile.randomSeed,
                    encryptStrings: options.encryptStrings,
                    excludedStringRules: whitelistRules,
                    clangEnableObjCWeak: clangEnableObjCWeak
                )
                generatedSourcesToRegister.append(contentsOf: runtimeRes.generatedSourceFiles)
                generatedResourcesToRegister.append(contentsOf: runtimeRes.generatedResourceFiles)
                if let xcfw = runtimeRes.generatedXCFrameworkPath {
                    generatedXCFrameworksToRegister.append(xcfw)
                }
                processedFileSet.formUnion(runtimeRes.modifiedSourceFiles)
                filesProcessed = processedFileSet.count
                artifactsProduced = generatedSourcesToRegister.count + generatedResourcesToRegister.count + generatedXCFrameworksToRegister.count + (snapshotId != nil ? 1 : 0)
                warnings.append(contentsOf: runtimeRes.warnings)
                for warn in runtimeRes.warnings {
                    emit(stageId: "source.structure", status: .running, progress: 0.7, logMessage: warn, logLevel: .warning)
                }
            }

            if let llvmConfig = effectiveProfile.llvmPassConfig, llvmConfig.enabled {
                _ = try LLVMPassConfigInjector().inject(
                    config: llvmConfig,
                    into: workingRootURL,
                    seed: effectiveProfile.randomSeed
                )
                artifactsProduced += 1
            }

            emit(
                stageId: "source.structure",
                status: .running,
                progress: 0.75,
                detail: "Synchronizing Storyboards, XIBs, images & Xcode project...",
                logMessage: "Runtime synthesis complete (\(generatedSourcesToRegister.count) generated sources, \(generatedResourcesToRegister.count) resources)",
                logLevel: .info
            )

            // 6. Project & Asset Synchronization
            var classRenameMap: [String: String] = [:]
            var selectorRenameMap: [String: String] = [:]
            var propertyRenameMap: [String: String] = [:]
            for m in transformPlan.symbolMappings where !m.excluded {
                switch m.symbolKind {
                case .class, .protocol, .enum:
                    classRenameMap[m.originalName] = m.obfuscatedName
                case .method:
                    selectorRenameMap[m.originalName] = m.obfuscatedName
                case .property:
                    propertyRenameMap[m.originalName] = m.obfuscatedName
                default:
                    break
                }
            }

            // 6a. Source file renaming (.swift / .h / .m / .mm) + #import header & pbxproj sync
            if options.renameFilesAndDirectories && !classRenameMap.isEmpty {
                let renamedSources = try renameSourceFilesAndSyncImports(
                    in: workingRootURL,
                    classRenameMap: classRenameMap,
                    whitelistRules: whitelistRules,
                    syncWhitelistedImports: options.syncReferencesInWhitelistedFiles,
                    pbxBuildInfo: pbxBuildInfo,
                    profileId: effectiveProfile.id
                )
                resourceMappings.append(contentsOf: renamedSources.mappings)
                processedFileSet.formUnion(renamedSources.modifiedFiles)
                if !renamedSources.mappings.isEmpty {
                    emit(
                        stageId: "source.structure",
                        status: .running,
                        progress: 0.78,
                        logMessage: "Renamed \(renamedSources.mappings.count) source files and synchronized #import/pbxproj references",
                        logLevel: .info
                    )
                }
            }

            // 6b. Interface Builder (.xib / .storyboard)
            let ibFiles = StructureUtilities.enumerateRegularFiles(in: workingRootURL, extensions: ["xib", "storyboard"])
            for ibURL in ibFiles {
                let relPath = StructureUtilities.relativePath(of: ibURL, from: workingRootURL)
                let beforeSHA = StructureUtilities.sha256Hex(ofFile: ibURL)
                let ibRes = try InterfaceBuilderSynchronizer.synchronize(
                    at: ibURL,
                    classMappings: classRenameMap,
                    imageMappings: imageRenameMap,
                    outletPropertyMappings: propertyRenameMap,
                    actionSelectorMappings: selectorRenameMap,
                    regenerateIDsWithSeed: options.regenerateProjectUUIDs ? effectiveProfile.randomSeed : nil
                )
                if ibRes.updatedClasses > 0 || ibRes.updatedImages > 0 || ibRes.updatedIDs > 0 {
                    let afterSHA = StructureUtilities.sha256Hex(ofFile: ibURL)
                    let kind: ResourceKind = ibURL.pathExtension.lowercased() == "storyboard" ? .storyboard : .xib
                    resourceMappings.append(ResourceMappingEntry(
                        profileId: effectiveProfile.id,
                        resourceKind: kind,
                        originalPath: relPath,
                        obfuscatedPath: relPath,
                        originalSHA256: beforeSHA,
                        obfuscatedSHA256: afterSHA
                    ))
                    processedFileSet.insert(relPath)
                }
            }

            // 6c. SpriteKit (.sks)
            let sksFiles = StructureUtilities.enumerateRegularFiles(in: workingRootURL, extensions: ["sks"])
            for sksURL in sksFiles where !imageRenameMap.isEmpty {
                let relPath = StructureUtilities.relativePath(of: sksURL, from: workingRootURL)
                let beforeSHA = StructureUtilities.sha256Hex(ofFile: sksURL)
                let sksRes = try SpriteKitSynchronizer.synchronize(
                    at: sksURL,
                    textureRenames: imageRenameMap
                )
                if sksRes.updatedTextures > 0 || sksRes.updatedNodeNames > 0 {
                    let afterSHA = StructureUtilities.sha256Hex(ofFile: sksURL)
                    resourceMappings.append(ResourceMappingEntry(
                        profileId: effectiveProfile.id,
                        resourceKind: .sks,
                        originalPath: relPath,
                        obfuscatedPath: relPath,
                        originalSHA256: beforeSHA,
                        obfuscatedSHA256: afterSHA
                    ))
                    processedFileSet.insert(relPath)
                }
            }

            // 6d. Image mutation (.png, .jpg, .jpeg, .gif)
            if options.mutateImages {
                let imageFiles = enumerateImagesIncludingXCAssets(in: workingRootURL)
                let whitelist = WhitelistEngine(rules: whitelistRules)
                for imgURL in imageFiles {
                    let relPath = StructureUtilities.relativePath(of: imgURL, from: workingRootURL)
                    if whitelist.isPathWhitelisted(relPath) { continue }
                    let beforeSHA = StructureUtilities.sha256Hex(ofFile: imgURL)
                    do {
                        let changed = try ImageMutator.mutateFile(
                            at: imgURL,
                            mode: options.imageMutationMode,
                            seed: "\(effectiveProfile.randomSeed)::\(relPath)",
                            watermarkText: options.lsbWatermarkText,
                            pixelStdDev: options.pixelStdDev
                        )
                        if changed {
                            let afterSHA = StructureUtilities.sha256Hex(ofFile: imgURL)
                            resourceMappings.append(ResourceMappingEntry(
                                profileId: effectiveProfile.id,
                                resourceKind: .image,
                                originalPath: relPath,
                                obfuscatedPath: relPath,
                                originalSHA256: beforeSHA,
                                obfuscatedSHA256: afterSHA
                            ))
                            processedFileSet.insert(relPath)
                        }
                    } catch {
                        let warn = "Image mutation skipped for \(relPath): \(error.localizedDescription)"
                        warnings.append(warn)
                        emit(stageId: "source.structure", status: .running, progress: 0.9, logMessage: warn, logLevel: .warning)
                    }
                }
            }

            // 6d-2. Audio / Video media container hash perturbation (.wav, .caf, .mp4, .m4a, .mov, .mp3)
            if options.mutateMediaFiles {
                let mediaFiles = enumerateMediaFiles(in: workingRootURL)
                let whitelist = WhitelistEngine(rules: whitelistRules)
                for mediaURL in mediaFiles {
                    let relPath = StructureUtilities.relativePath(of: mediaURL, from: workingRootURL)
                    if whitelist.isPathWhitelisted(relPath) { continue }
                    let beforeSHA = StructureUtilities.sha256Hex(ofFile: mediaURL)
                    do {
                        let changed = try MediaMutator.mutateFile(
                            at: mediaURL,
                            seed: "\(effectiveProfile.randomSeed)::\(relPath)"
                        )
                        if changed {
                            let afterSHA = StructureUtilities.sha256Hex(ofFile: mediaURL)
                            resourceMappings.append(ResourceMappingEntry(
                                profileId: effectiveProfile.id,
                                resourceKind: .image,
                                originalPath: relPath,
                                obfuscatedPath: relPath,
                                originalSHA256: beforeSHA,
                                obfuscatedSHA256: afterSHA
                            ))
                            processedFileSet.insert(relPath)
                        }
                    } catch {
                        let warn = "Media mutation skipped for \(relPath): \(error.localizedDescription)"
                        warnings.append(warn)
                        emit(stageId: "source.structure", status: .running, progress: 0.92, logMessage: warn, logLevel: .warning)
                    }
                }
            }

            // 6e. Xcode pbxproj synchronization (sources, resources, xcframeworks, UUID regeneration)
            if (try? PbxprojSynchronizer.resolvePbxprojURL(workingRootURL)) != nil {
                if !generatedSourcesToRegister.isEmpty {
                    try PbxprojSynchronizer.addSourceFiles(
                        Array(Set(generatedSourcesToRegister)).sorted(),
                        to: workingRootURL,
                        seed: "\(effectiveProfile.randomSeed)::pbx-sources"
                    )
                }
                if !generatedResourcesToRegister.isEmpty {
                    try PbxprojSynchronizer.addResourceFiles(
                        Array(Set(generatedResourcesToRegister)).sorted(),
                        to: workingRootURL,
                        seed: "\(effectiveProfile.randomSeed)::pbx-resources"
                    )
                }
                for xcfw in Array(Set(generatedXCFrameworksToRegister)).sorted() {
                    try PbxprojSynchronizer.addFrameworkXCFramework(
                        xcfw,
                        to: workingRootURL,
                        seed: "\(effectiveProfile.randomSeed)::pbx-xcfw"
                    )
                }
                if let newProj = options.newProjectName?.trimmingCharacters(in: .whitespacesAndNewlines), !newProj.isEmpty {
                    try PbxprojSynchronizer.renameProjectAndTargets(
                        in: workingRootURL,
                        projectRename: newProj
                    )
                }
                if options.regenerateProjectUUIDs {
                    try PbxprojSynchronizer.regenerateUUIDs(in: workingRootURL, seed: effectiveProfile.randomSeed)
                }
            }

            let metadataFiles = try PbxprojSynchronizer.updateBundleMetadata(
                in: workingRootURL,
                bundleIdentifier: options.newBundleIdentifier,
                displayName: options.newDisplayName,
                marketingVersion: options.newMarketingVersion,
                buildVersion: options.newBuildVersion
            )
            processedFileSet.formUnion(metadataFiles)

            // Track generated artifacts in resourceMappings
            for src in generatedSourcesToRegister {
                let url = workingRootURL.appendingPathComponent(src)
                resourceMappings.append(ResourceMappingEntry(
                    profileId: effectiveProfile.id,
                    resourceKind: .sourceFile,
                    originalPath: src,
                    obfuscatedPath: src,
                    originalSHA256: nil,
                    obfuscatedSHA256: StructureUtilities.sha256Hex(ofFile: url)
                ))
            }
            for res in generatedResourcesToRegister {
                let url = workingRootURL.appendingPathComponent(res)
                resourceMappings.append(ResourceMappingEntry(
                    profileId: effectiveProfile.id,
                    resourceKind: .strings,
                    originalPath: res,
                    obfuscatedPath: res,
                    originalSHA256: nil,
                    obfuscatedSHA256: StructureUtilities.sha256Hex(ofFile: url)
                ))
            }

            filesProcessed = processedFileSet.count
            resourcesProcessed = resourceMappings.count
            artifactsProduced = max(
                artifactsProduced,
                generatedSourcesToRegister.count + generatedResourcesToRegister.count + generatedXCFrameworksToRegister.count + (snapshotId != nil ? 1 : 0)
            )

            emit(
                stageId: "source.structure",
                status: .completed,
                progress: 1.0,
                detail: "Structure & asset sync complete (\(filesProcessed) files, \(artifactsProduced) artifacts)",
                metrics: "\(filesProcessed) files · \(resourcesProcessed) resources · \(artifactsProduced) artifacts",
                logMessage: "Structure & asset sync complete: \(filesProcessed) files updated, \(artifactsProduced) generated artifacts",
                logLevel: .success
            )

            // 7. Persist symbol_mappings & resource_mappings into SQLite
            activeStageId = "source.verify"
            emit(
                stageId: "source.verify",
                status: .running,
                progress: 0.25,
                detail: "Persisting mappings & verifying obfuscation summary...",
                logMessage: "Stage 5/5 [source.verify]: Persisting symbol & resource mappings to ProfileStore",
                logLevel: .stage
            )

            let appliedMappings = langResult.symbolMappingsApplied.isEmpty
                ? transformPlan.symbolMappings
                : langResult.symbolMappingsApplied

            if !appliedMappings.isEmpty {
                try database.upsertSymbolMappings(appliedMappings)
            }
            if !resourceMappings.isEmpty {
                try database.upsertResourceMappings(resourceMappings)
            }

            let symbolsRenamedCount = appliedMappings.filter { !$0.excluded }.count
            symbolsProcessed = max(symbolsProcessed, symbolsRenamedCount)
            resourcesProcessed = max(resourcesProcessed, resourceMappings.count)

            emit(
                stageId: "source.verify",
                status: .completed,
                progress: 1.0,
                detail: "Persisted \(symbolsRenamedCount) symbol & \(resourceMappings.count) resource mappings",
                metrics: "\(symbolsRenamedCount) symbols · \(resourceMappings.count) resources · \(warnings.count) warnings",
                logMessage: "Source obfuscation completed: \(symbolsRenamedCount) symbols renamed, \(resourceMappings.count) resources updated",
                logLevel: .success
            )

            return SourceObfuscationSummary(
                profileId: effectiveProfile.id,
                snapshotId: snapshotId,
                outputPath: workingRootURL.path,
                symbolsRenamed: symbolsRenamedCount,
                resourcesUpdated: resourceMappings.count,
                appliedMappings: appliedMappings,
                appliedResources: resourceMappings,
                warnings: warnings
            )
        } catch {
            emit(
                stageId: activeStageId,
                status: .failed,
                progress: 0.0,
                detail: error.localizedDescription,
                logMessage: "Source obfuscation failed in \(activeStageId): \(error.localizedDescription)",
                logLevel: .error
            )
            throw error
        }
    }

    // MARK: - Private Helpers

    private func findDirectories(in root: URL, withExtension ext: String) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var dirs: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isDirectory == true else { continue }
            if url.pathExtension.lowercased() == ext.lowercased() {
                dirs.append(url)
                enumerator.skipDescendants()
            } else if StructureUtilities.ignoredDirectoryNames.contains(url.lastPathComponent)
                        || url.lastPathComponent.hasSuffix(".xcodeproj")
                        || url.lastPathComponent.hasSuffix(".xcframework") {
                enumerator.skipDescendants()
            }
        }
        return dirs.sorted { $0.path < $1.path }
    }

    private func enumerateImagesIncludingXCAssets(in root: URL) -> [URL] {
        let fm = FileManager.default
        let imgExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals?.isDirectory == true {
                let name = url.lastPathComponent
                if StructureUtilities.ignoredDirectoryNames.contains(name)
                    || name == "Preview"
                    || name.hasSuffix(".xcodeproj")
                    || name.hasSuffix(".xcworkspace")
                    || name.hasSuffix(".xcframework")
                    || name.hasSuffix(".framework")
                    || name.hasSuffix(".xcarchive")
                    || name.hasSuffix(".dSYM") {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard vals?.isRegularFile == true else { continue }
            if imgExts.contains(url.pathExtension.lowercased()) {
                results.append(url)
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private func enumerateMediaFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals?.isDirectory == true {
                let name = url.lastPathComponent
                if StructureUtilities.ignoredDirectoryNames.contains(name)
                    || name == "Preview"
                    || name.hasSuffix(".xcodeproj")
                    || name.hasSuffix(".xcworkspace")
                    || name.hasSuffix(".xcframework")
                    || name.hasSuffix(".framework")
                    || name.hasSuffix(".xcarchive")
                    || name.hasSuffix(".dSYM") {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard vals?.isRegularFile == true else { continue }
            if MediaMutator.supportedExtensions.contains(url.pathExtension.lowercased()) {
                results.append(url)
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private func renameSourceFilesAndSyncImports(
        in workingRootURL: URL,
        classRenameMap: [String: String],
        whitelistRules: [WhitelistRule],
        syncWhitelistedImports: Bool,
        pbxBuildInfo: PbxprojBuildInfo?,
        profileId: String
    ) throws -> (mappings: [ResourceMappingEntry], modifiedFiles: [String]) {
        let fm = FileManager.default
        let whitelist = WhitelistEngine(rules: whitelistRules)
        let sourceFiles = StructureUtilities.enumerateRegularFiles(
            in: workingRootURL,
            extensions: ["swift", "h", "m", "mm"]
        )

        var protectedFileNames: Set<String> = [
            "main.swift", "main.m", "main.mm", "Package.swift",
            "AppDelegate.swift", "AppDelegate.h", "AppDelegate.m",
            "SceneDelegate.swift", "SceneDelegate.h", "SceneDelegate.m"
        ]
        if let info = pbxBuildInfo {
            for bh in info.bridgingHeaders {
                protectedFileNames.insert((bh as NSString).lastPathComponent)
            }
            for pch in info.gccPrefixHeaders {
                protectedFileNames.insert((pch as NSString).lastPathComponent)
            }
        }

        var pbxFileRenames: [String: String] = [:]
        var headerNameRenames: [String: String] = [:]
        var mappings: [ResourceMappingEntry] = []
        var modifiedFiles: [String] = []

        for fileURL in sourceFiles {
            let relPath = StructureUtilities.relativePath(of: fileURL, from: workingRootURL)
            let fileName = fileURL.lastPathComponent
            if protectedFileNames.contains(fileName)
                || fileName.hasSuffix("-Bridging-Header.h")
                || fileName.hasSuffix("-Swift.h")
                || StructureUtilities.isSwiftPackageManifest(fileURL)
                || StructureUtilities.isTestOrPreviewRelativePath(relPath)
                || relPath.hasPrefix("ObfuscatedRuntime/")
                || whitelist.isPathWhitelisted(relPath) {
                continue
            }

            let ext = fileURL.pathExtension
            let stem = fileURL.deletingPathExtension().lastPathComponent
            let newStem: String?
            if let direct = classRenameMap[stem], direct != stem {
                newStem = direct
            } else if let plusIdx = stem.firstIndex(of: "+") {
                let base = String(stem[..<plusIdx])
                let suffix = String(stem[plusIdx...])
                if let mappedBase = classRenameMap[base], mappedBase != base {
                    newStem = mappedBase + suffix
                } else {
                    newStem = nil
                }
            } else {
                newStem = nil
            }

            guard let resolvedStem = newStem, !resolvedStem.isEmpty else { continue }
            let newFileName = "\(resolvedStem).\(ext)"
            let dstURL = fileURL.deletingLastPathComponent().appendingPathComponent(newFileName, isDirectory: false)
            guard dstURL.path != fileURL.path, !fm.fileExists(atPath: dstURL.path) else { continue }

            let beforeSHA = StructureUtilities.sha256Hex(ofFile: fileURL)
            try fm.moveItem(at: fileURL, to: dstURL)
            let afterSHA = StructureUtilities.sha256Hex(ofFile: dstURL)
            let newRelPath = StructureUtilities.relativePath(of: dstURL, from: workingRootURL)

            pbxFileRenames[relPath] = newRelPath
            if ext.lowercased() == "h" {
                headerNameRenames[fileName] = newFileName
                headerNameRenames[relPath] = newRelPath
            }
            modifiedFiles.append(newRelPath)
            mappings.append(ResourceMappingEntry(
                profileId: profileId,
                resourceKind: .sourceFile,
                originalPath: relPath,
                obfuscatedPath: newRelPath,
                originalSHA256: beforeSHA,
                obfuscatedSHA256: afterSHA
            ))
        }

        // Update #import / #include directives across all C/ObjC/PCH/bridging headers
        if !headerNameRenames.isEmpty {
            let importTargetFiles = StructureUtilities.enumerateRegularFiles(
                in: workingRootURL,
                extensions: ["h", "m", "mm", "c", "cpp", "pch"]
            )
            let sortedHeaderKeys = headerNameRenames.keys.sorted { $0.count > $1.count }
            for fileURL in importTargetFiles {
                let relPath = StructureUtilities.relativePath(of: fileURL, from: workingRootURL)
                if whitelist.isPathWhitelisted(relPath) && !syncWhitelistedImports {
                    continue
                }
                guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
                var updated = original
                for oldHeader in sortedHeaderKeys {
                    guard let newHeader = headerNameRenames[oldHeader], oldHeader != newHeader else { continue }
                    let patterns: [(String, String)] = [
                        ("#import \"\(oldHeader)\"", "#import \"\(newHeader)\""),
                        ("#include \"\(oldHeader)\"", "#include \"\(newHeader)\""),
                        ("/\(oldHeader)\"", "/\(newHeader)\""),
                        ("/\(oldHeader)>", "/\(newHeader)>")
                    ]
                    for (from, to) in patterns where updated.contains(from) {
                        updated = updated.replacingOccurrences(of: from, with: to)
                    }
                }
                if updated != original {
                    try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                    modifiedFiles.append(relPath)
                }
            }
        }

        if !pbxFileRenames.isEmpty, (try? PbxprojSynchronizer.resolvePbxprojURL(workingRootURL)) != nil {
            try PbxprojSynchronizer.renameFileReferences(in: workingRootURL, renames: pbxFileRenames)
        }

        return (mappings, Array(Set(modifiedFiles)).sorted())
    }
}
