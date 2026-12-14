import AppKit
import BuildExporter
import Foundation
import LanguageEngines
import Observation
import WorkbenchModels

@MainActor
@Observable
final class EnvironmentMonitor {
    typealias Scan = @Sendable (String?) async -> EnvironmentReport
    typealias Verify = @Sendable (String) -> Bool
    enum Component { case scripts, commandLineTools }
    typealias Install = @Sendable (Component) async throws -> Void

    private let defaults: UserDefaults
    private let scan: Scan
    private let verify: Verify
    private let install: Install
    @ObservationIgnored private var activeCheck: Task<Void, Never>?
    private(set) var report: EnvironmentReport?
    private(set) var directory: String?
    private(set) var checking = false
    private(set) var repairing = false
    private(set) var setupApp: URL?
    private(set) var noticeKey: String?
    private(set) var installing: Component?
    private(set) var installMessage: String?
    var showDetails = false

    init(defaults: UserDefaults = .standard, scan: @escaping Scan = EnvironmentProbe.scan,
         verify: @escaping Verify = EnvironmentProbe.isAppleXcode,
         install: @escaping Install = EnvironmentMonitor.performInstall) {
        self.defaults = defaults
        self.scan = scan
        self.verify = verify
        self.install = install
        directory = defaults.string(forKey: DeveloperToolchain.preferenceKey)
    }

    var canUpload: Bool { !checking && report?.canUpload == true }
    var canUseAltool: Bool { !checking && report?.canUseAltool == true }
    var statusKey: String {
        if repairing { return "env.repairing" }
        if checking || report == nil { return "env.checking" }
        return report?.uploadIssueKey ?? "env.ready"
    }

    /// Multiple entry points (activation, page entry and an IPA drop) can
    /// arrive simultaneously. They must all see the same completed check.
    func ensureChecked() async {
        if report == nil || checking { await refresh() }
    }

    func refresh() async {
        if let activeCheck { await activeCheck.value; return }
        guard installing == nil else { return }
        installMessage = nil
        // Resume the user's selection once first launch finishes in Xcode.
        await startCheck(candidate: setupApp?.appendingPathComponent("Contents/Developer").path)
    }

    private func startCheck(candidate: String?) async {
        checking = true
        repairing = candidate != nil
        noticeKey = nil
        // Navigation away from a SwiftUI .task must not cancel the shared check.
        let task = Task {
            defer {
                checking = false
                repairing = false
                activeCheck = nil
            }
            if let candidate { await verifyAndSelect(candidate) }
            else { report = await scan(directory) }
        }
        activeCheck = task
        await task.value
    }

    func reset() async {
        guard !checking else { return }
        defaults.removeObject(forKey: DeveloperToolchain.preferenceKey)
        directory = nil
        setupApp = nil
        await refresh()
    }

    func selectXcode(title: String) async {
        guard !checking, let app = MacPanels.chooseFile(title: title, extensions: ["app"]) else { return }
        let directory = app.appendingPathComponent("Contents/Developer").resolvingSymlinksInPath().path
        await repair(using: directory)
    }

    /// Check the actual candidate before committing. A failed repair leaves all
    /// running settings unchanged and offers the appropriate next action.
    func repair(using path: String) async {
        guard !checking else { return }
        await startCheck(candidate: path)
    }

    private func verifyAndSelect(_ path: String) async {
        setupApp = nil
        let verify = self.verify
        let valid = await Task.detached(priority: .userInitiated) { verify(path) }.value
        guard valid else { noticeKey = "env.invalidXcode"; return }
        let result = await scan(path)
        if result.setupRequired {
            setupApp = result.xcodeApp
            noticeKey = "env.setupHint"
            return
        }
        guard result.canUseAltool, result.available.contains(.xcodebuild) else {
            noticeKey = result.uploadIssueKey ?? "env.repairFailed"
            return
        }
        defaults.set(path, forKey: DeveloperToolchain.preferenceKey)
        directory = path
        report = result
        noticeKey = "env.repaired"
    }

