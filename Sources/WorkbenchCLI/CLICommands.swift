import AuditAndReport
import BinaryIPAPipeline
import BuildExporter
import CryptoKit
import Foundation
import LanguageEngines
import ProfileStore
import ProjectAndAssetSync
import StructureAndRuntime
import WorkbenchModels

enum WorkbenchCLICommands {
    static func printGlobalHelp(language: AppLanguage = .english) {
        let header = L10n.tr("cli.header", language)
        let langHint = L10n.tr("cli.langHint", language)
        let text = """
        \(header)

        USAGE:
          obf-workbench [--db <sqlite-path>] [--lang <\(AppLanguage.allCases.map(\.rawValue).joined(separator: "|"))>] <subcommand> [options]

        GLOBAL OPTIONS:
          --db <sqlite-path>    SQLite database path (default: \(ResourceLocator.defaultDatabaseURL().path))
          --lang <code>         \(langHint) (env: OBF_WORKBENCH_LANG)
          -h, --help            Show help information

        SUBCOMMANDS:
          profile <create|list|show|export|import>  Manage & transfer project obfuscation profiles
          scan                         Scan Xcode/cross-platform project or IPA
          obfuscate-source             Obfuscate source project (clone or in-place + snapshot)
          obfuscate-ipa                Obfuscate compiled IPA in-place (Mach-O, PNG/WebP, Media, JS, NIB, Plist)
          rename-mapping               Generate equal-length sym.json mappings from scan or mapping JSON
          build-export                 Build, archive, and export .ipa + .dSYM via xcodebuild
          upload-ipa                   Inspect or deliver .ipa via App Store Connect API or altool
          diff-audit                   Compare baseline vs target (4-dim DiffScore, 4 Gates, Privacy)
          verify-integrity             Run 4 Integrity Gates on project or IPA
          symbolicate                  Restore obfuscated stack traces from .crash / .ips
          vocab-extract                Extract natural vocabulary tokens from reference source dir
          rollback                     Restore an in-place snapshot and verify SHA-256 integrity
          toolbox                      Developer utilities (prefix-replace, scan-unused, encrypt-string, generate-junk, dfa-scan, encrypt-file, signing-info)

        EXIT CODES:
          0   Success
          1   Operational error, validation failure, integrity gate failure, or equal-length violation
          2   Invalid CLI arguments
        """
        print(text)
    }

    static func printSubcommandHelp(_ subcommand: String, language: AppLanguage = .english) {
        switch subcommand {
        case "profile":
            print("""
            USAGE:
              obf-workbench [--db <path>] profile create --name <name> --project <path> [--id <profile-id>] [--channel source|ipa] [--mode clone|inplace] [--tier appstore|enterprise] [--runtime inline|sdk] [--seed <seed>] [--fixed-mapping|--new-mapping]
              obf-workbench [--db <path>] profile list [--project <project-id>]
              obf-workbench [--db <path>] profile show --profile <profile-id>
              obf-workbench [--db <path>] profile export --profile-id <profile-id> --out <bundle.json>
              obf-workbench [--db <path>] profile import --in <bundle.json> [--project-id <project-id>]
            """)
        case "scan":
            print("""
            USAGE:
              obf-workbench [--db <path>] scan <project-or-ipa-path> [--profile <profile-id>] [--output <scan.json>]
            """)
        case "obfuscate-source":
            print("""
            USAGE:
              obf-workbench [--db <path>] obfuscate-source <project-path> [--profile <profile-id>] [--out <output-dir>] [--inplace] [--tier appstore|enterprise] [--runtime inline|sdk] [--llvm-pass-config <pass.json>] [--seed <seed>] [--fixed-mapping|--new-mapping]
            """)
        case "obfuscate-ipa":
            print("""
            USAGE:
              obf-workbench [--db <path>] obfuscate-ipa <input.ipa> [--profile <profile-id>] --out <output.ipa> [--mapping-json <sym.json>] [--codesign-identity <id-or-dash>] [--seed <seed>] [--mutate-images|--no-mutate-images] [--mutate-media|--no-mutate-media] [--obfuscate-js|--no-obfuscate-js]
            """)
        case "rename-mapping":
            print("""
            USAGE:
              obf-workbench rename-mapping <scan-or-sym.json> --out <renamed-sym.json> [--mode random|char|plus|vocab] [--seed <seed>]
            """)
        case "build-export":
            print("""
            USAGE:
              obf-workbench [--db <path>] build-export <project-path> --scheme <SchemeName> [--configuration Release|Debug] --out <export-dir> [--signing auto|adhoc|unsigned] [--export-options <ExportOptions.plist>]
            """)
        case "upload-ipa":
            print("""
            USAGE:
              obf-workbench upload-ipa <input.ipa> [--inspect-only] [--validate-only]
                [--apple-id <email> (--app-password <pwd> | --keychain-item <name>)]
                [--api-key <key-id> --api-issuer <issuer-id> [--p8-file <AuthKey.p8>]]
                [--provider-id <id>] [--transport https|Aspera|Signiant] [--throttle <kbps>] [--wait] [--json <out.json>]
              obf-workbench upload-ipa <input.ipa> --direct --api-key <key-id> --api-issuer <issuer-id>
                --p8-file <AuthKey.p8> [--check-access] [--wait] [--json <out.json>]
              --check-access only looks up the app. --validate-only uses altool.
            """)
        case "diff-audit":
            print("""
            USAGE:
              obf-workbench [--db <path>] diff-audit --baseline <path> --target <path> [--profile <profile-id>] [--html <report.html>] [--json <report.json>] [--csv <symbol_diff.csv>] [--exclude-third-party-sdk] [--fail-on-gate]
            """)
        case "verify-integrity":
            print("""
            USAGE:
              obf-workbench [--db <path>] verify-integrity <project-or-ipa-path> [--baseline <baseline-path>] [--json <integrity.json>]
            """)
        case "symbolicate":
            print("""
            USAGE:
              obf-workbench [--db <path>] symbolicate <crash-or-ips-path> --profile <profile-id> [--dsym <App.dSYM>] [--out <symbolicated.json>]
            """)
        case "vocab-extract":
            print("""
            USAGE:
              obf-workbench [--db <path>] vocab-extract <reference-project-dir> --pack <pack-name>
            """)
        case "rollback":
            print("""
            USAGE:
              obf-workbench [--db <path>] rollback --snapshot <snapshot-id>
            """)
        case "toolbox":
            print("""
            USAGE:
              obf-workbench toolbox prefix-replace <project-dir> --old <OLD> --new <NEW> [--rename-files] [--dry-run]
              obf-workbench toolbox scan-unused <project-dir> [--delete] [--json <out.json>]
              obf-workbench toolbox encrypt-string --text <str> [--seed <seed>]
              obf-workbench toolbox decrypt-string --bytes "<0x.., 0x..>" --key <0-255>
              obf-workbench toolbox generate-junk <out-dir> [--lang swift|objc] [--count <n>] [--prefix <PFX>] [--seed <seed>]
              obf-workbench toolbox dfa-scan <project-dir> [--words <w1,w2>] [--replace-with <str>] [--json <out.json>]
              obf-workbench toolbox encrypt-file --in <file> --out <file> --key <pass> [--decrypt]
              obf-workbench toolbox signing-info [--mobileprovision <path>] [--list-identities] [--list-devices]
            """)
        default:
            printGlobalHelp(language: language)
        }
    }

    // MARK: - 1. profile

