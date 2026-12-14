import AppKit
import BuildExporter
import Foundation
import SwiftUI
import WorkbenchModels

@MainActor
enum UISnapshotHarness {
    static func runIfRequested() -> Bool {
        guard let rawDir = ProcessInfo.processInfo.environment["OBF_UI_SNAPSHOT_DIR"],
              !rawDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        let outDir = URL(fileURLWithPath: rawDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let appearances: [(String, AppAppearanceMode)] = [
            ("dark", .dark),
            ("light", .light)
        ]

        for (prefix, mode) in appearances {
            if let theme = ProcessInfo.processInfo.environment["OBF_UI_SNAPSHOT_THEME"], theme != prefix { continue }
            NSApp.appearance = mode.nsAppearance
            captureSuite(prefix: prefix, mode: mode, outDir: outDir)
        }

        print("UISnapshotHarness finished exporting screenshots to \(outDir.path)")
        fflush(stdout)
        exit(0)
    }

    private static func captureSuite(prefix: String, mode: AppAppearanceMode, outDir: URL) {
        let env = ProcessInfo.processInfo.environment
        let size: CGSize
        switch env["OBF_UI_SNAPSHOT_WIDTH"] {
        case "1080": size = CGSize(width: 1080, height: 680)
        case "1280": size = CGSize(width: 1280, height: 800)
        default: size = CGSize(width: 1440, height: 920)
        }
        // Keep screenshot language overrides out of the user's saved preferences.
        let language = env["OBF_WORKBENCH_LANG"].flatMap(AppLanguage.parse) ?? .simplifiedChinese
        let vm = WorkbenchViewModel(languageOverride: language.rawValue)
        vm.projects = []
        vm.selectedProjectId = nil
        vm.profiles = []
        vm.selectedProfileId = nil
        vm.editingProfile = nil
        vm.selectedSection = .projectsAndProfiles

        let window = NSWindow(
            contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.appearance = mode.nsAppearance

        let rootView = MainContentView(viewModel: vm, appearanceMode: .constant(mode))
            .environment(\.locale, Locale(identifier: vm.appLanguage.localeIdentifier))
            .preferredColorScheme(mode.colorScheme)
            .frame(width: size.width, height: size.height)

        let host = NSHostingView(rootView: rootView)
        host.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        host.appearance = mode.nsAppearance
        window.contentView = host
        window.orderBack(nil)

        // 00: Onboarding Empty State
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_00_onboarding.png"))

        // 00b/00c: Standalone Empty-Workspace Entry into Review & Execute
        vm.selectedSection = .symbolAndResourceReview
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_00b_standalone_review.png"), label: "\(prefix)_00b_standalone_review")

        vm.selectedSection = .executeAndBuild
        vm.selectedExecutionPipeline = .sourceObfuscation
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_00c_standalone_execute.png"), label: "\(prefix)_00c_standalone_execute")

        vm.selectedSection = .projectsAndProfiles
        vm.errorMessage = vm.tr("desk.ipaMissing")
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_00d_missing.png"))
        vm.clearAlerts()

        // A new selection should be useful before the first scan.
        populateDemoData(into: vm)

        // 01: Projects & Profiles
        vm.selectedSection = .projectsAndProfiles
        let preview = vm.scanResult
        vm.scanResult = nil
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_01_projects_profiles.png"))
        vm.buildScheme = "OrchardVault"
        vm.alsoExportIPA = true
        vm.checkAfterProcessing = true
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_01c_export.png"))
        vm.alsoExportIPA = false
        vm.checkAfterProcessing = false
        vm.buildScheme = ""
        vm.scanResult = preview

        vm.openProfileEditor()
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_01b_profile_editor.png"))
        vm.cancelProfileEditor()

        // Render the very same sheet content with its intrinsic size, without
        // relying on a foreground key window or system sheet animation.
        vm.selectNewPreset(.safeMinimal)
        vm.newProfileName = "OrchardVault"
        let panel = NSHostingView(rootView: NewProfilePanel(viewModel: vm)
            .environment(\.locale, Locale(identifier: vm.appLanguage.localeIdentifier))
            .preferredColorScheme(mode.colorScheme))
        panel.frame = NSRect(origin: .zero, size: panel.fittingSize)
        panel.appearance = mode.nsAppearance
        snapshot(host: panel, to: outDir.appendingPathComponent("\(prefix)_01d_new_profile.png"))
        vm.newPreset = nil

        // 02: Symbol & Resource Review (Split Diff)
        vm.selectedSection = .symbolAndResourceReview
        vm.previewMode = .split
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_02_symbol_review.png"))

        vm.showCodePreview = true
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_02b_code.png"))
        exerciseSplitViews(in: host, label: "\(prefix)_02b_code")
        vm.showCodePreview = false

        // 03: Execute & Build Pipeline HUD + Terminal
        vm.selectedSection = .executeAndBuild
        vm.selectedExecutionPipeline = .sourceObfuscation
        vm.jobPhase = .processing
        vm.lastJob = vm.mainRequest
        vm.runningJob = vm.mainRequest
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_03_execute_pipeline.png"))
        vm.showTaskLog = true
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_03b_log.png"))
        exerciseSplitViews(in: host, label: "\(prefix)_03b_log")
        vm.runningJob = nil
        vm.showTaskLog = false
        vm.jobPhase = .failed
        vm.jobError = vm.tr("desk.conflict")
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_03c_failed.png"))
        vm.jobPhase = .finished
        vm.jobError = nil
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("OrchardVault-obfuscated")
        try? FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sample.deletingLastPathComponent()) }
        let originalRoot = vm.projects[0].rootPath
        let source = sample.deletingLastPathComponent().appendingPathComponent("OrchardVault")
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        vm.projects[0].rootPath = source.path
        vm.lastJobPaths = [sample.path]
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_03d_success.png"))
        vm.jobPhase = .failed
        vm.lastJob = WorkRequest(pipeline: .sourceObfuscation, exportIPA: true)
        vm.selectedExecutionPipeline = .xcodeBuildExport
        vm.jobError = vm.tr("desk.buildFailed")
        vm.jobTechnicalDetail = "Demo only: build settings did not match the selected scheme."
        vm.executionStates[.xcodeBuildExport]?.apply(.init(pipeline: .xcodeBuildExport, stageId: "build.archive", status: .failed, stageProgress: 0))
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_03f_preserved_copy.png"))
        vm.jobError = nil
        vm.jobTechnicalDetail = nil
        vm.projects[0].rootPath = originalRoot
        vm.jobPhase = .idle
        vm.selectedExecutionPipeline = .xcodeBuildExport
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_03e_build.png"))
        vm.standaloneIntegrityResult = vm.currentAuditReport?.integrityResult
        vm.standalonePrivacyResult = vm.currentAuditReport?.privacyResult

        // 04: Audit & Integrity Dashboard (Charts + Diff Matrix)
        vm.selectedSection = .auditAndIntegrity
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_04_audit_dashboard.png"), label: "\(prefix)_04_audit_dashboard")

        let demoGates = vm.standaloneIntegrityResult?.gates ?? []
        let demoPrivacy = vm.standalonePrivacyResult
        vm.setCheckInputs(target: "/Demo/Workspace/OrchardVault-Obfuscated")
        vm.standaloneIntegrityResult = .init(overallPassed: true, signatureStatus: .unsigned, gates: demoGates)
        vm.standalonePrivacyResult = demoPrivacy
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_04b_single_source.png"))

        // 05: Empty single check
        vm.currentAuditReport = nil
        vm.standaloneIntegrityResult = nil
        vm.standalonePrivacyResult = nil
        vm.setCheckInputs(target: "")
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_05_empty_audit.png"), label: "\(prefix)_05_empty_audit")

        // 06: local-only upload state, no authentication or connection
        vm.selectedSection = .ipaUpload
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_05b_empty_upload.png"))
        vm.uploadBackend = .altool
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_05c_compatibility.png"))
        vm.uploadBackend = .direct
        let environmentHost = NSHostingView(rootView: EnvironmentDetails(viewModel: vm)
            .environment(\.locale, Locale(identifier: vm.appLanguage.localeIdentifier))
            .preferredColorScheme(mode.colorScheme))
        environmentHost.frame = CGRect(origin: .zero, size: environmentHost.fittingSize)
        environmentHost.appearance = mode.nsAppearance
        snapshot(host: environmentHost, to: outDir.appendingPathComponent("\(prefix)_05d_environment.png"))
        vm.selectedSection = .auditAndIntegrity
        vm.errorMessage = nil
        vm.uploadIPAPath = "/Demo/Releases/OrchardVault-1.0-1-AppStore.ipa"
        vm.uploadIPAInspection = IPAPackageInspection(
            ipaPath: vm.uploadIPAPath,
            fileSizeBytes: 12_058_624,
            appDisplayName: "OrchardVault",
            bundleIdentifier: "com.orchardvault.app",
            shortVersion: "1.0",
            buildVersion: "1",
            minimumOSVersion: "16.0",
            architectures: ["arm64"],
            signingAuthority: "Apple Distribution: Orchard Labs (XWBA8ZD6PM)",
            teamIdentifier: "XWBA8ZD6PM",
            teamName: "Orchard Labs",
            provisioningProfileName: "OrchardVault_AppStore",
            isAppStoreDistributionProfile: true,
            hasEmbeddedMobileProvision: true,
            hasAppStoreInfoPlist: false,
            isEncryptedBinary: false,
            readinessWarnings: [],
            isReadyForAppStoreUpload: true
        )
        vm.selectedSection = .ipaUpload
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_06_ipa_upload.png"), label: "\(prefix)_06_ipa_upload")

        // 06b: IPA Upload View at large window size (1680x1180) to verify vertical scroll expansion
        let largeRoot = MainContentView(viewModel: vm, appearanceMode: .constant(mode))
            .environment(\.locale, Locale(identifier: vm.appLanguage.localeIdentifier))
            .preferredColorScheme(mode.colorScheme)
            .frame(width: 1680, height: 1180)
        window.setContentSize(NSSize(width: 1680, height: 1180))
        host.rootView = largeRoot
        host.frame = NSRect(x: 0, y: 0, width: 1680, height: 1180)
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_06b_ipa_upload_large.png"), label: "\(prefix)_06b_ipa_upload_large")

        window.setContentSize(NSSize(width: size.width, height: size.height))
        host.rootView = rootView
        host.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)

