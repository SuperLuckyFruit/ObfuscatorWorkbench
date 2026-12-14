import Foundation
import MachO
import WorkbenchModels

public struct AltoolCommandSpec: Sendable, Equatable {
    public var arguments: [String]
    public var redactedDisplayCommand: String
    public var environmentOverrides: [String: String]

    public init(
        arguments: [String],
        redactedDisplayCommand: String,
        environmentOverrides: [String: String]
    ) {
        self.arguments = arguments
        self.redactedDisplayCommand = redactedDisplayCommand
        self.environmentOverrides = environmentOverrides
    }
}

private final class LockedUploadMetrics: @unchecked Sendable {
    private let lock = NSLock()
    private var maxProgress: Double = 0.0
    private var lastSpeed: String?
    private var deliveryUUID: String?
    private var errors: [String] = []
    private var warnings: [String] = []

    func update(progress: Double?, speed: String?, deliveryUUID: String?, error: String?, warning: String?) -> Double {
        lock.withLock {
            if let progress {
                maxProgress = max(maxProgress, min(1.0, max(0.0, progress)))
            }
            if let speed, !speed.isEmpty {
                lastSpeed = speed
            }
            if let deliveryUUID, !deliveryUUID.isEmpty {
                self.deliveryUUID = deliveryUUID
            }
            if let error, !error.isEmpty {
                errors.append(error)
            }
            if let warning, !warning.isEmpty {
                warnings.append(warning)
            }
            return maxProgress
        }
    }

    func snapshot() -> (progress: Double, speed: String?, deliveryUUID: String?, errors: [String], warnings: [String]) {
        lock.withLock {
            (maxProgress, lastSpeed, deliveryUUID, errors, warnings)
        }
    }
}

public struct AppStoreUploadService: Sendable {
    public static let passwordEnvVarName = "OBF_ASC_APP_PASSWORD"

    let connection: ASCTransport

    public init() { connection = .live }
    init(connection: ASCTransport) { self.connection = connection }

    // MARK: - 1. Offline IPA Package Inspection

