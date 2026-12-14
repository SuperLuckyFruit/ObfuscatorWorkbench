import Foundation
import WorkbenchModels

/// A package can be replaced while the confirmation dialog is open.
struct UploadFileStamp: Equatable {
    let path: String
    let size: Int64
    let modified: Date
    let fileNumber: UInt64

    init?(path: String) {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let bytes = attributes[.size] as? NSNumber,
            let number = attributes[.systemFileNumber] as? NSNumber,
            let modified = attributes[.modificationDate] as? Date
        else { return nil }
        self.path = resolved
        self.size = bytes.int64Value
        self.modified = modified
        self.fileNumber = number.uint64Value
    }
}

enum IPASigningChoice: Hashable {
    case temporary, unsigned, certificate
}

enum CheckMode: String, CaseIterable, Identifiable {
    var id: String { rawValue }
    case single, compare, crash
}

enum JobPhase: Equatable {
    case idle, processing, checking, finished, failed
}

struct WorkRequest: Equatable {
    let pipeline: ExecutionPipelineKind
    var exportIPA = false
    var check = false

    var includesBuild: Bool {
        pipeline == .xcodeBuildExport || (pipeline == .sourceObfuscation && exportIPA)
    }

    func actionKey(inPlace: Bool) -> String {
        switch pipeline {
        case .ipaObfuscation: return check ? "desk.runIPACheck" : "desk.runIPA"
        case .xcodeBuildExport: return "desk.buildOnly"
        case .sourceObfuscation:
            if inPlace {
                if exportIPA { return check ? "desk.modifyAll" : "desk.modifyBuild" }
                return check ? "desk.modifyCheck" : "desk.modify"
            }
            if exportIPA { return check ? "desk.runAll" : "desk.runBuild" }
            return check ? "desk.runCheck" : "desk.run"
        case .appStoreUpload: return "section.ipaUpload"
        }
    }
}

/// File selection, preflight and final dispatch share this policy. It never deletes an output.
enum OutputPolicy {
    static func exists(_ path: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: path) || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil
    }

    static func proposed(_ path: String, file: Bool = false) -> String {
        guard !path.isEmpty, exists(path) else { return path }
        let target = URL(fileURLWithPath: path)
        let ext = file && !target.pathExtension.isEmpty ? "." + target.pathExtension : ""
        let stem = file ? target.deletingPathExtension().lastPathComponent : target.lastPathComponent
        let parent = target.deletingLastPathComponent()
        var index = 2
        while index < 10_000 {
            let name = parent.appendingPathComponent("\(stem)-\(index)\(ext)").path
            if !exists(name) { return name }
            index += 1
        }
        return parent.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8))\(ext)").path
    }

    static func suggested(for input: String, ipa: Bool) -> String {
        let url = URL(fileURLWithPath: input)
        let name = ipa ? url.deletingPathExtension().lastPathComponent + "-obf.ipa" : url.lastPathComponent + "-obfuscated"
        return proposed(url.deletingLastPathComponent().appendingPathComponent(name).path, file: ipa)
    }

    static func buildDestination(for input: String) -> String {
        let url = URL(fileURLWithPath: input)
        let root = ["xcodeproj", "xcworkspace"].contains(url.pathExtension.lowercased()) ? url.deletingLastPathComponent() : url
        return proposed(root.deletingLastPathComponent().appendingPathComponent("ExportedBuild-" + root.lastPathComponent).path)
    }

    // Resolve an existing ancestor as well as the leaf. realpath alone fails on new files.
    static func canonical(_ path: String) -> String {
        var cursor = URL(fileURLWithPath: path).standardizedFileURL
        var suffix = [String]()
        while cursor.path != "/", !exists(cursor.path) {
            suffix.append(cursor.lastPathComponent)
            cursor.deleteLastPathComponent()
        }
        cursor = cursor.resolvingSymlinksInPath()
        for component in suffix.reversed() { cursor.appendPathComponent(component) }
        let caseSensitive =
            (try? cursor.deletingLastPathComponent().resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames == true
        return caseSensitive ? cursor.path : cursor.path.lowercased()
    }

    static func overlaps(_ first: String, _ second: String) -> Bool {
        let a = canonical(first), b = canonical(second)
        return a == "/" || b == "/" || a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
    }

    static func validSourceRoot(_ path: String) -> Bool {
        guard path.hasPrefix("/"), canonical(path) != "/" else { return false }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return !["app", "bundle", "framework", "ipa"].contains(resolved.pathExtension.lowercased())
    }

    static func issue(input: String, destination: String, ipa: Bool = false) -> String? {
        var directory: ObjCBool = false
        guard input.hasPrefix("/"), FileManager.default.fileExists(atPath: input, isDirectory: &directory) else {
            return ipa ? "desk.ipaMissing" : "desk.missing"
        }
        guard ipa ? (!directory.boolValue && input.lowercased().hasSuffix(".ipa")) : directory.boolValue else { return "desk.invalid" }
        if !ipa && !validSourceRoot(input) { return "desk.invalid" }
        guard destination.hasPrefix("/"), !destination.split(separator: "/").contains(".."),
            !ipa || destination.lowercased().hasSuffix(".ipa")
        else { return "desk.chooseOutput" }
        if overlaps(input, destination) { return "desk.overlap" }
        if exists(destination) { return "desk.conflict" }
        return nil
    }
}