        vm.uploadLogCollapsed = false
        vm.appendBuildLog(.init(text: vm.tr("upload.inspectNow") + " · OrchardVault.ipa", pipeline: .appStoreUpload))
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_06c_upload_log.png"))
        vm.uploadLogCollapsed = true

        // 07: Developer Toolbox View (Prefix Replacer + String Cipher & Decryptor)
        vm.selectedSection = .toolbox
        vm.selectedToolboxTabRaw = "prefixReplacer"
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_07_toolbox.png"), label: "\(prefix)_07_toolbox")

        vm.selectedToolboxTabRaw = "stringAndJunk"
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_07b_toolbox_string_cipher.png"), label: "\(prefix)_07b_toolbox_string_cipher")

        vm.selectedProjectId = "demo-proj-2"
        let ipaProfile = ObfuscationProfile(id: "prof-demoipa", projectId: "demo-proj-2", name: "prof-demoipa", channel: .ipa)
        vm.profiles = [ipaProfile]
        vm.selectedProfileId = ipaProfile.id
        vm.selectedSection = .projectsAndProfiles
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_08_ipa_home.png"))
        vm.showStandalone(.ipaObfuscation)
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_08b_ipa_options.png"))
        vm.ipaSigningChoice = .certificate
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_08c_certificate.png"))
        vm.ipaSigningChoice = .temporary
        vm.selectedSection = .auditAndIntegrity
        vm.checkMode = .crash
        snapshot(host: host, to: outDir.appendingPathComponent("\(prefix)_09_crash.png"))

