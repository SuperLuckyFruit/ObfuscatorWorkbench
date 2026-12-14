import Foundation
import WorkbenchModels

public struct XcodeBuildService: Sendable {
    public let xcodebuildPath: String
    public let codesignPath: String
    public let dittoPath: String
    public let securityPath: String

    public init(
        xcodebuildPath: String = "/usr/bin/xcodebuild",
        codesignPath: String = "/usr/bin/codesign",
        dittoPath: String = "/usr/bin/ditto",
        securityPath: String = "/usr/bin/security"
    ) {
        self.xcodebuildPath = xcodebuildPath
        self.codesignPath = codesignPath
        self.dittoPath = dittoPath
        self.securityPath = securityPath
    }

    // MARK: - Project Discovery

    public func discoverProject(at path: URL) async throws -> XcodeProjectInfo {
        let fm = FileManager.default
        let resolvedURL = canonicalURL(path)
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw WorkbenchError.fileNotFound(resolvedURL.path)
        }

        let (containerURL, kind, rootURL) = try resolveContainer(at: resolvedURL)

        let args: [String]
        switch kind {
        case .workspace:
            args = ["-list", "-json", "-workspace", containerURL.path]
        case .project:
            args = ["-list", "-json", "-project", containerURL.path]
        }

        let result = try await ProcessRunner.run(
            executablePath: xcodebuildPath,
            arguments: args,
            workingDirectory: rootURL
        )

        guard result.exitCode == 0 else {
            let tail = tailText(from: result.logLines, fallback: result.stderr)
            throw WorkbenchError.xcodebuildFailed(exitCode: result.exitCode, logTail: tail)
        }