    public func inspectIPA(at ipaURL: URL, checkArchitectures: Bool = true) async throws -> IPAPackageInspection {
        let fm = FileManager.default
        let standardized = ipaURL.standardizedFileURL
        guard fm.fileExists(atPath: standardized.path) else {
            throw WorkbenchError.fileNotFound(standardized.path)
        }
        let attrs = try fm.attributesOfItem(atPath: standardized.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else {
            throw WorkbenchError.unsupportedFormat("IPA file is empty: \(standardized.path)")
        }

        let tempRoot = fm.temporaryDirectory.appendingPathComponent("ObfWorkbench-InspectIPA-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dittoRes = try? await ProcessRunner.run(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", standardized.path, tempRoot.path]
        )
        if dittoRes?.exitCode != 0 {
            try Task.checkCancellation()
            let unzipRes = try await ProcessRunner.run(
                executablePath: "/usr/bin/unzip",
                arguments: ["-q", "-o", standardized.path, "-d", tempRoot.path]
            )
            if unzipRes.exitCode != 0 {
                throw WorkbenchError.unsupportedFormat("Failed to unpack IPA: \(unzipRes.stderr.isEmpty ? dittoRes?.stderr ?? "" : unzipRes.stderr)")
            }
        }

        let payloadURL = tempRoot.appendingPathComponent("Payload", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: payloadURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.unsupportedFormat("Invalid IPA: missing Payload directory.")
        }

        let payloadEntries = try fm.contentsOfDirectory(
            at: payloadURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        guard let appBundleURL = payloadEntries
            .filter({ $0.pathExtension.lowercased() == "app" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            .first else {
            throw WorkbenchError.unsupportedFormat("Invalid IPA: Payload contains no .app bundle.")
        }

        let infoPlistURL = appBundleURL.appendingPathComponent("Info.plist", isDirectory: false)
        var plist: [String: Any] = [:]
        if fm.fileExists(atPath: infoPlistURL.path),
           let data = try? Data(contentsOf: infoPlistURL),
           let decoded = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            plist = decoded
        }

        let fallbackName = appBundleURL.deletingPathExtension().lastPathComponent
        let appDisplayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? fallbackName
        let bundleIdentifier = (plist["CFBundleIdentifier"] as? String) ?? ""
        let shortVersion = (plist["CFBundleShortVersionString"] as? String) ?? ""
        let buildVersion = (plist["CFBundleVersion"] as? String) ?? ""
        let minimumOSVersion = (plist["MinimumOSVersion"] as? String) ?? ""
        let executableName = (plist["CFBundleExecutable"] as? String) ?? fallbackName
        let executableURL = appBundleURL.appendingPathComponent(executableName, isDirectory: false)

        let hasAppStoreInfoPlist = fm.fileExists(atPath: tempRoot.appendingPathComponent("AppStoreInfo.plist").path)
            || fm.fileExists(atPath: appBundleURL.appendingPathComponent("AppStoreInfo.plist").path)

        // CoreFoundation reads iOS executable headers without launching a
        // developer tool. Never load the inspected code or follow a bundle
        // executable outside this app.
        let readable = !executableName.isEmpty && !executableName.contains("/")
            && executableURL.resolvingSymlinksInPath().deletingLastPathComponent().path == appBundleURL.resolvingSymlinksInPath().path
            && fm.fileExists(atPath: executableURL.path)
        var architectures: [String] = []
        if readable, let cpus = CFBundleCopyExecutableArchitecturesForURL(executableURL as CFURL) as? [NSNumber] {
            architectures = cpus.compactMap { cpu -> String? in
                switch cpu.int32Value {
                case CPU_TYPE_ARM64: return "arm64"
                case CPU_TYPE_ARM64_32: return "arm64_32"
                case CPU_TYPE_ARM: return "arm"
                case CPU_TYPE_X86_64: return "x86_64"
                case CPU_TYPE_I386: return "i386"
                default: return nil
                }
            }
        }
        if readable, architectures.isEmpty, checkArchitectures {
            let lipoRes = try? await ProcessRunner.run(
                executablePath: "/usr/bin/lipo",
                arguments: ["-archs", executableURL.path]
            )
            if let lipoOut = lipoRes?.stdout, lipoRes?.exitCode == 0 {
                architectures = lipoOut
                    .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
                    .map(String.init)
                    .filter { !$0.isEmpty }
            }
        }

        var signingAuthority: String?
        var teamIdentifier: String?
        var isAdHocSigned = false
        let codesignRes = try? await ProcessRunner.run(
            executablePath: "/usr/bin/codesign",
            arguments: ["-dvvv", appBundleURL.path]
        )
        if let codesignRes, codesignRes.exitCode == 0 {
            let combined = codesignRes.stderr + "\n" + codesignRes.stdout
            for rawLine in combined.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("Authority="), signingAuthority == nil {
                    signingAuthority = String(line.dropFirst("Authority=".count))
                } else if line.hasPrefix("TeamIdentifier=") {
                    let val = String(line.dropFirst("TeamIdentifier=".count))
                    if val != "not set", !val.isEmpty {
                        teamIdentifier = val
                    }
                } else if line.hasPrefix("Signature=adhoc") {
                    isAdHocSigned = true
                }
            }
        }

        // Parse embedded.mobileprovision CMS payload
        let provisionURL = appBundleURL.appendingPathComponent("embedded.mobileprovision", isDirectory: false)
        let hasEmbeddedMobileProvision = fm.fileExists(atPath: provisionURL.path)
        var provisioningProfileName: String?
        var teamName: String?
        var provisioningExpirationTimestamp: TimeInterval?
        var isAppStoreDistributionProfile = false
        var hasProvisionedDevices = false

        if hasEmbeddedMobileProvision,
           let rawProvision = try? Data(contentsOf: provisionURL),
           let provPlist = Self.extractPlistFromMobileProvision(rawProvision) {
            provisioningProfileName = provPlist["Name"] as? String
            teamName = provPlist["TeamName"] as? String
            if teamIdentifier == nil, let teams = provPlist["TeamIdentifier"] as? [String], let first = teams.first {
                teamIdentifier = first
            }
            if let expDate = provPlist["ExpirationDate"] as? Date {
                provisioningExpirationTimestamp = expDate.timeIntervalSince1970
            }
            let provisionedDevices = provPlist["ProvisionedDevices"] as? [Any]
            hasProvisionedDevices = (provisionedDevices != nil && !(provisionedDevices?.isEmpty ?? true))
            let provisionsAllDevices = (provPlist["ProvisionsAllDevices"] as? Bool) ?? false
            let entitlements = provPlist["Entitlements"] as? [String: Any]
            let getTaskAllow = (entitlements?["get-task-allow"] as? Bool) ?? false
            let betaReportsActive = (entitlements?["beta-reports-active"] as? Bool) ?? false
            isAppStoreDistributionProfile = (!hasProvisionedDevices && !provisionsAllDevices && !getTaskAllow) || betaReportsActive
        }

        // Build actionable readiness diagnostics
        var warnings: [String] = []
        if bundleIdentifier.isEmpty {
            warnings.append("Missing CFBundleIdentifier in Info.plist.")
        }
        if shortVersion.isEmpty || buildVersion.isEmpty {
            warnings.append("Missing CFBundleShortVersionString or CFBundleVersion in Info.plist.")
        }
        if architectures.isEmpty && !checkArchitectures {
            warnings.append("Unable to read executable architectures. The optional lipo check was skipped.")
        } else if !architectures.contains("arm64") {
            warnings.append("Missing arm64 executable slice (detected: \(architectures.isEmpty ? "none" : architectures.joined(separator: ", "))).")
        }
        if isAdHocSigned || signingAuthority == nil {
            warnings.append("Package is unsigned or Ad-Hoc signed. App Store Connect requires an Apple Distribution certificate.")
        }
        if !hasEmbeddedMobileProvision {
            warnings.append("No embedded.mobileprovision found (normal for Ad-Hoc/unsigned test IPAs; App Store upload requires an App Store Distribution profile).")
        } else if !isAppStoreDistributionProfile {
            warnings.append("Embedded provisioning profile appears to be Development/Ad-Hoc/Enterprise rather than App Store Distribution.")
        }
        if let exp = provisioningExpirationTimestamp, exp < Date().timeIntervalSince1970 {
            warnings.append("Embedded provisioning profile is expired.")
        }

        let isReady = !bundleIdentifier.isEmpty
            && !shortVersion.isEmpty
            && !buildVersion.isEmpty
            && architectures.contains("arm64")
            && !isAdHocSigned
            && signingAuthority != nil
            && hasEmbeddedMobileProvision
            && isAppStoreDistributionProfile
            && (provisioningExpirationTimestamp.map { $0 >= Date().timeIntervalSince1970 } ?? true)

        return IPAPackageInspection(
            ipaPath: standardized.path,
            fileSizeBytes: fileSize,
            appDisplayName: appDisplayName,
            bundleIdentifier: bundleIdentifier,
            shortVersion: shortVersion,
            buildVersion: buildVersion,
            minimumOSVersion: minimumOSVersion,
            architectures: architectures,
            signingAuthority: signingAuthority,
            teamIdentifier: teamIdentifier,
            teamName: teamName,
            provisioningProfileName: provisioningProfileName,
            provisioningExpirationTimestamp: provisioningExpirationTimestamp,
            isAppStoreDistributionProfile: isAppStoreDistributionProfile,
            hasEmbeddedMobileProvision: hasEmbeddedMobileProvision,
            hasAppStoreInfoPlist: hasAppStoreInfoPlist,
            isEncryptedBinary: false,
            readinessWarnings: warnings,
            isReadyForAppStoreUpload: isReady
        )
    }

    public static func extractPlistFromMobileProvision(_ data: Data) -> [String: Any]? {
        guard let startRange = data.range(of: Data("<?xml".utf8)),
              let endRange = data.range(of: Data("</plist>".utf8), options: [], in: startRange.lowerBound..<data.endIndex) else {
            return nil
        }
        let xmlData = data.subdata(in: startRange.lowerBound..<endRange.upperBound)
        return (try? PropertyListSerialization.propertyList(from: xmlData, options: [], format: nil)) as? [String: Any]
    }

    // MARK: - 2. Secure altool Command Construction

    public static func buildAltoolCommand(for request: IPAUploadRequest) throws -> AltoolCommandSpec {
        let ipaPath = request.ipaPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ipaPath.isEmpty else {
            throw WorkbenchError.invalidArguments("IPA path is required.")
        }

        var args: [String] = ["altool"]
        switch request.action {
        case .checkAccess:
            throw WorkbenchError.invalidArguments("An App Store Connect access check uses the direct API.")
        case .uploadToAppStore:
            args.append(contentsOf: ["--upload-package", ipaPath, "--show-progress"])
            if request.waitForProcessing && request.transport == .httpsDefault {
                args.append("--wait")
            }
        case .validateOnly:
            args.append(contentsOf: ["--validate-app", ipaPath, "--show-progress"])
        }

        if request.transport != .httpsDefault {
            let throttle = max(1, request.throttleKbps ?? 100_000)
            args.append(contentsOf: ["--transport", request.transport.rawValue, "--throttle", "\(throttle)"])
        } else if let throttle = request.throttleKbps, throttle > 0 {
            args.append(contentsOf: ["--throttle", "\(throttle)"])
        }

        let auth = try buildAuthArguments(
            authMode: request.authMode,
            appleID: request.appleID,
            appSpecificPassword: request.appSpecificPassword,
            useKeychainItem: request.useKeychainItem,
            keychainItemName: request.keychainItemName,
            apiKeyID: request.apiKeyID,
            apiIssuerID: request.apiIssuerID,
            p8FilePath: request.p8FilePath,
            providerPublicID: request.providerPublicID
        )
        args.append(contentsOf: auth.arguments)

        let display = (["xcrun"] + args).joined(separator: " ")
        return AltoolCommandSpec(
            arguments: args,
            redactedDisplayCommand: display,
            environmentOverrides: auth.environmentOverrides
        )
    }

    private static func buildAuthArguments(
        authMode: IPAUploadAuthMode,
        appleID: String,
        appSpecificPassword: String,
        useKeychainItem: Bool,
        keychainItemName: String,
        apiKeyID: String,
        apiIssuerID: String,
        p8FilePath: String,
        providerPublicID: String
    ) throws -> (arguments: [String], environmentOverrides: [String: String]) {
        var args: [String] = []
        var env: [String: String] = [:]

        switch authMode {
        case .appleIDPassword:
            let trimmedID = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else {
                throw WorkbenchError.invalidArguments("Apple ID is required.")
            }
            args.append(contentsOf: ["-u", trimmedID])
            if useKeychainItem {
                let item = keychainItemName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !item.isEmpty else {
                    throw WorkbenchError.invalidArguments("Keychain item name is required when Keychain mode is enabled.")
                }
                args.append(contentsOf: ["-p", "@keychain:\(item)"])
            } else {
                let pwd = appSpecificPassword.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !pwd.isEmpty else {
                    throw WorkbenchError.invalidArguments("App-Specific Password is required.")
                }
                args.append(contentsOf: ["-p", "@env:\(passwordEnvVarName)"])
                env[passwordEnvVarName] = pwd
            }

        case .apiKey:
            let keyID = apiKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
            let issuerID = apiIssuerID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyID.isEmpty, !issuerID.isEmpty else {
                throw WorkbenchError.invalidArguments("Both API Key ID and Issuer ID are required.")
            }
            args.append(contentsOf: ["--api-key", keyID, "--api-issuer", issuerID])
            let p8 = p8FilePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p8.isEmpty {
                let p8URL = URL(fileURLWithPath: p8).standardizedFileURL
                guard FileManager.default.fileExists(atPath: p8URL.path) else {
                    throw WorkbenchError.fileNotFound(p8URL.path)
                }
                args.append(contentsOf: ["--p8-file-path", p8URL.path])
                env["API_PRIVATE_KEYS_DIR"] = p8URL.deletingLastPathComponent().path
            }
        }

        let trimmedProvider = providerPublicID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedProvider.isEmpty {
            args.append(contentsOf: ["--provider-public-id", trimmedProvider])
        }

        return (args, env)
    }

    // MARK: - 3. Streaming Progress / Speed / Delivery UUID Parsers

    public static func parseProgressPercentage(from line: String) -> Double? {
        let pattern = #"(\d{1,3}(?:\.\d+)?)\s*%"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line),
              let pct = Double(line[range]) else {
            return nil
        }
        guard pct >= 0.0, pct <= 100.0 else { return nil }
        return pct / 100.0
    }

    public static func parseTransferRate(from line: String) -> String? {
        let pattern = #"(\d+(?:\.\d+)?\s*(?:B/s|KB/s|kB/s|MB/s|GB/s|Kbps|Mbps))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return String(line[range])
    }

    public static func parseDeliveryUUID(from line: String) -> String? {
        let lower = line.lowercased()
        guard lower.contains("delivery") || lower.contains("uuid") || lower.contains("upload id") else {
            return nil
        }
        let pattern = #"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return String(line[range])
    }

    // MARK: - 4. Execute Upload or Validation (4-Stage Telemetry)

    public func executeUploadOrValidation(
        request: IPAUploadRequest,
        backend: IPAUploadBackend = .altool,
        language: AppLanguage = .english,
        confirmedPackage: IPAPackageInspection? = nil,
        executablePath: String = "/usr/bin/xcrun",
        checkArchitectures: Bool = true,
        onProgress: (@Sendable (ExecutionProgressEvent) -> Void)? = nil,
        onLog: (@Sendable (BuildLogLine) -> Void)? = nil
    ) async throws -> IPAUploadResult {
        let startedAt = Date().timeIntervalSince1970

        @Sendable
        func emit(
            stageId: String,
            status: ExecutionStageStatus,
            progress: Double,
            detail: String? = nil,
            metricsSummary: String? = nil,
            files: Int? = nil,
            artifacts: Int? = nil,
            logMessage: String? = nil,
            logLevel: ExecutionLogLevel? = nil
        ) {
            onProgress?(
                ExecutionProgressEvent(
                    pipeline: .appStoreUpload,
                    stageId: stageId,
                    status: status,
                    stageProgress: progress,
                    detailText: detail,
                    metricsSummary: metricsSummary,
                    filesProcessed: files,
                    artifactsProduced: artifacts,
                    logMessage: logMessage,
                    logLevel: logLevel
                )
            )
        }

        func emitLog(_ text: String, stream: BuildLogStream = .system, level: BuildLogLevel = .info, stageId: String) {
            onLog?(
                BuildLogLine(
                    text: text,
                    stream: stream,
                    level: level,
                    stageId: stageId,
                    pipeline: .appStoreUpload
                )
            )
        }

        // Inspect and transmit the same immutable copy. APFS clones the file
        // where supported, even for multi-gigabyte packages.
        let source = URL(fileURLWithPath: request.ipaPath).standardizedFileURL
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ASC-" + UUID().uuidString)
        let snapshot = scratch.appendingPathComponent("Upload.ipa")
        let direct = backend == .direct
        let needsSnapshot = direct && request.action == .uploadToAppStore
        defer { if needsSnapshot { try? FileManager.default.removeItem(at: scratch) } }

        // Stage 1: Inspect IPA
        emit(stageId: "upload.inspect", status: .running, progress: 0.2, detail: "Inspecting IPA package metadata...")
        emitLog("Inspecting IPA: \(request.ipaPath)", stageId: "upload.inspect")

        let inspection: IPAPackageInspection
        do {
            if needsSnapshot {
                try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                let file = source.resolvingSymlinksInPath()
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw WorkbenchError.invalidArguments("Select a regular IPA file.")
                }
                try FileManager.default.copyItem(at: file, to: snapshot)
            }
            var info = try await inspectIPA(at: needsSnapshot ? snapshot : source, checkArchitectures: checkArchitectures && !direct)
            info.ipaPath = source.path
            if let confirmedPackage {
                guard info.ipaPath == confirmedPackage.ipaPath, info.fileSizeBytes == confirmedPackage.fileSizeBytes,
                      info.bundleIdentifier == confirmedPackage.bundleIdentifier, info.shortVersion == confirmedPackage.shortVersion,
                      info.buildVersion == confirmedPackage.buildVersion, info.teamIdentifier == confirmedPackage.teamIdentifier else {
                    throw ASCError(message: L10n.tr("desk.packageChanged", language))
                }
            }
            inspection = info
        } catch {
            emitLog("IPA inspection failed: \(error.localizedDescription)", stream: .stderr, level: .error, stageId: "upload.inspect")
            emit(
                stageId: "upload.inspect",
                status: .failed,
                progress: 0.2,
                detail: error.localizedDescription,
                logMessage: error.localizedDescription,
                logLevel: .error
            )
            throw error
        }

        let sizeStr = ByteCountFormatter.string(fromByteCount: inspection.fileSizeBytes, countStyle: .file)
        let inspectSummary = "\(inspection.bundleIdentifier) v\(inspection.shortVersion) (\(inspection.buildVersion)) · \(sizeStr)"
        emitLog("Found Bundle ID \"\(inspection.bundleIdentifier)\", Version \(inspection.shortVersion) (\(inspection.buildVersion)), Size \(sizeStr).", stageId: "upload.inspect")
        for warn in inspection.readinessWarnings {
            emitLog("warning: \(warn)", stream: .stderr, level: .warning, stageId: "upload.inspect")
        }
        emit(
            stageId: "upload.inspect",
            status: .completed,
            progress: 1.0,
            detail: inspectSummary,
            metricsSummary: inspectSummary,
            files: 1
        )

        if direct {
            return try await deliverDirectly(request, info: inspection, snapshot: snapshot, language: language,
                                             startedAt: startedAt, progress: onProgress, log: onLog)
        }

        // Stage 2: Prepare Credentials & Command
        emit(stageId: "upload.auth", status: .running, progress: 0.4, detail: "Validating Apple credentials...")
        let commandSpec: AltoolCommandSpec
        do {
            commandSpec = try Self.buildAltoolCommand(for: request)
        } catch {
            emitLog("Authentication setup failed: \(error.localizedDescription)", stream: .stderr, level: .error, stageId: "upload.auth")
            emit(
                stageId: "upload.auth",
                status: .failed,
                progress: 0.4,
                detail: error.localizedDescription,
                logMessage: error.localizedDescription,
                logLevel: .error
            )
            throw error
        }
        emitLog("Executing: \(commandSpec.redactedDisplayCommand)", stageId: "upload.auth")
        emit(
            stageId: "upload.auth",
            status: .completed,
            progress: 1.0,
            detail: request.authMode == .apiKey ? "API Key (\(request.apiKeyID))" : request.appleID,
            metricsSummary: request.authMode == .apiKey ? "JWT API Key" : "Apple ID"
        )

        // Stage 3: Execute Transfer / Cloud Validation
        let actionLabel = request.action == .uploadToAppStore ? "Uploading IPA to App Store Connect..." : "Validating IPA with App Store Connect..."
        emit(stageId: "upload.transfer", status: .running, progress: 0.05, detail: actionLabel)

        var mergedEnv = ProcessInfo.processInfo.environment
        for (k, v) in commandSpec.environmentOverrides {
            mergedEnv[k] = v
        }

        let metrics = LockedUploadMetrics()
        let procRes = try await ProcessRunner.run(
            executablePath: executablePath,
            arguments: commandSpec.arguments,
            environment: mergedEnv
        ) { rawLine in
            let text = rawLine.text
            let lower = text.lowercased()
            let parsedPct = Self.parseProgressPercentage(from: text)
            let parsedSpeed = Self.parseTransferRate(from: text)
            let parsedUUID = Self.parseDeliveryUUID(from: text)

            let isErr = rawLine.isError || lower.contains("error:") || lower.contains("itms-") || lower.contains("authentication failed")
            let isWarn = !isErr && (rawLine.isWarning || lower.contains("warning:"))
            let level: BuildLogLevel = isErr ? .error : (isWarn ? .warning : .info)

            onLog?(
                BuildLogLine(
                    text: text,
                    stream: rawLine.stream,
                    level: level,
                    timestamp: rawLine.timestamp,
                    stageId: "upload.transfer",
                    pipeline: .appStoreUpload
                )
            )

            let currentPct = metrics.update(
                progress: parsedPct,
                speed: parsedSpeed,
                deliveryUUID: parsedUUID,
                error: isErr ? text : nil,
                warning: isWarn ? text : nil
            )

            if parsedPct != nil || parsedSpeed != nil || isErr || isWarn {
                let speedSummary = parsedSpeed.map { "Speed: \($0)" }
                emit(
                    stageId: "upload.transfer",
                    status: .running,
                    progress: max(0.05, currentPct),
                    detail: text,
                    metricsSummary: speedSummary,
                    logMessage: text,
                    logLevel: isErr ? .error : (isWarn ? .warning : .info)
                )
            }
        }

        let elapsed = max(0.01, Date().timeIntervalSince1970 - startedAt)
        let snap = metrics.snapshot()

        if procRes.exitCode != 0 {
            let trimmedStderr = procRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let errDetail = snap.errors.last
                ?? (trimmedStderr.isEmpty ? "altool exited with code \(procRes.exitCode)" : trimmedStderr)
            emit(
                stageId: "upload.transfer",
                status: .failed,
                progress: max(0.1, snap.progress),
                detail: errDetail,
                logMessage: errDetail,
                logLevel: .error
            )
            emit(
                stageId: "upload.confirm",
                status: .failed,
                progress: 0.0,
                detail: errDetail,
                logMessage: errDetail,
                logLevel: .error
            )
            return IPAUploadResult(
                succeeded: false,
                action: request.action,
                ipaPath: inspection.ipaPath,
                inspection: inspection,
                deliveryUUID: snap.deliveryUUID,
                averageSpeedDescription: snap.speed,
                elapsedSeconds: elapsed,
                errors: snap.errors.isEmpty ? [errDetail] : snap.errors,
                warnings: inspection.readinessWarnings + snap.warnings
            )
        }

        let computedSpeed: String = snap.speed ?? {
            let bytesPerSec = Int64(Double(inspection.fileSizeBytes) / elapsed)
            return "\(ByteCountFormatter.string(fromByteCount: max(1, bytesPerSec), countStyle: .file))/s"
        }()

        emit(
            stageId: "upload.transfer",
            status: .completed,
            progress: 1.0,
            detail: "Transfer finished (\(computedSpeed))",
            metricsSummary: computedSpeed
        )

        // Stage 4: Confirmation
        let confirmDetail = snap.deliveryUUID.map { "Delivery UUID: \($0)" }
            ?? (request.action == .uploadToAppStore ? "Uploaded to App Store Connect." : "App Store validation passed.")
        emitLog(confirmDetail, stageId: "upload.confirm")
        emit(
            stageId: "upload.confirm",
            status: .completed,
            progress: 1.0,
            detail: confirmDetail,
            metricsSummary: snap.deliveryUUID ?? "OK",
            artifacts: 1
        )

        return IPAUploadResult(
            succeeded: true,
            action: request.action,
            ipaPath: inspection.ipaPath,
            inspection: inspection,
            deliveryUUID: snap.deliveryUUID,
            averageSpeedDescription: computedSpeed,
            elapsedSeconds: elapsed,
            errors: [],
            warnings: inspection.readinessWarnings + snap.warnings
        )
    }

