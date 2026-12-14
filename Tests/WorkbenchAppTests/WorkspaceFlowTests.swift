import BuildExporter
import Foundation
import ProfileStore
import WorkbenchModels
import XCTest

@testable import WorkbenchApp

@MainActor
final class WorkspaceFlowTests: XCTestCase {
    private func scratchDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func model() throws -> WorkbenchViewModel {
        WorkbenchViewModel(database: try ProfileDatabase.inMemory())
    }

    private func selectSource(in root: URL, on model: WorkbenchViewModel) async throws -> URL {
        let source = root.appendingPathComponent("My Project", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let opened = await model.addProject(at: source)
        XCTAssertTrue(opened)
        XCTAssertEqual(model.selectedProject?.rootPath, source.path)
        return source
    }

    func testFirstSelectionCreatesProfileWithCopyAndNoImplicitSteps() async throws {
        let vm = try model()
        let root = try scratchDirectory()
        let source = try await selectSource(in: root, on: vm)
        XCTAssertEqual(vm.profiles.count, 1)
        XCTAssertEqual(vm.profileName(vm.selectedProfile), vm.tr("desk.default"))
        XCTAssertEqual(vm.selectedProfile?.workspaceMode, .clone)
        XCTAssertEqual(vm.mainRequest, WorkRequest(pipeline: .sourceObfuscation))
        XCTAssertNil(vm.issue(for: vm.mainRequest))
        XCTAssertNil(vm.scanResult)
        XCTAssertFalse(OutputPolicy.exists(vm.sourceOutputDirectory))
        XCTAssertFalse(OutputPolicy.overlaps(source.path, vm.sourceOutputDirectory))
        vm.buildScheme = "KnownScheme"
        XCTAssertFalse(vm.mainRequest.includesBuild)
        XCTAssertEqual(vm.mainRequest.actionKey(inPlace: false), "desk.run")
        vm.alsoExportIPA = true
        vm.checkAfterProcessing = true
        XCTAssertTrue(vm.mainRequest.includesBuild)
        XCTAssertTrue(vm.mainRequest.check)
        XCTAssertEqual(vm.mainRequest.actionKey(inPlace: false), "desk.runAll")
        vm.buildScheme = "  "
        XCTAssertEqual(vm.issue(for: vm.mainRequest), "desk.scheme")
        vm.alsoExportIPA = false
        XCTAssertNil(vm.issue(for: vm.mainRequest))
        XCTAssertEqual(vm.mainRequest.actionKey(inPlace: false), "desk.runCheck")
    }

    func testProfileCreationAndEditingUseTheSamePresets() async throws {
        XCTAssertNotEqual(ProfilePreset.appStore43.template.options, ProfilePreset.safeMinimal.template.options)
        for preset in ProfilePreset.allCases {
            let root = try scratchDirectory()
            let vm = try model()
            if preset == .ipaQuick {
                let input = root.appendingPathComponent("Demo.ipa")
                try Data().write(to: input)
                await vm.addProject(at: input)
            } else {
                _ = try await selectSource(in: root, on: vm)
            }
            vm.prepareNewProfile()
            vm.presetSelection = preset
            XCTAssertEqual(vm.presetSelection, preset)
            XCTAssertEqual(vm.newPreset, preset)
            XCTAssertEqual(vm.newProfileChannel, preset.template.channel)
            XCTAssertEqual(vm.newProfileMode, preset.template.workspaceMode)
            XCTAssertEqual(vm.newProfileTier, preset.template.complianceTier)
            XCTAssertEqual(vm.newProfileRuntime, preset.template.runtimeMode)
            vm.newProfileName = "My profile"
            vm.newProfileSeed = "fixed"
            vm.createProfileFromSheet()
            let saved = try XCTUnwrap(vm.selectedProfile)
            XCTAssertTrue(preset.matches(saved), "\(preset)")
            XCTAssertEqual(saved.name, "My profile")
            XCTAssertEqual(saved.randomSeed, "fixed")
            XCTAssertEqual(try vm.database.fetchProfile(id: saved.id), saved)
            XCTAssertEqual(preset.applying(to: saved), saved)
            var custom = saved
            custom.options.mutateImages.toggle()
            XCTAssertFalse(preset.matches(custom))
        }
    }

    func testCancelledOrInvalidDraftDoesNotWriteAndSaveInvalidatesStaleResult() async throws {
        let vm = try model()
        _ = try await selectSource(in: scratchDirectory(), on: vm)
        let original = try XCTUnwrap(vm.selectedProfile)
        vm.openProfileEditor()
        vm.applyPreset(.appStore43)
        vm.profileDraft?.name = "Discard"
        vm.cancelProfileEditor()
        XCTAssertEqual(vm.selectedProfile, original)
        XCTAssertEqual(try vm.database.fetchProfile(id: original.id), original)
        vm.openProfileEditor()
        vm.profileDraft?.name = " "
        vm.commitProfileDraft()
        XCTAssertTrue(vm.showProfileEditor)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(try vm.database.fetchProfile(id: original.id), original)
        vm.lastJobPaths = ["/stale"]
        vm.jobPhase = .finished
        vm.previewText = "old"
        vm.profileDraft?.name = "Saved"
        vm.commitProfileDraft()
        XCTAssertFalse(vm.showProfileEditor)
        XCTAssertNil(vm.profileDraft)
        XCTAssertEqual(try vm.database.fetchProfile(id: original.id)?.name, "Saved")
        XCTAssertEqual(vm.jobPhase, .idle)
        XCTAssertTrue(vm.previewText.isEmpty)
        XCTAssertTrue(vm.lastJobPaths.isEmpty)
    }

    func testSelectionResetsOldTaskAndPreservesManualAuditPaths() async throws {
        let vm = try model()
        let root = try scratchDirectory()
        _ = try await selectSource(in: root, on: vm)
        let oldID = vm.contextID
        vm.alsoExportIPA = true
        vm.checkAfterProcessing = true
        vm.buildScheme = "Previous"
        vm.lastJobPaths = ["previous"]
        vm.jobError = "previous"
        vm.previewText = "old code"
        vm.uploadIPAPath = "old.ipa"
        vm.ipaP12Password = "temporary"
        vm.auditTargetPath = "/manual/app"
        vm.checkInputsAreManual = true
        let ipa = root.appendingPathComponent("Demo.IPA")
        try Data().write(to: ipa)
        await vm.addProject(at: ipa)
        XCTAssertNotEqual(vm.contextID, oldID)
        XCTAssertTrue(vm.projectIsIPA)
        XCTAssertEqual(vm.ipaInputPath, ipa.path)
        XCTAssertEqual(vm.mainRequest, WorkRequest(pipeline: .ipaObfuscation))
        XCTAssertEqual(vm.mainRequest.actionKey(inPlace: false), "desk.runIPA")
        XCTAssertNil(vm.issue(for: vm.mainRequest))
        XCTAssertEqual(vm.auditTargetPath, "/manual/app")
        XCTAssertTrue(vm.buildScheme.isEmpty && vm.previewText.isEmpty && vm.lastJobPaths.isEmpty)
        XCTAssertTrue(vm.ipaP12Password.isEmpty && vm.uploadIPAPath.isEmpty)
        XCTAssertNil(vm.jobError)
        vm.setCheckInputs(target: "/automatic/app")
        _ = try await selectSource(in: root, on: vm)
        XCTAssertTrue(vm.auditTargetPath.isEmpty)
        XCTAssertTrue(vm.ipaInputPath.isEmpty && vm.ipaOutputPath.isEmpty)
    }

    func testReopeningAfterRemovingLastProfileRestoresUsableDefault() async throws {
        let vm = try model()
        let root = try scratchDirectory()
        let source = try await selectSource(in: root, on: vm)
        vm.deleteProfile(try XCTUnwrap(vm.selectedProfile))
        XCTAssertNil(vm.selectedProfile)
        await vm.addProject(at: source)
        XCTAssertNotNil(vm.selectedProfile)
        XCTAssertNil(vm.issue(for: vm.mainRequest))
    }

    func testInvalidDropCannotRunPreviousProjectAndBusyStateBlocksSelection() async throws {
        let vm = try model()
        let root = try scratchDirectory()
        _ = try await selectSource(in: root, on: vm)
        let id = vm.selectedProjectId
        vm.runningJob = vm.mainRequest
        let unknown = root.appendingPathComponent("notes.txt")
        try Data().write(to: unknown)
        await vm.openInput(unknown)
        XCTAssertEqual(vm.selectedProjectId, id)
        vm.runningJob = nil
        await vm.loadAndScanProject(at: unknown)
        XCTAssertNil(vm.selectedProjectId)
        XCTAssertNil(vm.scanResult)
        XCTAssertEqual(vm.errorMessage, vm.tr("desk.invalid"))
        XCTAssertNotNil(vm.issue(for: vm.mainRequest))
        await vm.openInput(root.appendingPathComponent("missing.ipa"))
        XCTAssertEqual(vm.errorMessage, vm.tr("desk.ipaMissing"))
        vm.selectedSection = .ipaUpload
        XCTAssertNil(vm.errorMessage)
    }

    func testCollisionFailsBeforeAnyWorkAndDoesNotTouchDestination() async throws {
        let vm = try model()
        let root = try scratchDirectory()
        _ = try await selectSource(in: root, on: vm)
        let marker = Data("preserve".utf8)
        let output = URL(fileURLWithPath: vm.sourceOutputDirectory)
        try marker.write(to: output)
        await vm.execute(vm.mainRequest)
        XCTAssertEqual(vm.errorMessage, vm.tr("desk.conflict"))
        XCTAssertEqual(vm.jobPhase, .idle)
        XCTAssertNil(vm.runningJob)
        XCTAssertNil(vm.lastSourceSummary)
        XCTAssertEqual(try Data(contentsOf: output), marker)
    }

    func testLogFilterClearAndRedactionUseSameScope() async throws {
        let vm = try model()
        vm.ipaP12Password = "p12-test-secret"
        vm.uploadAppSpecificPassword = "app-test-secret"
        vm.appendBuildLog(.init(text: "source p12-test-secret", pipeline: .sourceObfuscation))
        XCTAssertFalse(vm.consoleLogText.contains("p12-test-secret"))
        vm.selectedSection = .ipaUpload
        XCTAssertTrue(vm.filteredBuildLogs.isEmpty)
        vm.appendBuildLog(.init(text: "upload app-test-secret", pipeline: .appStoreUpload))
        vm.appendBuildLog(.init(text: "keep", pipeline: .appStoreUpload))
        vm.logSearchText = "upload"
        XCTAssertEqual(vm.filteredBuildLogs.count, 1)
        XCTAssertFalse(vm.consoleLogText.contains("app-test-secret"))
        vm.clearBuildLogs()
        vm.logSearchText = ""
        XCTAssertEqual(vm.filteredBuildLogs.map(\.text), ["keep"])
        vm.selectedSection = .executeAndBuild
        XCTAssertEqual(vm.filteredBuildLogs.count, 1)
        XCTAssertTrue(vm.consoleLogText.contains("source"))
        vm.beginLogScope(upload: false)
        XCTAssertTrue(vm.filteredBuildLogs.isEmpty)
        vm.showsHistory = true
        XCTAssertEqual(vm.filteredBuildLogs.count, 2)
    }

    func testWorkspaceLabelsHaveMatchingFormatArguments() async throws {
        let keys = L10n.allKeys.filter { $0.hasPrefix("desk.") }
        XCTAssertGreaterThan(keys.count, 70)
        let regex = try NSRegularExpression(pattern: #"%[0-9$.]*[ldf@]+"#)
        func placeholders(_ text: String) -> [String] {
            regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
        }
        for key in keys {
            let reference = placeholders(L10n.tr(key, .english))
            for language in AppLanguage.allCases {
                let value = L10n.tr(key, language)
                XCTAssertFalse(value.isEmpty || value == key, "\(key) · \(language)")
                XCTAssertEqual(placeholders(value), reference, "\(key) · \(language)")
            }
        }
    }

    func testDefaultButtonCreatesSeparateCopyWithoutBuildOrAutomaticChecks() async throws {
        let root = try scratchDirectory()
        let vm = try model()
        let source = try await selectSource(in: root, on: vm)
        let notes = source.appendingPathComponent("README.md")
        let marker = Data("Example project — local workspace test".utf8)
        try marker.write(to: notes)
        let destination = vm.sourceOutputDirectory
        let originalProfile = try XCTUnwrap(vm.selectedProfile)
        vm.buildScheme = "ShouldNotBeUsed"
        await vm.execute(vm.mainRequest)
        XCTAssertEqual(vm.jobPhase, .finished, vm.jobTechnicalDetail ?? vm.jobError ?? "")
        XCTAssertEqual(vm.lastJobPaths, [destination])
        XCTAssertNil(vm.lastBuildResult)
        XCTAssertNil(vm.currentAuditReport)
        XCTAssertNil(vm.standalonePrivacyResult)
        XCTAssertNil(vm.standaloneIntegrityResult)
        XCTAssertTrue(vm.uploadIPAPath.isEmpty)
        XCTAssertFalse(vm.processingLocked)
        XCTAssertEqual(try Data(contentsOf: notes), marker)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: destination).appendingPathComponent("README.md")), marker)
        XCTAssertEqual(try vm.database.fetchProfile(id: originalProfile.id), originalProfile)
        XCTAssertNotEqual(vm.sourceOutputDirectory, destination)
        XCTAssertFalse(OutputPolicy.exists(vm.sourceOutputDirectory))
        XCTAssertNil(vm.issue(for: vm.mainRequest))
    }

    func testStandaloneBuildInputCannotSupplyStaleSchemeToProject() async throws {
        let root = try scratchDirectory()
        let project = root.appendingPathComponent("Sample", isDirectory: true)
        let container = project.appendingPathComponent("Demo.xcworkspace", isDirectory: true)
        let other = root.appendingPathComponent("Another", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let vm = try model()
        await vm.openInput(container)
        XCTAssertEqual(vm.selectedProject?.rootPath, project.path)
        XCTAssertEqual(vm.buildProjectPath, container.path)
        vm.buildScheme = "MyApp"
        vm.selectBuildInput(other.path)
        XCTAssertTrue(vm.buildScheme.isEmpty)
        vm.buildScheme = "Another"
        vm.alsoExportIPA = true
        XCTAssertEqual(vm.issue(for: vm.mainRequest), "desk.scheme")
        vm.restoreSourceBuildInput()
        XCTAssertEqual(vm.buildProjectPath, container.path)
        XCTAssertTrue(vm.buildScheme.isEmpty)
        vm.buildScheme = "MyApp"
        XCTAssertNil(vm.issue(for: vm.mainRequest))
        let copy = URL(fileURLWithPath: vm.sourceOutputDirectory)
        let copiedContainer = copy.appendingPathComponent(container.lastPathComponent)
        try FileManager.default.createDirectory(at: copiedContainer, withIntermediateDirectories: true)
        XCTAssertEqual(vm.copiedBuildInput(in: copy.path), copiedContainer.path)
    }

    func testSigningChoiceNeverSilentlyUsesLeftoverCertificate() async throws {
        let vm = try model()
        let ipa = try scratchDirectory().appendingPathComponent("Demo.ipa")
        try Data().write(to: ipa)
        await vm.openInput(ipa)
        XCTAssertEqual(vm.effectiveSigningIdentity, "-")
        vm.ipaSigningChoice = .certificate
        XCTAssertTrue(vm.needsCertificate)
        XCTAssertEqual(vm.issue(for: vm.mainRequest), "desk.certRequired")
        vm.ipaCodesignIdentity = "Demo identity"
        XCTAssertFalse(vm.needsCertificate)
        vm.ipaP12CertificatePath = "/test-only/cert"
        vm.ipaP12Password = "test-password"
        vm.ipaSigningChoice = .unsigned
        XCTAssertNil(vm.effectiveSigningIdentity)
        XCTAssertTrue(vm.ipaP12Password.isEmpty && vm.ipaP12CertificatePath.isEmpty && vm.ipaCodesignIdentity.isEmpty)
        XCTAssertNil(vm.issue(for: vm.mainRequest))
    }

    func testFailedReadProducesFailureAndNoOutputBeforeStartingProcessing() async throws {
        let root = try scratchDirectory()
        let vm = try model()
        let ipa = root.appendingPathComponent("Demo.ipa")
        let map = root.appendingPathComponent("Invalid.json")
        try Data("sample".utf8).write(to: ipa)
        try Data("not json".utf8).write(to: map)
        await vm.openInput(ipa)
        vm.ipaMappingJSONPath = map.path
        await vm.execute(vm.mainRequest)
        XCTAssertEqual(vm.jobPhase, .failed)
        XCTAssertEqual(vm.jobError, vm.tr("desk.badMap"))
        XCTAssertFalse(vm.processingLocked)
        XCTAssertTrue(vm.lastJobPaths.isEmpty)
        XCTAssertFalse(OutputPolicy.exists(vm.ipaOutputPath))
        XCTAssertEqual(try Data(contentsOf: ipa), Data("sample".utf8))
        XCTAssertFalse(vm.buildLogs.isEmpty)
    }

    func testSingleCheckUsesNoHiddenBaselineOrBuiltSignature() async throws {
        let root = try scratchDirectory()
        let vm = try model()
        let source = try await selectSource(in: root, on: vm)
        vm.setCheckInputs(target: source.path, baseline: root.appendingPathComponent("nonexistent.ipa").path)
        await vm.runSingleCheck()
        XCTAssertNil(vm.errorMessage)
        XCTAssertNotNil(vm.standaloneIntegrityResult)
        XCTAssertNotNil(vm.standalonePrivacyResult)
        XCTAssertNil(vm.currentAuditReport)
        XCTAssertTrue(vm.hasUnbuiltSource)
        let signature = try XCTUnwrap(vm.standaloneIntegrityResult?.gates.first { $0.gate == .packageAndSignature })
        XCTAssertEqual(vm.displayStatus(for: signature), .notApplicable)
        vm.checkMode = .compare
        XCTAssertNil(vm.standaloneIntegrityResult)
        vm.auditBaselinePath = source.path
        await vm.runFullAudit()
        XCTAssertEqual(vm.errorMessage, vm.tr("desk.needsTwo"))
    }

    func testAutoComparisonNeverPairsProjectWithIPAOrWithItself() async throws {
        let root = try scratchDirectory()
        let vm = try model()
        let source = try await selectSource(in: root, on: vm)
        let copy = root.appendingPathComponent("Copy")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: false)
        let ipa = root.appendingPathComponent("Build.ipa")
        try Data().write(to: ipa)
        vm.lastJob = .init(pipeline: .sourceObfuscation, exportIPA: true)
        vm.lastJobPaths = [copy.path, ipa.path]
        XCTAssertEqual(vm.originalForComparison(with: copy.path), source.path)
        XCTAssertNil(vm.originalForComparison(with: ipa.path))
        vm.checkMode = .compare
        vm.autoFillAuditPathsFromLastRun()
        XCTAssertTrue(vm.auditBaselinePath.isEmpty)
        XCTAssertEqual(vm.auditTargetPath, ipa.path)
        vm.lastJobPaths = [source.path]
        XCTAssertNil(vm.originalForComparison(with: source.path))
    }

    func testReplacedIPAWithSameSizeMustBeReadAgainBeforeTransfer() async throws {
        let root = try scratchDirectory()
        let vm = try model()
        let file = root.appendingPathComponent("Test.ipa")
        try Data("aaaa".utf8).write(to: file)
        vm.uploadIPAPath = file.path
        vm.uploadIPAInspection = .init(
            ipaPath: file.path, fileSizeBytes: 4, appDisplayName: "Test",
            bundleIdentifier: "org.example.test", shortVersion: "1", buildVersion: "2", minimumOSVersion: "16"
        )
        vm.inspectedUploadStamp = UploadFileStamp(path: file.path)
        XCTAssertEqual(vm.checkedUploadPath(), file.path)
        try Data("bbbb".utf8).write(to: file, options: .atomic)
        XCTAssertNil(vm.checkedUploadPath())
        XCTAssertNil(vm.uploadIPAInspection)
        XCTAssertEqual(vm.errorMessage, vm.tr("desk.packageChanged"))
        vm.uploadIPAPath = root.appendingPathComponent("Missing.ipa").path
        await vm.inspectUploadIPA()
        XCTAssertEqual(vm.errorMessage, vm.tr("desk.ipaMissing"))
        XCTAssertFalse(vm.checkingUpload)
    }

}