    func open(_ url: URL) {
        if !NSWorkspace.shared.open(url) { noticeKey = "env.openFailed" }
    }

    func installXcode() {
        if !NSWorkspace.shared.open(URL(string: "macappstore://itunes.apple.com/app/id497799835")!) {
            open(URL(string: "https://apps.apple.com/app/id497799835")!)
        }
    }

    // Only a deliberate click can start an installation. macOS owns the
    // confirmation dialog, download and license for its command-line tools.
    nonisolated private static func performInstall(_ item: Component) async throws {
        switch item {
        case .scripts:
            try await ScriptComponent.repair()
        case .commandLineTools:
            let output = await ProcessRunner.probe("/usr/bin/xcode-select", ["--install"], directory: nil)
            guard output?.status == 0 else { throw CocoaError(.executableLoad) }
        }
    }

    func installComponent(_ item: Component) async {
        guard installing == nil, !checking, let report else { return }
        if item == .commandLineTools && !report.offersCommandLineTools { return }
        if item == .scripts && report.scriptComponent != nil { return }
        installing = item
        installMessage = nil
        do {
            try await install(item)
            installing = nil
            await refresh()
            if item == .commandLineTools {
                installMessage = "direct.installPrompt"
            } else {
                installMessage = self.report?.scriptComponent == nil ? "direct.installFailed" : "direct.installed"
            }
        } catch {
            installing = nil
            installMessage = item == .scripts ? "direct.installFailed" : "direct.cltFailed"
        }
    }
}

extension WorkbenchViewModel {
    /// Check hard dependencies before a job creates an output or touches a source project.
    /// The compiler-backed scanner, report tools and JS CLI have fallbacks.
    func missingRequirement(for job: WorkRequest) -> EnvironmentFeature? {
        guard let report = environment.report else { return nil }
        if job.includesBuild && !report.canBuild { return .build }
        if job.pipeline == .sourceObfuscation, selectedProfile?.runtimeMode == .standaloneSDK,
           !report.missing(.sdk).isEmpty { return .sdk }
        if job.pipeline == .ipaObfuscation {
            if !report.available.contains(.ditto)
                || (ipaSigningChoice != .unsigned && !report.available.contains(.codesign))
                || (!ipaP12CertificatePath.isEmpty && !report.available.contains(.security)) { return .signing }
            if ipaStripDWARF && !report.available.contains(.strip) { return .strip }
        }
        return nil
    }

    var environmentNotice: EnvironmentFeature? {
        guard let report = environment.report else { return nil }
        let candidates: [EnvironmentFeature]
        switch selectedSection {
        case .ipaUpload, .toolbox: return nil
        case .auditAndIntegrity: candidates = checkMode == .crash ? [.crash] : [.integrity]
        case .executeAndBuild, .projectsAndProfiles, .symbolAndResourceReview:
            if selectedSection == .executeAndBuild {
                guard jobPhase == .idle else { return nil }
                if selectedExecutionPipeline == .xcodeBuildExport {
                    return report.missing(.build).isEmpty ? nil : .build
                }
            }
            guard selectedProject != nil else { return nil }
            if let required = missingRequirement(for: mainRequest) { return required }
            var related = [EnvironmentFeature]()
            if projectIsIPA {
                if ipaObfuscateJS && ipaPreferExternalJSObfuscator { related.append(.javascript) }
                if selectedSection == .executeAndBuild { related.append(.device) }
            } else {
                if let options = selectedProfile?.options, options.obfuscateJS && options.preferExternalJSObfuscator {
                    related.append(.javascript)
                }
                if alsoExportIPA { related.append(.build) }
                if selectedProject?.projectKind == .iosNative { related.append(.source) }
            }
            if checkAfterProcessing { related.append(.integrity) }
            candidates = related
        }
        return candidates.first { !report.missing($0).isEmpty }
    }
}
