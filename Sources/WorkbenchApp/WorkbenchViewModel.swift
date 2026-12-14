import AppKit
import AuditAndReport
import BinaryIPAPipeline
import BuildExporter
import Foundation
import LanguageEngines
import Observation
import ProfileStore
import ProjectAndAssetSync
import StructureAndRuntime
import UniformTypeIdentifiers
import WorkbenchModels

enum WorkbenchSection: String, CaseIterable, Identifiable {
    case projectsAndProfiles = "Projects & Profiles"
    case symbolAndResourceReview = "Symbol & Resource Review"
    case executeAndBuild = "Execute & Build Export"
    case auditAndIntegrity = "Audit, Diff & Integrity"
    case ipaUpload = "IPA Upload"
    case toolbox = "Developer Toolbox"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .projectsAndProfiles: return "folder.badge.gearshape"
        case .symbolAndResourceReview: return "checklist.checked"
        case .executeAndBuild: return "hammer.circle"
        case .auditAndIntegrity: return "checkmark.shield"
        case .ipaUpload: return "icloud.and.arrow.up"
        case .toolbox: return "wrench.and.screwdriver"
        }
    }

    func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .projectsAndProfiles: return L10n.tr("section.projectsAndProfiles", language)
        case .symbolAndResourceReview: return L10n.tr("section.symbolAndResourceReview", language)
        case .executeAndBuild: return L10n.tr("section.executeAndBuild", language)
        case .auditAndIntegrity: return L10n.tr("section.auditAndIntegrity", language)
        case .ipaUpload: return L10n.tr("section.ipaUpload", language)
        case .toolbox: return L10n.tr("section.toolbox", language)
        }
    }
}

enum LogFilterMode: String, CaseIterable, Identifiable {
    case all = "All"
    case infoOnly = "Info"
    case warningsAndErrors = "Warnings & Errors"
    case errorsOnly = "Errors Only"

    var id: String { rawValue }

    func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .all: return L10n.tr("log.all", language)
        case .infoOnly: return L10n.tr("log.infoOnly", language)
        case .warningsAndErrors: return L10n.tr("log.warningsAndErrors", language)
        case .errorsOnly: return L10n.tr("log.errorsOnly", language)
        }
    }
}

enum PreviewDisplayMode: String, CaseIterable, Identifiable {
    case original
    case obfuscated
    case split

    var id: String { rawValue }

    func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .original: return L10n.tr("review.previewOriginal", language)
        case .obfuscated: return L10n.tr("review.previewObfuscated", language)
        case .split: return L10n.tr("review.previewSplit", language)
        }
    }
}

enum ProfilePreset: String, CaseIterable, Identifiable {
    case appStore43
    case safeMinimal
    case enterpriseHardened
    case ipaQuick

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .appStore43: return "sparkles"
        case .safeMinimal: return "checkmark.shield"
        case .enterpriseHardened: return "lock.shield.fill"
        case .ipaQuick: return "shippingbox.fill"
        }
    }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .appStore43: return L10n.tr("preset.appStore43", language)
        case .safeMinimal: return L10n.tr("preset.safeMinimal", language)
        case .enterpriseHardened: return L10n.tr("preset.enterpriseMax", language)
        case .ipaQuick: return L10n.tr("preset.ipaFast", language)
        }
    }

    func subtitle(in language: AppLanguage) -> String {
        switch self {
        case .appStore43: return L10n.tr("preset.appStore43Desc", language)
        case .safeMinimal: return L10n.tr("preset.safeMinimalDesc", language)
        case .enterpriseHardened: return L10n.tr("preset.enterpriseMaxDesc", language)
        case .ipaQuick: return L10n.tr("preset.ipaFastDesc", language)
        }
    }
}

@MainActor
@Observable
final class WorkbenchViewModel {
    private static let languageDefaultsKey = "ObfuscatorWorkbench.appLanguage"
    private let preferences: UserDefaults

    // MARK: - Localization
    var appLanguage: AppLanguage {
        didSet {
            preferences.set(appLanguage.rawValue, forKey: Self.languageDefaultsKey)
        }
    }

    func tr(_ key: String) -> String {
        L10n.tr(key, appLanguage)
    }

    func trf(_ key: String, _ args: CVarArg...) -> String {
        let format = L10n.tr(key, appLanguage)
        return String(format: format, locale: Locale(identifier: appLanguage.localeIdentifier), arguments: args)
    }

    // MARK: - Navigation & Global UI State
    let environment: EnvironmentMonitor
    var selectedSection: WorkbenchSection = .projectsAndProfiles {
        didSet {
            guard oldValue != selectedSection else { return }
            clearAlerts()
            if oldValue == .ipaUpload || selectedSection == .ipaUpload { resetLogFilters() }
        }
    }
    var contextID = UUID()
    var showProfileEditor = false
    var profileDraft: ObfuscationProfile?
    var newPreset: ProfilePreset?
    var alsoExportIPA = false
    var checkAfterProcessing = false
    var jobPhase: JobPhase = .idle
    var runningJob: WorkRequest?
    var lastJob: WorkRequest?
    var jobError: String?
    var jobTechnicalDetail: String?
    var failedDuringCheck = false
    var jobCheckSummary: String?
    var jobStarted: Date?
    var lastJobPaths: [String] = []
    var checkMode: CheckMode = .single { didSet { if oldValue != checkMode { invalidateChecks() } } }
    var checkInputsAreManual = false
    var showCodePreview = false
    var showTaskLog = false
    var uploadLogCollapsed = true
    var showsHistory = false
    var uploadInspectionID = UUID()
    var checkingUpload = false
    var selectedToolboxTabRaw: String = "prefixReplacer"
    var isBusy: Bool = false
    var busyMessage: String = ""
    var statusMessage: String?
    var errorMessage: String?

    // MARK: - Core Services
    let database: ProfileDatabase
    let snapshotManager: SnapshotManager
    let vocabEngine: VocabularyEngine
    let languageCoordinator = LanguageEngineCoordinator()
    let sourceCoordinator: SourceObfuscationCoordinator
    let ipaCoordinator: BinaryIPAPipelineCoordinator
    let xcodeBuildService = XcodeBuildService()
    let appStoreUploadService: AppStoreUploadService
    let auditEngine = AuditEngine()

    // MARK: - Projects & Profiles
    var projects: [ProjectWorkspace] = []
    var selectedProjectId: String? {
        didSet {
            if oldValue != selectedProjectId {
                handleProjectSelectionChanged()
            }
        }
    }
    var profiles: [ObfuscationProfile] = []
    var selectedProfileId: String? {
        didSet {
            if oldValue != selectedProfileId {
                resetTaskContext()
                handleProfileSelectionChanged()
            }
        }
    }
    var editingProfile: ObfuscationProfile?
    var snapshots: [SnapshotRecord] = []
    var whitelistRules: [WhitelistRule] = []
    var vocabPacks: [String] = []
    var vocabTokensSummary: [VocabRole: Int] = [:]

    var showNewProfileSheet: Bool = false
    var newProfileName: String = ""
    var newProfileChannel: ObfuscationChannel = .source
    var newProfileMode: WorkspaceMode = .clone
    var newProfileTier: ComplianceTier = .appstoreCompliant
    var newProfileRuntime: RuntimeProtectionMode = .polymorphicInline
    var newProfileSeed: String = String(UUID().uuidString.prefix(8)).lowercased()

    // MARK: - Symbol & Resource Review
    var scanResult: ScanResult?
    var proposedPlanPreview: [String: String] = [:]
    var savedMappings: [SymbolMappingEntry] = []
    var symbolSearchText: String = ""
    var symbolLanguageFilter: SymbolLanguage?
    var symbolRiskFilter: SymbolRiskFlag?
    var onlyShowRiskySymbols: Bool = false
    var resourceSearchText: String = ""
    var resourceKindFilter: ResourceKind?

    var selectedSymbolID: String? {
        didSet {
            if let id = selectedSymbolID {
                loadPreviewForSymbol(id: id)
            }
        }
    }
    var selectedResourcePath: String? {
        didSet {
            if let path = selectedResourcePath {
                loadPreviewForResource(relativePath: path)
            }
        }
    }
    var previewTitle: String = ""
    var previewText: String = ""
    var previewObfuscatedText: String = ""
    var previewMode: PreviewDisplayMode = .original
    var showObfuscatedPreview: Bool {
        get { previewMode == .obfuscated }
        set { previewMode = newValue ? .obfuscated : .original }
    }
    var previewLanguageHint: String?
    var previewHighlightedLine: Int?
    var previewImage: NSImage?
    var lastSavedTimestamp: Date?

    var displayedPreviewText: String {
        previewMode == .obfuscated && !previewObfuscatedText.isEmpty ? previewObfuscatedText : previewText
    }

    // MARK: - Execute & Build Export
    var sourceOutputDirectory: String = ""
    var lastSourceSummary: SourceObfuscationSummary?

    var ipaInputPath: String = ""
    var ipaOutputPath: String = ""
    var ipaSigningChoice: IPASigningChoice = .temporary {
        didSet {
            if oldValue != ipaSigningChoice && ipaSigningChoice != .certificate {
                ipaCodesignIdentity = ""
                ipaP12CertificatePath = ""
                ipaP12Password = ""
            }
        }
    }
    var ipaCodesignIdentity: String = ""
    var ipaMappingJSONPath: String = ""
    var ipaStripDWARF: Bool = false
    var ipaObfuscateJS: Bool = true
    var ipaMutateImages: Bool = true
    var ipaMutateMediaFiles: Bool = true
    var ipaImageMutationMode: ImageMutationMode = .containerMetadata
    var ipaBundleIdOverride: String = ""
    var ipaDisplayNameOverride: String = ""
    var ipaShortVersionOverride: String = ""
    var ipaBuildVersionOverride: String = ""
    var ipaCompressHTMLCSSJS: Bool = false
    var ipaRenameResourcesAndPandoraWWW: Bool = false
    var ipaEncryptOfflineWebResources: Bool = false
    var ipaPreferExternalJSObfuscator: Bool = false
    var ipaProvisioningProfilePath: String = ""
    var ipaEntitlementsPlistPath: String = ""
    var ipaP12CertificatePath: String = ""
    var ipaP12Password: String = ""
    var inspectedProvisioningProfile: ProvisioningProfileInfo?
    var availableSigningIdentities: [CodesignIdentityInfo] = []
    var installedProvisioningProfiles: [ProvisioningProfileInfo] = []
    var connectedIOSDevices: [ConnectedIOSDevice] = []
    var selectedDeviceIdentifier: String = ""
    var lastIPAResult: BinaryIPAPipelineResult?

    var sourceContainerPath: String?
    var buildProjectPath: String = ""
    var discoveredProjectInfo: XcodeProjectInfo?
    var buildScheme: String = ""
    var buildConfiguration: String = "Release"
    var buildOutputDirectory: String = ""
    var buildSigningMode: SigningMode = .automatic
    var buildExportOptionsPlistPath: String = ""
    var buildXCConfigPath: String = ""
    var buildArchitecture: String = "arm64"
    var lastBuildResult: BuildExportResult?

    struct LogRecord {
        let group: UUID
        let line: BuildLogLine
    }
    var logRecords: [LogRecord] = []
    var taskGroup = UUID()
    var uploadGroup = UUID()
    var buildLogs: [BuildLogLine] {
        let group = selectedSection == .ipaUpload ? uploadGroup : taskGroup
        return logRecords.compactMap { showsHistory || $0.group == group ? $0.line : nil }
    }
    var logFilter: LogFilterMode = .all
    var logStageFilter: String? = nil
    var showLogTimestamps: Bool = true
    var logSearchText: String = ""
    var autoScrollLogs: Bool = true

    var executionStates: [ExecutionPipelineKind: ExecutionPipelineState] = Dictionary(
        uniqueKeysWithValues: ExecutionPipelineKind.allCases.map { ($0, ExecutionPipelineState.initial(for: $0)) }
    )
    var selectedExecutionPipeline: ExecutionPipelineKind = .sourceObfuscation {
        didSet {
            if oldValue != selectedExecutionPipeline {
                let validStageIDs = Set(activeExecutionState.stages.map(\.id))
                if let currentStageFilter = logStageFilter, !validStageIDs.contains(currentStageFilter) {
                    logStageFilter = nil
                }
            }
        }
    }

    // MARK: - Audit, Diff & Integrity
    var auditBaselinePath: String = "" { didSet { if oldValue != auditBaselinePath { invalidateChecks() } } }
    var auditTargetPath: String = "" { didSet { if oldValue != auditTargetPath { invalidateChecks() } } }
    var auditSearchText: String = ""
    var auditExcludeThirdPartySDK: Bool = true
    var auditComplianceTier: ComplianceTier = .appstoreCompliant
    var currentAuditReport: AuditReport?
    var standaloneIntegrityResult: IntegrityGateResult?
    var standalonePrivacyResult: PrivacyAuditResult?
    var savedAuditRecords: [AuditReportRecord] = []
    var nextRoundQueuedIdentifiers: Set<String> = []

    var crashLogPath: String = "" { didSet { if oldValue != crashLogPath { symbolicationResult = nil } } }
    var dsymPath: String = "" { didSet { if oldValue != dsymPath { symbolicationResult = nil } } }
    var symbolicationMappingJSONPath: String = "" { didSet { if oldValue != symbolicationMappingJSONPath { symbolicationResult = nil } } }
    var symbolicationProfileId: String = "" { didSet { if oldValue != symbolicationProfileId { symbolicationResult = nil } } }
    var symbolicationResult: SymbolicationResult?