extension WorkbenchViewModel {
    var projectIsIPA: Bool {
        selectedProject?.projectKind == .ipaOnly || selectedProject?.rootPath.lowercased().hasSuffix(".ipa") == true
    }

    var editsOriginal: Bool {
        !projectIsIPA && selectedProfile?.workspaceMode == .inplaceWithSnapshot
    }

    var mainRequest: WorkRequest {
        WorkRequest(
            pipeline: projectIsIPA ? .ipaObfuscation : .sourceObfuscation,
            exportIPA: !projectIsIPA && alsoExportIPA, check: checkAfterProcessing)
    }

    var processingLocked: Bool { isBusy || runningJob != nil }

    func profileName(_ profile: ObfuscationProfile?) -> String {
        guard let profile else { return tr("projects.noProfileSelected") }
        return profile.name == profile.id && profile.id.hasPrefix("prof-") ? tr("desk.default") : profile.name
    }

    func openProject(_ id: String) {
        guard !processingLocked, !showProfileEditor else { return }
        selectedProjectId = id
        selectedSection = .projectsAndProfiles
        if let project = selectedProject, !FileManager.default.fileExists(atPath: project.rootPath) {
            errorMessage = tr(projectIsIPA ? "desk.ipaMissing" : "desk.missing")
        }
    }

    func clearPreview() {
        showCodePreview = false
        scanResult = nil
        proposedPlanPreview = [:]
        selectedSymbolID = nil
        selectedResourcePath = nil
        previewTitle = ""
        previewText = ""
        previewObfuscatedText = ""
        previewImage = nil
        previewHighlightedLine = nil
        previewLanguageHint = nil
        symbolLanguageFilter = nil
        symbolRiskFilter = nil
        resourceKindFilter = nil
        symbolSearchText = ""
        resourceSearchText = ""
        onlyShowRiskySymbols = false
    }

    func invalidateChecks() {
        currentAuditReport = nil
        standaloneIntegrityResult = nil
        standalonePrivacyResult = nil
        auditSearchText = ""
    }

    func setCheckInputs(target: String, baseline: String = "", mode: CheckMode = .single) {
        auditTargetPath = target
        auditBaselinePath = baseline
        checkMode = mode
        checkInputsAreManual = false
        invalidateChecks()
    }

    func clearCompletedTask() {
        lastSourceSummary = nil
        lastIPAResult = nil
        lastBuildResult = nil
        lastJob = nil
        jobPhase = .idle
        jobError = nil
        jobTechnicalDetail = nil
        failedDuringCheck = false
        jobStarted = nil
        jobCheckSummary = nil
        lastJobPaths = []
        showTaskLog = false
        if !checkInputsAreManual { setCheckInputs(target: "") }
        invalidateChecks()
        nextRoundQueuedIdentifiers = []
        uploadIPAPath = ""
        uploadIPAInspection = nil
        lastIPAUploadResult = nil
        executionStates = Dictionary(uniqueKeysWithValues: ExecutionPipelineKind.allCases.map { ($0, .initial(for: $0)) })
        beginLogScope(upload: false)
        beginLogScope(upload: true)
    }

    func resetTaskContext() {
        clearAlerts()
        clearPreview()
        contextID = UUID()
        profileDraft = nil
        showProfileEditor = false
        lastSavedTimestamp = nil
        clearCompletedTask()
        alsoExportIPA = false
        checkAfterProcessing = false
        symbolicationResult = nil
        crashLogPath = ""
        dsymPath = ""
        symbolicationMappingJSONPath = ""
        symbolicationProfileId = ""
        uploadAppSpecificPassword = ""
        ipaInputPath = ""
        ipaOutputPath = ""
        ipaMappingJSONPath = ""
        ipaP12Password = ""
        ipaP12CertificatePath = ""
        ipaSigningChoice = .temporary
        ipaCodesignIdentity = ""
        ipaProvisioningProfilePath = ""
        ipaEntitlementsPlistPath = ""
        ipaBundleIdOverride = ""
        ipaDisplayNameOverride = ""
        ipaShortVersionOverride = ""
        ipaBuildVersionOverride = ""
        ipaRenameResourcesAndPandoraWWW = false
        ipaEncryptOfflineWebResources = false
        ipaPreferExternalJSObfuscator = false
        ipaCompressHTMLCSSJS = false
        ipaMutateImages = true
        ipaMutateMediaFiles = true
        ipaObfuscateJS = true
        ipaStripDWARF = false
        ipaImageMutationMode = .containerMetadata
        inspectedProvisioningProfile = nil
        selectedDeviceIdentifier = ""
        buildProjectPath = ""
        discoveredProjectInfo = nil
        buildScheme = ""
        buildConfiguration = "Release"
        buildSigningMode = .automatic
        buildArchitecture = "arm64"
        buildExportOptionsPlistPath = ""
        buildXCConfigPath = ""
        sourceOutputDirectory = ""
        buildOutputDirectory = ""
        guard let project = selectedProject else { sourceContainerPath = nil; return }
        if let path = sourceContainerPath, URL(fileURLWithPath: path).deletingLastPathComponent().path != project.rootPath {
            sourceContainerPath = nil
        }
        selectedExecutionPipeline = projectIsIPA ? .ipaObfuscation : .sourceObfuscation
        if projectIsIPA {
            ipaInputPath = project.rootPath
            ipaOutputPath = OutputPolicy.suggested(for: project.rootPath, ipa: true)
        } else {
            buildProjectPath = sourceContainerPath ?? project.rootPath
            sourceOutputDirectory = OutputPolicy.suggested(for: project.rootPath, ipa: false)
            buildOutputDirectory = OutputPolicy.buildDestination(for: project.rootPath)
        }
    }