        // Rapid back-and-forth navigation check (6 -> 4 -> 2 -> 1)
        for sec in [WorkbenchSection.auditAndIntegrity, .symbolAndResourceReview, .projectsAndProfiles] {
            vm.selectedSection = sec
            verifyNoVerticalOverflow(host: host, label: "\(prefix)_bounce_\(sec.rawValue)")
        }

        window.close()
    }

    private static func snapshot(host: NSView, to url: URL, label: String = "") {
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            host.layoutSubtreeIfNeeded()
        }
        verifyNoVerticalOverflow(host: host, label: label.isEmpty ? url.lastPathComponent : label)
        let bounds = host.bounds
        guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        host.cacheDisplay(in: bounds, to: rep)
        if let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: url)
        }
    }

    private static func verifyNoVerticalOverflow(host: NSView, label: String) {
        for _ in 0..<2 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            host.layoutSubtreeIfNeeded()
        }
        if label.contains("02b_code") || label.contains("03b_log") || label.contains("06c_upload_log") {
            var editorCount = 0
            func inspect(_ view: NSView) {
                if let scroll = view as? NSScrollView, let text = scroll.documentView as? NSTextView,
                   let ruler = scroll.verticalRulerView as? LineNumberRulerView {
                    editorCount += 1
                    let leading = text.convert(text.textContainerOrigin, to: scroll).x
                    if leading < ruler.frame.maxX - 1 || leading > ruler.frame.maxX + 24 {
                        fputs("[TEXT_OVERFLOW] \(label) origin=\(leading) gutter=\(ruler.frame.maxX)\n", stderr)
                        exit(3)
                    }
                    print("[TEXT_OK] \(label) origin=\(leading) gutter=\(ruler.frame.maxX)")
                }
                view.subviews.forEach { inspect($0) }
            }
            inspect(host)
            let expected = label.contains("02b_code") ? 2 : 1
            if editorCount != expected {
                fputs("[EDITOR_MISSING] \(label) expected=\(expected) count=\(editorCount)\n", stderr)
                exit(3)
            }
        }
        let hostHeight = host.bounds.height
        let splitViews = findSplitViews(in: host)
        for sv in splitViews {
            let converted = sv.convert(sv.bounds, to: host)
            let overflowTop = converted.minY < -2
            let overflowBottom = converted.maxY > hostHeight + 2
            let heightExceeds = sv.frame.height > hostHeight + 2
            if overflowTop || overflowBottom || heightExceeds || converted.minX < -2 || converted.maxX > host.bounds.width + 2 {
                fputs("[LAYOUT_OVERFLOW] \(label): NSSplitView frame=\(sv.frame) converted=\(converted) hostHeight=\(hostHeight)\n", stderr)
                fflush(stderr)
                exit(2)
            }
        }
        print("[LAYOUT_OK] \(label): hostBounds=\(host.bounds), splitViews=\(splitViews.count)")
        fflush(stdout)
    }

    private static func exerciseSplitViews(in host: NSView, label: String) {
        let splits = findSplitViews(in: host)
        for split in splits {
            guard split.subviews.count >= 2 else { continue }
            func divider() -> CGFloat {
                let frame = split.subviews[0].frame
                return split.isVertical ? frame.maxX : frame.maxY
            }
            let start = divider()
            let minValue = split.minPossiblePositionOfDivider(at: 0)
            let maxValue = split.maxPossiblePositionOfDivider(at: 0)
            guard maxValue - minValue > 4 else { continue }
            let to = start - minValue > maxValue - start ? max(minValue + 1, start - 20) : min(maxValue - 1, start + 20)
            split.setPosition(to, ofDividerAt: 0)
            host.layoutSubtreeIfNeeded()
            let changed = divider()
            print("[DIVIDER] \(label) min=\(minValue) max=\(maxValue) target=\(to) bounds=\(split.bounds)")
            if abs(changed - start) > 0.5 {
                print("[RESIZED] \(label) before=\(start) after=\(changed)")
                verifyNoVerticalOverflow(host: host, label: label + "_resized")
            } else {
                print("[FIXED] \(label) position=\(start)")
            }
            split.setPosition(start, ofDividerAt: 0)
        }
    }

    private static func findSplitViews(in view: NSView) -> [NSSplitView] {
        var found: [NSSplitView] = []
        if let sv = view as? NSSplitView {
            found.append(sv)
        }
        for child in view.subviews {
            found.append(contentsOf: findSplitViews(in: child))
        }
        return found
    }

    private static func populateDemoData(into vm: WorkbenchViewModel) {
        let proj1 = ProjectWorkspace(
            id: "demo-proj-1",
            name: "OrchardVault",
            rootPath: "/Demo/Workspace/OrchardVault",
            projectKind: .iosNative,
            createdAt: 1733900000,
            updatedAt: 1733901000
        )
        let proj2 = ProjectWorkspace(
            id: "demo-proj-2",
            name: "NebulaPay.ipa",
            rootPath: "/Demo/Releases/NebulaPay-2.4.1-Store.ipa",
            projectKind: .ipaOnly,
            createdAt: 1733800000,
            updatedAt: 1733850000
        )
        let prof1 = ObfuscationProfile(
            id: "demo-prof-1",
            projectId: proj1.id,
            name: vm.tr("desk.default"),
            channel: .source,
            workspaceMode: .clone,
            complianceTier: .appstoreCompliant,
            runtimeMode: .polymorphicInline,
            randomSeed: "a94f2c18",
            reuseFixedMapping: true,
            llvmPassConfig: LLVMPassConfig(
                dylibPath: "/opt/obf/libObfuscatorPass.dylib",
                otherCFlags: ["-fpass-plugin=/opt/obf/libObfuscatorPass.dylib"],
                otherCPlusPlusFlags: ["-mllvm", "-sub"],
                otherSwiftFlags: ["-Xllvm", "-sobf"],
                mllvmFlags: ["-fla", "-bcf"],
                enabled: true
            ),
            options: ObfuscationOptions(
                renameClasses: true,
                renameMethods: true,
                renameProperties: true,
                renameLocalVariables: true,
                renameFilesAndDirectories: false,
                regenerateProjectUUIDs: true,
                encryptStrings: true,
                functionSplitting: false,
                controlFlowObfuscation: false,
                antiDCEInjection: true,
                antiDCEClassCount: 4,
                stripComments: true,
                stripDWARF: false,
                mutateImages: true,
                obfuscateJS: true,
                compressHTMLCSSJS: true,
                syncCodableCodingKeys: true,
                namingStrategy: .naturalVocabulary,
                vocabularyPackName: "builtin_default",
                customPrefix: "MDW"
            ),
            createdAt: 1733900100
        )
        let prof2 = ObfuscationProfile(
            id: "demo-prof-2",
            projectId: proj1.id,
            name: vm.tr("preset.enterpriseMax"),
            channel: .ipa,
            workspaceMode: .clone,
            complianceTier: .enterpriseHardened,
            runtimeMode: .standaloneSDK,
            randomSeed: "7e11d8c3",
            reuseFixedMapping: false,
            options: ObfuscationOptions(),
            createdAt: 1733900200
        )

        vm.projects = [proj1, proj2]
        vm.selectedProjectId = proj1.id
        vm.profiles = [prof1, prof2]
        vm.selectedProfileId = prof1.id
        vm.editingProfile = prof1
        vm.lastSavedTimestamp = Date()
        vm.sourceOutputDirectory = "/Demo/Workspace/OrchardVault-Obfuscated"

        // Demo Scan Result
        let syms: [SymbolCandidate] = [
            SymbolCandidate(id: "s1", language: .swift, kind: .class, originalName: "OrchardLedgerService", proposedName: "MDWMeadowVaultCoordinator", riskFlags: [], excluded: false, sourceFile: "OrchardLedgerService.swift", sourceLine: 8, referencedInFiles: ["AppDelegate.swift"]),
            SymbolCandidate(id: "s2", language: .swift, kind: .method, originalName: "computeSettlementDigest", proposedName: "resolveHarborChecksum", riskFlags: [], excluded: false, sourceFile: "OrchardLedgerService.swift", sourceLine: 14, referencedInFiles: []),
            SymbolCandidate(id: "s3", language: .objc, kind: .class, originalName: "OrchardBridgeRouter", proposedName: "MDWCedarRelayAdapter", riskFlags: [.objcBridged], excluded: false, sourceFile: "OrchardBridgeRouter.m", sourceLine: 22, referencedInFiles: []),
            SymbolCandidate(id: "s4", language: .swift, kind: .property, originalName: "merchantToken", proposedName: "harborCredential", riskFlags: [.codableProperty], excluded: false, sourceFile: "CheckoutModel.swift", sourceLine: 11, referencedInFiles: []),
            SymbolCandidate(id: "s5", language: .objc, kind: .method, originalName: "load", proposedName: nil, riskFlags: [.plusLoadMethod], excluded: true, sourceFile: "RuntimeBoot.m", sourceLine: 4, referencedInFiles: []),
            SymbolCandidate(id: "s6", language: .cCpp, kind: .method, originalName: "verifyPayloadSignature", proposedName: "auditPacketSeal", riskFlags: [], excluded: false, sourceFile: "CryptoCore.cpp", sourceLine: 41, referencedInFiles: []),
            SymbolCandidate(id: "s7", language: .jsTs, kind: .class, originalName: "BridgeChannelClient", proposedName: "TunnelStreamAgent", riskFlags: [.crossPlatformBridge], excluded: false, sourceFile: "bridge.ts", sourceLine: 19, referencedInFiles: [])
        ]
        let resources: [ScannedResource] = [
            ScannedResource(relativePath: "Assets.xcassets/VaultBadge.imageset/badge@3x.png", kind: .image, sha256: "9b4f8c12a034e711d2", sizeBytes: 42810, referencedBy: ["Main.storyboard"]),
            ScannedResource(relativePath: "WebBundle/checkout.bundle.js", kind: .js, sha256: "4e19c8ab77310f2291", sizeBytes: 184200, referencedBy: ["index.html"])
        ]
        vm.scanResult = ScanResult(
            inputPath: proj1.rootPath,
            projectKind: .iosNative,
            channel: .source,
            symbols: syms,
            resources: resources,
            highRiskWarnings: ["@objc bridge detected on OrchardBridgeRouter"],
            detectedThirdPartySDKs: ["Alamofire", "SDWebImage"]
        )
        vm.proposedPlanPreview = Dictionary(uniqueKeysWithValues: syms.compactMap { s in s.proposedName.map { (s.id, $0) } })
        vm.selectedSymbolID = "s1"
        vm.previewTitle = "OrchardVault/Core/OrchardLedgerService.swift"
        vm.previewLanguageHint = "swift"
        vm.previewHighlightedLine = 8
        vm.previewText = """
        import Foundation
        import CryptoKit

        // Ledger settlement verification service
        @MainActor
        final class OrchardLedgerService {
            private let endpoint = "https://api.orchardvault.internal/v2/settle"
            func computeSettlementDigest(amount: Int, nonce: UInt64 = 0x4F8CFF) -> String {
                let payload = "\\(amount):\\(nonce):\\(endpoint)"
                return SHA256.hash(data: Data(payload.utf8)).compactMap { String(format: "%02x", $0) }.joined()
            }
        }
        """
        vm.previewObfuscatedText = """
        import Foundation
        import CryptoKit

        @MainActor
        final class MDWMeadowVaultCoordinator {
            private let harborRoute = _obf_str_94a2([0x31, 0x7a, 0x4c, 0x19])
            func resolveHarborChecksum(quantity: Int, salt: UInt64 = 0x4F8CFF) -> String {
                let frame = "\\(quantity):\\(salt):\\(harborRoute)"
                return SHA256.hash(data: Data(frame.utf8)).compactMap { String(format: "%02x", $0) }.joined()
            }
        }
        """

        // Demo Execution Pipeline State & Logs
        var execState = ExecutionPipelineState.initial(for: .sourceObfuscation)
        let now = Date().timeIntervalSince1970
        execState.apply(ExecutionProgressEvent(pipeline: .sourceObfuscation, stageId: "source.scan", status: .completed, stageProgress: 1.0, detailText: "Scanned 148 symbols & 24 resources", filesProcessed: 42, symbolsProcessed: 148, resourcesProcessed: 24, timestamp: now - 14))
        execState.apply(ExecutionProgressEvent(pipeline: .sourceObfuscation, stageId: "source.plan", status: .completed, stageProgress: 1.0, detailText: "Generated deterministic seed 0xa94f2c18 plan", filesProcessed: 42, symbolsProcessed: 148, resourcesProcessed: 24, timestamp: now - 11))
        execState.apply(ExecutionProgressEvent(pipeline: .sourceObfuscation, stageId: "source.transform", status: .completed, stageProgress: 1.0, detailText: "Rewrote Swift AST, ObjC/Clang & CodingKeys", filesProcessed: 42, symbolsProcessed: 141, resourcesProcessed: 24, timestamp: now - 6))
        execState.apply(ExecutionProgressEvent(pipeline: .sourceObfuscation, stageId: "source.structure", status: .running, stageProgress: 0.68, detailText: "Injecting polymorphic inline string decryptors & Anti-DCE...", filesProcessed: 42, symbolsProcessed: 141, resourcesProcessed: 24, artifactsProduced: 3, timestamp: now - 2))
        vm.executionStates[.sourceObfuscation] = execState
        let logs = [
            BuildLogLine(text: "=== [STAGE] source.scan — Analyzing OrchardVault.xcodeproj (Swift 6 / ObjC) ===", stream: .stdout, level: .info, timestamp: now - 14, stageId: "source.scan", pipeline: .sourceObfuscation),
            BuildLogLine(text: "[INFO] Detected 148 symbols across 42 source files; excluded 7 system/+load symbols", stream: .stdout, level: .info, timestamp: now - 12, stageId: "source.scan", pipeline: .sourceObfuscation),
            BuildLogLine(text: "[WARNING] @objc bridged class OrchardBridgeRouter synced via ObjcSwiftBridgeCoordinator", stream: .stderr, level: .warning, timestamp: now - 8, stageId: "source.transform", pipeline: .sourceObfuscation),
            BuildLogLine(text: "[SUCCESS] Synthesized CodingKeys for 6 Codable models without schema drift", stream: .stdout, level: .info, timestamp: now - 6, stageId: "source.transform", pipeline: .sourceObfuscation),
            BuildLogLine(text: "=== [STAGE] source.structure — Polymorphic string encryption & Anti-DCE ===", stream: .stdout, level: .info, timestamp: now - 2, stageId: "source.structure", pipeline: .sourceObfuscation)
        ]

        logs.forEach { vm.appendBuildLog($0) }

        // Demo Audit Report
        vm.checkMode = .compare
        vm.auditBaselinePath = "/Demo/Releases/OrchardVault-Baseline.ipa"
        vm.auditTargetPath = "/Demo/Releases/OrchardVault-VariantA-obf.ipa"
        let diffMetrics = DiffMetrics(
            fileDiffScore: 0.78,
            symbolDiffScore: 0.91,
            cfgDiffScore: 0.74,
            imageDiffScore: 0.84,
            overallDiffScore: 82.4,
            totalBaselineFiles: 64,
            changedFilesCount: 51,
            fileEntries: [
                FileDiffEntry(relativePath: "Payload/OrchardVault.app/OrchardVault", baselineSHA256: "8f434346648f6b96df89dda901c5176b", targetSHA256: "2c91a047d8e13f6099be17a4501c8812", changed: true, status: "modified"),
                FileDiffEntry(relativePath: "Payload/OrchardVault.app/Assets.car", baselineSHA256: "e3b0c44298fc1c149afbf4c8996fb924", targetSHA256: "7a11bc0910f3c8e211ab9420e4d91130", changed: true, status: "modified"),
                FileDiffEntry(relativePath: "Payload/OrchardVault.app/Info.plist", baselineSHA256: "4b227777d4dd1fc61c6f884f48641d02", targetSHA256: "4b227777d4dd1fc61c6f884f48641d02", changed: false, status: "unchanged")
            ],
            matchedSymbolsCount: 148,
            changedSymbolsCount: 135
        )
        let integrity = IntegrityGateResult(
            overallPassed: true,
            signatureStatus: .certSigned,
            gates: [
                GateCheckResult(gate: .assetCatalog, status: .passed, summary: "All 24 Assets.car renditions verified", failingArtifacts: [], details: ["Asset count: 24/24 matched", "Zero missing @2x/@3x scales"]),
                GateCheckResult(gate: .interfaceBuilder, status: .passed, summary: "All Storyboard/XIB custom classes & outlets intact", failingArtifacts: [], details: ["Main.storyboard: 12 outlets verified", "LaunchScreen.storyboard: OK"]),
                GateCheckResult(gate: .projectAndPlist, status: .passed, summary: "Info.plist & Mach-O load commands consistent", failingArtifacts: [], details: ["CFBundleExecutable: OrchardVault", "LC_UUID regenerated cleanly"]),
                GateCheckResult(gate: .packageAndSignature, status: .passed, summary: "codesign --verify --deep --strict passed", failingArtifacts: [], details: ["Format: Mach-O 64-bit arm64", "Entitlements preserved"])
            ]
        )
        let privacy = PrivacyAuditResult(
            warningCount: 1,
            criticalCount: 0,
            findings: [
                PrivacyFinding(category: .thirdPartySDK, severity: .warning, identifier: "Alamofire", filePath: "Frameworks/Alamofire.framework", message: "Third-party SDK excluded from renaming; verify PrivacyInfo.xcprivacy")
            ],
            detectedThirdPartySDKs: ["Alamofire", "SDWebImage"],
            checkedUsageDescriptions: ["NSCameraUsageDescription"],
            checkedRequiredReasonAPIs: ["NSPrivacyAccessedAPICategoryUserDefaults"]
        )
        vm.currentAuditReport = AuditReport(
            id: "audit-demo-01",
            profileId: prof1.id,
            baselinePath: vm.auditBaselinePath,
            targetPath: vm.auditTargetPath,
            diffMetrics: diffMetrics,
            residualRisks: [],
            integrityResult: integrity,
            privacyResult: privacy,
            createdAt: Int64(now)
        )
        vm.clearAlerts()
    }
}