    // MARK: - 5. Keychain Storage & Provider Lookup

    public func storePasswordInKeychain(
        appleID: String,
        appSpecificPassword: String,
        keychainItemName: String,
        executablePath: String = "/usr/bin/xcrun",
        onLog: (@Sendable (BuildLogLine) -> Void)? = nil
    ) async throws {
        let trimmedID = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPwd = appSpecificPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedItem = keychainItemName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !trimmedPwd.isEmpty, !trimmedItem.isEmpty else {
            throw WorkbenchError.invalidArguments("Apple ID, App-Specific Password, and Keychain Item Name are required.")
        }

        var env = ProcessInfo.processInfo.environment
        env[Self.passwordEnvVarName] = trimmedPwd

        let args = [
            "altool",
            "--store-password-in-keychain-item", trimmedItem,
            "-u", trimmedID,
            "-p", "@env:\(Self.passwordEnvVarName)"
        ]
        onLog?(BuildLogLine(text: "Storing App-Specific Password in macOS Keychain item '\(trimmedItem)'...", stream: .system, level: .info, stageId: "upload.auth", pipeline: .appStoreUpload))

        let res = try await ProcessRunner.run(
            executablePath: executablePath,
            arguments: args,
            environment: env,
            onLine: { line in
                onLog?(BuildLogLine(text: line.text, stream: line.stream, level: line.level, timestamp: line.timestamp, stageId: "upload.auth", pipeline: .appStoreUpload))
            }
        )
        if res.exitCode != 0 {
            throw WorkbenchError.compilerInvocationFailed(tool: "altool", exitCode: res.exitCode, stderr: res.stderr.isEmpty ? res.stdout : res.stderr)
        }
    }

