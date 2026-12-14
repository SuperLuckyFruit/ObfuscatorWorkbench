import XCTest
@testable import WorkbenchModels

final class WorkbenchModelsTests: XCTestCase {
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return enc
    }()
    private let decoder = JSONDecoder()

    private func assertRoundTrip<T: Codable & Equatable>(_ value: T, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try encoder.encode(value)
        let decoded = try decoder.decode(T.self, from: data)
        XCTAssertEqual(decoded, value, file: file, line: line)
    }

    func testAllEnumsCodableAndRawValues() throws {
        XCTAssertEqual(ProjectKind.reactNative.rawValue, "rn")
        XCTAssertEqual(WorkspaceMode.inplaceWithSnapshot.rawValue, "inplace_with_snapshot")
        XCTAssertEqual(ComplianceTier.appstoreCompliant.rawValue, "appstore_compliant")
        XCTAssertEqual(RuntimeProtectionMode.polymorphicInline.rawValue, "polymorphic_inline")
        XCTAssertEqual(SymbolLanguage.cCpp.rawValue, "c_cpp")
        XCTAssertEqual(SymbolKind.localVar.rawValue, "local_var")
        XCTAssertEqual(SymbolRiskFlag.objcBridged.rawValue, "objc_bridged")
        XCTAssertEqual(SigningMode.adHoc.rawValue, "adhoc")
        XCTAssertEqual(SignatureStatus.adHocSigned.rawValue, "adhoc_signed")
        XCTAssertEqual(GateStatus.notApplicable.rawValue, "not_applicable")
        XCTAssertEqual(GateKind.assetCatalog.rawValue, "asset_catalog")

        for item in ProjectKind.allCases { try assertRoundTrip(item) }
        for item in ObfuscationChannel.allCases { try assertRoundTrip(item) }
        for item in WorkspaceMode.allCases { try assertRoundTrip(item) }
        for item in ComplianceTier.allCases { try assertRoundTrip(item) }
        for item in RuntimeProtectionMode.allCases { try assertRoundTrip(item) }
        for item in SymbolLanguage.allCases { try assertRoundTrip(item) }
        for item in SymbolKind.allCases { try assertRoundTrip(item) }
        for item in SymbolRiskFlag.allCases { try assertRoundTrip(item) }
        for item in ResourceKind.allCases { try assertRoundTrip(item) }
        for item in WhitelistScope.allCases { try assertRoundTrip(item) }
        for item in ImageMutationMode.allCases { try assertRoundTrip(item) }
        for item in NamingStrategy.allCases { try assertRoundTrip(item) }
        for item in SigningMode.allCases { try assertRoundTrip(item) }
        for item in SignatureStatus.allCases { try assertRoundTrip(item) }
        for item in GateStatus.allCases { try assertRoundTrip(item) }
        for item in GateKind.allCases { try assertRoundTrip(item) }
        for item in PrivacySeverity.allCases { try assertRoundTrip(item) }
        for item in PrivacyCategory.allCases { try assertRoundTrip(item) }
    }

    func testObfuscationOptionsDefaultsAndPartialDecoding() throws {
        let defaults = ObfuscationOptions()
        XCTAssertTrue(defaults.renameClasses)
        XCTAssertTrue(defaults.renameMethods)
        XCTAssertTrue(defaults.renameProperties)
        XCTAssertTrue(defaults.renameLocalVariables)
        XCTAssertFalse(defaults.renameFilesAndDirectories)
        XCTAssertTrue(defaults.regenerateProjectUUIDs)
        XCTAssertTrue(defaults.encryptStrings)
        XCTAssertFalse(defaults.functionSplitting)
        XCTAssertFalse(defaults.controlFlowObfuscation)
        XCTAssertTrue(defaults.antiDCEInjection)
        XCTAssertEqual(defaults.antiDCEClassCount, 2)
        XCTAssertTrue(defaults.stripComments)
        XCTAssertFalse(defaults.stripDWARF)
        XCTAssertTrue(defaults.mutateImages)
        XCTAssertEqual(defaults.imageMutationMode, .containerMetadata)
        XCTAssertNil(defaults.lsbWatermarkText)
        XCTAssertEqual(defaults.pixelStdDev, 2.0)
        XCTAssertTrue(defaults.obfuscateJS)
        XCTAssertTrue(defaults.compressHTMLCSSJS)
        XCTAssertTrue(defaults.syncCodableCodingKeys)
        XCTAssertEqual(defaults.namingStrategy, .naturalVocabulary)
        XCTAssertEqual(defaults.vocabularyPackName, "builtin_default")
        XCTAssertEqual(defaults.customPrefix, "")

        try assertRoundTrip(defaults)

        let partialJSON = Data(#"{"renameClasses":false,"antiDCEClassCount":5}"#.utf8)
        let partialDecoded = try decoder.decode(ObfuscationOptions.self, from: partialJSON)
        XCTAssertFalse(partialDecoded.renameClasses)
        XCTAssertEqual(partialDecoded.antiDCEClassCount, 5)
        XCTAssertTrue(partialDecoded.syncCodableCodingKeys)
        XCTAssertEqual(partialDecoded.vocabularyPackName, "builtin_default")
    }

    func testAllDomainStructsCodableRoundTrip() throws {
        let workspace = ProjectWorkspace(
            id: "proj-1",
            name: "OrchardProbe",
            rootPath: "/tmp/OrchardProbe",
            projectKind: .iosNative,
            createdAt: 1700000000,
            updatedAt: 1700000100
        )
        try assertRoundTrip(workspace)

        let llvmConfig = LLVMPassConfig(
            dylibPath: "/opt/passes/libObfPass.dylib",
            otherCFlags: ["-fpass-plugin=/opt/passes/libObfPass.dylib"],
            otherCPlusPlusFlags: ["-fpass-plugin=/opt/passes/libObfPass.dylib"],
            otherSwiftFlags: ["-Xllvm", "-obf-str"],
            mllvmFlags: ["-mllvm", "-fla"],
            enabled: true
        )
        try assertRoundTrip(llvmConfig)

        let profile = ObfuscationProfile(
            id: "prof-1",
            projectId: workspace.id,
            name: "VariantA",
            channel: .source,
            workspaceMode: .clone,
            complianceTier: .appstoreCompliant,
            runtimeMode: .polymorphicInline,
            randomSeed: "seed-orchard-a",
            reuseFixedMapping: true,
            llvmPassConfig: llvmConfig,
            options: ObfuscationOptions(functionSplitting: true, lsbWatermarkText: "wm-a"),
            createdAt: 1700000200
        )
        try assertRoundTrip(profile)

        let candidate = SymbolCandidate(
            id: "sym-1",
            language: .swift,
            kind: .class,
            originalName: "OrchardLedger",
            proposedName: "MeadowRegistry",
            riskFlags: [.objcBridged, .codableProperty],
            excluded: false,
            sourceFile: "OrchardLedger.swift",
            sourceLine: 12,
            referencedInFiles: ["main.m", "OrchardLedger.swift"]
        )
        try assertRoundTrip(candidate)

        let scannedResource = ScannedResource(
            relativePath: "Assets.xcassets/pebble.imageset/pebble.png",
            kind: .image,
            sha256: "abc123",
            sizeBytes: 2048,
            referencedBy: ["Main.storyboard"]
        )
        try assertRoundTrip(scannedResource)

        let symMap = SymbolMappingEntry(
            id: 42,
            profileId: profile.id,
            language: .objc,
            symbolKind: .method,
            originalName: "countOrchardPebbles:",
            obfuscatedName: "countBasketPebbles:",
            riskFlags: [.kvcOrReflection],
            excluded: false,
            sourceFile: "OrchardCatalog.m",
            sourceLine: 25
        )
        try assertRoundTrip(symMap)

        let resMap = ResourceMappingEntry(
            id: 7,
            profileId: profile.id,
            resourceKind: .image,
            originalPath: "pebble.png",
            obfuscatedPath: "cobble.png",
            originalSHA256: "111",
            obfuscatedSHA256: "222"
        )
        try assertRoundTrip(resMap)

        let whitelist = WhitelistRule(
            id: 3,
            profileId: profile.id,
            scope: .class,
            pattern: "Orchard*",
            isWildcard: true,
            note: "Preserve Orchard classes"
        )
        try assertRoundTrip(whitelist)

        let plan = SourceTransformPlan(
            profile: profile,
            symbolMappings: [symMap],
            resourceMappings: [resMap],
            excludedPatterns: [whitelist],
            options: profile.options,
            obfuscationSeed: profile.randomSeed
        )
        try assertRoundTrip(plan)

        let transformResult = SourceTransformResult(
            transformedFiles: ["OrchardLedger.swift"],
            symbolMappingsApplied: [symMap],
            codableTypesPatched: ["OrchardCrate"],
            bridgedSymbolsSynced: ["OrchardLedger"],
            warnings: ["Skipped +load method"]
        )
        try assertRoundTrip(transformResult)

        let snapshot = SnapshotRecord(
            id: "snap-1",
            projectId: workspace.id,
            profileId: profile.id,
            backupPath: "/tmp/backups/snap-1",
            manifestSHA256: "deadbeef",
            createdAt: 1700000300
        )
        try assertRoundTrip(snapshot)

        let scanResult = ScanResult(
            inputPath: "/tmp/OrchardProbe",
            projectKind: .iosNative,
            channel: .source,
            symbols: [candidate],
            resources: [scannedResource],
            highRiskWarnings: ["Found @objc bridge"],
            detectedThirdPartySDKs: ["AFNetworking"]
        )
        try assertRoundTrip(scanResult)

        let fileDiff = FileDiffEntry(
            relativePath: "pebble.png",
            baselineSHA256: "aaa",
            targetSHA256: "bbb",
            changed: true,
            status: "modified"
        )
        try assertRoundTrip(fileDiff)

        let diffMetrics = DiffMetrics(
            fileDiffScore: 0.66,
            symbolDiffScore: 0.85,
            cfgDiffScore: 0.40,
            imageDiffScore: 0.50,
            overallDiffScore: 63.75,
            totalBaselineFiles: 6,
            changedFilesCount: 4,
            fileEntries: [fileDiff],
            matchedSymbolsCount: 10,
            changedSymbolsCount: 8
        )
        try assertRoundTrip(diffMetrics)

        let risk = ResidualRiskItem(
            kind: "symbol",
            identifier: "OrchardHelper",
            location: "OrchardHelper.swift:10",
            reason: "Prefix Orchard remains"
        )
        try assertRoundTrip(risk)

        let gateCheck = GateCheckResult(
            gate: .assetCatalog,
            status: .passed,
            summary: "12 assets verified",
            failingArtifacts: [],
            details: ["Assets.car count matched"]
        )
        try assertRoundTrip(gateCheck)

        let integrity = IntegrityGateResult(
            overallPassed: true,
            signatureStatus: .unsigned,
            gates: [gateCheck]
        )
        try assertRoundTrip(integrity)

        let privacyFinding = PrivacyFinding(
            category: .privateAPI,
            severity: .critical,
            identifier: "ptrace",
            filePath: "Guard.c",
            message: "Direct ptrace symbol detected"
        )
        try assertRoundTrip(privacyFinding)

        let privacyAudit = PrivacyAuditResult(
            warningCount: 0,
            criticalCount: 1,
            findings: [privacyFinding],
            detectedThirdPartySDKs: ["Alamofire"],
            checkedUsageDescriptions: ["NSCameraUsageDescription"],
            checkedRequiredReasonAPIs: ["NSPrivacyAccessedAPICategoryUserDefaults"]
        )
        try assertRoundTrip(privacyAudit)

        let report = AuditReport(
            id: "rep-1",
            profileId: profile.id,
            baselinePath: "/tmp/OrchardProbe.ipa",
            targetPath: "/tmp/OrchardVariant.ipa",
            diffMetrics: diffMetrics,
            residualRisks: [risk],
            integrityResult: integrity,
            privacyResult: privacyAudit,
            createdAt: 1700000400
        )
        try assertRoundTrip(report)

        let buildOpts = BuildExportOptions(
            projectPath: "/tmp/ProbeSource/ProbeSource.xcodeproj",
            scheme: "ProbeSource",
            configuration: "Release",
            outputDirectory: "/tmp/out",
            signingMode: .adHoc,
            exportOptionsPlistPath: nil,
            xcconfigPath: "/tmp/ObfuscatorPass.xcconfig",
            architecture: "arm64"
        )
        try assertRoundTrip(buildOpts)

        let buildRes = BuildExportResult(
            succeeded: true,
            ipaPath: "/tmp/out/ProbeSource.ipa",
            dsymPath: "/tmp/out/ProbeSource.app.dSYM",
            archivePath: "/tmp/out/ProbeSource.xcarchive",
            appBundlePath: "/tmp/out/ProbeSource.app",
            signingStatus: .adHocSigned,
            warnings: [],
            errors: []
        )
        try assertRoundTrip(buildRes)

        let frame = StackFrameResult(
            rawLine: "0   OrchardProbe   0x0000000100004000 -[MeadowRegistry countBasketPebbles:] + 44",
            frameIndex: 0,
            binaryName: "OrchardProbe",
            address: "0x0000000100004000",
            obfuscatedSymbol: "-[MeadowRegistry countBasketPebbles:]",
            restoredSymbol: "-[OrchardCatalog countOrchardPebbles:]",
            originalFile: "OrchardCatalog.m",
            originalLine: 18
        )
        try assertRoundTrip(frame)

        let symbolication = SymbolicationResult(
            crashFilePath: "/tmp/crash.ips",
            profileId: profile.id,
            binaryUUID: "1234-5678",
            frames: [frame],
            restoredText: "-[OrchardCatalog countOrchardPebbles:]"
        )
        try assertRoundTrip(symbolication)
    }

    func testSendableConformanceAcrossConcurrencyBoundaries() async {
        let profile = ObfuscationProfile(id: "p1", projectId: "proj1", name: "Test")
        let gate = GateCheckResult(gate: .packageAndSignature, status: .passed, summary: "OK")
        let err = WorkbenchError.equalLengthViolation(original: "Foo", mapped: "Barr")

        let transferred = await Task.detached { @Sendable () -> (String, GateStatus, String) in
            return (profile.name, gate.status, err.localizedDescription)
        }.value

        XCTAssertEqual(transferred.0, "Test")
        XCTAssertEqual(transferred.1, .passed)
        XCTAssertTrue(transferred.2.contains("Foo"))
    }

    func testWorkbenchErrorDescriptions() {
        let cases: [WorkbenchError] = [
            .invalidArguments("missing --out"),
            .fileNotFound("/no/such/file"),
            .sqliteFailure("constraint failed"),
            .snapshotIntegrityMismatch("sha mismatch"),
            .equalLengthViolation(original: "OrchardCatalog", mapped: "Short"),
            .encryptedBinaryUnsupported("cryptid=1"),
            .machOParseFailure("invalid magic"),
            .compilerInvocationFailed(tool: "swiftc", exitCode: 1, stderr: "syntax error"),
            .integrityGateFailed([GateCheckResult(gate: .interfaceBuilder, status: .failed, summary: "dangling outlet")]),
            .xcodebuildFailed(exitCode: 65, logTail: "compile error"),
            .unsupportedFormat(".rar")
        ]

        for err in cases {
            let desc = err.errorDescription ?? ""
            XCTAssertFalse(desc.isEmpty, "Empty description for \(err)")
        }
        XCTAssertTrue(WorkbenchError.equalLengthViolation(original: "OrchardCatalog", mapped: "Short").localizedDescription.contains("14"))
        XCTAssertTrue(WorkbenchError.integrityGateFailed([GateCheckResult(gate: .interfaceBuilder, status: .failed, summary: "dangling outlet")]).localizedDescription.contains("dangling outlet"))
    }

    func testResourceLocatorAndOfflineResourceFiles() throws {
        let root = try ResourceLocator.resourcesRootURL()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))

        for vocabFile in ["prefixes.txt", "verbs.txt", "nouns.txt", "domains.txt"] {
            let url = try ResourceLocator.defaultVocabularyURL(named: vocabFile)
            let content = try String(contentsOf: url, encoding: .utf8)
            let tokens = content
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            XCTAssertGreaterThanOrEqual(tokens.count, 40, "\(vocabFile) should have >= 40 tokens")
        }

        let objcClasses = try String(contentsOf: ResourceLocator.systemSymbolListURL(named: "apple_objc_classes.txt"), encoding: .utf8)
        XCTAssertTrue(objcClasses.contains("UIApplication"))
        XCTAssertTrue(objcClasses.contains("NSObject"))
        XCTAssertTrue(objcClasses.contains("NSString"))
        XCTAssertTrue(objcClasses.contains("NSArray"))
        XCTAssertTrue(objcClasses.contains("NSDictionary"))

        let objcSelectors = try String(contentsOf: ResourceLocator.systemSymbolListURL(named: "apple_objc_selectors.txt"), encoding: .utf8)
        let selectorSet = Set(objcSelectors.split(whereSeparator: \.isNewline).map(String.init))
        XCTAssertTrue(selectorSet.contains("setObject:forKey:"))
        XCTAssertTrue(selectorSet.contains("attributes"))
        XCTAssertTrue(selectorSet.contains("viewDidLoad"))
        XCTAssertTrue(selectorSet.contains("init"))
        XCTAssertTrue(selectorSet.contains("dealloc"))
        XCTAssertTrue(selectorSet.contains("autorelease"))
        XCTAssertTrue(selectorSet.contains("applicationProtectedDataDidBecomeAvailable:"))

        let swiftSymbols = try String(contentsOf: ResourceLocator.systemSymbolListURL(named: "apple_swift_symbols.txt"), encoding: .utf8)
        XCTAssertTrue(swiftSymbols.contains("Codable"))
        XCTAssertTrue(swiftSymbols.contains("CodingKey"))
        XCTAssertTrue(swiftSymbols.contains("CodingKeys"))
        XCTAssertTrue(swiftSymbols.contains("Sendable"))

        let privateAPIData = try Data(contentsOf: ResourceLocator.systemSymbolListURL(named: "private_apis.json"))
        let privateAPIJSON = try JSONSerialization.jsonObject(with: privateAPIData) as? [String: Any]
        let privateSymbols = (privateAPIJSON?["symbols"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        XCTAssertTrue(privateSymbols.contains("ptrace"))
        XCTAssertTrue(privateSymbols.contains("LSApplicationWorkspace"))
        XCTAssertTrue(privateSymbols.contains("UIKeyboardImpl"))
        XCTAssertTrue(privateSymbols.contains("statusBarWindow"))

        let privacyData = try Data(contentsOf: ResourceLocator.systemSymbolListURL(named: "privacy_required_reasons.json"))
        let privacyJSON = try JSONSerialization.jsonObject(with: privacyData) as? [String: Any]
        let categories = (privacyJSON?["categories"] as? [[String: Any]])?.compactMap { $0["category"] as? String } ?? []
        XCTAssertTrue(categories.contains("NSPrivacyAccessedAPICategoryFileTimestamp"))
        XCTAssertTrue(categories.contains("NSPrivacyAccessedAPICategorySystemBootTime"))
        XCTAssertTrue(categories.contains("NSPrivacyAccessedAPICategoryDiskSpace"))
        XCTAssertTrue(categories.contains("NSPrivacyAccessedAPICategoryUserDefaults"))

        let sdkPrefixes = try String(contentsOf: ResourceLocator.systemSymbolListURL(named: "third_party_sdk_prefixes.txt"), encoding: .utf8)
        XCTAssertTrue(sdkPrefixes.contains("AFNetworking"))
        XCTAssertTrue(sdkPrefixes.contains("SDWebImage"))
        XCTAssertTrue(sdkPrefixes.contains("Alamofire"))

        let templateURL = try ResourceLocator.reportTemplateURL()
        let templateHTML = try String(contentsOf: templateURL, encoding: .utf8)
        XCTAssertTrue(templateHTML.contains("{{REPORT_ID}}"))
        XCTAssertTrue(templateHTML.contains("{{DIFF_SCORE}}"))
        XCTAssertTrue(templateHTML.contains("{{DIFF_CHART_SVG}}"))
        XCTAssertTrue(templateHTML.contains("{{GATES_ROWS}}"))

        let dbURL = ResourceLocator.defaultDatabaseURL()
        XCTAssertTrue(dbURL.path.hasSuffix("ObfuscatorWorkbench/workbench.sqlite3"))
    }

    func testVisualAssetsAndAppIconResolution() throws {
        let expectedRelativePaths = [
            "Brand/app_logo.png",
            "EmptyStates/empty_audit_report.png",
            "EmptyStates/empty_project_workspace.png",
            "EmptyStates/empty_snapshots_whitelist.png",
            "EmptyStates/empty_symbol_scan.png",
            "Heroes/hero_pipeline_overview.png",
            "Heroes/hero_workbench_onboarding.png",
            "PipelineStages/stage_build_archive.png",
            "PipelineStages/stage_build_export.png",
            "PipelineStages/stage_build_prepare.png",
            "PipelineStages/stage_build_verify.png",
            "PipelineStages/stage_ipa_codesign.png",
            "PipelineStages/stage_ipa_macho.png",
            "PipelineStages/stage_ipa_mapping.png",
            "PipelineStages/stage_ipa_resources.png",
            "PipelineStages/stage_ipa_unpack.png",
            "PipelineStages/stage_source_plan.png",
            "PipelineStages/stage_source_scan.png",
            "PipelineStages/stage_source_structure.png",
            "PipelineStages/stage_source_transform.png",
            "PipelineStages/stage_source_verify.png"
        ]
        XCTAssertEqual(expectedRelativePaths.count, 21)

        let fm = FileManager.default
        for relativePath in expectedRelativePaths {
            let resolved = try ResourceLocator.visualAssetURL(named: relativePath)
            let optionalResolved = ResourceLocator.optionalVisualAssetURL(named: relativePath)
            XCTAssertEqual(optionalResolved, resolved)
            XCTAssertTrue(fm.fileExists(atPath: resolved.path), "Missing visual asset at \(resolved.path)")
            let attrs = try fm.attributesOfItem(atPath: resolved.path)
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            XCTAssertGreaterThan(size, 0, "Empty visual asset at \(relativePath)")
        }

        XCTAssertThrowsError(try ResourceLocator.visualAssetURL(named: "Brand/does_not_exist.png"))
        XCTAssertNil(ResourceLocator.optionalVisualAssetURL(named: "Brand/does_not_exist.png"))

        for kind in ExecutionPipelineKind.allCases {
            let initial = ExecutionPipelineState.initial(for: kind)
            for stage in initial.stages {
                let stageAssetURL = try ResourceLocator.visualAssetURL(named: "PipelineStages/\(stage.visualAssetName).png")
                XCTAssertTrue(fm.fileExists(atPath: stageAssetURL.path))
            }
        }

        let appIconURL = try ResourceLocator.appIconURL()
        XCTAssertEqual(appIconURL.pathExtension.lowercased(), "icns")
        XCTAssertTrue(fm.fileExists(atPath: appIconURL.path))
        let iconAttrs = try fm.attributesOfItem(atPath: appIconURL.path)
        XCTAssertGreaterThan((iconAttrs[.size] as? NSNumber)?.intValue ?? 0, 0)
    }

    func testDefaultDatabaseURLHonorsEnvironmentOverrideAndFallback() {
        let key = "OBF_WORKBENCH_DB"
        let previousValue = ProcessInfo.processInfo.environment[key]
        defer {
            if let previousValue {
                setenv(key, previousValue, 1)
            } else {
                unsetenv(key)
            }
        }

        let customPath = "/tmp/obf-test-custom-db/custom.sqlite3"
        setenv(key, customPath, 1)
        XCTAssertEqual(ResourceLocator.defaultDatabaseURL().path, customPath)

        setenv(key, "   \n  ", 1)
        XCTAssertTrue(ResourceLocator.defaultDatabaseURL().path.hasSuffix("ObfuscatorWorkbench/workbench.sqlite3"))

        unsetenv(key)
        let fallbackURL = ResourceLocator.defaultDatabaseURL()
        XCTAssertTrue(fallbackURL.path.hasSuffix("ObfuscatorWorkbench/workbench.sqlite3"))
    }

    func testExecutionPipelineStateInitialAndApplyTransitions() throws {
        let sourceState = ExecutionPipelineState.initial(for: .sourceObfuscation)
        let ipaState = ExecutionPipelineState.initial(for: .ipaObfuscation)
        let buildState = ExecutionPipelineState.initial(for: .xcodeBuildExport)
        let uploadState = ExecutionPipelineState.initial(for: .appStoreUpload)

        XCTAssertEqual(sourceState.stages.count, 5)
        XCTAssertEqual(ipaState.stages.count, 5)
        XCTAssertEqual(buildState.stages.count, 4)
        XCTAssertEqual(uploadState.stages.count, 4)

        for state in [sourceState, ipaState, buildState, uploadState] {
            XCTAssertEqual(state.telemetry.overallProgress, 0.0, accuracy: 1e-9)
            XCTAssertFalse(state.telemetry.isRunning)
            XCTAssertNil(state.telemetry.succeeded)
            XCTAssertNil(state.telemetry.activeStageId)
            XCTAssertTrue(state.stages.allSatisfy { $0.status == .pending && $0.progress == 0.0 })
            try assertRoundTrip(state)
        }

        // 1. Monotonic telemetry counters + .completed/.skipped 1.0 contribution + completion transition
        var state = ExecutionPipelineState.initial(for: .xcodeBuildExport)

        // Mismatched pipeline event is ignored
        state.apply(
            ExecutionProgressEvent(
                pipeline: .sourceObfuscation,
                stageId: "source.scan",
                status: .running,
                stageProgress: 0.5,
                filesProcessed: 999,
                logMessage: "wrong pipeline",
                logLevel: .error,
                timestamp: 100
            )
        )
        XCTAssertEqual(state.telemetry.filesProcessed, 0)
        XCTAssertEqual(state.telemetry.errorCount, 0)
        XCTAssertFalse(state.telemetry.isRunning)

        state.apply(
            ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: "build.prepare",
                status: .running,
                stageProgress: 0.5,
                detailText: "Preparing build",
                filesProcessed: 12,
                symbolsProcessed: 40,
                resourcesProcessed: 8,
                artifactsProduced: 1,
                logMessage: "Minor warning",
                logLevel: .warning,
                timestamp: 101
            )
        )
        XCTAssertTrue(state.telemetry.isRunning)
        XCTAssertNil(state.telemetry.succeeded)
        XCTAssertEqual(state.telemetry.activeStageId, "build.prepare")
        XCTAssertEqual(state.telemetry.overallProgress, 0.5 / 4.0, accuracy: 1e-9)
        XCTAssertEqual(state.telemetry.warningCount, 1)

        // Smaller telemetry counts must not regress monotonic max counters
        state.apply(
            ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: "build.prepare",
                status: .completed,
                stageProgress: 1.0,
                filesProcessed: 5,
                symbolsProcessed: 10,
                resourcesProcessed: 2,
                artifactsProduced: 0,
                timestamp: 102
            )
        )
        XCTAssertEqual(state.telemetry.filesProcessed, 12)
        XCTAssertEqual(state.telemetry.symbolsProcessed, 40)
        XCTAssertEqual(state.telemetry.resourcesProcessed, 8)
        XCTAssertEqual(state.telemetry.artifactsProduced, 1)
        XCTAssertEqual(state.telemetry.overallProgress, 1.0 / 4.0, accuracy: 1e-9)

        // Skipped stage also contributes 1.0 (even if stageProgress was 0.0)
        state.apply(
            ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: "build.archive",
                status: .skipped,
                stageProgress: 0.0,
                timestamp: 103
            )
        )
        XCTAssertEqual(state.stages[1].progress, 1.0, accuracy: 1e-9)
        XCTAssertEqual(state.telemetry.overallProgress, 2.0 / 4.0, accuracy: 1e-9)
        XCTAssertTrue(state.telemetry.isRunning)

        // Complete remaining stages
        state.apply(
            ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: "build.export",
                status: .completed,
                stageProgress: 1.0,
                artifactsProduced: 3,
                timestamp: 104
            )
        )
        state.apply(
            ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: "build.verify",
                status: .completed,
                stageProgress: 1.0,
                timestamp: 105
            )
        )
        XCTAssertEqual(state.telemetry.overallProgress, 1.0, accuracy: 1e-9)
        XCTAssertFalse(state.telemetry.isRunning)
        XCTAssertEqual(state.telemetry.succeeded, true)
        XCTAssertNil(state.telemetry.activeStageId)
        XCTAssertEqual(state.telemetry.artifactsProduced, 3)

        // 2. Failure path: warning/error counts increment and failed stage transitions isRunning = false, succeeded = false
        var failingState = ExecutionPipelineState.initial(for: .sourceObfuscation)
        failingState.apply(
            ExecutionProgressEvent(
                pipeline: .sourceObfuscation,
                stageId: "source.scan",
                status: .completed,
                stageProgress: 1.0,
                logMessage: "warn 1",
                logLevel: .warning,
                timestamp: 200
            )
        )
        failingState.apply(
            ExecutionProgressEvent(
                pipeline: .sourceObfuscation,
                stageId: "source.plan",
                status: .running,
                stageProgress: 0.4,
                logMessage: "warn 2",
                logLevel: .warning,
                timestamp: 201
            )
        )
        failingState.apply(
            ExecutionProgressEvent(
                pipeline: .sourceObfuscation,
                stageId: "source.plan",
                status: .failed,
                stageProgress: 0.4,
                detailText: "Planning failed",
                logMessage: "fatal error",
                logLevel: .error,
                timestamp: 202
            )
        )
        XCTAssertEqual(failingState.telemetry.warningCount, 2)
        XCTAssertEqual(failingState.telemetry.errorCount, 1)
        XCTAssertFalse(failingState.telemetry.isRunning)
        XCTAssertEqual(failingState.telemetry.succeeded, false)
        XCTAssertEqual(failingState.telemetry.activeStageId, "source.plan")
        XCTAssertEqual(failingState.telemetry.statusHeadline, "Planning failed")
    }
}