    static func runProfile(args: [String], dbPath: String) throws -> Int32 {
        guard let action = args.first, !action.hasPrefix("-") else {
            throw CLIArgumentError("profile requires a sub-action: create, list, show, export, or import")
        }
        let subArgs = Array(args.dropFirst())
        let db = try ProfileDatabase(path: dbPath)

        switch action {
        case "create":
            let specs = [
                CLIOptionSpec("--name", kind: .value),
                CLIOptionSpec("--project", kind: .value),
                CLIOptionSpec("--id", kind: .value),
                CLIOptionSpec("--channel", kind: .value),
                CLIOptionSpec("--mode", kind: .value),
                CLIOptionSpec("--tier", kind: .value),
                CLIOptionSpec("--runtime", kind: .value),
                CLIOptionSpec("--seed", kind: .value),
                CLIOptionSpec("--fixed-mapping", kind: .flag),
                CLIOptionSpec("--new-mapping", kind: .flag)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let name = try parsed.requiredValue("--name")
            let projectPathRaw = try parsed.requiredValue("--project")

            if parsed.hasFlag("--fixed-mapping") && parsed.hasFlag("--new-mapping") {
                throw CLIArgumentError("Cannot specify both --fixed-mapping and --new-mapping")
            }

            let rawProjectURL = URL(fileURLWithPath: projectPathRaw).standardizedFileURL
            let projectURL = ResourceLocator.resolveWorkspaceRoot(for: rawProjectURL)
            let detectedKind = detectProjectKind(at: projectURL)
            let defaultChannel: ObfuscationChannel = (detectedKind == .ipaOnly) ? .ipa : .source
            let channel = try parsed.value("--channel").map(parseChannel) ?? defaultChannel
            let mode = try parsed.value("--mode").map(parseWorkspaceMode) ?? .clone
            let tier = try parsed.value("--tier").map(parseComplianceTier) ?? .appstoreCompliant
            let runtime = try parsed.value("--runtime").map(parseRuntimeMode) ?? .polymorphicInline
            let reuseFixed = parsed.hasFlag("--new-mapping") ? false : true

            let existingProject = try db.fetchProject(rootPath: projectURL.path)
            let project: ProjectWorkspace
            if let existingProject {
                project = existingProject
            } else {
                let projectId = "proj-\(shortSHA256(projectURL.path))"
                let projectName = projectURL.lastPathComponent.isEmpty ? "Workspace" : projectURL.lastPathComponent
                let created = ProjectWorkspace(
                    id: projectId,
                    name: projectName,
                    rootPath: projectURL.path,
                    projectKind: detectedKind
                )
                try db.upsertProject(created)
                project = created
            }

            let profileId: String
            if let explicitId = parsed.value("--id"), !explicitId.isEmpty {
                profileId = explicitId
            } else {
                profileId = "prof-\(shortSHA256("\(project.id):\(name):\(channel.rawValue)"))"
            }

            let seed: String
            if let explicitSeed = parsed.value("--seed"), !explicitSeed.isEmpty {
                seed = explicitSeed
            } else {
                seed = profileId
            }

            let profile = ObfuscationProfile(
                id: profileId,
                projectId: project.id,
                name: name,
                channel: channel,
                workspaceMode: mode,
                complianceTier: tier,
                runtimeMode: runtime,
                randomSeed: seed,
                reuseFixedMapping: reuseFixed
            )
            try db.upsertProfile(profile)
            try printJSON(profile)
            return CLIExitCode.success.rawValue

        case "list":
            let specs = [
                CLIOptionSpec("--project", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let projectFilter = parsed.value("--project")
            let profiles = try db.listProfiles(projectId: projectFilter)
            try printJSON(profiles)
            return CLIExitCode.success.rawValue

        case "show":
            let specs = [
                CLIOptionSpec("--profile", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let profileId = try parsed.requiredValue("--profile")
            guard let profile = try db.fetchProfile(id: profileId) else {
                throw WorkbenchError.fileNotFound("Profile '\(profileId)'")
            }
            try printJSON(profile)
            return CLIExitCode.success.rawValue

        case "export":
            let specs = [
                CLIOptionSpec("--profile-id", "--profile", kind: .value),
                CLIOptionSpec("--out", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let profileId = try parsed.requiredValue("--profile-id", usageHint: "profile ID to export")
            let outPath = try parsed.requiredValue("--out", usageHint: "output JSON file path")
            let outURL = URL(fileURLWithPath: outPath).standardizedFileURL
            let data = try db.exportPortableProfile(profileId: profileId)
            try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: outURL, options: [.atomic])
            struct ExportResult: Codable {
                let profileId: String
                let outputPath: String
                let bytes: Int
            }
            try printJSON(ExportResult(profileId: profileId, outputPath: outURL.path, bytes: data.count))
            return CLIExitCode.success.rawValue

        case "import":
            let specs = [
                CLIOptionSpec("--in", kind: .value),
                CLIOptionSpec("--project-id", "--project", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let inPath = try parsed.requiredValue("--in", usageHint: "portable profile JSON file path")
            let projectId = parsed.value("--project-id")
            let inURL = URL(fileURLWithPath: inPath).standardizedFileURL
            guard FileManager.default.fileExists(atPath: inURL.path) else {
                throw WorkbenchError.fileNotFound(inURL.path)
            }
            let data = try Data(contentsOf: inURL)
            let imported = try db.importPortableProfile(data: data, intoProjectId: projectId)
            try printJSON(imported)
            return CLIExitCode.success.rawValue

        default:
            throw CLIArgumentError("Unknown profile sub-action '\(action)'. Expected: create, list, show, export, or import")
        }
    }

    // MARK: - 2. scan

    static func runScan(args: [String], dbPath: String) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--profile", kind: .value),
            CLIOptionSpec("--output", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)
        let rawInputURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        let profileIdArg = parsed.value("--profile")
        let outputPath = parsed.value("--output")

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: rawInputURL.path, isDirectory: &isDir) else {
            throw WorkbenchError.fileNotFound(rawInputURL.path)
        }
        let inputURL = isDir.boolValue ? ResourceLocator.resolveWorkspaceRoot(for: rawInputURL) : rawInputURL

        let db = try ProfileDatabase(path: dbPath)
        let scanResult: ScanResult
        if !isDir.boolValue && inputURL.pathExtension.lowercased() == "ipa" {
            let coordinator = BinaryIPAPipelineCoordinator(database: db)
            scanResult = try coordinator.inspectIPA(at: inputURL)
        } else if isDir.boolValue {
            let coordinator = LanguageEngineCoordinator()
            scanResult = try await coordinator.scan(in: inputURL)
        } else {
            throw WorkbenchError.unsupportedFormat("Scan target must be a source directory or .ipa file: \(inputURL.path)")
        }

        let (_, resolvedProfile) = try db.ensureProjectAndProfile(
            profileId: profileIdArg,
            projectPath: inputURL.path,
            projectKind: scanResult.projectKind,
            channel: scanResult.channel
        )

        if let outputPath, !outputPath.isEmpty {
            let outURL = URL(fileURLWithPath: outputPath).standardizedFileURL
            try writeJSON(scanResult, to: outURL)
        }

        struct ScanSummaryOutput: Codable {
            let profileId: String
            let inputPath: String
            let projectKind: ProjectKind
            let channel: ObfuscationChannel
            let symbolsCount: Int
            let resourcesCount: Int
            let highRiskWarningsCount: Int
            let highRiskWarnings: [String]
            let detectedThirdPartySDKs: [String]
            let outputFile: String?
        }

        let summary = ScanSummaryOutput(
            profileId: resolvedProfile.id,
            inputPath: scanResult.inputPath,
            projectKind: scanResult.projectKind,
            channel: scanResult.channel,
            symbolsCount: scanResult.symbols.count,
            resourcesCount: scanResult.resources.count,
            highRiskWarningsCount: scanResult.highRiskWarnings.count,
            highRiskWarnings: scanResult.highRiskWarnings,
            detectedThirdPartySDKs: scanResult.detectedThirdPartySDKs,
            outputFile: outputPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        )
        try printJSON(summary)
        return CLIExitCode.success.rawValue
    }

    // MARK: - 3. obfuscate-source

    static func runObfuscateSource(args: [String], dbPath: String) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--profile", kind: .value),
            CLIOptionSpec("--out", kind: .value),
            CLIOptionSpec("--inplace", kind: .flag),
            CLIOptionSpec("--tier", kind: .value),
            CLIOptionSpec("--runtime", kind: .value),
            CLIOptionSpec("--llvm-pass-config", kind: .value),
            CLIOptionSpec("--seed", kind: .value),
            CLIOptionSpec("--fixed-mapping", kind: .flag),
            CLIOptionSpec("--new-mapping", kind: .flag),
            CLIOptionSpec("--rename-files", kind: .flag),
            CLIOptionSpec("--obfuscate-l10n", kind: .flag),
            CLIOptionSpec("--shuffle-methods", kind: .flag),
            CLIOptionSpec("--perturb-colors", kind: .flag),
            CLIOptionSpec("--function-splitting", kind: .flag),
            CLIOptionSpec("--control-flow", kind: .flag),
            CLIOptionSpec("--mutate-media", kind: .flag),
            CLIOptionSpec("--no-mutate-media", kind: .flag),
            CLIOptionSpec("--strip-dwarf", kind: .flag),
            CLIOptionSpec("--anti-dce-count", kind: .value),
            CLIOptionSpec("--external-js", kind: .flag),
            CLIOptionSpec("--encrypt-web-assets", kind: .flag),
            CLIOptionSpec("--new-project-name", kind: .value),
            CLIOptionSpec("--new-bundle-id", kind: .value),
            CLIOptionSpec("--new-display-name", kind: .value),
            CLIOptionSpec("--new-version", kind: .value),
            CLIOptionSpec("--new-build", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)

        if parsed.hasFlag("--fixed-mapping") && parsed.hasFlag("--new-mapping") {
            throw CLIArgumentError("Cannot specify both --fixed-mapping and --new-mapping")
        }
        if parsed.hasFlag("--mutate-media") && parsed.hasFlag("--no-mutate-media") {
            throw CLIArgumentError("Cannot specify both --mutate-media and --no-mutate-media")
        }
        let isInplace = parsed.hasFlag("--inplace")
        let outDirRaw = parsed.value("--out")
        if isInplace && outDirRaw != nil {
            throw CLIArgumentError("Cannot specify both --inplace and --out")
        }

        let projectURL = ResourceLocator.resolveWorkspaceRoot(for: URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL)
        let profileId = parsed.value("--profile")
        let tier = try parsed.value("--tier").map(parseComplianceTier)
        let runtime = try parsed.value("--runtime").map(parseRuntimeMode)
        let seed = parsed.value("--seed")
        let reuseFixed: Bool? = parsed.hasFlag("--new-mapping") ? false : (parsed.hasFlag("--fixed-mapping") ? true : nil)

        let llvmConfig: LLVMPassConfig?
        if let llvmPath = parsed.value("--llvm-pass-config") {
            llvmConfig = try loadLLVMPassConfig(from: URL(fileURLWithPath: llvmPath).standardizedFileURL)
        } else {
            llvmConfig = nil
        }

        let workspaceMode: WorkspaceMode?
        if isInplace {
            workspaceMode = .inplaceWithSnapshot
        } else if outDirRaw != nil {
            workspaceMode = .clone
        } else {
            workspaceMode = nil
        }

        let db = try ProfileDatabase(path: dbPath)
        let dbDirURL = URL(fileURLWithPath: dbPath).standardizedFileURL.deletingLastPathComponent()
        let snapshotBackupRoot = dbDirURL.appendingPathComponent("Snapshots", isDirectory: true)

        var optionsOverride: ObfuscationOptions? = nil
        let hasExtraSourceFlags = parsed.hasFlag("--rename-files")
            || parsed.hasFlag("--obfuscate-l10n")
            || parsed.hasFlag("--shuffle-methods")
            || parsed.hasFlag("--perturb-colors")
            || parsed.hasFlag("--function-splitting")
            || parsed.hasFlag("--control-flow")
            || parsed.hasFlag("--mutate-media")
            || parsed.hasFlag("--no-mutate-media")
            || parsed.hasFlag("--strip-dwarf")
            || parsed.value("--anti-dce-count") != nil
            || parsed.hasFlag("--external-js")
            || parsed.hasFlag("--encrypt-web-assets")
            || parsed.value("--new-project-name") != nil
            || parsed.value("--new-bundle-id") != nil
            || parsed.value("--new-display-name") != nil
            || parsed.value("--new-version") != nil
            || parsed.value("--new-build") != nil
        if hasExtraSourceFlags {
            var baseOpts = (profileId.flatMap { try? db.fetchProfile(id: $0)?.options }) ?? ObfuscationOptions()
            if parsed.hasFlag("--rename-files") { baseOpts.renameFilesAndDirectories = true }
            if parsed.hasFlag("--obfuscate-l10n") { baseOpts.obfuscateLocalizationKeys = true }
            if parsed.hasFlag("--shuffle-methods") { baseOpts.shuffleMethodOrder = true }
            if parsed.hasFlag("--perturb-colors") { baseOpts.perturbUIColors = true }
            if parsed.hasFlag("--function-splitting") { baseOpts.functionSplitting = true }
            if parsed.hasFlag("--control-flow") { baseOpts.controlFlowObfuscation = true }
            if parsed.hasFlag("--mutate-media") { baseOpts.mutateMediaFiles = true }
            if parsed.hasFlag("--no-mutate-media") { baseOpts.mutateMediaFiles = false }
            if parsed.hasFlag("--strip-dwarf") { baseOpts.stripDWARF = true }
            if let rawCount = parsed.value("--anti-dce-count"), let count = Int(rawCount), count >= 0 {
                baseOpts.antiDCEClassCount = count
            }
            if parsed.hasFlag("--external-js") { baseOpts.preferExternalJSObfuscator = true }
            if parsed.hasFlag("--encrypt-web-assets") { baseOpts.encryptOfflineWebResources = true }
            if let v = parsed.value("--new-project-name") { baseOpts.newProjectName = v }
            if let v = parsed.value("--new-bundle-id") { baseOpts.newBundleIdentifier = v }
            if let v = parsed.value("--new-display-name") { baseOpts.newDisplayName = v }
            if let v = parsed.value("--new-version") { baseOpts.newMarketingVersion = v }
            if let v = parsed.value("--new-build") { baseOpts.newBuildVersion = v }
            optionsOverride = baseOpts
        }

        let coordinator = SourceObfuscationCoordinator(database: db)
        let request = SourceObfuscationRequest(
            sourceProjectPath: projectURL,
            outputDirectory: outDirRaw.map { URL(fileURLWithPath: $0).standardizedFileURL },
            profileId: profileId,
            workspaceMode: workspaceMode,
            complianceTier: tier,
            runtimeMode: runtime,
            randomSeed: seed,
            reuseFixedMapping: reuseFixed,
            llvmPassConfig: llvmConfig,
            options: optionsOverride,
            snapshotBackupRoot: snapshotBackupRoot
        )

        let summary = try await coordinator.obfuscateSource(request)
        let payload: [String: Any] = [
            "profileId": summary.profileId,
            "snapshotId": summary.snapshotId ?? NSNull(),
            "outputPath": summary.outputPath,
            "symbolsRenamed": summary.symbolsRenamed,
            "resourcesUpdated": summary.resourcesUpdated
        ]
        try printJSONObject(payload)
        return CLIExitCode.success.rawValue
    }

    // MARK: - 4. obfuscate-ipa

    static func runObfuscateIPA(args: [String], dbPath: String) throws -> Int32 {
        let specs = [
            CLIOptionSpec("--profile", kind: .value),
            CLIOptionSpec("--out", kind: .value),
            CLIOptionSpec("--mapping-json", kind: .value),
            CLIOptionSpec("--codesign-identity", kind: .value),
            CLIOptionSpec("--no-codesign", kind: .flag),
            CLIOptionSpec("--seed", kind: .value),
            CLIOptionSpec("--mutate-images", kind: .flag),
            CLIOptionSpec("--no-mutate-images", kind: .flag),
            CLIOptionSpec("--mutate-media", kind: .flag),
            CLIOptionSpec("--no-mutate-media", kind: .flag),
            CLIOptionSpec("--obfuscate-js", kind: .flag),
            CLIOptionSpec("--no-obfuscate-js", kind: .flag),
            CLIOptionSpec("--bundle-id", kind: .value),
            CLIOptionSpec("--display-name", kind: .value),
            CLIOptionSpec("--short-version", kind: .value),
            CLIOptionSpec("--build-version", kind: .value),
            CLIOptionSpec("--mobileprovision", kind: .value),
            CLIOptionSpec("--entitlements", kind: .value),
            CLIOptionSpec("--p12", kind: .value),
            CLIOptionSpec("--p12-password", kind: .value),
            CLIOptionSpec("--compress-web", kind: .flag),
            CLIOptionSpec("--rename-resources", kind: .flag),
            CLIOptionSpec("--encrypt-web-assets", kind: .flag),
            CLIOptionSpec("--external-js", kind: .flag),
            CLIOptionSpec("--install-device", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)

        if parsed.hasFlag("--mutate-images") && parsed.hasFlag("--no-mutate-images") {
            throw CLIArgumentError("Cannot specify both --mutate-images and --no-mutate-images")
        }
        if parsed.hasFlag("--mutate-media") && parsed.hasFlag("--no-mutate-media") {
            throw CLIArgumentError("Cannot specify both --mutate-media and --no-mutate-media")
        }
        if parsed.hasFlag("--obfuscate-js") && parsed.hasFlag("--no-obfuscate-js") {
            throw CLIArgumentError("Cannot specify both --obfuscate-js and --no-obfuscate-js")
        }

        let outputIPAPath = try parsed.requiredValue("--out")
        let outputIPAURL = URL(fileURLWithPath: outputIPAPath).standardizedFileURL

        let inputIPAURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        guard FileManager.default.fileExists(atPath: inputIPAURL.path) else {
            throw WorkbenchError.fileNotFound(inputIPAURL.path)
        }

        let explicitMappings: [String: String]
        if let mappingPath = parsed.value("--mapping-json") {
            explicitMappings = try loadSymbolMappingJSON(from: URL(fileURLWithPath: mappingPath).standardizedFileURL)
        } else {
            explicitMappings = [:]
        }
        try MachOPatcher.validateMappings(explicitMappings)

        let db = try ProfileDatabase(path: dbPath)
        let seedArg = parsed.value("--seed")
        let (_, resolvedProfile) = try db.ensureProjectAndProfile(
            profileId: parsed.value("--profile"),
            projectPath: inputIPAURL.path,
            projectKind: .ipaOnly,
            channel: .ipa,
            seed: seedArg
        )

        let effectiveSeed = (seedArg?.isEmpty == false) ? seedArg! : resolvedProfile.randomSeed
        let mutateImages = !parsed.hasFlag("--no-mutate-images")
        let mutateMedia = !parsed.hasFlag("--no-mutate-media")
        let obfuscateJS = !parsed.hasFlag("--no-obfuscate-js")

        let effectiveCodesignIdentity: String?
        if parsed.hasFlag("--no-codesign") {
            effectiveCodesignIdentity = nil
        } else if let explicitId = parsed.value("--codesign-identity") {
            effectiveCodesignIdentity = explicitId.isEmpty ? nil : explicitId
        } else {
            effectiveCodesignIdentity = "-"
        }

        let options = BinaryIPAPipelineOptions(
            profileId: resolvedProfile.id,
            codesignIdentity: effectiveCodesignIdentity,
            seed: effectiveSeed,
            symbolMappings: explicitMappings,
            autoGenerateEqualLengthMappings: true,
            patchMachO: true,
            stripDWARF: resolvedProfile.options.stripDWARF,
            syncNIBs: true,
            syncPlists: true,
            syncJSONAndText: true,
            obfuscateJS: obfuscateJS,
            mutateImages: mutateImages,
            mutateMediaFiles: mutateMedia,
            imageMutationMode: resolvedProfile.options.imageMutationMode,
            bundleIdOverride: parsed.value("--bundle-id"),
            displayNameOverride: parsed.value("--display-name"),
            shortVersionOverride: parsed.value("--short-version"),
            buildVersionOverride: parsed.value("--build-version"),
            provisioningProfilePath: parsed.value("--mobileprovision"),
            entitlementsPlistPath: parsed.value("--entitlements"),
            p12CertificatePath: parsed.value("--p12"),
            p12Password: parsed.value("--p12-password"),
            compressHTMLCSSJS: parsed.hasFlag("--compress-web"),
            preferExternalJSObfuscator: parsed.hasFlag("--external-js"),
            renameResourcesAndPandoraWWW: parsed.hasFlag("--rename-resources"),
            encryptOfflineWebResources: parsed.hasFlag("--encrypt-web-assets")
        )

        let coordinator = BinaryIPAPipelineCoordinator(database: db)
        let result = try coordinator.run(inputIPA: inputIPAURL, outputIPA: outputIPAURL, options: options)
        if let deviceId = parsed.value("--install-device"), !deviceId.isEmpty {
            _ = try IPASigningAndDeviceService.installIPA(outputIPAURL, toDeviceIdentifier: deviceId)
        }

        struct IPAOutputSummary: Codable {
            let profileId: String
            let inputIPAPath: String
            let outputIPAPath: String
            let appName: String
            let bundleIdentifier: String?
            let symbolsMappedCount: Int
            let machOPatchesCount: Int
            let patchedNIBFiles: [String]
            let patchedPlistFiles: [String]
            let patchedTextFiles: [String]
            let obfuscatedJSFiles: [String]
            let mutatedImageFiles: [String]
            let mutatedMediaFiles: [String]
            let codesignApplied: Bool
            let codesignIdentity: String?
            let warnings: [String]
        }

        let summary = IPAOutputSummary(
            profileId: resolvedProfile.id,
            inputIPAPath: result.inputIPAPath,
            outputIPAPath: result.outputIPAPath,
            appName: result.appName,
            bundleIdentifier: result.bundleIdentifier,
            symbolsMappedCount: result.appliedSymbolMappings.count,
            machOPatchesCount: result.machOPatchesCount,
            patchedNIBFiles: result.patchedNIBFiles,
            patchedPlistFiles: result.patchedPlistFiles,
            patchedTextFiles: result.patchedTextFiles,
            obfuscatedJSFiles: result.obfuscatedJSFiles,
            mutatedImageFiles: result.mutatedImageFiles,
            mutatedMediaFiles: result.mutatedMediaFiles,
            codesignApplied: result.codesignApplied,
            codesignIdentity: result.codesignIdentity,
            warnings: result.warnings
        )
        try printJSON(summary)
        return CLIExitCode.success.rawValue
    }

    // MARK: - 4b. rename-mapping (IpaGuard-compatible sym.json workflow)

    static func runRenameMapping(args: [String]) throws -> Int32 {
        let specs = [
            CLIOptionSpec("--out", kind: .value),
            CLIOptionSpec("--mode", kind: .value),
            CLIOptionSpec("--seed", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)
        let inputURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        let outURL = URL(fileURLWithPath: try parsed.requiredValue("--out")).standardizedFileURL
        let mode = (parsed.value("--mode") ?? "random").lowercased()
        let seed = parsed.value("--seed") ?? "rename-mapping-seed"

        guard ["random", "r", "char", "c", "plus", "p", "vocab"].contains(mode) else {
            throw CLIArgumentError("Invalid --mode '\(mode)'. Expected: random | char | plus | vocab")
        }
        guard FileManager.default.fileExists(atPath: inputURL.path) else {
            throw WorkbenchError.fileNotFound(inputURL.path)
        }

        let data = try Data(contentsOf: inputURL)
        struct SymEntry: Codable {
            var name: String
            var refactorName: String
            var confuse: Bool
            var kind: String
            var fileReferences: [String]
        }

        var entries: [SymEntry] = []
        if let scanResult = try? JSONDecoder().decode(ScanResult.self, from: data) {
            for sym in scanResult.symbols {
                entries.append(SymEntry(
                    name: sym.originalName,
                    refactorName: sym.originalName,
                    confuse: !sym.excluded,
                    kind: sym.kind.rawValue,
                    fileReferences: sym.referencedInFiles
                ))
            }
        } else if let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for item in rawArray {
                let name = (item["name"] as? String) ?? (item["originalName"] as? String) ?? (item["original"] as? String) ?? ""
                guard !name.isEmpty else { continue }
                let confuse = (item["confuse"] as? Bool) ?? !((item["excluded"] as? Bool) ?? false)
                let kind = (item["kind"] as? String) ?? "symbol"
                let refs = (item["fileReferences"] as? [String]) ?? (item["referencedInFiles"] as? [String]) ?? []
                entries.append(SymEntry(name: name, refactorName: name, confuse: confuse, kind: kind, fileReferences: refs))
            }
        } else if let flat = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            for k in flat.keys.sorted() {
                entries.append(SymEntry(name: k, refactorName: k, confuse: true, kind: "symbol", fileReferences: []))
            }
        } else {
            throw WorkbenchError.unsupportedFormat("Unsupported input JSON format for rename-mapping at \(inputURL.path)")
        }

        var prng = SeededPRNG(seed: "\(seed)::\(mode)")
        var usedNames = Set(entries.map(\.name))
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let alnum = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

        func generateEqualLengthName(for original: String) -> String {
            let bytes = Array(original.utf8)
            guard !bytes.isEmpty else { return original }
            // Preserve colon positions for ObjC selectors
            for _ in 0..<64 {
                var chars: [Character] = []
                chars.reserveCapacity(bytes.count)
                for (idx, b) in bytes.enumerated() {
                    if b == UInt8(ascii: ":") {
                        chars.append(":")
                        continue
                    }
                    let isStart = (idx == 0) || (idx > 0 && bytes[idx - 1] == UInt8(ascii: ":"))
                    switch mode {
                    case "char", "c":
                        if (b >= 65 && b <= 90) {
                            let shifted = 65 + (Int(b - 65) + prng.nextInt(upperBound: 25) + 1) % 26
                            chars.append(Character(UnicodeScalar(shifted)!))
                        } else if (b >= 97 && b <= 122) {
                            let shifted = 97 + (Int(b - 97) + prng.nextInt(upperBound: 25) + 1) % 26
                            chars.append(Character(UnicodeScalar(shifted)!))
                        } else {
                            chars.append(isStart ? letters[prng.nextInt(upperBound: letters.count)] : alnum[prng.nextInt(upperBound: alnum.count)])
                        }
                    case "plus", "p", "vocab":
                        // Natural-looking alternating consonant/vowel equal-length identifier
                        let consonants = Array("bcdfghjklmnpqrstvwxz")
                        let vowels = Array("aeiou")
                        let ch = (idx % 2 == 0)
                            ? consonants[prng.nextInt(upperBound: consonants.count)]
                            : vowels[prng.nextInt(upperBound: vowels.count)]
                        if isStart && b >= 65 && b <= 90 {
                            chars.append(Character(String(ch).uppercased()))
                        } else {
                            chars.append(ch)
                        }
                    default:
                        chars.append(isStart ? letters[prng.nextInt(upperBound: letters.count)] : alnum[prng.nextInt(upperBound: alnum.count)])
                    }
                }
                let candidate = String(chars)
                if candidate.utf8.count == bytes.count && candidate != original && usedNames.insert(candidate).inserted {
                    return candidate
                }
            }
            return original
        }

        // Helper to extract ObjC property getter name from a single-colon setter like `setFooBar:` -> `fooBar`
        func getterFromSetter(_ selector: String) -> String? {
            guard selector.hasPrefix("set"),
                  selector.hasSuffix(":"),
                  selector.count > 4 else { return nil }
            let colons = selector.filter { $0 == ":" }.count
            guard colons == 1 else { return nil }
            let innerStart = selector.index(selector.startIndex, offsetBy: 3)
            let innerEnd = selector.index(before: selector.endIndex)
            let inner = selector[innerStart..<innerEnd]
            guard let first = inner.first, first.isUppercase, first.isASCII else { return nil }
            return first.lowercased() + inner.dropFirst()
        }

        // Pass 1: assign deterministic equal-length names to non-setter symbols (reusing identical names)
        var assignedMap: [String: String] = [:]
        var setterIndices: [Int] = []
        for idx in entries.indices where entries[idx].confuse {
            let orig = entries[idx].name
            if getterFromSetter(orig) != nil {
                setterIndices.append(idx)
                continue
            }
            if let cached = assignedMap[orig] {
                entries[idx].refactorName = cached
            } else {
                let newName = generateEqualLengthName(for: orig)
                assignedMap[orig] = newName
                entries[idx].refactorName = newName
            }
        }

        // Pass 2: assign setters — synchronize with mapped getter (`set<CapitalizedNewGetter>:`) when present
        for idx in setterIndices {
            let orig = entries[idx].name
            if let cached = assignedMap[orig] {
                entries[idx].refactorName = cached
                continue
            }
            if let getter = getterFromSetter(orig),
               let mappedGetter = assignedMap[getter],
               mappedGetter != getter,
               let firstChar = mappedGetter.first,
               firstChar.isASCII {
                let pairedSetter = "set" + String(firstChar).uppercased() + mappedGetter.dropFirst() + ":"
                if pairedSetter.utf8.count == orig.utf8.count && pairedSetter != orig {
                    usedNames.insert(pairedSetter)
                    assignedMap[orig] = pairedSetter
                    entries[idx].refactorName = pairedSetter
                    continue
                }
            }
            let newName = generateEqualLengthName(for: orig)
            assignedMap[orig] = newName
            entries[idx].refactorName = newName
        }

        let renamedCount = entries.filter { $0.confuse && $0.refactorName != $0.name }.count

        try writeJSON(entries, to: outURL)
        struct RenameMappingSummary: Codable {
            let inputPath: String
            let outputPath: String
            let mode: String
            let totalEntries: Int
            let renamedCount: Int
        }
        try printJSON(RenameMappingSummary(
            inputPath: inputURL.path,
            outputPath: outURL.path,
            mode: mode,
            totalEntries: entries.count,
            renamedCount: renamedCount
        ))
        return CLIExitCode.success.rawValue
    }

    // MARK: - 5. build-export

    static func runBuildExport(args: [String]) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--scheme", kind: .value),
            CLIOptionSpec("--configuration", kind: .value),
            CLIOptionSpec("--out", kind: .value),
            CLIOptionSpec("--signing", kind: .value),
            CLIOptionSpec("--export-options", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)

        let projectURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        let scheme = try parsed.requiredValue("--scheme")
        let outDir = try parsed.requiredValue("--out")
        let configuration = parsed.value("--configuration") ?? "Release"
        let signing = try parsed.value("--signing").map(parseSigningMode) ?? .automatic
        let exportOptions = parsed.value("--export-options").map { URL(fileURLWithPath: $0).standardizedFileURL.path }

        let options = BuildExportOptions(
            projectPath: projectURL.path,
            scheme: scheme,
            configuration: configuration,
            outputDirectory: URL(fileURLWithPath: outDir).standardizedFileURL.path,
            signingMode: signing,
            exportOptionsPlistPath: exportOptions,
            architecture: "arm64"
        )

        let service = XcodeBuildService()
        let result = try await service.buildAndExport(options: options) { line in
            writeStderr("\(line.text)\n")
        }
        try printJSON(result)
        return result.succeeded ? CLIExitCode.success.rawValue : CLIExitCode.failure.rawValue
    }

    // MARK: - 6. diff-audit

    static func runDiffAudit(args: [String], dbPath: String, language: AppLanguage = .english) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--baseline", kind: .value),
            CLIOptionSpec("--target", kind: .value),
            CLIOptionSpec("--profile", kind: .value),
            CLIOptionSpec("--html", kind: .value),
            CLIOptionSpec("--json", kind: .value),
            CLIOptionSpec("--csv", kind: .value),
            CLIOptionSpec("--exclude-third-party-sdk", kind: .flag),
            CLIOptionSpec("--include-third-party-sdk", kind: .flag),
            CLIOptionSpec("--fail-on-gate", kind: .flag)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 0)

        if parsed.hasFlag("--exclude-third-party-sdk") && parsed.hasFlag("--include-third-party-sdk") {
            throw CLIArgumentError("Cannot specify both --exclude-third-party-sdk and --include-third-party-sdk")
        }

        let baselinePath = try parsed.requiredValue("--baseline")
        let targetPath = try parsed.requiredValue("--target")
        let baselineURL = URL(fileURLWithPath: baselinePath).standardizedFileURL
        let targetURL = URL(fileURLWithPath: targetPath).standardizedFileURL

        let fm = FileManager.default
        guard fm.fileExists(atPath: baselineURL.path) else {
            throw WorkbenchError.fileNotFound(baselineURL.path)
        }
        guard fm.fileExists(atPath: targetURL.path) else {
            throw WorkbenchError.fileNotFound(targetURL.path)
        }

        let htmlURL = parsed.value("--html").map { URL(fileURLWithPath: $0).standardizedFileURL }
        let jsonURL = parsed.value("--json").map { URL(fileURLWithPath: $0).standardizedFileURL }
        let csvURL = parsed.value("--csv").map { URL(fileURLWithPath: $0).standardizedFileURL }

        let excludeThirdPartySDK = !parsed.hasFlag("--include-third-party-sdk")
        let failOnGate = parsed.hasFlag("--fail-on-gate")

        let db = try ProfileDatabase(path: dbPath)
        let targetKind = detectProjectKind(at: targetURL)
        let targetChannel: ObfuscationChannel = (targetKind == .ipaOnly) ? .ipa : .source

        let (_, resolvedProfile) = try db.ensureProjectAndProfile(
            profileId: parsed.value("--profile"),
            projectPath: targetURL.path,
            projectKind: targetKind,
            channel: targetChannel
        )

        let compareOptions = AuditCompareOptions(
            excludeThirdPartySDK: excludeThirdPartySDK,
            knownOldPrefixes: [],
            complianceTier: resolvedProfile.complianceTier,
            language: language
        )

        let engine = AuditEngine()
        let report = try await engine.runFullAudit(
            baseline: baselineURL,
            target: targetURL,
            profileId: resolvedProfile.id,
            options: compareOptions,
            database: db
        )

        try engine.exportReport(
            report: report,
            htmlURL: htmlURL,
            jsonURL: jsonURL,
            csvURL: csvURL,
            language: language
        )

        let record = AuditReportRecord(
            report: report,
            reportJsonPath: jsonURL?.path ?? "",
            reportHtmlPath: htmlURL?.path
        )
        try db.upsertAuditReport(record)

        struct DiffAuditSummary: Codable {
            let reportId: String
            let profileId: String?
            let baselinePath: String
            let targetPath: String
            let overallDiffScore: Double
            let fileDiffScore: Double
            let symbolDiffScore: Double
            let cfgDiffScore: Double
            let imageDiffScore: Double
            let overallPassed: Bool
            let signatureStatus: SignatureStatus
            let privacyWarnings: Int
            let privacyCritical: Int
            let residualRisksCount: Int
            let reportJsonPath: String?
            let reportHtmlPath: String?
            let reportCsvPath: String?
        }

        let summary = DiffAuditSummary(
            reportId: report.id,
            profileId: report.profileId,
            baselinePath: report.baselinePath,
            targetPath: report.targetPath,
            overallDiffScore: report.diffMetrics.overallDiffScore,
            fileDiffScore: report.diffMetrics.fileDiffScore,
            symbolDiffScore: report.diffMetrics.symbolDiffScore,
            cfgDiffScore: report.diffMetrics.cfgDiffScore,
            imageDiffScore: report.diffMetrics.imageDiffScore,
            overallPassed: report.integrityResult.overallPassed,
            signatureStatus: report.integrityResult.signatureStatus,
            privacyWarnings: report.privacyResult.warningCount,
            privacyCritical: report.privacyResult.criticalCount,
            residualRisksCount: report.residualRisks.count,
            reportJsonPath: jsonURL?.path,
            reportHtmlPath: htmlURL?.path,
            reportCsvPath: csvURL?.path
        )
        try printJSON(summary)

        if failOnGate && !report.integrityResult.overallPassed {
            printFailingGates(report.integrityResult)
            return CLIExitCode.failure.rawValue
        }
        return CLIExitCode.success.rawValue
    }

    // MARK: - 7. verify-integrity

    static func runVerifyIntegrity(args: [String]) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--baseline", kind: .value),
            CLIOptionSpec("--json", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)

        let targetURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        let baselineURL = parsed.value("--baseline").map { URL(fileURLWithPath: $0).standardizedFileURL }
        let jsonURL = parsed.value("--json").map { URL(fileURLWithPath: $0).standardizedFileURL }

        let result = try await AuditEngine().verifyIntegrity(target: targetURL, baseline: baselineURL)

        if let jsonURL {
            try writeJSON(result, to: jsonURL)
        }
        try printJSON(result)

        if !result.overallPassed {
            printFailingGates(result)
            return CLIExitCode.failure.rawValue
        }
        return CLIExitCode.success.rawValue
    }

    // MARK: - 8. symbolicate

    static func runSymbolicate(args: [String], dbPath: String) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--profile", kind: .value),
            CLIOptionSpec("--dsym", kind: .value),
            CLIOptionSpec("--mapping-json", kind: .value),
            CLIOptionSpec("--out", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)

        let crashURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        let profileId = parsed.value("--profile") ?? ""
        let dsymURL = parsed.value("--dsym").map { URL(fileURLWithPath: $0).standardizedFileURL }
        let mappingJSONURL = parsed.value("--mapping-json").map { URL(fileURLWithPath: $0).standardizedFileURL }
        let outURL = parsed.value("--out").map { URL(fileURLWithPath: $0).standardizedFileURL }

        guard !profileId.isEmpty || mappingJSONURL != nil || dsymURL != nil else {
            throw WorkbenchError.invalidArguments("Provide at least one of --profile, --mapping-json, or --dsym for symbolication.")
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: crashURL.path) else {
            throw WorkbenchError.fileNotFound(crashURL.path)
        }
        if let dsymURL, !fm.fileExists(atPath: dsymURL.path) {
            throw WorkbenchError.fileNotFound(dsymURL.path)
        }
        if let mappingJSONURL, !fm.fileExists(atPath: mappingJSONURL.path) {
            throw WorkbenchError.fileNotFound(mappingJSONURL.path)
        }

        var db: ProfileDatabase? = nil
        if !profileId.isEmpty {
            let opened = try ProfileDatabase(path: dbPath)
            _ = try opened.ensureProjectAndProfile(
                profileId: profileId,
                projectPath: crashURL.path,
                projectKind: .iosNative,
                channel: .source
            )
            db = opened
        }

        let result = try await AuditEngine().symbolicate(
            crashLogURL: crashURL,
            profileId: profileId,
            dsymURL: dsymURL,
            mappingJSONURL: mappingJSONURL,
            database: db
        )

        if let outURL {
            try writeJSON(result, to: outURL)
        }
        try printJSON(result)
        return CLIExitCode.success.rawValue
    }