    public func listProviders(
        authMode: IPAUploadAuthMode,
        appleID: String,
        appSpecificPassword: String,
        useKeychainItem: Bool,
        keychainItemName: String,
        apiKeyID: String,
        apiIssuerID: String,
        p8FilePath: String,
        executablePath: String = "/usr/bin/xcrun",
        onLog: (@Sendable (BuildLogLine) -> Void)? = nil
    ) async throws -> String {
        let auth = try Self.buildAuthArguments(
            authMode: authMode,
            appleID: appleID,
            appSpecificPassword: appSpecificPassword,
            useKeychainItem: useKeychainItem,
            keychainItemName: keychainItemName,
            apiKeyID: apiKeyID,
            apiIssuerID: apiIssuerID,
            p8FilePath: p8FilePath,
            providerPublicID: ""
        )

        var env = ProcessInfo.processInfo.environment
        for (k, v) in auth.environmentOverrides {
            env[k] = v
        }

        let args = ["altool", "--list-providers"] + auth.arguments
        onLog?(BuildLogLine(text: "Querying App Store Connect providers...", stream: .system, level: .info, stageId: "upload.auth", pipeline: .appStoreUpload))

        let res = try await ProcessRunner.run(
            executablePath: executablePath,
            arguments: args,
            environment: env,
            onLine: { line in
                onLog?(BuildLogLine(text: line.text, stream: line.stream, level: line.level, timestamp: line.timestamp, stageId: "upload.auth", pipeline: .appStoreUpload))
            }
        )
        if res.exitCode != 0 {
            throw WorkbenchError.compilerInvocationFailed(tool: "altool", exitCode: res.exitCode, stderr: res.stderr.isEmpty ? res.stdout : res.stderr)
        }
        return res.stdout.isEmpty ? res.stderr : res.stdout
    }
}