    // MARK: - App Store Connect IPA Upload
    var uploadIPAPath: String = "" {
        didSet {
            if oldValue != uploadIPAPath {
                uploadInspectionID = UUID()
                checkingUpload = false
                uploadLogCollapsed = true
                if selectedSection == .ipaUpload { clearAlerts() }
                uploadIPAInspection = nil
                inspectedUploadStamp = nil
                lastIPAUploadResult = nil
                executionStates[.appStoreUpload] = .initial(for: .appStoreUpload)
                beginLogScope(upload: true)
            }
        }
    }
    var uploadIPAInspection: IPAPackageInspection?
    var inspectedUploadStamp: UploadFileStamp?
    var uploadBackend: IPAUploadBackend = .direct {
        didSet {
            guard uploadBackend != oldValue else { return }
            clearUploadReceipt()
        }
    }
    var usesDirectUpload: Bool { uploadBackend == .direct }
    var currentUploadReady: Bool {
        guard let report = environment.report, !environment.checking else { return false }
        return usesDirectUpload ? report.canInspect : report.canUpload
    }
    var hasUploadCredentials: Bool {
        func filled(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !usesDirectUpload && uploadAuthMode == .appleIDPassword {
            return filled(uploadAppleID) && filled(uploadUseKeychainItem ? uploadKeychainItemName : uploadAppSpecificPassword)
        }
        guard filled(uploadAPIKeyID), filled(uploadAPIIssuerID) else { return false }
        if !filled(uploadP8FilePath) { return !usesDirectUpload }
        let file = (uploadP8FilePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        return (!usesDirectUpload || file.lowercased().hasSuffix(".p8")) && FileManager.default.isReadableFile(atPath: file)
    }
    var uploadAuthMode: IPAUploadAuthMode = .appleIDPassword
    var uploadAppleID: String = UserDefaults.standard.string(forKey: "ObfuscatorWorkbench.uploadAppleID") ?? "" {
        didSet { UserDefaults.standard.set(uploadAppleID, forKey: "ObfuscatorWorkbench.uploadAppleID") }
    }
    var uploadAppSpecificPassword: String = ""
    var uploadUseKeychainItem: Bool = false
    var uploadKeychainItemName: String = UserDefaults.standard.string(forKey: "ObfuscatorWorkbench.uploadKeychainItem") ?? "AC_PASSWORD" {
        didSet { UserDefaults.standard.set(uploadKeychainItemName, forKey: "ObfuscatorWorkbench.uploadKeychainItem") }
    }
    var uploadAPIKeyID: String {
        didSet { preferences.set(uploadAPIKeyID, forKey: "ObfuscatorWorkbench.uploadAPIKeyID") }
    }
    var uploadAPIIssuerID: String {
        didSet { preferences.set(uploadAPIIssuerID, forKey: "ObfuscatorWorkbench.uploadAPIIssuerID") }
    }
    var uploadP8FilePath: String {
        didSet { preferences.set(uploadP8FilePath, forKey: "ObfuscatorWorkbench.uploadP8FilePath") }
    }
    var uploadProviderPublicID: String = UserDefaults.standard.string(forKey: "ObfuscatorWorkbench.uploadProviderPublicID") ?? "" {
        didSet { UserDefaults.standard.set(uploadProviderPublicID, forKey: "ObfuscatorWorkbench.uploadProviderPublicID") }
    }
    var uploadTransport: IPAUploadTransport = .httpsDefault
    var uploadThrottleKbpsText: String = ""
    var uploadWaitForProcessing: Bool = false
    var pollingReceipt: String?
    var checkingReceipt = false
    var lastIPAUploadResult: IPAUploadResult? {
        didSet { if lastIPAUploadResult?.deliveryUUID != pollingReceipt { pollingReceipt = nil } }
    }

    // MARK: - Computed Helpers

    var selectedProject: ProjectWorkspace? {
        projects.first { $0.id == selectedProjectId }
    }

    var selectedProfile: ObfuscationProfile? {
        profiles.first { $0.id == selectedProfileId }
    }

    var filteredSymbols: [SymbolCandidate] {
        guard let symbols = scanResult?.symbols else { return [] }
        let query = symbolSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return symbols.filter { sym in
            if let lang = symbolLanguageFilter, sym.language != lang {
                return false
            }
            if let risk = symbolRiskFilter, !sym.riskFlags.contains(risk) {
                return false
            }
            if onlyShowRiskySymbols && sym.riskFlags.isEmpty {
                return false
            }
            if !query.isEmpty {
                let proposed = proposedName(for: sym) ?? ""
                let match = sym.originalName.localizedCaseInsensitiveContains(query)
                    || proposed.localizedCaseInsensitiveContains(query)
                    || (sym.sourceFile?.localizedCaseInsensitiveContains(query) ?? false)
                if !match { return false }
            }
            return true
        }
    }

    var filteredResources: [ScannedResource] {
        guard let resources = scanResult?.resources else { return [] }
        let query = resourceSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return resources.filter { res in
            if let kind = resourceKindFilter, res.kind != kind {
                return false
            }
            if !query.isEmpty && !res.relativePath.localizedCaseInsensitiveContains(query) {
                return false
            }
            return true
        }
    }

    var activeExecutionState: ExecutionPipelineState {
        if selectedSection == .ipaUpload {
            return uploadExecutionState
        }
        return executionStates[selectedExecutionPipeline] ?? ExecutionPipelineState.initial(for: selectedExecutionPipeline)
    }

    var uploadExecutionState: ExecutionPipelineState {
        executionStates[.appStoreUpload] ?? ExecutionPipelineState.initial(for: .appStoreUpload)
    }

    private static let logTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private func formattedLogLine(_ line: BuildLogLine) -> String {
        var segments: [String] = []
        if showLogTimestamps {
            let ts = Self.logTimestampFormatter.string(from: Date(timeIntervalSince1970: line.timestamp))
            segments.append("[\(ts)]")
        }
        let lower = line.text.lowercased()
        switch line.level {
        case .warning:
            if !lower.contains("[warning]") && !lower.contains("warning:") {
                segments.append("[WARNING]")
            }
        case .error:
            if !lower.contains("[error]") && !lower.contains("error:") {
                segments.append("[ERROR]")
            }
        case .info:
            break
        }
        if let stageId = line.stageId, !stageId.isEmpty, !line.text.contains("[\(stageId)]") {
            segments.append("[\(stageId)]")
        }
        segments.append(line.text)
        return segments.joined(separator: " ")
    }

    var filteredBuildLogs: [BuildLogLine] {
        let severityFiltered: [BuildLogLine]
        switch logFilter {
        case .all:
            severityFiltered = buildLogs
        case .infoOnly:
            severityFiltered = buildLogs.filter { !$0.isWarning && !$0.isError }
        case .warningsAndErrors:
            severityFiltered = buildLogs.filter { $0.isWarning || $0.isError }
        case .errorsOnly:
            severityFiltered = buildLogs.filter { $0.isError }
        }

        let stageFiltered: [BuildLogLine]
        if let stageFilter = logStageFilter, !stageFilter.isEmpty {
            stageFiltered = severityFiltered.filter { $0.stageId == stageFilter }
        } else {
            stageFiltered = severityFiltered
        }

        let query = logSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return stageFiltered }

        return stageFiltered.filter { line in
            formattedLogLine(line).localizedCaseInsensitiveContains(query)
        }
    }

    var consoleLogText: String {
        filteredBuildLogs.map { formattedLogLine($0) }.joined(separator: "\n")
    }

    var logSearchMatchCount: Int {
        let query = logSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return 0 }
        let fullText = consoleLogText
        guard !fullText.isEmpty else { return 0 }

        let nsText = fullText as NSString
        var searchRange = NSRange(location: 0, length: nsText.length)
        var count = 0
        while searchRange.location < nsText.length && count < 10_000 {
            let found = nsText.range(of: query, options: [.caseInsensitive], range: searchRange)
            if found.location == NSNotFound || found.length == 0 {
                break
            }
            count += 1
            let nextLocation = NSMaxRange(found)
            searchRange = NSRange(location: nextLocation, length: nsText.length - nextLocation)
        }
        return count
    }

    // MARK: - Init

    init(database testDatabase: ProfileDatabase? = nil, environment: EnvironmentMonitor = EnvironmentMonitor(),
         uploadService: AppStoreUploadService = AppStoreUploadService(), preferences: UserDefaults = .standard,
         languageOverride: String? = ProcessInfo.processInfo.environment["OBF_WORKBENCH_LANG"]) {
        self.environment = environment
        self.appStoreUploadService = uploadService
        self.preferences = preferences
        self.appLanguage = languageOverride.flatMap(AppLanguage.parse)
            ?? preferences.string(forKey: Self.languageDefaultsKey).flatMap(AppLanguage.parse)
            ?? AppLanguage.detectSystemDefault()
        self.uploadAPIKeyID = preferences.string(forKey: "ObfuscatorWorkbench.uploadAPIKeyID") ?? ""
        self.uploadAPIIssuerID = preferences.string(forKey: "ObfuscatorWorkbench.uploadAPIIssuerID") ?? ""
        self.uploadP8FilePath = preferences.string(forKey: "ObfuscatorWorkbench.uploadP8FilePath") ?? ""
        let db: ProfileDatabase
        var startupError: String?
        do {
            db = try testDatabase ?? ProfileDatabase(path: ResourceLocator.defaultDatabaseURL().path)
        } catch {
            startupError = error.localizedDescription
            db = (try? ProfileDatabase.inMemory()) ?? {
                fatalError("Unable to open SQLite database: \(error)")
            }()
        }
        self.database = db
        self.snapshotManager = SnapshotManager(database: db)
        self.vocabEngine = VocabularyEngine(database: db)
        self.sourceCoordinator = SourceObfuscationCoordinator(database: db)
        self.ipaCoordinator = BinaryIPAPipelineCoordinator(database: db)
        reloadAllFromDatabase()
        if let startupError { self.errorMessage = tr("desk.couldNotSave") + " " + redacted(startupError) }
        ensureBuiltinVocabularyLoaded()
    }

    // MARK: - Database & Bootstrap