        guard let jsonData = result.stdout.data(using: .utf8),
              let rawObject = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw WorkbenchError.unsupportedFormat("Invalid JSON returned by xcodebuild -list -json for \(containerURL.path)")
        }

        switch kind {
        case .project:
            let projDict = rawObject["project"] as? [String: Any] ?? [:]
            let name = projDict["name"] as? String ?? containerURL.deletingPathExtension().lastPathComponent
            let schemes = deduplicatedStrings(projDict["schemes"] as? [String] ?? [])
            let targets = deduplicatedStrings(projDict["targets"] as? [String] ?? [])
            let configurations = deduplicatedStrings(projDict["configurations"] as? [String] ?? [])
            return XcodeProjectInfo(
                rootPath: rootURL.path,
                containerPath: containerURL.path,
                containerKind: .project,
                name: name,
                schemes: schemes,
                targets: targets,
                configurations: configurations
            )
        case .workspace:
            let wsDict = rawObject["workspace"] as? [String: Any] ?? [:]
            let name = wsDict["name"] as? String ?? containerURL.deletingPathExtension().lastPathComponent
            let schemes = deduplicatedStrings(wsDict["schemes"] as? [String] ?? [])

            // Workspace `-list -json` omits targets/configurations; inspect sibling non-Pods project if present.
            var targets: [String] = []
            var configurations: [String] = []
            if let siblingProject = findFirstXcodeproj(in: rootURL) {
                if let subResult = try? await ProcessRunner.run(
                    executablePath: xcodebuildPath,
                    arguments: ["-list", "-json", "-project", siblingProject.path],
                    workingDirectory: rootURL
                ), subResult.exitCode == 0,
                   let subData = subResult.stdout.data(using: .utf8),
                   let subJSON = try? JSONSerialization.jsonObject(with: subData) as? [String: Any],
                   let subProj = subJSON["project"] as? [String: Any] {
                    targets = deduplicatedStrings(subProj["targets"] as? [String] ?? [])
                    configurations = deduplicatedStrings(subProj["configurations"] as? [String] ?? [])
                }
            }

            return XcodeProjectInfo(
                rootPath: rootURL.path,
                containerPath: containerURL.path,
                containerKind: .workspace,
                name: name,
                schemes: schemes,
                targets: targets,
                configurations: configurations
            )
        }
    }

    // MARK: - Build & Export

    public func buildAndExportStream(
        options: BuildExportOptions,
        extraBuildSettings: [String: String] = [:]
    ) -> AsyncThrowingStream<BuildLogLine, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    _ = try await buildAndExport(options: options, extraBuildSettings: extraBuildSettings) { line in
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func buildAndExport(
        options: BuildExportOptions,
        extraBuildSettings: [String: String] = [:],
        onLog: (@Sendable (BuildLogLine) -> Void)? = nil
    ) async throws -> BuildExportResult {
        try await buildAndExportInternal(
            options: options,
            extraBuildSettings: extraBuildSettings,
            onProgress: nil,
            onLog: onLog
        )
    }

    public func buildAndExport(
        options: BuildExportOptions,
        extraBuildSettings: [String: String] = [:],
        onProgress: @escaping @Sendable (ExecutionProgressEvent) -> Void,
        onLog: (@Sendable (BuildLogLine) -> Void)? = nil
    ) async throws -> BuildExportResult {
        try await buildAndExportInternal(
            options: options,
            extraBuildSettings: extraBuildSettings,
            onProgress: onProgress,
            onLog: onLog
        )
    }

    private func buildAndExportInternal(
        options: BuildExportOptions,
        extraBuildSettings: [String: String],
        onProgress: (@Sendable (ExecutionProgressEvent) -> Void)?,
        onLog: (@Sendable (BuildLogLine) -> Void)?
    ) async throws -> BuildExportResult {
        let tracker = BuildProgressTracker(onProgress: onProgress, onLog: onLog)

        do {
            tracker.setStage(
                "build.prepare",
                status: .running,
                progress: 0.1,
                detail: "Validating build options & discovering Xcode project...",
                logMessage: "Stage 1/4 [build.prepare]: Discovering Xcode project & checking signing readiness",
                logLevel: .stage
            )

            let trimmedScheme = options.scheme.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedScheme.isEmpty else {
                throw WorkbenchError.invalidArguments("BuildExportOptions.scheme must not be empty")
            }
            let trimmedConfig = options.configuration.trimmingCharacters(in: .whitespacesAndNewlines)
            let configuration = trimmedConfig.isEmpty ? "Release" : trimmedConfig
            let trimmedArch = options.architecture.trimmingCharacters(in: .whitespacesAndNewlines)
            let architecture = trimmedArch.isEmpty ? "arm64" : trimmedArch

            if let xcconfig = options.xcconfigPath, !xcconfig.isEmpty {
                guard FileManager.default.fileExists(atPath: xcconfig) else {
                    throw WorkbenchError.fileNotFound(xcconfig)
                }
            }
            if let exportPlist = options.exportOptionsPlistPath, !exportPlist.isEmpty {
                guard FileManager.default.fileExists(atPath: exportPlist) else {
                    throw WorkbenchError.fileNotFound(exportPlist)
                }
            }

            let projectInfo = try await discoverProject(at: URL(fileURLWithPath: options.projectPath))
            let fm = FileManager.default
            let outputDirURL = canonicalURL(URL(fileURLWithPath: options.outputDirectory))
            try fm.createDirectory(at: outputDirURL, withIntermediateDirectories: true)

            let sanitizedScheme = sanitizeFilename(trimmedScheme)
            let archiveURL = outputDirURL.appendingPathComponent("\(sanitizedScheme).xcarchive")
            let tempRootURL = fm.temporaryDirectory.appendingPathComponent("obf-xcodebuild-\(UUID().uuidString)")
            try fm.createDirectory(at: tempRootURL, withIntermediateDirectories: true)
            defer {
                try? fm.removeItem(at: tempRootURL)
            }

            let derivedDataURL = tempRootURL.appendingPathComponent("DerivedData")

            switch options.signingMode {
            case .unsigned:
                tracker.setStage(
                    "build.prepare",
                    status: .completed,
                    progress: 1.0,
                    detail: "Prepared \(projectInfo.name) (\(trimmedScheme) · \(configuration) · unsigned)",
                    metrics: "\(trimmedScheme) · unsigned",
                    logMessage: "Prepared \(projectInfo.containerKind.rawValue) '\(projectInfo.name)' (scheme: \(trimmedScheme), config: \(configuration), unsigned)",
                    logLevel: .success
                )
                return try await runArchiveAndPackage(
                    projectInfo: projectInfo,
                    scheme: trimmedScheme,
                    configuration: configuration,
                    architecture: architecture,
                    xcconfigPath: options.xcconfigPath,
                    extraBuildSettings: extraBuildSettings,
                    outputDirURL: outputDirURL,
                    archiveURL: archiveURL,
                    derivedDataURL: derivedDataURL,
                    tempRootURL: tempRootURL,
                    adHocSign: false,
                    initialWarnings: [],
                    tracker: tracker
                )

            case .adHoc:
                tracker.setStage(
                    "build.prepare",
                    status: .completed,
                    progress: 1.0,
                    detail: "Prepared \(projectInfo.name) (\(trimmedScheme) · \(configuration) · ad-hoc)",
                    metrics: "\(trimmedScheme) · ad-hoc",
                    logMessage: "Prepared \(projectInfo.containerKind.rawValue) '\(projectInfo.name)' (scheme: \(trimmedScheme), config: \(configuration), ad-hoc)",
                    logLevel: .success
                )
                return try await runArchiveAndPackage(
                    projectInfo: projectInfo,
                    scheme: trimmedScheme,
                    configuration: configuration,
                    architecture: architecture,
                    xcconfigPath: options.xcconfigPath,
                    extraBuildSettings: extraBuildSettings,
                    outputDirURL: outputDirURL,
                    archiveURL: archiveURL,
                    derivedDataURL: derivedDataURL,
                    tempRootURL: tempRootURL,
                    adHocSign: true,
                    initialWarnings: [],
                    tracker: tracker
                )

            case .automatic:
                let hasExplicitPlist = options.exportOptionsPlistPath.map { !$0.isEmpty } ?? false
                let hasIdentityAndProfile = hasExplicitPlist ? true : await hasValidSigningIdentityAndProfile()

                tracker.setStage(
                    "build.prepare",
                    status: .completed,
                    progress: 1.0,
                    detail: "Prepared \(projectInfo.name) (\(trimmedScheme) · \(configuration) · automatic)",
                    metrics: "\(trimmedScheme) · automatic",
                    logMessage: "Prepared \(projectInfo.containerKind.rawValue) '\(projectInfo.name)' (signing readiness: \(hasExplicitPlist || hasIdentityAndProfile ? "certificate available" : "unsigned fallback"))",
                    logLevel: .success
                )

                if hasExplicitPlist || hasIdentityAndProfile {
                    if let signedResult = try await trySignedArchiveAndExport(
                        projectInfo: projectInfo,
                        scheme: trimmedScheme,
                        configuration: configuration,
                        architecture: architecture,
                        xcconfigPath: options.xcconfigPath,
                        exportOptionsPlistPath: options.exportOptionsPlistPath,
                        extraBuildSettings: extraBuildSettings,
                        outputDirURL: outputDirURL,
                        archiveURL: archiveURL,
                        derivedDataURL: derivedDataURL,
                        tempRootURL: tempRootURL,
                        tracker: tracker
                    ) {
                        return signedResult
                    }

                    let fallbackMsg = "warning: Automatic signing/export failed; falling back cleanly to unsigned IPA packaging."
                    tracker.resetForUnsignedFallback(warningMessage: fallbackMsg)
                    try? fm.removeItem(at: archiveURL)
                    return try await runArchiveAndPackage(
                        projectInfo: projectInfo,
                        scheme: trimmedScheme,
                        configuration: configuration,
                        architecture: architecture,
                        xcconfigPath: options.xcconfigPath,
                        extraBuildSettings: extraBuildSettings,
                        outputDirURL: outputDirURL,
                        archiveURL: archiveURL,
                        derivedDataURL: derivedDataURL,
                        tempRootURL: tempRootURL,
                        adHocSign: false,
                        initialWarnings: [fallbackMsg],
                        tracker: tracker
                    )
                } else {
                    let fallbackMsg = "warning: No matching signing identity and provisioning profile found; falling back cleanly to unsigned IPA packaging."
                    tracker.emitSystemLog(fallbackMsg, stageId: "build.archive", emitWarningProgress: true)
                    return try await runArchiveAndPackage(
                        projectInfo: projectInfo,
                        scheme: trimmedScheme,
                        configuration: configuration,
                        architecture: architecture,
                        xcconfigPath: options.xcconfigPath,
                        extraBuildSettings: extraBuildSettings,
                        outputDirURL: outputDirURL,
                        archiveURL: archiveURL,
                        derivedDataURL: derivedDataURL,
                        tempRootURL: tempRootURL,
                        adHocSign: false,
                        initialWarnings: [fallbackMsg],
                        tracker: tracker
                    )
                }
            }
        } catch {
            tracker.emitFailure(error)
            throw error
        }
    }

    // MARK: - Internal Build & Export Flows

    private func trySignedArchiveAndExport(
        projectInfo: XcodeProjectInfo,
        scheme: String,
        configuration: String,
        architecture: String,
        xcconfigPath: String?,
        exportOptionsPlistPath: String?,
        extraBuildSettings: [String: String],
        outputDirURL: URL,
        archiveURL: URL,
        derivedDataURL: URL,
        tempRootURL: URL,
        tracker: BuildProgressTracker
    ) async throws -> BuildExportResult? {
        let fm = FileManager.default
        if fm.fileExists(atPath: archiveURL.path) {
            try fm.removeItem(at: archiveURL)
        }

        tracker.setStage(
            "build.archive",
            status: .running,
            progress: 0.05,
            detail: "Archiving \(scheme) with automatic signing...",
            logMessage: "Stage 2/4 [build.archive]: Running signed xcodebuild archive (\(scheme))",
            logLevel: .stage
        )

        let archiveArgs = buildArchiveArguments(
            projectInfo: projectInfo,
            scheme: scheme,
            configuration: configuration,
            architecture: architecture,
            xcconfigPath: xcconfigPath,
            derivedDataURL: derivedDataURL,
            archiveURL: archiveURL,
            disableCodeSigning: false,
            extraBuildSettings: extraBuildSettings
        )

        let archiveResult = try await ProcessRunner.run(
            executablePath: xcodebuildPath,
            arguments: archiveArgs,
            workingDirectory: URL(fileURLWithPath: projectInfo.rootPath),
            onLine: tracker.makeProcessLineHandler(for: "build.archive")
        )

        guard archiveResult.exitCode == 0 else {
            return nil
        }

        tracker.incrementArtifacts()
        tracker.setStage(
            "build.archive",
            status: .completed,
            progress: 1.0,
            detail: "Archive succeeded (\(archiveURL.lastPathComponent))",
            metrics: "\(tracker.snapshotFilesProcessed()) units · 1 archive",
            logMessage: "Archive succeeded: \(archiveURL.lastPathComponent)",
            logLevel: .success
        )

        tracker.setStage(
            "build.export",
            status: .running,
            progress: 0.1,
            detail: "Exporting signed IPA & dSYM...",
            logMessage: "Stage 3/4 [build.export]: Running xcodebuild -exportArchive",
            logLevel: .stage
        )

        let plistURL: URL
        if let exportOptionsPlistPath, !exportOptionsPlistPath.isEmpty {
            plistURL = URL(fileURLWithPath: exportOptionsPlistPath)
        } else {
            let generatedPlistURL = tempRootURL.appendingPathComponent("AutoExportOptions.plist")
            let dict: [String: Any] = [
                "method": "development",
                "signingStyle": "automatic",
                "compileBitcode": false
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: generatedPlistURL)
            plistURL = generatedPlistURL
        }

        let exportDirURL = tempRootURL.appendingPathComponent("ExportedIPA")
        try fm.createDirectory(at: exportDirURL, withIntermediateDirectories: true)

        let exportArgs = [
            "-exportArchive",
            "-archivePath", archiveURL.path,
            "-exportPath", exportDirURL.path,
            "-exportOptionsPlist", plistURL.path
        ]

        let exportResult = try await ProcessRunner.run(
            executablePath: xcodebuildPath,
            arguments: exportArgs,
            workingDirectory: URL(fileURLWithPath: projectInfo.rootPath),
            onLine: tracker.makeProcessLineHandler(for: "build.export")
        )

        guard exportResult.exitCode == 0,
              let exportedIPA = findFirstItem(in: exportDirURL, withExtension: "ipa") else {
            return nil
        }

        let appInArchive = try locateAppBundle(inArchive: archiveURL)
        let appName = appInArchive.deletingPathExtension().lastPathComponent
        let destIPAURL = outputDirURL.appendingPathComponent("\(appName).ipa")
        try replaceItem(at: destIPAURL, from: exportedIPA)
        tracker.incrementArtifacts()

        let destAppURL = outputDirURL.appendingPathComponent(appInArchive.lastPathComponent)
        try replaceItem(at: destAppURL, from: appInArchive)
        tracker.incrementArtifacts()

        let dsymDestURL = try await copyDSYMIfPresent(
            fromArchive: archiveURL,
            appBundle: appInArchive,
            toOutputDir: outputDirURL,
            onLog: tracker.makeProcessLineHandler(for: "build.export")
        )
        if dsymDestURL != nil {
            tracker.incrementArtifacts()
        }

        tracker.setStage(
            "build.export",
            status: .completed,
            progress: 1.0,
            detail: "Exported \(destIPAURL.lastPathComponent)\(dsymDestURL != nil ? " & dSYM" : "")",
            metrics: "\(tracker.snapshotArtifactsProduced()) artifacts",
            logMessage: "Signed export complete: \(destIPAURL.lastPathComponent)",
            logLevel: .success
        )

        try await verifyExportedArtifacts(
            ipaURL: destIPAURL,
            appURL: destAppURL,
            dsymURL: dsymDestURL,
            signingStatus: .certSigned,
            tracker: tracker
        )

        let allLines = archiveResult.logLines + exportResult.logLines
        let warnings = allLines.filter(\.isWarning).map(\.text)
        let errors = allLines.filter(\.isError).map(\.text)

        return BuildExportResult(
            succeeded: true,
            ipaPath: destIPAURL.path,
            dsymPath: dsymDestURL?.path,
            archivePath: archiveURL.path,
            appBundlePath: destAppURL.path,
            signingStatus: .certSigned,
            warnings: warnings,
            errors: errors
        )
    }

    private func runArchiveAndPackage(
        projectInfo: XcodeProjectInfo,
        scheme: String,
        configuration: String,
        architecture: String,
        xcconfigPath: String?,
        extraBuildSettings: [String: String],
        outputDirURL: URL,
        archiveURL: URL,
        derivedDataURL: URL,
        tempRootURL: URL,
        adHocSign: Bool,
        initialWarnings: [String],
        tracker: BuildProgressTracker
    ) async throws -> BuildExportResult {
        let fm = FileManager.default
        if fm.fileExists(atPath: archiveURL.path) {
            try fm.removeItem(at: archiveURL)
        }

        tracker.setStage(
            "build.archive",
            status: .running,
            progress: 0.05,
            detail: "Archiving \(scheme) (\(configuration), \(architecture))...",
            logMessage: "Stage 2/4 [build.archive]: Running xcodebuild archive (\(scheme))",
            logLevel: .stage
        )

        let archiveArgs = buildArchiveArguments(
            projectInfo: projectInfo,
            scheme: scheme,
            configuration: configuration,
            architecture: architecture,
            xcconfigPath: xcconfigPath,
            derivedDataURL: derivedDataURL,
            archiveURL: archiveURL,
            disableCodeSigning: true,
            extraBuildSettings: extraBuildSettings
        )

        let archiveResult = try await ProcessRunner.run(
            executablePath: xcodebuildPath,
            arguments: archiveArgs,
            workingDirectory: URL(fileURLWithPath: projectInfo.rootPath),
            onLine: tracker.makeProcessLineHandler(for: "build.archive")
        )

        let collectedWarnings = initialWarnings + archiveResult.logLines.filter(\.isWarning).map(\.text)
        let collectedErrors = archiveResult.logLines.filter(\.isError).map(\.text)

        guard archiveResult.exitCode == 0 else {
            let tail = tailText(from: archiveResult.logLines, fallback: archiveResult.stderr)
            throw WorkbenchError.xcodebuildFailed(exitCode: archiveResult.exitCode, logTail: tail)
        }

        tracker.incrementArtifacts()
        tracker.setStage(
            "build.archive",
            status: .completed,
            progress: 1.0,
            detail: "Archive succeeded (\(archiveURL.lastPathComponent))",
            metrics: "\(tracker.snapshotFilesProcessed()) units · 1 archive",
            logMessage: "Archive succeeded: \(archiveURL.lastPathComponent)",
            logLevel: .success
        )

        tracker.setStage(
            "build.export",
            status: .running,
            progress: 0.1,
            detail: "Staging .app bundle & packaging IPA...",
            logMessage: "Stage 3/4 [build.export]: Packaging IPA\(adHocSign ? " with ad-hoc codesign" : "") & extracting dSYM",
            logLevel: .stage
        )

        let appInArchive = try locateAppBundle(inArchive: archiveURL)
        let appName = appInArchive.deletingPathExtension().lastPathComponent

        let stagingDir = tempRootURL.appendingPathComponent("IPAStaging-\(UUID().uuidString)")
        let payloadDir = stagingDir.appendingPathComponent("Payload")
        try fm.createDirectory(at: payloadDir, withIntermediateDirectories: true)

        let stagedAppURL = payloadDir.appendingPathComponent(appInArchive.lastPathComponent)
        try fm.copyItem(at: appInArchive, to: stagedAppURL)

        var signingStatus: SignatureStatus = .unsigned
        var extraWarnings: [String] = []
        var extraErrors: [String] = []
        let exportLineHandler = tracker.makeProcessLineHandler(for: "build.export")

        if adHocSign {
            tracker.setStage(
                "build.export",
                status: .running,
                progress: 0.35,
                detail: "Applying ad-hoc signature to \(appInArchive.lastPathComponent)..."
            )
            try await applyAdHocSignature(to: stagedAppURL, onLog: exportLineHandler) { line in
                if line.isWarning { extraWarnings.append(line.text) }
                if line.isError { extraErrors.append(line.text) }
            }
            tracker.incrementFiles()
            signingStatus = .adHocSigned
        }

        let destAppURL = outputDirURL.appendingPathComponent(appInArchive.lastPathComponent)
        try replaceItem(at: destAppURL, from: stagedAppURL)
        tracker.incrementArtifacts()

        let destIPAURL = outputDirURL.appendingPathComponent("\(appName).ipa")
        if fm.fileExists(atPath: destIPAURL.path) {
            try fm.removeItem(at: destIPAURL)
        }

        tracker.setStage(
            "build.export",
            status: .running,
            progress: 0.65,
            detail: "Compressing \(destIPAURL.lastPathComponent) via ditto..."
        )

        let dittoResult = try await ProcessRunner.run(
            executablePath: dittoPath,
            arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", payloadDir.path, destIPAURL.path],
            workingDirectory: stagingDir,
            onLine: exportLineHandler
        )
        guard dittoResult.exitCode == 0 else {
            let tail = tailText(from: dittoResult.logLines, fallback: dittoResult.stderr)
            throw WorkbenchError.compilerInvocationFailed(tool: dittoPath, exitCode: dittoResult.exitCode, stderr: tail)
        }
        tracker.incrementArtifacts()

        tracker.setStage(
            "build.export",
            status: .running,
            progress: 0.85,
            detail: "Extracting dSYM symbols..."
        )

        let dsymDestURL = try await copyDSYMIfPresent(
            fromArchive: archiveURL,
            appBundle: appInArchive,
            toOutputDir: outputDirURL,
            onLog: exportLineHandler
        )
        if dsymDestURL != nil {
            tracker.incrementArtifacts()
        }

        tracker.setStage(
            "build.export",
            status: .completed,
            progress: 1.0,
            detail: "Exported \(destIPAURL.lastPathComponent)\(dsymDestURL != nil ? " & dSYM" : "")",
            metrics: "\(tracker.snapshotArtifactsProduced()) artifacts",
            logMessage: "Export complete: \(destIPAURL.lastPathComponent)\(dsymDestURL != nil ? " + \(dsymDestURL!.lastPathComponent)" : "")",
            logLevel: .success
        )

        try await verifyExportedArtifacts(
            ipaURL: destIPAURL,
            appURL: destAppURL,
            dsymURL: dsymDestURL,
            signingStatus: signingStatus,
            tracker: tracker
        )

        return BuildExportResult(
            succeeded: true,
            ipaPath: destIPAURL.path,
            dsymPath: dsymDestURL?.path,
            archivePath: archiveURL.path,
            appBundlePath: destAppURL.path,
            signingStatus: signingStatus,
            warnings: collectedWarnings + extraWarnings,
            errors: collectedErrors + extraErrors
        )
    }

    private func verifyExportedArtifacts(
        ipaURL: URL,
        appURL: URL,
        dsymURL: URL?,
        signingStatus: SignatureStatus,
        tracker: BuildProgressTracker
    ) async throws {
        tracker.setStage(
            "build.verify",
            status: .running,
            progress: 0.25,
            detail: "Verifying exported IPA, .app bundle & signature...",
            logMessage: "Stage 4/4 [build.verify]: Verifying exported artifacts",
            logLevel: .stage
        )

        let fm = FileManager.default
        guard fm.fileExists(atPath: ipaURL.path) else {
            throw WorkbenchError.fileNotFound(ipaURL.path)
        }
        guard fm.fileExists(atPath: appURL.path) else {
            throw WorkbenchError.fileNotFound(appURL.path)
        }
        if let dsymURL, !fm.fileExists(atPath: dsymURL.path) {
            throw WorkbenchError.fileNotFound(dsymURL.path)
        }

        if signingStatus != .unsigned {
            let verifyResult = try await ProcessRunner.run(
                executablePath: codesignPath,
                arguments: ["--verify", "--deep", "--strict", appURL.path],
                onLine: tracker.makeProcessLineHandler(for: "build.verify")
            )
            guard verifyResult.exitCode == 0 else {
                let tail = tailText(from: verifyResult.logLines, fallback: verifyResult.stderr)
                throw WorkbenchError.compilerInvocationFailed(tool: codesignPath, exitCode: verifyResult.exitCode, stderr: tail)
            }
        }

        tracker.setStage(
            "build.verify",
            status: .completed,
            progress: 1.0,
            detail: "Verified \(ipaURL.lastPathComponent) (\(signingStatus.rawValue))",
            metrics: "\(tracker.snapshotArtifactsProduced()) artifacts · \(signingStatus.rawValue)",
            logMessage: "Verification complete: \(ipaURL.lastPathComponent) (\(signingStatus.rawValue))",
            logLevel: .success
        )
    }

    private func applyAdHocSignature(
        to appURL: URL,
        onLog: (@Sendable (BuildLogLine) -> Void)?,
        recordLog: (BuildLogLine) -> Void
    ) async throws {
        // Remove stale _CodeSignature if present before deep ad-hoc signing
        let codeSigDir = appURL.appendingPathComponent("_CodeSignature")
        if FileManager.default.fileExists(atPath: codeSigDir.path) {
            try? FileManager.default.removeItem(at: codeSigDir)
        }

        let signResult = try await ProcessRunner.run(
            executablePath: codesignPath,
            arguments: ["-s", "-", "--force", "--deep", appURL.path],
            onLine: onLog
        )
        signResult.logLines.forEach(recordLog)
        guard signResult.exitCode == 0 else {
            let tail = tailText(from: signResult.logLines, fallback: signResult.stderr)
            throw WorkbenchError.compilerInvocationFailed(tool: codesignPath, exitCode: signResult.exitCode, stderr: tail)
        }

        let verifyResult = try await ProcessRunner.run(
            executablePath: codesignPath,
            arguments: ["--verify", "--deep", "--strict", appURL.path],
            onLine: onLog
        )
        verifyResult.logLines.forEach(recordLog)
        guard verifyResult.exitCode == 0 else {
            let tail = tailText(from: verifyResult.logLines, fallback: verifyResult.stderr)
            throw WorkbenchError.compilerInvocationFailed(tool: codesignPath, exitCode: verifyResult.exitCode, stderr: tail)
        }
    }

    private func buildArchiveArguments(
        projectInfo: XcodeProjectInfo,
        scheme: String,
        configuration: String,
        architecture: String,
        xcconfigPath: String?,
        derivedDataURL: URL,
        archiveURL: URL,
        disableCodeSigning: Bool,
        extraBuildSettings: [String: String]
    ) -> [String] {
        var args: [String] = []
        switch projectInfo.containerKind {
        case .workspace:
            args += ["-workspace", projectInfo.containerPath]
        case .project:
            args += ["-project", projectInfo.containerPath]
        }

        args += [
            "-scheme", scheme,
            "-configuration", configuration,
            "-sdk", "iphoneos",
            "-destination", "generic/platform=iOS",
            "-derivedDataPath", derivedDataURL.path,
            "-archivePath", archiveURL.path
        ]

        if let xcconfigPath, !xcconfigPath.isEmpty {
            args += ["-xcconfig", xcconfigPath]
        }

        args += [
            "ARCHS=\(architecture)",
            "ONLY_ACTIVE_ARCH=NO",
            "DEBUG_INFORMATION_FORMAT=dwarf-with-dsym"
        ]

        if disableCodeSigning {
            args += [
                "CODE_SIGNING_ALLOWED=NO",
                "CODE_SIGNING_REQUIRED=NO",
                "CODE_SIGN_IDENTITY="
            ]
        }

        for key in extraBuildSettings.keys.sorted() {
            if let value = extraBuildSettings[key] {
                args.append("\(key)=\(value)")
            }
        }

        args.append("archive")
        return args
    }

    // MARK: - Signing Detection

    private func hasValidSigningIdentityAndProfile() async -> Bool {
        guard let identityResult = try? await ProcessRunner.run(
            executablePath: securityPath,
            arguments: ["find-identity", "-v", "-p", "codesigning"]
        ), identityResult.exitCode == 0 else {
            return false
        }

        let hasAppleIdentity = identityResult.stdout
            .split(whereSeparator: \.isNewline)
            .contains { line in
                let s = String(line)
                return (s.contains("Apple Development:") ||
                        s.contains("Apple Distribution:") ||
                        s.contains("iPhone Developer:") ||
                        s.contains("iPhone Distribution:")) &&
                       !s.contains("CSSMERR_") &&
                       !s.contains("REVOKED")
            }

        guard hasAppleIdentity else {
            return false
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let profileDirs = [
            home.appendingPathComponent("Library/MobileDevice/Provisioning Profiles"),
            home.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles")
        ]

        for dir in profileDirs {
            if let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
               contents.contains(where: { $0.pathExtension == "mobileprovision" }) {
                return true
            }
        }

        return false
    }

    // MARK: - Helpers

    private func resolveContainer(at url: URL) throws -> (URL, XcodeProjectContainerKind, URL) {
        let canonical = canonicalURL(url)
        let ext = canonical.pathExtension.lowercased()
        if ext == "xcworkspace" {
            return (canonical, .workspace, canonicalURL(canonical.deletingLastPathComponent()))
        }
        if ext == "xcodeproj" {
            return (canonical, .project, canonicalURL(canonical.deletingLastPathComponent()))
        }

        let fm = FileManager.default
        let topLevel = (try? fm.contentsOfDirectory(
            at: canonical,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let sortedTopLevel = topLevel.sorted { $0.lastPathComponent < $1.lastPathComponent }
        if let workspace = sortedTopLevel.first(where: { $0.pathExtension.lowercased() == "xcworkspace" }) {
            return (canonicalURL(workspace), .workspace, canonical)
        }
        if let project = sortedTopLevel.first(where: {
            $0.pathExtension.lowercased() == "xcodeproj" && $0.lastPathComponent != "Pods.xcodeproj"
        }) {
            return (canonicalURL(project), .project, canonical)
        }

        // Shallow search (e.g. Flutter/ReactNative `ios/` subdirectory)
        let preferredSubdirs = ["ios", "iOS", "Runner"]
        for name in preferredSubdirs {
            let sub = canonical.appendingPathComponent(name)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue {
                let canonicalSub = canonicalURL(sub)
                let items = ((try? fm.contentsOfDirectory(at: canonicalSub, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                if let ws = items.first(where: { $0.pathExtension.lowercased() == "xcworkspace" }) {
                    return (canonicalURL(ws), .workspace, canonicalSub)
                }
                if let proj = items.first(where: {
                    $0.pathExtension.lowercased() == "xcodeproj" && $0.lastPathComponent != "Pods.xcodeproj"
                }) {
                    return (canonicalURL(proj), .project, canonicalSub)
                }
            }
        }

        for item in sortedTopLevel {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let lower = item.lastPathComponent.lowercased()
            if ["pods", "deriveddata", "build", ".build", "node_modules"].contains(lower) {
                continue
            }
            let canonicalItem = canonicalURL(item)
            let subItems = ((try? fm.contentsOfDirectory(at: canonicalItem, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if let ws = subItems.first(where: { $0.pathExtension.lowercased() == "xcworkspace" }) {
                return (canonicalURL(ws), .workspace, canonicalItem)
            }
            if let proj = subItems.first(where: {
                $0.pathExtension.lowercased() == "xcodeproj" && $0.lastPathComponent != "Pods.xcodeproj"
            }) {
                return (canonicalURL(proj), .project, canonicalItem)
            }
        }

        throw WorkbenchError.fileNotFound("No .xcworkspace or .xcodeproj found under \(canonical.path)")
    }

    private func canonicalURL(_ url: URL) -> URL {
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved)).standardizedFileURL
        }
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    private func findFirstXcodeproj(in rootURL: URL) -> URL? {
        let items = ((try? FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        return items.first { $0.pathExtension.lowercased() == "xcodeproj" && $0.lastPathComponent != "Pods.xcodeproj" }
    }

    private func locateAppBundle(inArchive archiveURL: URL) throws -> URL {
        let appsDir = archiveURL.appendingPathComponent("Products/Applications")
        guard let appURL = findFirstItem(in: appsDir, withExtension: "app") else {
            throw WorkbenchError.fileNotFound("No .app bundle found inside \(appsDir.path)")
        }
        return appURL
    }

    private func copyDSYMIfPresent(
        fromArchive archiveURL: URL,
        appBundle: URL,
        toOutputDir outputDirURL: URL,
        onLog: (@Sendable (BuildLogLine) -> Void)?
    ) async throws -> URL? {
        let dsymsDir = archiveURL.appendingPathComponent("dSYMs")
        let expectedName = "\(appBundle.lastPathComponent).dSYM"
        let expectedURL = dsymsDir.appendingPathComponent(expectedName)
        let fm = FileManager.default

        if fm.fileExists(atPath: expectedURL.path) {
            let destURL = outputDirURL.appendingPathComponent(expectedName)
            try replaceItem(at: destURL, from: expectedURL)
            return destURL
        }

        if let foundDSYM = findFirstItem(in: dsymsDir, withExtension: "dSYM") {
            let destURL = outputDirURL.appendingPathComponent(foundDSYM.lastPathComponent)
            try replaceItem(at: destURL, from: foundDSYM)
            return destURL
        }

        // Fallback: generate dSYM from binary via /usr/bin/dsymutil if archive omitted it
        let execName = appBundle.deletingPathExtension().lastPathComponent
        let binaryURL = appBundle.appendingPathComponent(execName)
        if fm.fileExists(atPath: binaryURL.path) {
            let destURL = outputDirURL.appendingPathComponent(expectedName)
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            let dsymResult = try await ProcessRunner.run(
                executablePath: "/usr/bin/dsymutil",
                arguments: [binaryURL.path, "-o", destURL.path],
                onLine: onLog
            )
            if dsymResult.exitCode == 0 && fm.fileExists(atPath: destURL.path) {
                return destURL
            }
        }

        return nil
    }

    private func findFirstItem(in directory: URL, withExtension ext: String) -> URL? {
        let items = ((try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        return items.first { $0.pathExtension.lowercased() == ext.lowercased() }
    }

    private func replaceItem(at destination: URL, from source: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }

    private func deduplicatedStrings(_ input: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in input {
            if seen.insert(item).inserted {
                result.append(item)
            }
        }
        return result
    }

    private func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let parts = name.components(separatedBy: invalid)
        let joined = parts.joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "Archive" : joined
    }

    private func tailText(from lines: [BuildLogLine], fallback: String) -> String {
        let errorLines = lines.filter(\.isError).map(\.text)
        let tail = lines.suffix(25).map(\.text)
        let combined = (errorLines.isEmpty ? tail : Array(errorLines.suffix(10)) + Array(tail.suffix(15)))
            .joined(separator: "\n")
        if !combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return combined
        }
        return fallback
    }
}

private final class BuildProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: (@Sendable (ExecutionProgressEvent) -> Void)?
    private let onLog: (@Sendable (BuildLogLine) -> Void)?

    private var activeStageId: String = "build.prepare"
    private var filesProcessed: Int = 0
    private var artifactsProduced: Int = 0
    private var compileUnits: Int = 0
    private var stageProgress: Double = 0.0

    init(
        onProgress: (@Sendable (ExecutionProgressEvent) -> Void)?,
        onLog: (@Sendable (BuildLogLine) -> Void)?
    ) {
        self.onProgress = onProgress
        self.onLog = onLog
    }

    func snapshotFilesProcessed() -> Int {
        lock.withLock { filesProcessed }
    }

    func snapshotArtifactsProduced() -> Int {
        lock.withLock { artifactsProduced }
    }

    func incrementFiles(by delta: Int = 1) {
        lock.withLock {
            filesProcessed += delta
        }
    }

    func incrementArtifacts(by delta: Int = 1) {
        lock.withLock {
            artifactsProduced += delta
        }
    }

    func setStage(
        _ stageId: String,
        status: ExecutionStageStatus,
        progress: Double,
        detail: String? = nil,
        metrics: String? = nil,
        logMessage: String? = nil,
        logLevel: ExecutionLogLevel? = nil
    ) {
        let event: ExecutionProgressEvent = lock.withLock {
            activeStageId = stageId
            stageProgress = progress
            if status == .running && progress <= 0.1 {
                compileUnits = 0
            }
            return ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: stageId,
                status: status,
                stageProgress: progress,
                detailText: detail,
                metricsSummary: metrics,
                filesProcessed: filesProcessed,
                symbolsProcessed: nil,
                resourcesProcessed: nil,
                artifactsProduced: artifactsProduced,
                logMessage: logMessage,
                logLevel: logLevel
            )
        }
        onProgress?(event)
    }

    func emitSystemLog(_ text: String, stageId: String, emitWarningProgress: Bool = false) {
        let tagged = BuildLogParser.parse(
            text,
            stream: .system,
            stageId: stageId,
            pipeline: .xcodeBuildExport
        )
        onLog?(tagged)
        if emitWarningProgress {
            let event: ExecutionProgressEvent = lock.withLock {
                activeStageId = stageId
                return ExecutionProgressEvent(
                    pipeline: .xcodeBuildExport,
                    stageId: stageId,
                    status: .running,
                    stageProgress: max(stageProgress, 0.05),
                    detailText: text,
                    filesProcessed: filesProcessed,
                    artifactsProduced: artifactsProduced,
                    logMessage: nil,
                    logLevel: .warning
                )
            }
            onProgress?(event)
        }
    }

    func resetForUnsignedFallback(warningMessage: String) {
        let tagged = BuildLogParser.parse(
            warningMessage,
            stream: .system,
            stageId: "build.archive",
            pipeline: .xcodeBuildExport
        )
        onLog?(tagged)

        let events: [ExecutionProgressEvent] = lock.withLock {
            var batch: [ExecutionProgressEvent] = []
            if activeStageId == "build.export" {
                batch.append(ExecutionProgressEvent(
                    pipeline: .xcodeBuildExport,
                    stageId: "build.export",
                    status: .pending,
                    stageProgress: 0.0,
                    detailText: "",
                    filesProcessed: filesProcessed,
                    artifactsProduced: artifactsProduced
                ))
            }
            activeStageId = "build.archive"
            compileUnits = 0
            stageProgress = 0.05
            batch.append(ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: "build.archive",
                status: .running,
                stageProgress: 0.05,
                detailText: warningMessage,
                filesProcessed: filesProcessed,
                artifactsProduced: artifactsProduced,
                logMessage: nil,
                logLevel: .warning
            ))
            return batch
        }
        for event in events {
            onProgress?(event)
        }
    }

    func emitFailure(_ error: Error) {
        let event: ExecutionProgressEvent = lock.withLock {
            ExecutionProgressEvent(
                pipeline: .xcodeBuildExport,
                stageId: activeStageId,
                status: .failed,
                stageProgress: stageProgress,
                detailText: error.localizedDescription,
                filesProcessed: filesProcessed,
                artifactsProduced: artifactsProduced,
                logMessage: "Xcode build/export failed in \(activeStageId): \(error.localizedDescription)",
                logLevel: .error
            )
        }
        onProgress?(event)
    }

    func makeProcessLineHandler(for stageId: String) -> (@Sendable (BuildLogLine) -> Void) {
        { [weak self] rawLine in
            var tagged = rawLine
            tagged.stageId = stageId
            tagged.pipeline = .xcodeBuildExport
            self?.onLog?(tagged)

            guard let self, let onProgress = self.onProgress else { return }

            let trimmed = rawLine.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let event: ExecutionProgressEvent? = self.lock.withLock {
                var detailText: String?
                var metricsText: String?
                var shouldEmitProgress = false

                if trimmed.hasPrefix("CompileC ")
                    || trimmed.hasPrefix("CompileSwift ")
                    || trimmed.hasPrefix("SwiftCompile ") {
                    self.filesProcessed += 1
                    self.compileUnits += 1
                    self.stageProgress = max(
                        self.stageProgress,
                        min(0.88, 0.1 + 0.78 * (1.0 - exp(-Double(self.compileUnits) / 12.0)))
                    )
                    detailText = "Compiling build units (\(self.compileUnits))..."
                    metricsText = "\(self.filesProcessed) build units"
                    shouldEmitProgress = true
                } else if trimmed.hasPrefix("Ld ") {
                    self.filesProcessed += 1
                    self.stageProgress = max(self.stageProgress, 0.9)
                    detailText = "Linking executable binary..."
                    metricsText = "\(self.filesProcessed) build units"
                    shouldEmitProgress = true
                } else if trimmed.hasPrefix("CodeSign ") {
                    self.filesProcessed += 1
                    self.stageProgress = max(self.stageProgress, stageId == "build.archive" ? 0.94 : 0.75)
                    detailText = "Signing bundle artifacts..."
                    metricsText = "\(self.filesProcessed) build units"
                    shouldEmitProgress = true
                } else if trimmed.contains("ARCHIVE SUCCEEDED") {
                    self.stageProgress = max(self.stageProgress, 0.98)
                    detailText = "Archive succeeded"
                    shouldEmitProgress = true
                } else if trimmed.contains("EXPORT SUCCEEDED") {
                    self.stageProgress = max(self.stageProgress, 0.98)
                    detailText = "Export succeeded"
                    shouldEmitProgress = true
                }

                let diagLevel: ExecutionLogLevel? = tagged.isError ? .error : (tagged.isWarning ? .warning : nil)
                guard shouldEmitProgress || diagLevel != nil else {
                    return nil
                }

                return ExecutionProgressEvent(
                    pipeline: .xcodeBuildExport,
                    stageId: stageId,
                    status: .running,
                    stageProgress: self.stageProgress,
                    detailText: detailText,
                    metricsSummary: metricsText,
                    filesProcessed: self.filesProcessed,
                    artifactsProduced: self.artifactsProduced,
                    logMessage: nil,
                    logLevel: diagLevel
                )
            }

            if let event {
                onProgress(event)
            }
        }
    }
}