    // MARK: - 9. vocab-extract

    static func runVocabExtract(args: [String], dbPath: String) throws -> Int32 {
        let specs = [
            CLIOptionSpec("--pack", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1, minPositionals: 1)

        let dirURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
        let packName = try parsed.requiredValue("--pack")

        let db = try ProfileDatabase(path: dbPath)
        let engine = VocabularyEngine(database: db)
        let records = try engine.extractVocabulary(from: dirURL, packName: packName)

        struct VocabExtractSummary: Codable {
            let packName: String
            let tokensExtracted: Int
            let prefixCount: Int
            let verbCount: Int
            let nounCount: Int
            let domainCount: Int
        }

        let summary = VocabExtractSummary(
            packName: packName,
            tokensExtracted: records.count,
            prefixCount: records.filter { $0.role == VocabRole.prefix.rawValue }.count,
            verbCount: records.filter { $0.role == VocabRole.verb.rawValue }.count,
            nounCount: records.filter { $0.role == VocabRole.noun.rawValue }.count,
            domainCount: records.filter { $0.role == VocabRole.domain.rawValue }.count
        )
        try printJSON(summary)
        return CLIExitCode.success.rawValue
    }

    // MARK: - 10. rollback

    static func runRollback(args: [String], dbPath: String) throws -> Int32 {
        let specs = [
            CLIOptionSpec("--snapshot", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 0)
        let snapshotId = try parsed.requiredValue("--snapshot")

        let db = try ProfileDatabase(path: dbPath)
        let manager = SnapshotManager(database: db)
        let record = try manager.rollback(snapshotId: snapshotId)

        struct RollbackSummary: Codable {
            let snapshotId: String
            let projectId: String
            let profileId: String
            let backupPath: String
            let manifestSHA256: String
            let restored: Bool
        }

        let summary = RollbackSummary(
            snapshotId: record.id,
            projectId: record.projectId,
            profileId: record.profileId,
            backupPath: record.backupPath,
            manifestSHA256: record.manifestSHA256,
            restored: true
        )
        try printJSON(summary)
        return CLIExitCode.success.rawValue
    }

    // MARK: - Helpers

    private static func detectProjectKind(at url: URL) -> ProjectKind {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if !isDir.boolValue && url.pathExtension.lowercased() == "ipa" {
            return .ipaOnly
        }
        if exists && isDir.boolValue {
            return LanguageEngineCoordinator().detectWorkspaceKind(in: url)
        }
        if url.pathExtension.lowercased() == "ipa" {
            return .ipaOnly
        }
        return .iosNative
    }

    private static func parseChannel(_ raw: String) throws -> ObfuscationChannel {
        switch raw.lowercased() {
        case "source": return .source
        case "ipa": return .ipa
        default:
            throw CLIArgumentError("Invalid --channel '\(raw)'. Expected: source | ipa")
        }
    }

    private static func parseWorkspaceMode(_ raw: String) throws -> WorkspaceMode {
        switch raw.lowercased() {
        case "clone": return .clone
        case "inplace", "inplace_with_snapshot": return .inplaceWithSnapshot
        default:
            throw CLIArgumentError("Invalid --mode '\(raw)'. Expected: clone | inplace")
        }
    }

    private static func parseComplianceTier(_ raw: String) throws -> ComplianceTier {
        switch raw.lowercased() {
        case "appstore", "appstore_compliant": return .appstoreCompliant
        case "enterprise", "enterprise_hardened": return .enterpriseHardened
        default:
            throw CLIArgumentError("Invalid --tier '\(raw)'. Expected: appstore | enterprise")
        }
    }

    private static func parseRuntimeMode(_ raw: String) throws -> RuntimeProtectionMode {
        switch raw.lowercased() {
        case "inline", "polymorphic_inline": return .polymorphicInline
        case "sdk", "standalone_sdk": return .standaloneSDK
        default:
            throw CLIArgumentError("Invalid --runtime '\(raw)'. Expected: inline | sdk")
        }
    }

    private static func parseSigningMode(_ raw: String) throws -> SigningMode {
        switch raw.lowercased() {
        case "auto", "automatic": return .automatic
        case "adhoc", "ad-hoc": return .adHoc
        case "unsigned": return .unsigned
        default:
            throw CLIArgumentError("Invalid --signing '\(raw)'. Expected: auto | adhoc | unsigned")
        }
    }

    private static func loadLLVMPassConfig(from url: URL) throws -> LLVMPassConfig {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkbenchError.fileNotFound(url.path)
        }
        let data = try Data(contentsOf: url)
        if let decoded = try? JSONDecoder().decode(LLVMPassConfig.self, from: data) {
            return decoded
        }
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WorkbenchError.unsupportedFormat("Invalid LLVM pass config JSON at \(url.path)")
        }
        return LLVMPassConfig(
            dylibPath: dict["dylibPath"] as? String,
            otherCFlags: dict["otherCFlags"] as? [String] ?? [],
            otherCPlusPlusFlags: dict["otherCPlusPlusFlags"] as? [String] ?? [],
            otherSwiftFlags: dict["otherSwiftFlags"] as? [String] ?? [],
            mllvmFlags: dict["mllvmFlags"] as? [String] ?? [],
            enabled: dict["enabled"] as? Bool ?? true
        )
    }