    func issue(for job: WorkRequest) -> String? {
        switch job.pipeline {
        case .sourceObfuscation:
            guard let project = selectedProject, !projectIsIPA else { return "desk.invalid" }
            guard let profile = selectedProfile else { return "projects.noProfileSelected" }
            guard profile.channel == .source else { return "desk.mismatch" }
            guard OutputPolicy.validSourceRoot(project.rootPath) else { return "desk.invalid" }
            if editsOriginal {
                var directory: ObjCBool = false
                if !FileManager.default.fileExists(atPath: project.rootPath, isDirectory: &directory) || !directory.boolValue {
                    return "desk.missing"
                }
            } else if let key = OutputPolicy.issue(input: project.rootPath, destination: sourceOutputDirectory) {
                return key
            }
        case .ipaObfuscation:
            if !projectIsIPA, selectedProject != nil { return "desk.mismatch" }
            if let selectedProfile, selectedProfile.channel != .ipa { return "desk.mismatch" }
            if let key = OutputPolicy.issue(input: ipaInputPath, destination: ipaOutputPath, ipa: true) { return key }
            if needsCertificate { return "desk.certRequired" }
            for path in [ipaMappingJSONPath, ipaProvisioningProfilePath, ipaEntitlementsPlistPath, ipaP12CertificatePath]
            where !path.isEmpty {
                if !FileManager.default.fileExists(atPath: path) { return "desk.missing" }
            }
        case .xcodeBuildExport: break
        case .appStoreUpload: return "desk.invalid"
        }
        if job.includesBuild {
            let path = job.pipeline == .sourceObfuscation ? (selectedProject?.rootPath ?? "") : buildProjectPath
            if job.pipeline == .sourceObfuscation, buildProjectPath != (sourceContainerPath ?? path) {
                return "desk.scheme"
            }
            guard !buildScheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "desk.scheme" }
            if let key = OutputPolicy.issue(input: path, destination: buildOutputDirectory) { return key }
            if job.pipeline == .sourceObfuscation && !editsOriginal
                && OutputPolicy.overlaps(sourceOutputDirectory, buildOutputDirectory)
            {
                return "desk.overlap"
            }
            for path in [buildXCConfigPath, buildExportOptionsPlistPath] where !path.isEmpty {
                if !FileManager.default.fileExists(atPath: path) { return "desk.missing" }
            }
        }
        return nil
    }

    var effectiveSigningIdentity: String? {
        switch ipaSigningChoice {
        case .temporary: return "-"
        case .unsigned: return nil
        case .certificate:
            let identity = ipaCodesignIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
            return identity.isEmpty || identity == "-" ? nil : identity
        }
    }

    var needsCertificate: Bool {
        ipaSigningChoice == .certificate && effectiveSigningIdentity == nil
            && ipaP12CertificatePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func copiedBuildInput(in directory: String) -> String {
        guard !directory.isEmpty, let container = sourceContainerPath else { return directory }
        let name = URL(fileURLWithPath: container).lastPathComponent
        let copy = URL(fileURLWithPath: directory).appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: copy.path) ? copy.path : directory
    }

    func restoreSourceBuildInput() {
        guard let source = selectedProject, !projectIsIPA else { return }
        let path = sourceContainerPath ?? source.rootPath
        if buildProjectPath != path { selectBuildInput(path) }
    }

    func selectBuildInput(_ path: String) {
        guard path != buildProjectPath else { return }
        buildProjectPath = path
        buildScheme = ""
        discoveredProjectInfo = nil
        buildConfiguration = "Release"
        buildSigningMode = .automatic
        buildArchitecture = "arm64"
        buildExportOptionsPlistPath = ""
        buildXCConfigPath = ""
        buildOutputDirectory = path.hasPrefix("/") ? OutputPolicy.buildDestination(for: path) : ""
    }
}