    func reloadAllFromDatabase() {
        do {
            projects = try database.listProjects()
            if selectedProjectId == nil || !projects.contains(where: { $0.id == selectedProjectId }) {
                selectedProjectId = projects.first?.id
            } else {
                reloadProjectScopedData()
            }
            vocabPacks = try database.listVocabPacks()
            savedAuditRecords = try database.listAuditReports()
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    private func ensureBuiltinVocabularyLoaded() {
        do {
            _ = try vocabEngine.loadDefaultVocabulary()
            vocabPacks = try database.listVocabPacks()
            refreshVocabSummary(packName: editingProfile?.options.vocabularyPackName ?? VocabularyEngine.builtinPackName)
        } catch {
            // Non-fatal if resources are missing in partial environment
        }
    }

    func refreshVocabSummary(packName: String) {
        do {
            let rows = try database.listVocabTokens(packName: packName)
            var counts: [VocabRole: Int] = [:]
            for role in VocabRole.allCases {
                counts[role] = rows.filter { $0.role == role.rawValue }.count
            }
            vocabTokensSummary = counts
        } catch {
            vocabTokensSummary = [:]
        }
    }

    private func handleProjectSelectionChanged() {
        resetTaskContext()
        reloadProjectScopedData()
    }

    func syncDefaultExecutionPipelineForProject() {
        guard let project = selectedProject else { return }
        if project.projectKind == .ipaOnly || project.rootPath.lowercased().hasSuffix(".ipa") {
            selectedExecutionPipeline = .ipaObfuscation
        } else if selectedExecutionPipeline == .ipaObfuscation {
            selectedExecutionPipeline = .sourceObfuscation
        }
    }

    private func reloadProjectScopedData() {
        guard let projectId = selectedProjectId else {
            profiles = []
            selectedProfileId = nil
            snapshots = []
            whitelistRules = []
            savedMappings = []
            return
        }
        do {
            profiles = try database.listProfiles(projectId: projectId)
            if selectedProfileId == nil || !profiles.contains(where: { $0.id == selectedProfileId }) {
                selectedProfileId = profiles.first?.id
            } else {
                handleProfileSelectionChanged()
            }
            snapshots = try database.listSnapshots(projectId: projectId)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    private func handleProfileSelectionChanged() {
        editingProfile = selectedProfile
        if let profile = selectedProfile {
            if profile.channel == .ipa {
                ipaObfuscateJS = profile.options.obfuscateJS
                ipaMutateImages = profile.options.mutateImages
                ipaImageMutationMode = profile.options.imageMutationMode
                ipaMutateMediaFiles = profile.options.mutateMediaFiles
            }
            symbolicationProfileId = profile.id
            auditComplianceTier = profile.complianceTier
            loadProfileScopedData(profileId: profile.id)
            refreshVocabSummary(packName: profile.options.vocabularyPackName)
        } else {
            whitelistRules = []
            savedMappings = []
            proposedPlanPreview = [:]
        }
    }

    private func loadProfileScopedData(profileId: String) {
        do {
            whitelistRules = try database.listWhitelistRules(profileId: profileId)
            savedMappings = try database.listSymbolMappings(profileId: profileId, includeExcluded: true)
            if let projectId = selectedProjectId {
                snapshots = try database.listSnapshots(projectId: projectId)
            }
            rebuildProposedPlanPreview()
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Project & Profile Actions

    var canReselectInput: Bool {
        guard let errorMessage, !processingLocked, !showProfileEditor, !showNewProfileSheet else { return false }
        let keys = ["desk.missing", "desk.ipaMissing", "desk.invalid", "desk.badPackage", "desk.packageChanged"]
        guard keys.contains(where: { tr($0) == errorMessage }) else { return false }
        return [.projectsAndProfiles, .symbolAndResourceReview, .ipaUpload].contains(selectedSection)
    }

    func reselectInput() async {
        guard canReselectInput else { return }
        switch selectedSection {
        case .symbolAndResourceReview: await promptAndScanProject()
        case .ipaUpload:
            guard let file = MacPanels.chooseFile(title: tr("upload.chooseIPA"), extensions: ["ipa"]) else { return }
            uploadIPAPath = file.path
            await inspectUploadIPA()
        default: await promptAndAddProject()
        }
    }

    func promptAndAddProject() async {
        guard !processingLocked, !showProfileEditor, let url = MacPanels.chooseProjectOrIPA(title: tr("desk.open")) else { return }
        await openInput(url)
    }

    func scanOrPromptProject() async {
        if selectedProject != nil {
            await scanActiveProject()
            return
        }
        await promptAndScanProject()
    }

    func promptAndScanProject() async {
        guard let url = MacPanels.chooseProjectOrIPA(title: tr("review.chooseTarget")) else { return }
        await loadAndScanProject(at: url)
    }

    func loadAndScanProject(at url: URL) async {
        if await addProject(at: url) {
            await scanActiveProject()
        }
    }

    func promptSourceProjectForExecution() async {
        guard let url = MacPanels.chooseDirectory(title: tr("exec.chooseSourceDir"), prompt: tr("common.select")) else { return }
        if await addProject(at: url) { selectedExecutionPipeline = .sourceObfuscation }
    }

    func openInput(_ url: URL) async {
        guard !processingLocked, !showProfileEditor, !showNewProfileSheet else { return }
        selectedSection = .projectsAndProfiles
        await addProject(at: url)
    }

    @discardableResult
    func addProject(at url: URL) async -> Bool {
        guard !processingLocked, !showProfileEditor, !showNewProfileSheet else { return false }
        clearAlerts()
        let standardized = url.standardizedFileURL
        var isDir: ObjCBool = false
        let ext = standardized.pathExtension.lowercased()
        guard url.isFileURL, FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir) else {
            selectedProjectId = nil
            errorMessage = tr(ext == "ipa" ? "desk.ipaMissing" : "desk.missing")
            return false
        }
        let isIPA = !isDir.boolValue && ext == "ipa"
        guard isIPA || (isDir.boolValue && !["app", "ipa", "framework", "bundle"].contains(ext) && standardized.path != "/") else {
            selectedProjectId = nil
            errorMessage = tr("desk.invalid")
            return false
        }
        let container = ["xcodeproj", "xcworkspace"].contains(ext)
        let effectiveRootURL = container ? standardized.deletingLastPathComponent() : standardized
        guard isIPA || OutputPolicy.validSourceRoot(effectiveRootURL.path) else {
            selectedProjectId = nil
            errorMessage = tr("desk.invalid")
            return false
        }
        let detectedKind: ProjectKind = isIPA ? .ipaOnly : languageCoordinator.detectWorkspaceKind(in: effectiveRootURL)
        let channel: ObfuscationChannel = isIPA ? .ipa : .source

        do {
            let (project, profile) = try database.ensureProjectAndProfile(
                profileId: nil,
                projectPath: effectiveRootURL.path,
                projectKind: detectedKind,
                channel: channel
            )
            var updatedProj = project
            updatedProj.projectKind = detectedKind
            updatedProj.updatedAt = Int64(Date().timeIntervalSince1970)
            try database.upsertProject(updatedProj)

            projects = try database.listProjects()
            let reopening = selectedProjectId == updatedProj.id
            let previous = reopening ? selectedProfile : nil
            selectedProjectId = updatedProj.id
            if reopening {
                // ensureProjectAndProfile can recreate a deleted default without
                // changing the project ID, so the property observer won't reload it.
                resetTaskContext()
                reloadProjectScopedData()
            }
            if previous?.channel != channel { selectedProfileId = profile.id }
            sourceContainerPath = container ? standardized.path : nil
            if container { buildProjectPath = standardized.path }
            return true
        } catch {
            selectedProjectId = nil
            errorMessage = redacted(error.localizedDescription)
            return false
        }
    }

    func deleteProject(_ project: ProjectWorkspace) {
        clearAlerts()
        do {
            try database.deleteProject(id: project.id)
            reloadAllFromDatabase()
            statusMessage = trf("desk.removedRecent", project.name)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func redetectSelectedProjectKind() {
        guard var project = selectedProject else { return }
        clearAlerts()
        let url = URL(fileURLWithPath: project.rootPath)
        let kind: ProjectKind = project.rootPath.lowercased().hasSuffix(".ipa")
            ? .ipaOnly
            : languageCoordinator.detectWorkspaceKind(in: url)
        project.projectKind = kind
        project.updatedAt = Int64(Date().timeIntervalSince1970)
        do {
            try database.upsertProject(project)
            projects = try database.listProjects()
            statusMessage = trf("desk.detected", kind.localizedTitle(in: appLanguage))
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func createProfileFromSheet() {
        guard let project = selectedProject else { return }
        clearAlerts()
        let cleanName = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "\(tr("sheet.profileName")) \(profiles.count + 1)" : cleanName
        let cleanSeed = newProfileSeed.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalSeed = cleanSeed.isEmpty ? String(UUID().uuidString.prefix(8)).lowercased() : cleanSeed
        let profileId = "prof-\(UUID().uuidString.prefix(8).lowercased())"

        var options = newPreset?.template.options ?? ObfuscationOptions()
        if newProfileChannel == .ipa {
            options.namingStrategy = .equalLengthRandom
        }

        let profile = ObfuscationProfile(
            id: profileId,
            projectId: project.id,
            name: finalName,
            channel: newProfileChannel,
            workspaceMode: newProfileMode,
            complianceTier: newProfileTier,
            runtimeMode: newProfileRuntime,
            randomSeed: finalSeed,
            reuseFixedMapping: true,
            llvmPassConfig: nil,
            options: options
        )

        do {
            try database.upsertProfile(profile)
            profiles = try database.listProfiles(projectId: project.id)
            selectedProfileId = profile.id
            newPreset = nil
            showNewProfileSheet = false
            newProfileName = ""
            newProfileSeed = String(UUID().uuidString.prefix(8)).lowercased()
            statusMessage = tr("desk.saved")
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func prepareNewProfile() {
        guard !processingLocked, selectedProject != nil, !showProfileEditor, !showNewProfileSheet else { return }
        clearAlerts()
        newProfileName = ""
        newProfileSeed = String(UUID().uuidString.prefix(8)).lowercased()
        selectNewPreset(projectIsIPA ? .ipaQuick : .safeMinimal)
        showNewProfileSheet = true
    }

    // A writable key path avoids Swift 6.3's IRGen crash when converting
    // the main-actor method directly to a SwiftUI Binding setter.
    var presetSelection: ProfilePreset {
        get { newPreset ?? (projectIsIPA ? .ipaQuick : .safeMinimal) }
        set { selectNewPreset(newValue) }
    }

    func selectNewPreset(_ preset: ProfilePreset) {
        newPreset = preset
        let profile = preset.template
        newProfileChannel = profile.channel
        newProfileMode = profile.workspaceMode
        newProfileTier = profile.complianceTier
        newProfileRuntime = profile.runtimeMode
    }

    func openProfileEditor() {
        guard !processingLocked, !showNewProfileSheet, selectedProfile != nil else { return }
        clearAlerts()
        profileDraft = selectedProfile
        showProfileEditor = true
    }

    func cancelProfileEditor() {
        guard !processingLocked else { return }
        profileDraft = nil
        showProfileEditor = false
        if let profile = selectedProfile { refreshVocabSummary(packName: profile.options.vocabularyPackName) }
        clearAlerts()
    }

    func commitProfileDraft() {
        guard !processingLocked, var draft = profileDraft, draft.id == selectedProfileId, draft.projectId == selectedProjectId else { return }
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.randomSeed = draft.randomSeed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.name.isEmpty, !draft.randomSeed.isEmpty else { errorMessage = tr("desk.profileRequired"); return }
        clearAlerts()
        do {
            try database.upsertProfile(draft)
            if let index = profiles.firstIndex(where: { $0.id == draft.id }) { profiles[index] = draft }
            let didChange = editingProfile != draft
            editingProfile = draft
            if didChange {
                clearPreview()
                clearCompletedTask()
                if draft.channel == .ipa {
                    ipaMutateImages = draft.options.mutateImages
                    ipaObfuscateJS = draft.options.obfuscateJS
                    ipaImageMutationMode = draft.options.imageMutationMode
                    ipaMutateMediaFiles = draft.options.mutateMediaFiles
                }
                auditComplianceTier = draft.complianceTier
                refreshVocabSummary(packName: draft.options.vocabularyPackName)
            }
            profileDraft = nil
            showProfileEditor = false
            lastSavedTimestamp = Date()
            statusMessage = tr("desk.saved")
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func duplicateSelectedProfile() {
        guard let source = editingProfile ?? selectedProfile else { return }
        clearAlerts()
        var copy = source
        copy.id = "prof-\(UUID().uuidString.prefix(8).lowercased())"
        copy.name = "\(source.name) Copy"
        copy.randomSeed = String(UUID().uuidString.prefix(8)).lowercased()
        copy.createdAt = Int64(Date().timeIntervalSince1970)
        do {
            try database.upsertProfile(copy)
            if let projectId = selectedProjectId {
                profiles = try database.listProfiles(projectId: projectId)
            }
            selectedProfileId = copy.id
            statusMessage = tr("desk.saved")
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func deleteProfile(_ profile: ObfuscationProfile) {
        clearAlerts()
        do {
            try database.deleteProfile(id: profile.id)
            reloadProjectScopedData()
            statusMessage = trf("desk.removedProfile", profile.name)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func randomizeEditingSeed() {
        profileDraft?.randomSeed = String(UUID().uuidString.prefix(8)).lowercased()
    }

    // MARK: - Snapshots & Rollback

    func createManualSnapshot() async {
        guard let project = selectedProject, let profile = editingProfile ?? selectedProfile else {
            errorMessage = tr("exec.selectSourceProfile")
            return
        }
        guard !project.rootPath.lowercased().hasSuffix(".ipa") else {
            errorMessage = tr("desk.noBackup")
            return
        }
        clearAlerts()
        isBusy = true
        busyMessage = tr("desk.backingUp")
        defer { isBusy = false; busyMessage = "" }

        let projectURL = URL(fileURLWithPath: project.rootPath)
        let backupRoot = ResourceLocator.defaultDatabaseURL()
            .deletingLastPathComponent()
            .appendingPathComponent("Snapshots", isDirectory: true)
        let snapManager = self.snapshotManager

        do {
            let record = try await Task.detached(priority: .userInitiated) {
                try snapManager.createSnapshot(
                    projectDir: projectURL,
                    projectId: project.id,
                    profileId: profile.id,
                    backupRoot: backupRoot
                )
            }.value
            snapshots = try database.listSnapshots(projectId: project.id)
            statusMessage = trf("desk.backupDone", record.id)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func rollbackSnapshot(_ snapshot: SnapshotRecord) async {
        clearAlerts()
        isBusy = true
        busyMessage = tr("desk.restoring")
        defer { isBusy = false; busyMessage = "" }

        let snapManager = self.snapshotManager
        do {
            let restored = try await Task.detached(priority: .userInitiated) {
                try snapManager.rollback(snapshotId: snapshot.id)
            }.value
            clearPreview()
            clearCompletedTask()
            statusMessage = trf("desk.restored", restored.id)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Whitelist Rules

    func addWhitelistRule(scope: WhitelistScope, pattern: String, isWildcard: Bool, note: String?) {
        guard let profileId = selectedProfileId else { return }
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        clearAlerts()
        let rule = WhitelistRule(
            profileId: profileId,
            scope: scope,
            pattern: trimmed,
            isWildcard: isWildcard || trimmed.contains("*"),
            note: note?.isEmpty == true ? nil : note
        )
        do {
            try database.insertWhitelistRule(rule)
            whitelistRules = try database.listWhitelistRules(profileId: profileId)
            syncWhitelistExclusionsIntoScanResult()
            rebuildProposedPlanPreview()
            statusMessage = trf("desk.ruleAdded", trimmed)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func deleteWhitelistRule(_ rule: WhitelistRule) {
        guard let id = rule.id, let profileId = selectedProfileId else { return }
        clearAlerts()
        do {
            try database.deleteWhitelistRule(id: id)
            whitelistRules = try database.listWhitelistRules(profileId: profileId)
            syncWhitelistExclusionsIntoScanResult()
            rebuildProposedPlanPreview()
            statusMessage = trf("desk.ruleRemoved", rule.pattern)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Vocabulary Extraction

    func promptAndExtractVocabulary(packName: String) async {
        guard let dir = MacPanels.chooseDirectory(title: tr("vocab.extractGroup"), prompt: tr("vocab.chooseAndExtract")) else {
            return
        }
        let cleanPack = packName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPack = cleanPack.isEmpty ? "custom_\(dir.lastPathComponent.lowercased())" : cleanPack

        clearAlerts()
        isBusy = true
        busyMessage = trf("desk.vocabBusy", dir.lastPathComponent)
        defer { isBusy = false; busyMessage = "" }

        let engine = self.vocabEngine
        do {
            let records = try await Task.detached(priority: .userInitiated) {
                try engine.extractVocabulary(from: dir, packName: targetPack)
            }.value
            vocabPacks = try database.listVocabPacks()
            profileDraft?.options.vocabularyPackName = targetPack
            refreshVocabSummary(packName: targetPack)
            statusMessage = trf("desk.vocabSaved", records.count, targetPack)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Symbol & Resource Scanning

    func scanActiveProject() async {
        guard !processingLocked, !showProfileEditor, !showNewProfileSheet else { return }
        guard let project = selectedProject else {
            errorMessage = tr("desk.open")
            return
        }
        clearAlerts()
        clearPreview()
        guard FileManager.default.fileExists(atPath: project.rootPath) else {
            errorMessage = tr(projectIsIPA ? "desk.ipaMissing" : "desk.missing")
            return
        }
        isBusy = true
        busyMessage = tr("review.scan")
        defer { isBusy = false; busyMessage = "" }

        let context = contextID
        let inputURL = URL(fileURLWithPath: project.rootPath)
        let isIPA = project.projectKind == .ipaOnly || project.rootPath.lowercased().hasSuffix(".ipa")
        let ipaCoord = self.ipaCoordinator
        let langCoord = self.languageCoordinator

        do {
            let result: ScanResult
            if isIPA {
                result = try await Task.detached(priority: .userInitiated) {
                    try ipaCoord.inspectIPA(at: inputURL)
                }.value
            } else {
                result = try await langCoord.scan(in: inputURL)
            }
            guard context == contextID else { return }
            self.scanResult = result
            syncWhitelistExclusionsIntoScanResult()
            rebuildProposedPlanPreview()
            statusMessage = nil
        } catch {
            if context == contextID { errorMessage = redacted(error.localizedDescription) }
        }
    }

    private func syncWhitelistExclusionsIntoScanResult() {
        guard var current = scanResult else { return }
        let engine = WhitelistEngine(rules: whitelistRules)
        for i in current.symbols.indices {
            let sym = current.symbols[i]
            current.symbols[i].excluded = engine.isSymbolWhitelisted(
                name: sym.originalName,
                kind: sym.kind,
                sourceFile: sym.sourceFile
            )
        }
        scanResult = current
    }

    func rebuildProposedPlanPreview() {
        guard let scanResult, let profile = editingProfile ?? selectedProfile else {
            proposedPlanPreview = [:]
            return
        }
        do {
            let plan = try languageCoordinator.buildTransformPlan(
                for: profile,
                scanResult: scanResult,
                existingMappings: profile.reuseFixedMapping ? savedMappings : [],
                whitelistRules: whitelistRules,
                vocabularyEngine: vocabEngine
            )
            var map: [String: String] = [:]
            for entry in plan.symbolMappings {
                let key = "\(entry.language.rawValue):\(entry.symbolKind.rawValue):\(entry.originalName)"
                map[key] = entry.obfuscatedName
            }
            proposedPlanPreview = map
            if let id = selectedSymbolID { loadPreviewForSymbol(id: id) }
        } catch {
            proposedPlanPreview = [:]
        }
    }

    func proposedName(for symbol: SymbolCandidate) -> String? {
        let key = "\(symbol.language.rawValue):\(symbol.kind.rawValue):\(symbol.originalName)"
        return proposedPlanPreview[key] ?? symbol.proposedName
    }

    func toggleSymbolExcluded(_ symbol: SymbolCandidate) {
        guard let profileId = selectedProfileId else { return }
        clearAlerts()
        let scope = whitelistScope(for: symbol.kind)
        do {
            if symbol.excluded {
                // Remove matching exact whitelist rule(s)
                let matching = whitelistRules.filter { $0.scope == scope && $0.pattern == symbol.originalName }
                for rule in matching {
                    if let ruleId = rule.id {
                        try database.deleteWhitelistRule(id: ruleId)
                    }
                }
                if let existing = try database.existingMapping(
                    profileId: profileId,
                    language: symbol.language,
                    kind: symbol.kind,
                    originalName: symbol.originalName
                ) {
                    var updated = existing
                    updated.excluded = false
                    try database.upsertSymbolMapping(updated)
                }
            } else {
                // Add exact whitelist rule so both SourceObfuscationCoordinator and BinaryIPAPipeline respect it
                let already = whitelistRules.contains { $0.scope == scope && $0.pattern == symbol.originalName }
                if !already {
                    try database.insertWhitelistRule(WhitelistRule(
                        profileId: profileId,
                        scope: scope,
                        pattern: symbol.originalName,
                        isWildcard: false,
                        note: "Excluded in Symbol Review"
                    ))
                }
                if let existing = try database.existingMapping(
                    profileId: profileId,
                    language: symbol.language,
                    kind: symbol.kind,
                    originalName: symbol.originalName
                ) {
                    var updated = existing
                    updated.excluded = true
                    try database.upsertSymbolMapping(updated)
                }
            }
            loadProfileScopedData(profileId: profileId)
            syncWhitelistExclusionsIntoScanResult()
            rebuildProposedPlanPreview()
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func isResourceWhitelisted(_ relativePath: String) -> Bool {
        WhitelistEngine(rules: whitelistRules).isPathWhitelisted(relativePath)
    }

    func toggleResourceWhitelisted(_ resource: ScannedResource) {
        guard let profileId = selectedProfileId else { return }
        clearAlerts()
        do {
            if isResourceWhitelisted(resource.relativePath) {
                let matching = whitelistRules.filter {
                    ($0.scope == .resource || $0.scope == .file) && $0.pattern == resource.relativePath
                }
                for rule in matching {
                    if let ruleId = rule.id {
                        try database.deleteWhitelistRule(id: ruleId)
                    }
                }
            } else {
                try database.insertWhitelistRule(WhitelistRule(
                    profileId: profileId,
                    scope: .resource,
                    pattern: resource.relativePath,
                    isWildcard: false,
                    note: "Excluded in Resource Review"
                ))
            }
            whitelistRules = try database.listWhitelistRules(profileId: profileId)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    private func loadPreviewForSymbol(id: String) {
        guard let symbol = scanResult?.symbols.first(where: { $0.id == id }) else { return }
        guard let sourceRel = symbol.sourceFile else {
            previewTitle = "\(symbol.originalName) (no source file)"
            previewText = "// Symbol: \(symbol.originalName)\n// Language: \(symbol.language.rawValue)\n// Kind: \(symbol.kind.rawValue)"
            previewLanguageHint = symbol.language.rawValue
            previewHighlightedLine = nil
            previewImage = nil
            return
        }
        loadFilePreview(relativePath: sourceRel, line: symbol.sourceLine, titlePrefix: "\(symbol.originalName) — ")
    }

    private func loadPreviewForResource(relativePath: String) {
        loadFilePreview(relativePath: relativePath, line: nil, titlePrefix: "")
    }

    private func loadFilePreview(relativePath: String, line: Int?, titlePrefix: String) {
        guard let project = selectedProject else { return }
        let rootURL = URL(fileURLWithPath: project.rootPath)
        let candidateURL: URL
        if relativePath.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: relativePath)
        } else {
            candidateURL = rootURL.appendingPathComponent(relativePath)
        }

        previewTitle = "\(titlePrefix)\(relativePath)" + (line.map { ":\($0)" } ?? "")
        previewHighlightedLine = line
        previewLanguageHint = candidateURL.pathExtension.lowercased()

        let imgExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]
        if imgExts.contains(candidateURL.pathExtension.lowercased()), let img = NSImage(contentsOf: candidateURL) {
            previewImage = img
            previewText = ""
            return
        }

        previewImage = nil
        if let content = try? String(contentsOf: candidateURL, encoding: .utf8) {
            previewText = content
            previewObfuscatedText = computeLiveObfuscatedPreview(
                originalSource: content,
                pathExtension: candidateURL.pathExtension.lowercased()
            )
        } else if let data = try? Data(contentsOf: candidateURL) {
            if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
               let xmlData = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
               let xmlText = String(data: xmlData, encoding: .utf8) {
                previewText = xmlText
                previewObfuscatedText = xmlText
                previewLanguageHint = "xml"
            } else {
                previewText = tr("desk.binaryPreview") + "\n" + relativePath
                previewObfuscatedText = previewText
            }
        } else {
            previewText = tr("desk.failedImport") + "\n" + candidateURL.path
            previewObfuscatedText = previewText
        }
    }

    private func computeLiveObfuscatedPreview(
        originalSource: String,
        pathExtension: String
    ) -> String {
        // A preview must reflect the current rules, even after a previous copy was created.
        var typeMap: [String: String] = [:]
        var methodMap: [String: String] = [:]
        var propMap: [String: String] = [:]
        var localMap: [String: String] = [:]

        if let symbols = scanResult?.symbols {
            for sym in symbols where !sym.excluded {
                guard let obf = proposedName(for: sym), obf != sym.originalName else { continue }
                switch sym.kind {
                case .class, .protocol, .enum: typeMap[sym.originalName] = obf
                case .method:
                    let base = sym.originalName.split(separator: "(").first.map(String.init) ?? sym.originalName
                    let obfBase = obf.split(separator: "(").first.map(String.init) ?? obf
                    methodMap[base] = obfBase
                case .property: propMap[sym.originalName] = obf
                case .localVar: localMap[sym.originalName] = obf
                case .macro: break
                }
            }
        }

        if pathExtension == "swift" {
            let rewriter = SwiftSourceRewriter()
            let input = SwiftRewriteInput(
                typeRenameMap: typeMap,
                methodRenameMap: methodMap,
                propertyRenameMap: propMap,
                localVarRenameMap: localMap,
                stripComments: editingProfile?.options.stripComments ?? false,
                syncCodableCodingKeys: false
            )
            return rewriter.rewrite(source: originalSource, typesInFile: [], input: input).code
        } else if ["h", "m", "mm", "c", "cpp"].contains(pathExtension) {
            let rewriter = ObjCCSourceRewriter()
            let input = ObjCCRewriteInput(
                classRenameMap: typeMap,
                selectorRenameMap: methodMap,
                propertyRenameMap: propMap,
                cFunctionRenameMap: methodMap,
                localVarRenameMap: localMap,
                macroRenameMap: [:],
                stripComments: editingProfile?.options.stripComments ?? false
            )
            return rewriter.rewrite(source: originalSource, input: input)
        }
        return originalSource
    }

    // MARK: - Portable Profile & Mapping Export / Import

    func exportActiveProfileBundle() {
        guard let profile = editingProfile ?? selectedProfile else {
            errorMessage = tr("projects.noProfileSelected")
            return
        }
        clearAlerts()
        let defaultName = "\(profile.name.replacingOccurrences(of: " ", with: "_"))_profile.json"
        guard let saveURL = MacPanels.saveFile(
            title: tr("projects.exportProfile"),
            defaultName: defaultName,
            extensionName: "json"
        ) else { return }

        do {
            let data = try database.exportPortableProfile(profileId: profile.id)
            try data.write(to: saveURL, options: [.atomic])
            statusMessage = "\(tr("projects.exportProfile")): \(saveURL.path)"
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func importProfileBundle() {
        clearAlerts()
        guard let inURL = MacPanels.chooseFile(
            title: tr("projects.importProfile"),
            extensions: ["json"]
        ) else { return }

        do {
            let data = try Data(contentsOf: inURL)
            let imported = try database.importPortableProfile(data: data, intoProjectId: selectedProjectId)
            reloadAllFromDatabase()
            selectedProjectId = imported.projectId
            selectedProfileId = imported.id
            statusMessage = "\(tr("projects.importProfile")): \(imported.name) (\(imported.id))"
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func exportActiveMappings(asCSV: Bool) {
        guard let profile = selectedProfile else { return }
        clearAlerts()
        let ext = asCSV ? "csv" : "json"
        let defaultName = "\(profile.name.replacingOccurrences(of: " ", with: "_"))_mappings.\(ext)"
        guard let saveURL = MacPanels.saveFile(
            title: asCSV ? tr("review.exportMappingsCSV") : tr("review.exportMappingsJSON"),
            defaultName: defaultName,
            extensionName: ext
        ) else { return }

        do {
            let symMappings = try database.listSymbolMappings(profileId: profile.id, includeExcluded: true)
            let resMappings = try database.listResourceMappings(profileId: profile.id)
            if asCSV {
                var lines = ["category,language_or_kind,original,obfuscated,excluded,source_file"]
                for m in symMappings {
                    let row = ["symbol", "\(m.language.rawValue):\(m.symbolKind.rawValue)", m.originalName, m.obfuscatedName, m.excluded ? "true" : "false", m.sourceFile ?? ""]
                        .map { field in
                            (field.contains(",") || field.contains("\"")) ? "\"\(field.replacingOccurrences(of: "\"", with: "\"\""))\"" : field
                        }.joined(separator: ",")
                    lines.append(row)
                }
                for r in resMappings {
                    let row = ["resource", r.resourceKind.rawValue, r.originalPath, r.obfuscatedPath, "false", ""]
                        .map { field in
                            (field.contains(",") || field.contains("\"")) ? "\"\(field.replacingOccurrences(of: "\"", with: "\"\""))\"" : field
                        }.joined(separator: ",")
                    lines.append(row)
                }
                try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: saveURL, options: [.atomic])
            } else {
                struct MappingExport: Codable {
                    let profileId: String
                    let profileName: String
                    let symbols: [SymbolMappingEntry]
                    let resources: [ResourceMappingEntry]
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(MappingExport(profileId: profile.id, profileName: profile.name, symbols: symMappings, resources: resMappings))
                try data.write(to: saveURL, options: [.atomic])
            }
            statusMessage = "\(asCSV ? tr("review.exportMappingsCSV") : tr("review.exportMappingsJSON")): \(saveURL.path)"
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Execution Pipeline Progress Wiring

    private enum PipelineStreamItem: Sendable {
        case progress(ExecutionProgressEvent)
        case log(BuildLogLine)
    }

    private func applyExecutionEvent(_ raw: ExecutionProgressEvent) {
        var event = raw
        event.detailText = raw.detailText.map(redacted)
        event.metricsSummary = raw.metricsSummary.map(redacted)
        event.logMessage = raw.logMessage.map(redacted)
        var state = executionStates[event.pipeline] ?? ExecutionPipelineState.initial(for: event.pipeline)
        state.apply(event)
        executionStates[event.pipeline] = state

        if isBusy, let stage = state.stages.first(where: { $0.id == event.stageId }) {
            busyMessage = tr(stage.titleKey)
        }

        if let rawMessage = event.logMessage, !rawMessage.isEmpty {
            let formattedText: String
            let level: BuildLogLevel
            switch event.logLevel ?? .info {
            case .stage:
                formattedText = "[STAGE] \(rawMessage)"
                level = .info
            case .success:
                formattedText = "[SUCCESS] \(rawMessage)"
                level = .info
            case .warning:
                formattedText = rawMessage.lowercased().contains("[warning]") || rawMessage.lowercased().contains("warning:")
                    ? rawMessage
                    : "[WARNING] \(rawMessage)"
                level = .warning
            case .error:
                formattedText = rawMessage.lowercased().contains("[error]") || rawMessage.lowercased().contains("error:")
                    ? rawMessage
                    : "[ERROR] \(rawMessage)"
                level = .error
            case .info:
                formattedText = rawMessage
                level = .info
            }
            appendBuildLog(
                BuildLogLine(
                    text: formattedText,
                    stream: .system,
                    level: level,
                    timestamp: event.timestamp,
                    stageId: event.stageId,
                    pipeline: event.pipeline
                )
            )
        }
    }

    // MARK: - Explicit processing requests

    func execute(_ job: WorkRequest) async {
        guard !processingLocked, !showProfileEditor, !showNewProfileSheet else { return }
        if job.includesBuild || job.pipeline == .ipaObfuscation || selectedProfile?.runtimeMode == .standaloneSDK {
            let originalContext = contextID
            await environment.ensureChecked()
            guard originalContext == contextID, !processingLocked, !showProfileEditor, !showNewProfileSheet else { return }
        }
        clearAlerts()
        if missingRequirement(for: job) != nil {
            environment.showDetails = true
            return
        }
        if let key = issue(for: job) {
            errorMessage = tr(key)
            return
        }
        if job.pipeline == .sourceObfuscation, editsOriginal {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = tr("desk.modify")
            alert.informativeText = tr("desk.modifyNote") + "\n\n" + (selectedProject?.rootPath ?? "")
            alert.addButton(withTitle: tr("common.cancel"))
            alert.addButton(withTitle: tr("desk.modify"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }

        let context = contextID
        runningJob = job
        lastJob = job
        jobPhase = .processing
        jobStarted = Date()
        jobError = nil
        jobTechnicalDetail = nil
        failedDuringCheck = false
        jobCheckSummary = nil
        lastJobPaths = []
        lastBuildResult = nil
        lastIPAResult = nil
        lastSourceSummary = nil
        uploadIPAPath = ""
        showTaskLog = false
        beginLogScope(upload: false)
        selectedExecutionPipeline = job.pipeline
        selectedSection = .executeAndBuild
        if !checkInputsAreManual { setCheckInputs(target: "") }

        defer {
            runningJob = nil
            if context == contextID {
                failedDuringCheck = jobPhase == .checking && errorMessage != nil
                if let message = errorMessage {
                    let known = ["desk.conflict", "desk.overlap", "desk.noIPA", "desk.badMap", "desk.missing",
                                 "desk.scheme", "desk.ipaMissing", "desk.readPermissions", "desk.pickSource", "desk.certRequired"]
                    if known.contains(where: { tr($0) == message }) {
                        jobError = message
                    } else {
                        let fallback = selectedExecutionPipeline == .xcodeBuildExport ? "desk.buildFailed"
                            : selectedExecutionPipeline == .ipaObfuscation ? "desk.ipaFailed" : "desk.sourceFailed"
                        jobError = tr(failedDuringCheck ? "desk.failureCheck" : fallback)
                        jobTechnicalDetail = redacted(message)
                    }
                }
                jobPhase = jobError == nil ? .finished : .failed
                clearAlerts()
            }
        }
        switch job.pipeline {
        case .sourceObfuscation:
            // The source coordinator already performs a scan. Preview remains optional.
            await runSourceObfuscation()
            guard context == contextID, errorMessage == nil else { return }
            guard let summary = lastSourceSummary, FileManager.default.fileExists(atPath: summary.outputPath) else {
                errorMessage = tr("desk.missing")
                return
            }
            lastJobPaths.append(summary.outputPath)
            if !editsOriginal { sourceOutputDirectory = OutputPolicy.proposed(sourceOutputDirectory) }
        case .ipaObfuscation:
            await runIPAObfuscation()
            guard context == contextID, errorMessage == nil else { return }
            guard let ipa = lastIPAResult, FileManager.default.fileExists(atPath: ipa.outputIPAPath) else {
                errorMessage = tr("desk.noIPA")
                return
            }
            lastJobPaths.append(ipa.outputIPAPath)
            ipaOutputPath = OutputPolicy.proposed(ipaOutputPath, file: true)
        case .xcodeBuildExport: break
        case .appStoreUpload: return
        }
        if job.includesBuild {
            selectedExecutionPipeline = .xcodeBuildExport
            let input = job.pipeline == .sourceObfuscation
                ? copiedBuildInput(in: lastSourceSummary?.outputPath ?? "")
                : buildProjectPath
            if let key = OutputPolicy.issue(input: input, destination: buildOutputDirectory) {
                errorMessage = tr(key)
                return
            }
            do {
                let fm = FileManager.default
                let url = URL(fileURLWithPath: buildOutputDirectory, isDirectory: true)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
            } catch {
                errorMessage = OutputPolicy.exists(buildOutputDirectory) ? tr("desk.conflict") : redacted(error.localizedDescription)
                return
            }
            await runXcodeBuildExport(projectPath: input)
            guard context == contextID else { return }
            buildOutputDirectory = OutputPolicy.proposed(buildOutputDirectory)
            guard errorMessage == nil else { return }
            guard let result = lastBuildResult, result.succeeded, let ipa = result.ipaPath, FileManager.default.fileExists(atPath: ipa) else {
                errorMessage = lastBuildResult?.errors.last.map(redacted) ?? tr("desk.noIPA")
                return
            }
            lastJobPaths.append(ipa)
        }
        guard let target = lastJobPaths.last, FileManager.default.fileExists(atPath: target) else {
            errorMessage = tr("desk.missing")
            return
        }
        if job.check {
            jobPhase = .checking
            setCheckInputs(target: target)
            await runSingleCheck()
            guard context == contextID, errorMessage == nil else { return }
            jobCheckSummary = checkSummary
        }
    }

    var hasUnbuiltSource: Bool {
        guard let integrity = standaloneIntegrityResult, integrity.signatureStatus == .unsigned else { return false }
        let ext = URL(fileURLWithPath: auditTargetPath).resolvingSymlinksInPath().pathExtension.lowercased()
        return !["app", "ipa"].contains(ext)
    }

    func displayStatus(for result: GateCheckResult) -> GateStatus {
        if result.gate == .packageAndSignature, result.status == .passed, hasUnbuiltSource {
            return .notApplicable
        }
        return result.status
    }

    var checkSummary: String {
        let issues = (standalonePrivacyResult?.warningCount ?? 0) + (standalonePrivacyResult?.criticalCount ?? 0)
        let failed = standaloneIntegrityResult?.gates.filter { $0.status == .failed }.count ?? 0
        let skipped = standaloneIntegrityResult?.gates.filter { displayStatus(for: $0) == .notApplicable }.count ?? 0
        guard standaloneIntegrityResult != nil, standalonePrivacyResult != nil else { return tr("desk.partial") }
        return trf("desk.checkSummary", failed, issues, skipped)
    }

    func runSingleCheck() async {
        guard !isBusy, !auditTargetPath.isEmpty else { return }
        checkMode = .single
        invalidateChecks()
        let target = auditTargetPath
        await verifyTargetIntegrityOnly()
        guard target == auditTargetPath, errorMessage == nil else { return }
        await scanTargetPrivacyOnly()
        if errorMessage == nil { statusMessage = nil }
    }

    func openLastOutputForChecking(_ target: String) {
        guard FileManager.default.fileExists(atPath: target) else { errorMessage = tr("desk.missing"); return }
        if target != auditTargetPath || checkMode != .single { setCheckInputs(target: target) }
        selectedSection = .auditAndIntegrity
    }

    // MARK: - Execute: Source Obfuscation

    private func runSourceObfuscation() async {
        guard let project = selectedProject, let profile = editingProfile ?? selectedProfile else {
            errorMessage = tr("exec.selectSourceProfile")
            return
        }
        clearAlerts()

        selectedExecutionPipeline = .sourceObfuscation
        executionStates[.sourceObfuscation] = ExecutionPipelineState.initial(for: .sourceObfuscation)
        isBusy = true
        busyMessage = tr("desk.run")
        defer { isBusy = false; busyMessage = "" }

        appendBuildLog(BuildLogLine(
            text: "[STAGE] Starting source obfuscation on \(project.rootPath) with profile '\(profile.name)' (seed: \(profile.randomSeed))",
            stream: .system,
            level: .info,
            stageId: "source.scan",
            pipeline: .sourceObfuscation
        ))

        let outURL: URL? = profile.workspaceMode == .clone
            ? (sourceOutputDirectory.isEmpty ? nil : URL(fileURLWithPath: sourceOutputDirectory))
            : nil

        var request = SourceObfuscationRequest(
            sourceProjectPath: URL(fileURLWithPath: project.rootPath),
            outputDirectory: outURL,
            profileId: profile.id,
            explicitProfile: profile,
            workspaceMode: profile.workspaceMode,
            complianceTier: profile.complianceTier,
            runtimeMode: profile.runtimeMode,
            randomSeed: profile.randomSeed,
            reuseFixedMapping: profile.reuseFixedMapping,
            llvmPassConfig: profile.llvmPassConfig,
            options: profile.options
        )

        request.replaceExistingOutput = false
        let (stream, continuation) = AsyncStream.makeStream(of: ExecutionProgressEvent.self)
        let consumerTask = Task<(Set<String>, Bool), Never> { @MainActor [weak self] in
            var seenLiveWarnings = Set<String>()
            var sawLiveError = false
            for await event in stream {
                guard let self else { continue }
                self.applyExecutionEvent(event)
                if event.logLevel == .warning, let msg = event.logMessage, !msg.isEmpty {
                    seenLiveWarnings.insert(msg)
                } else if event.logLevel == .error {
                    sawLiveError = true
                }
            }
            return (seenLiveWarnings, sawLiveError)
        }

        do {
            let summary = try await sourceCoordinator.obfuscateSource(request) { event in
                continuation.yield(event)
            }
            continuation.finish()
            let (seenLiveWarnings, _) = await consumerTask.value

            lastSourceSummary = summary

            appendBuildLog(BuildLogLine(
                text: "[SUCCESS] Source obfuscation completed: \(summary.symbolsRenamed) symbols renamed, \(summary.resourcesUpdated) resources updated.",
                stream: .system,
                level: .info,
                stageId: "source.verify",
                pipeline: .sourceObfuscation
            ))
            appendBuildLog(BuildLogLine(
                text: "Output directory: \(summary.outputPath)",
                stream: .system,
                level: .info,
                stageId: "source.verify",
                pipeline: .sourceObfuscation
            ))
            if let snap = summary.snapshotId {
                appendBuildLog(BuildLogLine(
                    text: "Snapshot backup ID: \(snap)",
                    stream: .system,
                    level: .info,
                    stageId: "source.scan",
                    pipeline: .sourceObfuscation
                ))
            }
            for warn in summary.warnings where !seenLiveWarnings.contains(warn) {
                appendBuildLog(BuildLogLine(
                    text: "warning: \(warn)",
                    stream: .system,
                    level: .warning,
                    stageId: "source.verify",
                    pipeline: .sourceObfuscation
                ))
            }

            loadProfileScopedData(profileId: profile.id)
            statusMessage = nil

        } catch {
            continuation.finish()
            let (_, sawLiveError) = await consumerTask.value
            if !sawLiveError {
                appendBuildLog(BuildLogLine(
                    text: "error: \(error.localizedDescription)",
                    stream: .system,
                    level: .error,
                    stageId: executionStates[.sourceObfuscation]?.telemetry.activeStageId ?? "source.scan",
                    pipeline: .sourceObfuscation
                ))
            }
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Execute: IPA Obfuscation

    private func runIPAObfuscation() async {
        let inputPath = ipaInputPath
        let outputPath = ipaOutputPath
        guard !inputPath.isEmpty, !outputPath.isEmpty else {
            errorMessage = tr("desk.pickIPA")
            return
        }
        clearAlerts()

        selectedExecutionPipeline = .ipaObfuscation
        executionStates[.ipaObfuscation] = ExecutionPipelineState.initial(for: .ipaObfuscation)
        isBusy = true
        busyMessage = tr("desk.runIPA")
        defer { isBusy = false; busyMessage = "" }

        var explicitMap: [String: String] = [:]
        if !ipaMappingJSONPath.isEmpty {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: ipaMappingJSONPath))
                explicitMap = try JSONDecoder().decode([String: String].self, from: data)
            } catch {
                appendSystemLog(redacted(error.localizedDescription))
                errorMessage = tr("desk.badMap")
                return
            }
        }

        let activeProfile = editingProfile ?? selectedProfile
        let effectiveSeed = activeProfile?.randomSeed ?? "ipa-default-seed"

        let options = BinaryIPAPipelineOptions(
            profileId: activeProfile?.id,
            codesignIdentity: effectiveSigningIdentity,
            seed: effectiveSeed,
            symbolMappings: explicitMap,
            autoGenerateEqualLengthMappings: true,
            patchMachO: true,
            stripDWARF: ipaStripDWARF,
            syncNIBs: true,
            syncPlists: true,
            syncJSONAndText: true,
            obfuscateJS: ipaObfuscateJS,
            mutateImages: ipaMutateImages,
            mutateMediaFiles: ipaMutateMediaFiles,
            imageMutationMode: ipaImageMutationMode,
            lsbWatermarkText: activeProfile?.options.lsbWatermarkText,
            pixelStdDev: activeProfile?.options.pixelStdDev ?? 2.0,
            whitelistRules: whitelistRules,
            bundleIdOverride: ipaBundleIdOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaBundleIdOverride,
            displayNameOverride: ipaDisplayNameOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaDisplayNameOverride,
            shortVersionOverride: ipaShortVersionOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaShortVersionOverride,
            buildVersionOverride: ipaBuildVersionOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaBuildVersionOverride,
            provisioningProfilePath: ipaProvisioningProfilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaProvisioningProfilePath,
            entitlementsPlistPath: ipaEntitlementsPlistPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaEntitlementsPlistPath,
            p12CertificatePath: ipaP12CertificatePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ipaP12CertificatePath,
            p12Password: ipaP12Password.isEmpty ? nil : ipaP12Password,
            compressHTMLCSSJS: ipaCompressHTMLCSSJS,
            preferExternalJSObfuscator: ipaPreferExternalJSObfuscator,
            renameResourcesAndPandoraWWW: ipaRenameResourcesAndPandoraWWW,
            encryptOfflineWebResources: ipaEncryptOfflineWebResources
        )

        appendBuildLog(BuildLogLine(
            text: "[STAGE] Running IPA pipeline on \(inputPath) -> \(outputPath)",
            stream: .system,
            level: .info,
            stageId: "ipa.unpack",
            pipeline: .ipaObfuscation
        ))
        let coordinator = self.ipaCoordinator
        let inURL = URL(fileURLWithPath: inputPath)
        let outURL = URL(fileURLWithPath: outputPath)

        let (stream, continuation) = AsyncStream.makeStream(of: ExecutionProgressEvent.self)
        let consumerTask = Task<(Set<String>, Bool), Never> { @MainActor [weak self] in
            var seenLiveWarnings = Set<String>()
            var sawLiveError = false
            for await event in stream {
                guard let self else { continue }
                self.applyExecutionEvent(event)
                if event.logLevel == .warning, let msg = event.logMessage, !msg.isEmpty {
                    seenLiveWarnings.insert(msg)
                } else if event.logLevel == .error {
                    sawLiveError = true
                }
            }
            return (seenLiveWarnings, sawLiveError)
        }

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try coordinator.run(inputIPA: inURL, outputIPA: outURL, options: options, replaceExistingOutput: false) { event in
                    continuation.yield(event)
                }
            }.value
            continuation.finish()
            let (seenLiveWarnings, _) = await consumerTask.value

            lastIPAResult = result

            appendBuildLog(BuildLogLine(
                text: "[SUCCESS] IPA obfuscated: \(result.machOPatchesCount) Mach-O patches, \(result.mutatedImageFiles.count) images mutated, \(result.obfuscatedJSFiles.count) JS obfuscated, codesigned=\(result.codesignApplied)",
                stream: .system,
                level: .info,
                stageId: "ipa.codesign",
                pipeline: .ipaObfuscation
            ))
            for warn in result.warnings where !seenLiveWarnings.contains(warn) {
                appendBuildLog(BuildLogLine(
                    text: "warning: \(warn)",
                    stream: .system,
                    level: .warning,
                    stageId: "ipa.codesign",
                    pipeline: .ipaObfuscation
                ))
            }
            if let profileId = activeProfile?.id {
                loadProfileScopedData(profileId: profileId)
            }
            statusMessage = nil
        } catch {
            continuation.finish()
            let (_, sawLiveError) = await consumerTask.value
            if !sawLiveError {
                appendBuildLog(BuildLogLine(
                    text: "error: \(error.localizedDescription)",
                    stream: .system,
                    level: .error,
                    stageId: executionStates[.ipaObfuscation]?.telemetry.activeStageId ?? "ipa.unpack",
                    pipeline: .ipaObfuscation
                ))
            }
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - IPA Signing Environment & Connected Device Install

    func refreshSigningAndDeviceEnvironment() async {
        guard !processingLocked else { return }
        let context = contextID
        isBusy = true
        busyMessage = tr("ipa.refreshSigningEnv")
        defer { isBusy = false; busyMessage = "" }
        await environment.ensureChecked()
        let canDiscoverDevice = environment.report?.missing(.device).isEmpty == true
        let (identities, profiles, devices) = await Task.detached(priority: .userInitiated) {
            (
                IPASigningAndDeviceService.discoverCodesignIdentities(),
                IPASigningAndDeviceService.discoverInstalledProvisioningProfiles(),
                canDiscoverDevice ? IPASigningAndDeviceService.discoverConnectedIOSDevices() : []
            )
        }.value
        guard context == contextID else { return }
        availableSigningIdentities = identities
        installedProvisioningProfiles = profiles
        connectedIOSDevices = devices
        if !devices.contains(where: { $0.id == selectedDeviceIdentifier }) {
            selectedDeviceIdentifier = devices.first?.id ?? ""
        }
    }

    func inspectSelectedProvisioningProfile() {
        let path = ipaProvisioningProfilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            inspectedProvisioningProfile = nil
            return
        }
        do {
            inspectedProvisioningProfile = try IPASigningAndDeviceService.inspectProvisioningProfile(at: URL(fileURLWithPath: path))
            errorMessage = nil
        } catch {
            inspectedProvisioningProfile = nil
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func installIPAOnSelectedDevice() async {
        await environment.ensureChecked()
        guard !processingLocked else { return }
        guard environment.report?.missing(.device).isEmpty == true else { environment.showDetails = true; return }
        let targetPath = lastIPAResult?.outputIPAPath ?? ipaOutputPath
        guard !targetPath.isEmpty, FileManager.default.fileExists(atPath: targetPath) else {
            errorMessage = tr("desk.ipaMissing")
            return
        }
        guard !selectedDeviceIdentifier.isEmpty else {
            errorMessage = tr("desk.noDevice")
            return
        }
        isBusy = true
        busyMessage = tr("ipa.installingDevice")
        errorMessage = nil
        defer { isBusy = false }

        let ipaURL = URL(fileURLWithPath: targetPath)
        let devID = selectedDeviceIdentifier
        do {
            let output = try await Task.detached(priority: .userInitiated) {
                try IPASigningAndDeviceService.installIPA(ipaURL, toDeviceIdentifier: devID)
            }.value
            appendBuildLog(BuildLogLine(
                text: "[SUCCESS] Installed \(ipaURL.lastPathComponent) on device \(devID): \(output)",
                stream: .system,
                level: .info,
                stageId: "ipa.codesign",
                pipeline: .ipaObfuscation
            ))
            statusMessage = tr("ipa.installSuccess")
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Execute: Xcode Build & Export

    func discoverXcodeSchemes(at url: URL? = nil) async {
        let context = contextID
        let initialPath = buildProjectPath
        let targetURL = url ?? URL(fileURLWithPath: buildProjectPath)
        guard !targetURL.path.isEmpty else { return }
        await environment.ensureChecked()
        guard environment.report?.canBuild == true, context == contextID, initialPath == buildProjectPath else { return }
        do {
            let info = try await xcodeBuildService.discoverProject(at: targetURL)
            guard context == contextID, initialPath == buildProjectPath, !processingLocked, alsoExportIPA else { return }
            discoveredProjectInfo = info
            if buildScheme.isEmpty || !info.schemes.contains(buildScheme) {
                buildScheme = info.defaultScheme ?? ""
            }
            if !info.configurations.isEmpty && !info.configurations.contains(buildConfiguration) {
                buildConfiguration = info.configurations.contains("Release") ? "Release" : (info.configurations.first ?? "Release")
            }
            appendSystemLog("[XcodeDiscover] Found \(info.schemes.count) scheme(s): \(info.schemes.joined(separator: ", "))")
        } catch {
            // Only surface if user explicitly triggered discovery from UI button
        }
    }

    func discoverSchemesExplicitly() async {
        let path = buildProjectPath
        guard !path.isEmpty else {
            errorMessage = tr("desk.pickSource")
            return
        }
        await environment.ensureChecked()
        guard !processingLocked, path == buildProjectPath else { return }
        guard environment.report?.canBuild == true else {
            environment.showDetails = true
            return
        }
        clearAlerts()
        isBusy = true
        busyMessage = tr("exec.discoverSchemes")
        defer { isBusy = false; busyMessage = "" }
        do {
            let info = try await xcodeBuildService.discoverProject(at: URL(fileURLWithPath: path))
            guard path == buildProjectPath else { return }
            discoveredProjectInfo = info
            buildScheme = info.defaultScheme ?? ""
            if let preferred = info.configurations.first(where: { $0 == "Release" }) ?? info.configurations.first {
                buildConfiguration = preferred
            }
            statusMessage = nil
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    private func runXcodeBuildExport(projectPath: String) async {
        let scheme = buildScheme.trimmingCharacters(in: .whitespacesAndNewlines)
        let outDir = buildOutputDirectory
        guard !projectPath.isEmpty, !scheme.isEmpty, !outDir.isEmpty else {
            errorMessage = tr("desk.scheme")
            return
        }

        clearAlerts()
        selectedExecutionPipeline = .xcodeBuildExport
        executionStates[.xcodeBuildExport] = ExecutionPipelineState.initial(for: .xcodeBuildExport)
        isBusy = true
        busyMessage = tr("desk.buildOnly")
        defer { isBusy = false; busyMessage = "" }

        appendBuildLog(BuildLogLine(
            text: "[STAGE] Archiving & exporting scheme '\(scheme)' (\(buildConfiguration), \(buildArchitecture), signing=\(buildSigningMode.rawValue))",
            stream: .system,
            level: .info,
            stageId: "build.prepare",
            pipeline: .xcodeBuildExport
        ))

        let options = BuildExportOptions(
            projectPath: projectPath,
            scheme: scheme,
            configuration: buildConfiguration,
            outputDirectory: outDir,
            signingMode: buildSigningMode,
            exportOptionsPlistPath: buildExportOptionsPlistPath.isEmpty ? nil : buildExportOptionsPlistPath,
            xcconfigPath: buildXCConfigPath.isEmpty ? nil : buildXCConfigPath,
            architecture: buildArchitecture
        )

        let (stream, continuation) = AsyncStream.makeStream(of: PipelineStreamItem.self)
        let consumerTask = Task<Bool, Never> { @MainActor [weak self] in
            var sawLiveError = false
            for await item in stream {
                guard let self else { continue }
                switch item {
                case .progress(let event):
                    self.applyExecutionEvent(event)
                    if event.logLevel == .error {
                        sawLiveError = true
                    }
                case .log(let line):
                    self.appendBuildLog(line)
                    if line.isError {
                        sawLiveError = true
                    }
                }
            }
            return sawLiveError
        }

        do {
            let result = try await xcodeBuildService.buildAndExport(
                options: options,
                onProgress: { event in
                    continuation.yield(.progress(event))
                },
                onLog: { line in
                    continuation.yield(.log(line))
                }
            )
            continuation.finish()
            _ = await consumerTask.value

            lastBuildResult = result

            if let dsym = result.dsymPath {
                dsymPath = dsym
            }
            appendBuildLog(BuildLogLine(
                text: "[SUCCESS] Build & Export finished. IPA: \(result.ipaPath ?? "—"), dSYM: \(result.dsymPath ?? "—"), Signing: \(result.signingStatus.rawValue)",
                stream: .system,
                level: .info,
                stageId: "build.verify",
                pipeline: .xcodeBuildExport
            ))
            statusMessage = nil
        } catch {
            continuation.finish()
            let sawLiveError = await consumerTask.value
            if !sawLiveError {
                appendBuildLog(BuildLogLine(
                    text: "error: \(error.localizedDescription)",
                    stream: .system,
                    level: .error,
                    stageId: executionStates[.xcodeBuildExport]?.telemetry.activeStageId ?? "build.archive",
                    pipeline: .xcodeBuildExport
                ))
            }
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func beginLogScope(upload: Bool) {
        if upload { uploadGroup = UUID() } else { taskGroup = UUID() }
        resetLogFilters()
    }

    func resetLogFilters() {
        showsHistory = false
        logSearchText = ""
        logFilter = .all
        logStageFilter = nil
    }

    func redacted(_ text: String) -> String {
        let secrets = [uploadAppSpecificPassword, ipaP12Password, uploadAPIKeyID, uploadAPIIssuerID,
                       uploadP8FilePath, uploadAppleID, ipaP12CertificatePath]
        return secrets.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.reduce(text) {
            $0.replacingOccurrences(of: $1, with: "••••")
        }
    }

    func appendBuildLog(_ original: BuildLogLine) {
        var line = original
        line.text = redacted(original.text)
        let upload = line.pipeline == .appStoreUpload || (line.pipeline == nil && selectedSection == .ipaUpload)
        logRecords.append(LogRecord(group: upload ? uploadGroup : taskGroup, line: line))
        if logRecords.count > 10_000 { logRecords.removeFirst(logRecords.count - 10_000) }
    }

    func appendSystemLog(_ message: String) {
        appendBuildLog(BuildLogLine(text: message, stream: .system))
    }

    func clearBuildLogs() {
        let group = selectedSection == .ipaUpload ? uploadGroup : taskGroup
        let visible = Set(filteredBuildLogs)
        logRecords.removeAll { (showsHistory || $0.group == group) && visible.contains($0.line) }
    }

    func exportLogsToFile() {
        let content = consoleLogText
        guard !content.isEmpty else { return }

        let panel = NSSavePanel()
        panel.title = tr("exec.log.export")
        let scope = showsHistory ? "history" : selectedSection == .ipaUpload ? "upload" : selectedExecutionPipeline.rawValue
        panel.nameFieldStringValue = "obfuscator_workbench_\(scope).log"
        panel.canCreateDirectories = true
        var allowed: [UTType] = [.plainText]
        if let logType = UTType(filenameExtension: "log") {
            allowed.insert(logType, at: 0)
        }
        panel.allowedContentTypes = allowed

        guard panel.runModal() == .OK, let saveURL = panel.url else { return }
        do {
            try Data((content + "\n").utf8).write(to: saveURL, options: [.atomic])
            statusMessage = "\(tr("exec.log.export")): \(saveURL.path)"
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Audit, Diff & Integrity

    func runFullAudit() async {
        let basePath = auditBaselinePath
        let targPath = auditTargetPath
        guard !processingLocked else { return }
        guard !basePath.isEmpty, !targPath.isEmpty, OutputPolicy.canonical(basePath) != OutputPolicy.canonical(targPath) else {
            errorMessage = tr("desk.needsTwo")
            return
        }
        for path in [basePath, targPath] where !FileManager.default.fileExists(atPath: path) {
            invalidateChecks()
            errorMessage = tr(path.lowercased().hasSuffix(".ipa") ? "desk.ipaMissing" : "desk.missing")
            return
        }
        clearAlerts()
        isBusy = true
        invalidateChecks()
        busyMessage = tr("audit.runFullAudit")
        defer { isBusy = false; busyMessage = "" }

        let options = AuditCompareOptions(
            excludeThirdPartySDK: auditExcludeThirdPartySDK,
            knownOldPrefixes: [],
            complianceTier: auditComplianceTier
        )

        do {
            let report = try await auditEngine.runFullAudit(
                baseline: URL(fileURLWithPath: basePath),
                target: URL(fileURLWithPath: targPath),
                profileId: selectedProfileId,
                options: options,
                database: database
            )
            guard auditBaselinePath == basePath, auditTargetPath == targPath else { return }
            currentAuditReport = report
            standaloneIntegrityResult = report.integrityResult
            standalonePrivacyResult = report.privacyResult

            // Persist audit summary row to SQLite (pointing to temp/support JSON path until user exports)
            let reportsDir = ResourceLocator.defaultDatabaseURL()
                .deletingLastPathComponent()
                .appendingPathComponent("AuditReports", isDirectory: true)
            let defaultJSON = reportsDir.appendingPathComponent("\(report.id).json")
            try FileManager.default.createDirectory(at: reportsDir, withIntermediateDirectories: true)
            try auditEngine.exportReport(report: report, htmlURL: nil, jsonURL: defaultJSON, csvURL: nil)
            let record = AuditReportRecord(report: report, reportJsonPath: defaultJSON.path, reportHtmlPath: nil)
            try database.upsertAuditReport(record)
            savedAuditRecords = try database.listAuditReports()

            statusMessage = nil
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func verifyTargetIntegrityOnly() async {
        guard !isBusy else { return }
        if auditTargetPath.isEmpty {
            guard let chosen = MacPanels.chooseAuditInput(title: tr("audit.target")) else { return }
            auditTargetPath = chosen.path
            checkInputsAreManual = true
        }
        let targPath = auditTargetPath
        guard FileManager.default.fileExists(atPath: targPath) else {
            invalidateChecks()
            errorMessage = tr(targPath.lowercased().hasSuffix(".ipa") ? "desk.ipaMissing" : "desk.missing")
            return
        }
        clearAlerts()
        isBusy = true
        busyMessage = tr("audit.verifyIntegrity")
        defer { isBusy = false; busyMessage = "" }

        let baseTrimmed = auditBaselinePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = (checkMode == .single || baseTrimmed.isEmpty || baseTrimmed == targPath)
            ? nil
            : URL(fileURLWithPath: baseTrimmed)

        do {
            let result = try await auditEngine.verifyIntegrity(
                target: URL(fileURLWithPath: targPath),
                baseline: baseURL
            )
            guard auditTargetPath == targPath else { return }
            standaloneIntegrityResult = result
            statusMessage = nil
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func scanTargetPrivacyOnly() async {
        guard !isBusy else { return }
        if auditTargetPath.isEmpty {
            guard let chosen = MacPanels.chooseAuditInput(title: tr("audit.target")) else { return }
            auditTargetPath = chosen.path
            checkInputsAreManual = true
        }
        let targPath = auditTargetPath
        guard FileManager.default.fileExists(atPath: targPath) else {
            invalidateChecks()
            errorMessage = tr(targPath.lowercased().hasSuffix(".ipa") ? "desk.ipaMissing" : "desk.missing")
            return
        }
        clearAlerts()
        isBusy = true
        busyMessage = tr("audit.scanPrivacyOnly") + "..."
        defer { isBusy = false; busyMessage = "" }

        do {
            let result = try await auditEngine.scanPrivacyAndCompliance(
                target: URL(fileURLWithPath: targPath),
                tier: auditComplianceTier
            )
            guard auditTargetPath == targPath else { return }
            standalonePrivacyResult = result
            statusMessage = trf("report.summary.privacyCount", result.criticalCount, result.warningCount)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func addResidualRiskToNextRound(_ risk: ResidualRiskItem) {
        guard var profile = editingProfile ?? selectedProfile else {
            errorMessage = tr("projects.noProfileSelected")
            return
        }
        clearAlerts()

        do {
            switch risk.kind {
            case "symbol":
                let existingForSymbol = (try? database.listSymbolMappings(profileId: profile.id, includeExcluded: true))?
                    .filter { $0.originalName == risk.identifier } ?? []
                let activeExisting = existingForSymbol.first { !$0.excluded && $0.obfuscatedName != $0.originalName }
                let scannedMatch = scanResult?.symbols.first { $0.originalName == risk.identifier }

                let inferredLanguage: SymbolLanguage
                if let lang = activeExisting?.language ?? existingForSymbol.first?.language ?? scannedMatch?.language {
                    inferredLanguage = lang
                } else {
                    let ext = URL(fileURLWithPath: risk.location).pathExtension.lowercased()
                    switch ext {
                    case "swift": inferredLanguage = .swift
                    case "dart": inferredLanguage = .dart
                    case "js", "ts", "tsx", "jsx": inferredLanguage = .jsTs
                    case "cs": inferredLanguage = .csharp
                    case "lua": inferredLanguage = .lua
                    case "c", "cpp", "cc", "cxx", "hpp": inferredLanguage = .cCpp
                    default: inferredLanguage = risk.location.hasSuffix(".swift") ? .swift : .objc
                    }
                }

                let inferredKind: SymbolKind = activeExisting?.symbolKind
                    ?? existingForSymbol.first?.symbolKind
                    ?? scannedMatch?.kind
                    ?? (risk.identifier.contains(":") ? .method : .class)

                if inferredKind == .method {
                    profile.options.renameMethods = true
                } else {
                    profile.options.renameClasses = true
                }
                try database.upsertProfile(profile)

                // Remove any blocking whitelist rule for this symbol
                let matching = whitelistRules.filter { $0.pattern == risk.identifier }
                for r in matching {
                    if let id = r.id {
                        try database.deleteWhitelistRule(id: id)
                    }
                }

                // Ensure an active obfuscated mapping exists in DB for next round
                let existing = try database.existingMapping(
                    profileId: profile.id,
                    language: inferredLanguage,
                    kind: inferredKind,
                    originalName: risk.identifier
                )
                if activeExisting == nil && (existing == nil || existing?.excluded == true || existing?.obfuscatedName == risk.identifier) {
                    var prng = SeededPRNG(seed: "\(profile.randomSeed)::next-round::\(risk.identifier)")
                    var used = Set(savedMappings.map(\.obfuscatedName))
                    used.insert(risk.identifier)
                    let strategy: NamingStrategy = profile.channel == .ipa ? .equalLengthRandom : profile.options.namingStrategy
                    let generated = try vocabEngine.generateIdentifier(
                        for: risk.identifier,
                        kind: inferredKind,
                        language: inferredLanguage,
                        strategy: strategy,
                        packName: profile.options.vocabularyPackName,
                        customPrefix: profile.options.customPrefix,
                        prng: &prng,
                        usedIdentifiers: &used
                    )
                    try database.upsertSymbolMapping(SymbolMappingEntry(
                        profileId: profile.id,
                        language: inferredLanguage,
                        symbolKind: inferredKind,
                        originalName: risk.identifier,
                        obfuscatedName: generated,
                        excluded: false,
                        sourceFile: risk.location
                    ))
                }
                statusMessage = trf("desk.queued", risk.identifier)

            case "string":
                profile.options.encryptStrings = true
                try database.upsertProfile(profile)
                statusMessage = trf("desk.queued", risk.identifier)

            case "resource":
                profile.options.mutateImages = true
                try database.upsertProfile(profile)
                statusMessage = trf("desk.queued", risk.identifier)

            default:
                try database.upsertProfile(profile)
                statusMessage = trf("desk.queued", risk.identifier)
            }

            nextRoundQueuedIdentifiers.insert(risk.identifier)
            editingProfile = profile
            if let projectId = selectedProjectId {
                profiles = try database.listProfiles(projectId: projectId)
            }
            loadProfileScopedData(profileId: profile.id)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func whitelistResidualRisk(_ risk: ResidualRiskItem) {
        let scope: WhitelistScope
        switch risk.kind {
        case "symbol":
            scope = risk.identifier.contains(":") ? .method : .class
        case "string":
            scope = .string
        default:
            scope = .resource
        }
        addWhitelistRule(scope: scope, pattern: risk.identifier, isWildcard: false, note: "Whitelisted from Audit Residual Risk")
    }

    // MARK: - Crash / IPS Symbolication

    func runSymbolication() async {
        var crashPath = crashLogPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if crashPath.isEmpty {
            if let chosen = MacPanels.chooseFile(title: tr("audit.sym.browseCrash"), extensions: ["crash", "ips", "txt", "log"]) {
                crashLogPath = chosen.path
                crashPath = chosen.path
            } else {
                return
            }
        }

        let profileId = symbolicationProfileId.trimmingCharacters(in: .whitespacesAndNewlines)
        let dsym = dsymPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let mappingJSON = symbolicationMappingJSONPath.trimmingCharacters(in: .whitespacesAndNewlines)

        clearAlerts()
        isBusy = true
        busyMessage = tr("audit.sym.symbolicate")
        defer { isBusy = false; busyMessage = "" }

        do {
            let result = try await auditEngine.symbolicate(
                crashLogURL: URL(fileURLWithPath: crashPath),
                profileId: profileId,
                dsymURL: dsym.isEmpty ? nil : URL(fileURLWithPath: dsym),
                mappingJSONURL: mappingJSON.isEmpty ? nil : URL(fileURLWithPath: mappingJSON),
                database: profileId.isEmpty ? nil : database
            )
            symbolicationResult = result
            statusMessage = trf("desk.restoredFrames", result.frames.count)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Report Export

    enum ExportFormat {
        case html, json, csv
    }

    func exportCurrentReport(format: ExportFormat) {
        guard let report = currentAuditReport else {
            errorMessage = tr("desk.runBeforeExport")
            return
        }
        clearAlerts()
        let defaultName: String
        let ext: String
        switch format {
        case .html: defaultName = "audit_report_\(report.id).html"; ext = "html"
        case .json: defaultName = "audit_report_\(report.id).json"; ext = "json"
        case .csv: defaultName = "symbol_diff_\(report.id).csv"; ext = "csv"
        }

        guard let saveURL = MacPanels.saveFile(title: tr("audit.exportReport") + " (" + ext.uppercased() + ")", defaultName: defaultName, extensionName: ext) else {
            return
        }

        do {
            try auditEngine.exportReport(
                report: report,
                htmlURL: format == .html ? saveURL : nil,
                jsonURL: format == .json ? saveURL : nil,
                csvURL: format == .csv ? saveURL : nil,
                language: appLanguage
            )
            statusMessage = trf("desk.exported", saveURL.path)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func exportAllReportFormatsToDirectory() {
        guard let report = currentAuditReport else {
            errorMessage = tr("desk.runBeforeExport")
            return
        }
        guard let dir = MacPanels.chooseDirectory(title: tr("audit.exportAll") + " (HTML, JSON, CSV)", prompt: tr("audit.exportAll")) else {
            return
        }
        clearAlerts()
        let htmlURL = dir.appendingPathComponent("audit_report.html")
        let jsonURL = dir.appendingPathComponent("audit_report.json")
        let csvURL = dir.appendingPathComponent("symbol_diff.csv")
        do {
            try auditEngine.exportReport(report: report, htmlURL: htmlURL, jsonURL: jsonURL, csvURL: csvURL, language: appLanguage)
            let record = AuditReportRecord(report: report, reportJsonPath: jsonURL.path, reportHtmlPath: htmlURL.path)
            try? database.upsertAuditReport(record)
            savedAuditRecords = (try? database.listAuditReports()) ?? savedAuditRecords
            statusMessage = trf("desk.exported", dir.path)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    func applyPreset(_ preset: ProfilePreset) {
        guard let draft = profileDraft else { return }
        profileDraft = preset.applying(to: draft)
    }

    func setExcludedForVisibleSymbols(_ excluded: Bool, onlyRisky: Bool = false) {
        guard let profileId = selectedProfileId else { return }
        let targets = filteredSymbols.filter { onlyRisky ? !$0.riskFlags.isEmpty : true }
        guard !targets.isEmpty else { return }
        clearAlerts()
        do {
            if excluded {
                var newRules: [WhitelistRule] = []
                for sym in targets where !sym.excluded {
                    let scope = whitelistScope(for: sym.kind)
                    if !whitelistRules.contains(where: { $0.scope == scope && $0.pattern == sym.originalName }) {
                        newRules.append(WhitelistRule(
                            profileId: profileId,
                            scope: scope,
                            pattern: sym.originalName,
                            isWildcard: false,
                            note: onlyRisky ? "Batch excluded risky" : "Batch excluded"
                        ))
                    }
                }
                if !newRules.isEmpty {
                    try database.upsertWhitelistRules(newRules)
                }
            } else {
                let targetSet = Set(targets.map { "\(whitelistScope(for: $0.kind).rawValue)::\($0.originalName)" })
                for rule in whitelistRules {
                    let key = "\(rule.scope.rawValue)::\(rule.pattern)"
                    if targetSet.contains(key), let ruleId = rule.id {
                        try database.deleteWhitelistRule(id: ruleId)
                    }
                }
            }
            whitelistRules = try database.listWhitelistRules(profileId: profileId)
            syncWhitelistExclusionsIntoScanResult()
            rebuildProposedPlanPreview()
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func originalForComparison(with output: String) -> String? {
        guard let job = lastJob, lastJobPaths.contains(output),
              job.pipeline == .sourceObfuscation || job.pipeline == .ipaObfuscation,
              let original = selectedProject?.rootPath,
              FileManager.default.fileExists(atPath: original),
              FileManager.default.fileExists(atPath: output),
              original.lowercased().hasSuffix(".ipa") == output.lowercased().hasSuffix(".ipa"),
              OutputPolicy.canonical(original) != OutputPolicy.canonical(output) else { return nil }
        return original
    }

    func compareWithOriginal(_ output: String) async {
        guard !processingLocked else { return }
        guard let original = originalForComparison(with: output) else { errorMessage = tr("desk.needsTwo"); return }
        selectedSection = .auditAndIntegrity
        setCheckInputs(target: output, baseline: original, mode: .compare)
        await runFullAudit()
    }

    func autoFillAuditPathsFromLastRun() {
        guard let target = lastJobPaths.last, FileManager.default.fileExists(atPath: target) else { return }
        let baseline = checkMode == .compare ? originalForComparison(with: target) : nil
        setCheckInputs(target: target, baseline: baseline ?? "", mode: checkMode)
    }

    func swapAuditPaths() {
        checkInputsAreManual = true
        let tmp = auditBaselinePath
        auditBaselinePath = auditTargetPath
        auditTargetPath = tmp
    }

    func openCurrentAuditHTMLInBrowser() {
        guard let report = currentAuditReport else { return }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ObfuscatorWorkbench_Audit_\(report.id)_\(appLanguage.rawValue).html")
        do {
            try auditEngine.exportReport(
                report: report,
                htmlURL: tempURL,
                jsonURL: nil,
                csvURL: nil,
                language: appLanguage
            )
            NSWorkspace.shared.open(tempURL)
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func revealInFinder(_ path: String) {
        guard !path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func handleFileDrop(
        providers: [NSItemProvider],
        onResolved: @escaping @MainActor (URL) -> Void
    ) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let resolvedURL: URL?
            if let data = item as? Data {
                resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                resolvedURL = url
            } else {
                resolvedURL = nil
            }
            if let resolvedURL {
                Task { @MainActor in
                    onResolved(resolvedURL)
                }
            }
        }
        return true
    }

    func clearAlerts() {
        errorMessage = nil
        statusMessage = nil
    }

    // MARK: - App Store Connect IPA Upload Actions

    var uploadCandidate: String? {
        let candidates = [lastJobPaths.last, lastIPAResult?.outputIPAPath, lastBuildResult?.ipaPath, projectIsIPA ? ipaInputPath : nil]
        return candidates.compactMap { $0 }.first { $0.lowercased().hasSuffix(".ipa") && FileManager.default.fileExists(atPath: $0) }
    }

    func autoFillUploadIPAFromLastRun() {
        guard let candidate = uploadCandidate else { return }
        uploadIPAPath = candidate
        Task { await inspectUploadIPA() }
    }

    func navigateToUploadIPA(with path: String? = nil) {
        if let path, !path.isEmpty {
            uploadIPAPath = path
            Task { await inspectUploadIPA() }
        } else if uploadIPAPath.isEmpty {
            autoFillUploadIPAFromLastRun()
        }
        selectedSection = .ipaUpload
    }

    func inspectUploadIPA() async {
        guard !processingLocked else { return }
        inspectedUploadStamp = nil
        let trimmed = uploadIPAPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = UUID()
        uploadInspectionID = token
        checkingUpload = true
        defer { if uploadInspectionID == token { checkingUpload = false } }
        guard !trimmed.isEmpty else {
            uploadIPAInspection = nil
            return
        }
        uploadIPAInspection = nil
        lastIPAUploadResult = nil
        guard trimmed.hasPrefix("/"), trimmed.lowercased().hasSuffix(".ipa"), let stamp = UploadFileStamp(path: trimmed) else {
            errorMessage = tr("desk.ipaMissing")
            return
        }
        clearAlerts()
        await environment.ensureChecked()
        guard uploadInspectionID == token else { return }
        guard let report = environment.report, report.canInspect else {
            if selectedSection == .ipaUpload { errorMessage = tr("env.noUnpack") }
            return
        }
        do {
            let service = appStoreUploadService
            let hasLipo = report.available.contains(.lipo)
            let inspection = try await Task.detached(priority: .userInitiated) {
                try await service.inspectIPA(at: URL(fileURLWithPath: trimmed), checkArchitectures: hasLipo)
            }.value
            guard uploadInspectionID == token else { return }
            guard stamp == UploadFileStamp(path: trimmed) else {
                if selectedSection == .ipaUpload { errorMessage = tr("desk.packageChanged") }
                return
            }
            inspectedUploadStamp = stamp
            uploadIPAInspection = inspection
            if selectedSection == .ipaUpload { statusMessage = nil }
        } catch {
            guard uploadInspectionID == token else { return }
            uploadIPAInspection = nil
            if selectedSection == .ipaUpload {
                errorMessage = tr(FileManager.default.fileExists(atPath: trimmed) ? "desk.badPackage" : "desk.ipaMissing")
                appendBuildLog(.init(text: redacted(error.localizedDescription), level: .error, pipeline: .appStoreUpload))
            }
        }
    }

    func runAppStoreValidation() async {
        await runAppStoreTransfer(action: usesDirectUpload ? .checkAccess : .validateOnly)
    }

    func runAppStoreUpload() async {
        await runAppStoreTransfer(action: .uploadToAppStore)
    }

    func checkedUploadPath() -> String? {
        let trimmedPath = uploadIPAPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(fileURLWithPath: trimmedPath).standardizedFileURL
        guard !trimmedPath.isEmpty, let inspection = uploadIPAInspection, inspection.ipaPath == url.path,
              let stamp = UploadFileStamp(path: url.path) else {
            errorMessage = tr("desk.ipaMissing")
            return nil
        }
        guard stamp == inspectedUploadStamp, stamp.size == inspection.fileSizeBytes else {
            uploadIPAInspection = nil
            inspectedUploadStamp = nil
            errorMessage = tr("desk.packageChanged")
            return nil
        }
        return url.path
    }

    private func runAppStoreTransfer(action: IPAUploadAction) async {
        guard !processingLocked, !checkingUpload, !environment.checking, let original = checkedUploadPath() else { return }
        guard hasUploadCredentials else { errorMessage = tr("desk.needAuth"); return }

        clearAlerts()
        isBusy = true
        busyMessage = tr("env.checking")
        defer { isBusy = false; busyMessage = "" }
        let stamp = inspectedUploadStamp
        // Re-check after the confirmation dialog, before handing credentials to a tool.
        let backend = uploadBackend
        if usesDirectUpload { await environment.ensureChecked() }
        else { await environment.refresh() }
        guard backend == uploadBackend, currentUploadReady, let report = environment.report else {
            environment.showDetails = true
            return
        }
        guard !Task.isCancelled, !checkingUpload, let trimmedPath = checkedUploadPath(),
              original == trimmedPath, stamp == inspectedUploadStamp, hasUploadCredentials else { return }
        beginLogScope(upload: true)
        busyMessage = action == .uploadToAppStore ? tr("upload.btn.upload") : tr(uploadCheckKey)
        executionStates[.appStoreUpload] = ExecutionPipelineState.initial(for: .appStoreUpload)
        lastIPAUploadResult = nil

        let request = uploadRequest(path: trimmedPath, action: action)
        let confirmedPackage = uploadIPAInspection
        let waitForReceipt = usesDirectUpload && uploadWaitForProcessing
        let language = appLanguage
        let service = appStoreUploadService
        let stream = AsyncStream<PipelineStreamItem> { continuation in
            Task.detached(priority: .userInitiated) {
                do {
                    let result = try await service.executeUploadOrValidation(
                        request: request,
                        backend: backend,
                        language: language,
                        confirmedPackage: confirmedPackage,
                        checkArchitectures: report.available.contains(.lipo),
                        onProgress: { event in
                            continuation.yield(.progress(event))
                        },
                        onLog: { line in
                            continuation.yield(.log(line))
                        }
                    )
                    await MainActor.run {
                        self.lastIPAUploadResult = result
                        if waitForReceipt, result.succeeded, let status = result.buildStatus,
                           status.state != .complete && status.state != .failed {
                            self.pollingReceipt = result.deliveryUUID
                        }
                        if let insp = result.inspection {
                            self.uploadIPAInspection = insp
                        }
                        if result.succeeded {
                            self.statusMessage = self.tr(self.uploadResultKey(result))
                        } else {
                            self.errorMessage = self.redacted(result.errors.last ?? self.tr("upload.result.failed"))
                        }
                    }
                } catch {
                    await MainActor.run {
                        self.errorMessage = self.redacted(error.localizedDescription)
                        let failEvent = ExecutionProgressEvent(
                            pipeline: .appStoreUpload,
                            stageId: self.executionStates[.appStoreUpload]?.telemetry.activeStageId ?? "upload.auth",
                            status: .failed,
                            stageProgress: 0.2,
                            detailText: error.localizedDescription,
                            logMessage: error.localizedDescription,
                            logLevel: .error
                        )
                        self.applyExecutionEvent(failEvent)
                    }
                }
                continuation.finish()
            }
        }

        for await message in stream {
            switch message {
            case .progress(let event):
                applyExecutionEvent(event)
            case .log(let line):
                var scoped = line
                scoped.pipeline = .appStoreUpload
                appendBuildLog(scoped)
            }
        }

    }

    func saveUploadPasswordToKeychain() async {
        guard !usesDirectUpload, !processingLocked, environment.canUseAltool else { return }
        clearAlerts()
        isBusy = true
        busyMessage = tr("upload.saveToKeychain")
        defer {
            isBusy = false
            busyMessage = ""
        }
        let service = appStoreUploadService
        let appleID = uploadAppleID
        let pwd = uploadAppSpecificPassword
        let item = uploadKeychainItemName
        do {
            try await Task.detached(priority: .userInitiated) {
                try await service.storePasswordInKeychain(
                    appleID: appleID,
                    appSpecificPassword: pwd,
                    keychainItemName: item
                )
            }.value
            uploadUseKeychainItem = true
            statusMessage = tr("desk.keySaved")
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func queryAppStoreProviders() async {
        guard !usesDirectUpload, !processingLocked, environment.canUseAltool else { return }
        beginLogScope(upload: true)
        clearAlerts()
        isBusy = true
        busyMessage = tr("upload.listProviders")
        defer {
            isBusy = false
            busyMessage = ""
        }
        let service = appStoreUploadService
        let mode = uploadAuthMode
        let appleID = uploadAppleID
        let pwd = uploadAppSpecificPassword
        let useKC = uploadUseKeychainItem
        let kcItem = uploadKeychainItemName
        let keyID = uploadAPIKeyID
        let issuerID = uploadAPIIssuerID
        let p8 = uploadP8FilePath
        do {
            let output = try await Task.detached(priority: .userInitiated) {
                try await service.listProviders(
                    authMode: mode,
                    appleID: appleID,
                    appSpecificPassword: pwd,
                    useKeychainItem: useKC,
                    keychainItemName: kcItem,
                    apiKeyID: keyID,
                    apiIssuerID: issuerID,
                    p8FilePath: p8
                )
            }.value
            for line in output.split(whereSeparator: \.isNewline) {
                appendBuildLog(
                    BuildLogLine(
                        text: String(line),
                        stream: .stdout,
                        level: .info,
                        stageId: "upload.auth",
                        pipeline: .appStoreUpload
                    )
                )
            }
            statusMessage = nil
        } catch {
            errorMessage = redacted(error.localizedDescription)
        }
    }

    func openLocalProvisioningProfilesFolder() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let xcode16Dir = home.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles", isDirectory: true)
        let legacyDir = home.appendingPathComponent("Library/MobileDevice/Provisioning Profiles", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: xcode16Dir.path) {
            NSWorkspace.shared.open(xcode16Dir)
        } else if fm.fileExists(atPath: legacyDir.path) {
            NSWorkspace.shared.open(legacyDir)
        } else {
            try? fm.createDirectory(at: xcode16Dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(xcode16Dir)
        }
    }

    private func whitelistScope(for kind: SymbolKind) -> WhitelistScope {
        switch kind {
        case .class, .protocol, .enum: return .class
        case .method: return .method
        case .property, .localVar, .macro: return .property
        }
    }
}