    private static func loadSymbolMappingJSON(from url: URL) throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkbenchError.fileNotFound(url.path)
        }
        let data = try Data(contentsOf: url)
        let rawObj = try JSONSerialization.jsonObject(with: data)
        if let flat = rawObj as? [String: String] {
            return flat
        }
        if let dict = rawObj as? [String: Any] {
            if let nested = dict["symbolMappings"] as? [String: String] {
                return nested
            }
            if let nested = dict["mappings"] as? [String: String] {
                return nested
            }
            if let entries = dict["mappings"] as? [[String: Any]] {
                return extractMappingArray(entries)
            }
        }
        if let entries = rawObj as? [[String: Any]] {
            return extractMappingArray(entries)
        }
        throw WorkbenchError.unsupportedFormat("Invalid symbol mapping JSON at \(url.path)")
    }

    private static func extractMappingArray(_ entries: [[String: Any]]) -> [String: String] {
        var result: [String: String] = [:]
        for item in entries {
            if let confuse = item["confuse"] as? Bool, !confuse {
                continue
            }
            if let excluded = item["excluded"] as? Bool, excluded {
                continue
            }
            if let orig = item["originalName"] as? String,
               let obf = item["obfuscatedName"] as? String {
                result[orig] = obf
            } else if let orig = item["name"] as? String,
                      let obf = item["refactorName"] as? String {
                result[orig] = obf
            } else if let orig = item["original"] as? String,
                      let obf = item["obfuscated"] as? String {
                result[orig] = obf
            }
        }
        return result
    }

    private static func printFailingGates(_ integrity: IntegrityGateResult) {
        let failed = integrity.gates.filter { $0.status == .failed }
        for gate in failed {
            writeStderr("[INTEGRITY GATE FAILED] \(gate.gate.rawValue): \(gate.summary)\n")
            for artifact in gate.failingArtifacts {
                writeStderr("  - artifact: \(artifact)\n")
            }
            for detail in gate.details {
                writeStderr("  - detail: \(detail)\n")
            }
        }
    }

    private static func shortSHA256(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func printJSON<T: Encodable>(_ value: T) throws {
        let data = try makeEncoder().encode(value)
        if let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }

    private static func printJSONObject(_ dict: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        if let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try makeEncoder().encode(value)
        try data.write(to: url, options: [.atomic])
    }

    static func writeStderr(_ message: String) {
        guard let data = message.data(using: .utf8) else { return }
        FileHandle.standardError.write(data)
    }

    // MARK: - 11. upload-ipa

    static func runUploadIPA(args: [String], language: AppLanguage = .english) async throws -> Int32 {
        let specs = [
            CLIOptionSpec("--inspect-only", kind: .flag),
            CLIOptionSpec("--validate-only", kind: .flag),
            CLIOptionSpec("--direct", kind: .flag),
            CLIOptionSpec("--check-access", kind: .flag),
            CLIOptionSpec("--apple-id", kind: .value),
            CLIOptionSpec("--app-password", kind: .value),
            CLIOptionSpec("--keychain-item", kind: .value),
            CLIOptionSpec("--api-key", kind: .value),
            CLIOptionSpec("--api-issuer", kind: .value),
            CLIOptionSpec("--p8-file", kind: .value),
            CLIOptionSpec("--provider-id", kind: .value),
            CLIOptionSpec("--transport", kind: .value),
            CLIOptionSpec("--throttle", kind: .value),
            CLIOptionSpec("--wait", kind: .flag),
            CLIOptionSpec("--json", kind: .value)
        ]
        let parsed = try CLIArgumentParser.parse(args, specs: specs, maxPositionals: 1)
        guard let ipaPath = parsed.positionals.first, !ipaPath.isEmpty else {
            throw CLIArgumentError("upload-ipa requires <input.ipa>")
        }
        let ipaURL = URL(fileURLWithPath: ipaPath).standardizedFileURL
        let service = AppStoreUploadService()

        if parsed.hasFlag("--inspect-only") {
            let inspection = try await service.inspectIPA(at: ipaURL, checkArchitectures: false)
            if let jsonOut = parsed.value("--json") {
                try writeJSON(inspection, to: URL(fileURLWithPath: jsonOut).standardizedFileURL)
            }
            try printJSON(inspection)
            return CLIExitCode.success.rawValue
        }

        let apiKey = parsed.value("--api-key") ?? ""
        let apiIssuer = parsed.value("--api-issuer") ?? ""
        let authMode: IPAUploadAuthMode = (!apiKey.isEmpty || !apiIssuer.isEmpty) ? .apiKey : .appleIDPassword
        let direct = parsed.hasFlag("--direct")
        let accessOnly = parsed.hasFlag("--check-access")
        guard !accessOnly || direct else { throw CLIArgumentError("--check-access requires --direct.") }
        if direct {
            guard !parsed.hasFlag("--validate-only"), !apiKey.isEmpty, !apiIssuer.isEmpty,
                  parsed.value("--p8-file")?.isEmpty == false,
                  ["--provider-id", "--transport", "--throttle", "--apple-id", "--app-password", "--keychain-item"]
                    .allSatisfy({ parsed.value($0) == nil }) else {
                throw CLIArgumentError("--direct requires a team API key, issuer and .p8 file. Use --check-access for read-only lookup. altool options are not supported.")
            }
        }

        let transport: IPAUploadTransport
        if let rawTransport = parsed.value("--transport")?.lowercased() {
            switch rawTransport {
            case "https", "default": transport = .httpsDefault
            case "aspera": transport = .aspera
            case "signiant": transport = .signiant
            default: throw CLIArgumentError("Invalid --transport value '\(rawTransport)'. Expected https, Aspera, or Signiant.")
            }
        } else {
            transport = .httpsDefault
        }

        let throttleKbps: Int? = try parsed.value("--throttle").map { raw in
            guard let n = Int(raw), n > 0 else {
                throw CLIArgumentError("Invalid --throttle value '\(raw)'. Expected positive integer Kbps.")
            }
            return n
        }

        let keychainItem = parsed.value("--keychain-item") ?? ""
        let request = IPAUploadRequest(
            ipaPath: ipaURL.path,
            action: accessOnly ? .checkAccess : parsed.hasFlag("--validate-only") ? .validateOnly : .uploadToAppStore,
            authMode: authMode,
            appleID: parsed.value("--apple-id") ?? "",
            appSpecificPassword: direct ? "" : parsed.value("--app-password") ?? (ProcessInfo.processInfo.environment[AppStoreUploadService.passwordEnvVarName] ?? ""),
            useKeychainItem: !keychainItem.isEmpty,
            keychainItemName: keychainItem.isEmpty ? "AC_PASSWORD" : keychainItem,
            apiKeyID: apiKey,
            apiIssuerID: apiIssuer,
            p8FilePath: parsed.value("--p8-file") ?? "",
            providerPublicID: parsed.value("--provider-id") ?? "",
            transport: transport,
            throttleKbps: throttleKbps,
            waitForProcessing: parsed.hasFlag("--wait")
        )

        let result = try await service.executeUploadOrValidation(
            request: request,
            backend: direct ? .direct : .altool,
            language: language,
            onLog: { line in
                if line.isError {
                    writeStderr("[ERROR] \(line.text)\n")
                } else {
                    print(line.text)
                }
            }
        )

        if let jsonOut = parsed.value("--json") {
            try writeJSON(result, to: URL(fileURLWithPath: jsonOut).standardizedFileURL)
        }
        try printJSON(result)
        return result.succeeded ? CLIExitCode.success.rawValue : CLIExitCode.failure.rawValue
    }

    // MARK: - 12. toolbox

    static func runToolbox(args: [String]) throws -> Int32 {
        guard let action = args.first, !action.hasPrefix("-") else {
            throw CLIArgumentError("toolbox requires an action: prefix-replace, scan-unused, encrypt-string, generate-junk, dfa-scan, encrypt-file, or signing-info")
        }
        let subArgs = Array(args.dropFirst())

        switch action {
        case "prefix-replace":
            let specs = [
                CLIOptionSpec("--old", kind: .value),
                CLIOptionSpec("--new", kind: .value),
                CLIOptionSpec("--rename-files", kind: .flag),
                CLIOptionSpec("--dry-run", kind: .flag)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 1, minPositionals: 1)
            let projectURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
            let oldPfx = try parsed.requiredValue("--old")
            let newPfx = try parsed.requiredValue("--new")
            let res = try DeveloperToolboxService.replacePrefix(
                in: projectURL,
                oldPrefix: oldPfx,
                newPrefix: newPfx,
                renameFiles: parsed.hasFlag("--rename-files"),
                dryRun: parsed.hasFlag("--dry-run")
            )
            try printJSON(res)
            return CLIExitCode.success.rawValue

        case "scan-unused":
            let specs = [
                CLIOptionSpec("--delete", kind: .flag),
                CLIOptionSpec("--json", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 1, minPositionals: 1)
            let projectURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
            let report = try DeveloperToolboxService.scanUnusedAndDuplicates(in: projectURL)
            if parsed.hasFlag("--delete") {
                _ = try DeveloperToolboxService.removeItems(report.unusedResources.map(\.relativePath), in: projectURL)
            }
            if let jsonOut = parsed.value("--json") {
                try writeJSON(report, to: URL(fileURLWithPath: jsonOut).standardizedFileURL)
            }
            try printJSON(report)
            return CLIExitCode.success.rawValue

        case "encrypt-string":
            let specs = [
                CLIOptionSpec("--text", kind: .value),
                CLIOptionSpec("--seed", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let text = try parsed.requiredValue("--text")
            let seed = parsed.value("--seed") ?? "manual-seed"
            let snippets = DeveloperToolboxService.generateEncryptedStringSnippets(plaintext: text, seed: seed)
            try printJSON(snippets)
            return CLIExitCode.success.rawValue

        case "decrypt-string":
            let specs = [
                CLIOptionSpec("--bytes", kind: .value),
                CLIOptionSpec("--key", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let rawBytes = try parsed.requiredValue("--bytes")
            guard let key = Int(try parsed.requiredValue("--key")) else {
                throw CLIArgumentError("--key must be an integer in 0...255")
            }
            let plaintext = try DeveloperToolboxService.decryptByteArraySnippet(rawBytes, xorKey: key)
            struct DecryptResult: Codable { let xorKey: Int; let plaintext: String }
            try printJSON(DecryptResult(xorKey: key, plaintext: plaintext))
            return CLIExitCode.success.rawValue

        case "generate-junk":
            let specs = [
                CLIOptionSpec("--lang", kind: .value),
                CLIOptionSpec("--count", kind: .value),
                CLIOptionSpec("--prefix", kind: .value),
                CLIOptionSpec("--seed", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 1, minPositionals: 1)
            let outURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
            let lang: SymbolLanguage = (parsed.value("--lang")?.lowercased() == "objc") ? .objc : .swift
            let count = Int(parsed.value("--count") ?? "3") ?? 3
            let prefix = parsed.value("--prefix") ?? "MDW"
            let seed = parsed.value("--seed") ?? "junk-seed"
            let files = try DeveloperToolboxService.generateStandaloneJunkFiles(
                in: outURL,
                language: lang,
                fileCount: count,
                classPrefix: prefix,
                seed: seed
            )
            try printJSON(files)
            return CLIExitCode.success.rawValue

        case "dfa-scan":
            let specs = [
                CLIOptionSpec("--words", kind: .value),
                CLIOptionSpec("--replace-with", kind: .value),
                CLIOptionSpec("--json", kind: .value)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 1, minPositionals: 1)
            let projectURL = URL(fileURLWithPath: parsed.positionals[0]).standardizedFileURL
            let keywords: [String]
            if let rawWords = parsed.value("--words"), !rawWords.isEmpty {
                keywords = rawWords.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            } else {
                keywords = DeveloperToolboxService.defaultSensitiveKeywords
            }
            let res = try DeveloperToolboxService.scanSensitiveWords(
                in: projectURL,
                keywords: keywords,
                replaceWith: parsed.value("--replace-with")
            )
            if let jsonOut = parsed.value("--json") {
                try writeJSON(res, to: URL(fileURLWithPath: jsonOut).standardizedFileURL)
            }
            try printJSON(res)
            return CLIExitCode.success.rawValue

        case "encrypt-file":
            let specs = [
                CLIOptionSpec("--in", kind: .value),
                CLIOptionSpec("--out", kind: .value),
                CLIOptionSpec("--key", kind: .value),
                CLIOptionSpec("--decrypt", kind: .flag)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            let inURL = URL(fileURLWithPath: try parsed.requiredValue("--in")).standardizedFileURL
            let outURL = URL(fileURLWithPath: try parsed.requiredValue("--out")).standardizedFileURL
            let key = try parsed.requiredValue("--key")
            let decrypt = parsed.hasFlag("--decrypt")
            try DeveloperToolboxService.encryptOrDecryptFile(inputURL: inURL, outputURL: outURL, passphrase: key, decrypt: decrypt)
            struct CryptoResult: Codable { let input: String; let output: String; let decrypted: Bool }
            try printJSON(CryptoResult(input: inURL.path, output: outURL.path, decrypted: decrypt))
            return CLIExitCode.success.rawValue

        case "signing-info":
            let specs = [
                CLIOptionSpec("--mobileprovision", kind: .value),
                CLIOptionSpec("--list-identities", kind: .flag),
                CLIOptionSpec("--list-devices", kind: .flag)
            ]
            let parsed = try CLIArgumentParser.parse(subArgs, specs: specs, maxPositionals: 0)
            struct SigningInfoOutput: Codable {
                let provisioningProfile: ProvisioningProfileInfo?
                let identities: [CodesignIdentityInfo]?
                let devices: [ConnectedIOSDevice]?
            }
            let mp: ProvisioningProfileInfo?
            if let mpPath = parsed.value("--mobileprovision") {
                mp = try IPASigningAndDeviceService.inspectProvisioningProfile(at: URL(fileURLWithPath: mpPath).standardizedFileURL)
            } else {
                mp = nil
            }
            let ids = parsed.hasFlag("--list-identities") ? IPASigningAndDeviceService.discoverCodesignIdentities() : nil
            let devs = parsed.hasFlag("--list-devices") ? IPASigningAndDeviceService.discoverConnectedIOSDevices() : nil
            try printJSON(SigningInfoOutput(provisioningProfile: mp, identities: ids, devices: devs))
            return CLIExitCode.success.rawValue

        default:
            throw CLIArgumentError("Unknown toolbox action '\(action)'")
        }
    }
}
