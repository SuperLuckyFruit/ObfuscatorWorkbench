import AppKit
import BuildExporter
import ProfileStore
import SwiftUI
import WorkbenchModels
import XCTest
@testable import WorkbenchApp

@MainActor
final class EnvironmentTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "EnvironmentTests." + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func model(_ report: EnvironmentReport) async throws -> WorkbenchViewModel {
        let monitor = EnvironmentMonitor(defaults: try isolatedDefaults(), scan: { _ in report })
        await monitor.refresh()
        return WorkbenchViewModel(database: try ProfileDatabase.inMemory(), environment: monitor)
    }

    func testClassificationAndFallbacks() async throws {
        var result = EnvironmentReport(available: [.xcrun, .unzip])
        XCTAssertEqual(result.uploadIssueKey, "env.noXcode")
        result.developerDirectory = "/Library/Developer/CommandLineTools"
        XCTAssertEqual(result.uploadIssueKey, "env.clt")
        result.developerDirectory = "/Applications/Xcode.app/Contents/Developer"
        result.xcodeVersion = "27.2"
        XCTAssertEqual(result.uploadIssueKey, "env.noAltool")
        result.setupRequired = true
        XCTAssertEqual(result.uploadIssueKey, "env.setup")
        result.setupRequired = false
        result.available.insert(.altool)
        XCTAssertTrue(result.canUpload, "unzip is sufficient when ditto is unavailable")
        XCTAssertFalse(result.canBuild)
        XCTAssertFalse(result.missing(.javascript).isEmpty)
        XCTAssertNil(result.uploadIssueKey)
        result.available.remove(.unzip)
        XCTAssertEqual(result.uploadIssueKey, "env.noUnpack")
        XCTAssertFalse(result.canUpload)
        XCTAssertTrue(result.canUseAltool)
        result.available.remove(.xcrun)
        XCTAssertEqual(result.uploadIssueKey, "env.noXcrun")
        XCTAssertFalse(result.canUseAltool)
    }

    func testOptionalAndAlternativeToolsDoNotBlockMainFeatures() {
        var result = EnvironmentReport(available: Set(EnvironmentTool.allCases).subtracting([.unzip, .npm]))
        XCTAssertTrue(result.canUpload)
        XCTAssertTrue(result.missing(.inspection).isEmpty)
        XCTAssertTrue(result.missing(.javascript).isEmpty)
        result.available.remove(.jsCLI)
        XCTAssertEqual(result.featureOrder.first, .javascript)
        XCTAssertEqual(result.missing(.javascript), [.npm, .jsCLI])
        XCTAssertFalse(result.needsXcode)
        result.available.remove(.lipo)
        XCTAssertTrue(result.missing(.inspection).isEmpty, "CoreFoundation reads architectures without lipo")
        XCTAssertEqual(result.featureOrder.first, .javascript)
        XCTAssertTrue(result.canUpload)
        XCTAssertTrue(result.needsXcode)
    }

    func testRecheckResumesPendingFirstLaunchAndOnlyThenSavesXcode() async throws {
        actor FirstLaunch {
            var ready = false
            func finish() { ready = true }
        }
        let setup = FirstLaunch()
        let defaults = try isolatedDefaults()
        let candidate = "/Test Xcode.app/Contents/Developer"
        let monitor = EnvironmentMonitor(defaults: defaults, scan: { path in
            guard let path else { return EnvironmentReport(available: [.xcrun], repairDirectory: candidate) }
            let ready = await setup.ready
            return EnvironmentReport(available: ready ? [.xcrun, .altool, .xcodebuild, .ditto] : [.xcrun, .ditto],
                                     developerDirectory: path, xcodeVersion: "27", setupRequired: !ready)
        }, verify: { $0 == candidate })
        await monitor.refresh()
        await monitor.repair(using: candidate)
        XCTAssertFalse(monitor.canUpload)
        XCTAssertNil(defaults.string(forKey: DeveloperToolchain.preferenceKey))
        XCTAssertNotNil(monitor.setupApp)
        await setup.finish()
        await monitor.refresh()
        XCTAssertTrue(monitor.canUpload)
        XCTAssertNil(monitor.setupApp)
        XCTAssertEqual(monitor.directory, candidate)
        XCTAssertEqual(defaults.string(forKey: DeveloperToolchain.preferenceKey), candidate)
    }

    func testPageChangeAndConcurrentChecksShareOneResult() async throws {
        actor Probe {
            var count = 0
            func run() async -> EnvironmentReport {
                count += 1
                try? await Task.sleep(for: .milliseconds(80))
                return EnvironmentReport(available: Task.isCancelled ? [] : [.xcrun, .altool, .ditto])
            }
        }
        let probe = Probe()
        let monitor = EnvironmentMonitor(defaults: try isolatedDefaults(), scan: { _ in await probe.run() })
        let initial = Task { await monitor.refresh() }
        let deadline = ContinuousClock.now + .seconds(1)
        while !monitor.checking && ContinuousClock.now < deadline { await Task.yield() }
        initial.cancel()
        await monitor.ensureChecked()
        XCTAssertTrue(monitor.canUpload)
        let count = await probe.count
        XCTAssertEqual(count, 1)
        await initial.value
    }

    func testSlowOrUnlaunchableProbeReturnsWithoutHanging() async {
        let start = ContinuousClock.now
        let timeout = await ProcessRunner.probe("/bin/sleep", ["5"], directory: nil, timeout: .milliseconds(80))
        XCTAssertNil(timeout)
        XCTAssertLessThan(start.duration(to: .now), .seconds(3))
        let missing = await ProcessRunner.probe("/nonexistent/xcrun", [], directory: nil)
        XCTAssertNil(missing)
    }

    func testSuccessfulRepairIsAppLocalAndReversible() async throws {
        let defaults = try isolatedDefaults()
        let candidate = "/Applications/Xcode Beta.app/Contents/Developer"
        let original = "/Library/Developer/CommandLineTools"
        let inherited = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
        let monitor = EnvironmentMonitor(defaults: defaults, scan: { custom in
            if let custom {
                return EnvironmentReport(available: [.xcrun, .xcodebuild, .altool, .ditto, .iosSDK],
                                         developerDirectory: custom, xcodeVersion: "27")
            }
            return EnvironmentReport(available: [.xcrun], developerDirectory: original, repairDirectory: candidate)
        }, verify: { $0 == candidate })
        XCTAssertFalse(monitor.canUpload)
        await monitor.refresh()
        XCTAssertEqual(monitor.report?.repairDirectory, candidate)
        XCTAssertFalse(monitor.canUpload)
        await monitor.repair(using: candidate)
        XCTAssertTrue(monitor.canUpload)
        XCTAssertEqual(monitor.noticeKey, "env.repaired")
        XCTAssertEqual(EnvironmentMonitor(defaults: defaults).directory, candidate)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.environment = ["DEVELOPER_DIR": original, "EXAMPLE": "unchanged"]
        DeveloperToolchain.apply(to: child, defaults: defaults)
        XCTAssertEqual(child.environment?["DEVELOPER_DIR"], candidate)
        XCTAssertEqual(child.environment?["EXAMPLE"], "unchanged")
        let systemTool = Process()
        systemTool.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        systemTool.environment = [:]
        DeveloperToolchain.apply(to: systemTool, defaults: defaults)
        XCTAssertNil(systemTool.environment?["DEVELOPER_DIR"])
        XCTAssertEqual(ProcessInfo.processInfo.environment["DEVELOPER_DIR"], inherited)
        await monitor.reset()
        XCTAssertNil(defaults.string(forKey: DeveloperToolchain.preferenceKey))
        XCTAssertFalse(monitor.canUpload)
        XCTAssertEqual(monitor.report?.developerDirectory, original)
    }

    func testFailedSelectionNeverReplacesPreviousDirectory() async throws {
        let defaults = try isolatedDefaults()
        defaults.set("/previous", forKey: DeveloperToolchain.preferenceKey)
        let monitor = EnvironmentMonitor(defaults: defaults, scan: { path in
            EnvironmentReport(available: [.xcrun, .xcodebuild], developerDirectory: path, xcodeVersion: "27",
                              setupRequired: path?.contains("Beta") == true)
        }, verify: { $0 != "/other.app" })
        await monitor.refresh()
        let before = monitor.report
        await monitor.repair(using: "/other.app")
        XCTAssertEqual(monitor.noticeKey, "env.invalidXcode")
        await monitor.repair(using: "/Xcode.app/Contents/Developer")
        XCTAssertEqual(monitor.noticeKey, "env.noAltool")
        await monitor.repair(using: "/Xcode-Beta.app/Contents/Developer")
        XCTAssertEqual(monitor.setupApp?.path, "/Xcode-Beta.app")
        XCTAssertEqual(monitor.noticeKey, "env.setupHint")
        XCTAssertEqual(monitor.report, before)
        XCTAssertEqual(defaults.string(forKey: DeveloperToolchain.preferenceKey), "/previous")
        XCTAssertFalse(monitor.checking)
    }

    func testEnvironmentIsFeatureScoped() async throws {
        let vm = try await model(.init(available: [.xcrun, .ditto, .altool, .codesign, .security]))
        XCTAssertTrue(vm.environment.canUpload)
        XCTAssertNil(vm.missingRequirement(for: .init(pipeline: .sourceObfuscation)))
        XCTAssertEqual(vm.missingRequirement(for: .init(pipeline: .sourceObfuscation, exportIPA: true)), .build)
        XCTAssertNil(vm.missingRequirement(for: .init(pipeline: .ipaObfuscation)))
        vm.ipaStripDWARF = true
        XCTAssertEqual(vm.missingRequirement(for: .init(pipeline: .ipaObfuscation)), .strip)
        vm.selectedSection = .auditAndIntegrity
        XCTAssertEqual(vm.environmentNotice, .integrity)
        vm.checkMode = .crash
        XCTAssertEqual(vm.environmentNotice, .crash)
        vm.selectedSection = .ipaUpload
        XCTAssertNil(vm.environmentNotice)
        await vm.execute(.init(pipeline: .xcodeBuildExport))
        XCTAssertTrue(vm.environment.showDetails)
        XCTAssertNil(vm.runningJob)
        XCTAssertNil(vm.lastBuildResult)
    }

    func testFreshMacCanUseDirectUploadAndBundleWithoutXcodeOrNode() async throws {
        let report = EnvironmentReport(available: [.unzip, .codesign], scriptComponent: .bundled)
        let vm = try await model(report)
        XCTAssertEqual(vm.uploadBackend, .direct)
        XCTAssertTrue(vm.currentUploadReady)
        XCTAssertTrue(report.missing(.direct).isEmpty)
        XCTAssertTrue(report.missing(.javascript).isEmpty)
        XCTAssertFalse(report.canUseAltool)
        vm.uploadTransport = .aspera
        vm.uploadThrottleKbpsText = "1234"
        vm.uploadAppSpecificPassword = "never forward"
        let request = vm.uploadRequest(path: "/test.ipa", action: .checkAccess)
        XCTAssertEqual(request.authMode, .apiKey)
        XCTAssertEqual(request.appleID, "")
        XCTAssertEqual(request.appSpecificPassword, "")
        XCTAssertEqual(request.providerPublicID, "")
        XCTAssertEqual(request.transport, .httpsDefault)
        XCTAssertNil(request.throttleKbps)
        vm.uploadBackend = .altool
        XCTAssertFalse(vm.currentUploadReady)
        XCTAssertEqual(vm.uploadRequest(path: "/test.ipa", action: .validateOnly).authMode, .appleIDPassword)
        let broken = try await model(.init(available: [.altool, .xcrun]))
        XCTAssertFalse(broken.currentUploadReady)
    }

    func testOptionalInstallRequiresActionAndRechecksAfterRepair() async throws {
        actor Recorder {
            var calls: [EnvironmentMonitor.Component] = []
            func install(_ item: EnvironmentMonitor.Component) { calls.append(item) }
            func scan() -> EnvironmentReport {
                .init(available: [.ditto, .xcrun],
                      scriptComponent: calls.contains(.scripts) ? .installed : nil,
                      commandLineToolsInstalled: calls.contains(.commandLineTools))
            }
        }
        let recorder = Recorder()
        let monitor = EnvironmentMonitor(defaults: try isolatedDefaults(), scan: { _ in await recorder.scan() },
                                         install: { await recorder.install($0) })
        await monitor.refresh()
        let initial = await recorder.calls
        XCTAssertEqual(initial, [])
        XCTAssertEqual(monitor.report?.offersCommandLineTools, true)
        await monitor.installComponent(.scripts)
        XCTAssertEqual(monitor.report?.scriptComponent, .installed)
        XCTAssertEqual(monitor.installMessage, "direct.installed")
        await monitor.installComponent(.scripts)
        await monitor.installComponent(.commandLineTools)
        await monitor.installComponent(.commandLineTools)
        let calls = await recorder.calls
        XCTAssertEqual(calls, [.scripts, .commandLineTools])
        XCTAssertEqual(monitor.report?.offersCommandLineTools, false)
        XCTAssertNil(monitor.installing)
    }

    func testFailedRepairCannotMarkMissingComponentsAsInstalled() async throws {
        let monitor = EnvironmentMonitor(defaults: try isolatedDefaults(), scan: { _ in .init(available: [.ditto]) },
                                         install: { _ in throw URLError(.cannotDecodeContentData) })
        await monitor.refresh()
        await monitor.installComponent(.scripts)
        XCTAssertNil(monitor.report?.scriptComponent)
        XCTAssertEqual(monitor.installMessage, "direct.installFailed")
        await monitor.installComponent(.commandLineTools)
        XCTAssertEqual(monitor.installMessage, "direct.cltFailed")
        XCTAssertNil(monitor.installing)
    }

    func testLocalInspectionStillWorksAndAltoolActionsAreBlocked() async throws {
        let vm = try await model(.init(available: [.xcrun, .ditto, .codesign]))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Payload/Sample.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "test.example", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"
        ], format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Info.plist"))
        let ipa = root.appendingPathComponent("Sample.ipa")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", app.deletingLastPathComponent().path, ipa.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        vm.selectedSection = .ipaUpload
        vm.uploadIPAPath = ipa.path
        await vm.inspectUploadIPA()
        XCTAssertEqual(vm.uploadIPAInspection?.bundleIdentifier, "test.example")
        XCTAssertTrue(vm.uploadIPAInspection?.readinessWarnings.contains { $0.contains("lipo") } == true)
        XCTAssertFalse(vm.environment.canUpload)
        // No Apple account, network request or Keychain write is needed.
        await vm.queryAppStoreProviders()
        await vm.saveUploadPasswordToKeychain()
        XCTAssertNil(vm.errorMessage)
        XCTAssertNil(vm.lastIPAUploadResult)
        XCTAssertFalse(vm.isBusy)
    }

    func testAppleSignedExecutableWithUnrelatedIdentityCannotStandInForXcode() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appendingPathComponent("Xcode_26.6.app/Contents")
        let developer = contents.appendingPathComponent("Developer")
        let macOS = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: developer, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleShortVersionString": "26.6",
            "CFBundleExecutable": "Xcode", "CFBundlePackageType": "APPL"
        ], format: .xml, options: 0)
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                                         to: macOS.appendingPathComponent("Xcode"))
        XCTAssertEqual(EnvironmentProbe.xcodeVersion(at: developer.path), "26.6")
        XCTAssertFalse(EnvironmentProbe.isAppleXcode(directory: developer.path))
    }

    func testInstalledToolsAndRepairOnMacWithXcode() async throws {
        let defaults = try isolatedDefaults()
        defaults.set("/Library/Developer/CommandLineTools", forKey: DeveloperToolchain.preferenceKey)
        let monitor = EnvironmentMonitor(defaults: defaults)
        await monitor.refresh()
        XCTAssertFalse(monitor.canUpload)
        guard let path = monitor.report?.repairDirectory else {
            throw XCTSkip("No Xcode with altool found on this Mac")
        }
        await monitor.repair(using: path)
        if monitor.setupApp != nil { throw XCTSkip("Xcode needs first launch") }
        let report = try XCTUnwrap(monitor.report)
        XCTAssertTrue(report.canUpload, "\(monitor.noticeKey ?? "") \(report)")
        XCTAssertTrue(report.available.contains(.xcodebuild))
        XCTAssertEqual(monitor.directory, path)
        let check = await ProcessRunner.probe("/usr/bin/xcrun", ["--find", "altool"], directory: monitor.directory)
        XCTAssertEqual(check?.status, 0)
        XCTAssertTrue(check?.text.hasSuffix("/altool") == true)
    }

    func testTranslations() {
        let keys = L10n.allKeys.filter { $0.hasPrefix("env.") || $0.hasPrefix("direct.") }
        XCTAssertGreaterThan(keys.count, 90)
        XCTAssertTrue(Set(EnvironmentFeature.allCases.map(\.labelKey)).isSubset(of: keys))
        for key in keys {
            for language in AppLanguage.allCases {
                let text = L10n.tr(key, language)
                XCTAssertNotEqual(text, key)
                XCTAssertFalse(text.isEmpty)
                XCTAssertEqual(text.components(separatedBy: "%@").count, L10n.tr(key, .english).components(separatedBy: "%@").count)
            }
        }
    }
}
