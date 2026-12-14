import Foundation
import WorkbenchModels

private func runCLI() async -> Int32 {
    let rawArgs = Array(CommandLine.arguments.dropFirst())

    let dbPath: String
    let language: AppLanguage
    let helpRequested: Bool
    let remaining: [String]
    do {
        let globals = try CLIArgumentParser.extractGlobals(from: rawArgs)
        dbPath = globals.dbPath ?? ResourceLocator.defaultDatabaseURL().path
        language = globals.language
        helpRequested = globals.helpRequested
        remaining = globals.remaining
    } catch let argErr as CLIArgumentError {
        WorkbenchCLICommands.writeStderr("Error: \(argErr.message)\n")
        return CLIExitCode.invalidArguments.rawValue
    } catch {
        WorkbenchCLICommands.writeStderr("Error: \(error.localizedDescription)\n")
        return CLIExitCode.failure.rawValue
    }

    if helpRequested {
        if let sub = remaining.first, !sub.hasPrefix("-") {
            WorkbenchCLICommands.printSubcommandHelp(sub, language: language)
        } else {
            WorkbenchCLICommands.printGlobalHelp(language: language)
        }
        return CLIExitCode.success.rawValue
    }

    guard let subcommand = remaining.first else {
        WorkbenchCLICommands.writeStderr("Error: Missing subcommand. Run with --help for usage.\n")
        return CLIExitCode.invalidArguments.rawValue
    }

    if subcommand == "help" {
        if remaining.count > 1 {
            WorkbenchCLICommands.printSubcommandHelp(remaining[1], language: language)
        } else {
            WorkbenchCLICommands.printGlobalHelp(language: language)
        }
        return CLIExitCode.success.rawValue
    }

    let subArgs = Array(remaining.dropFirst())

    do {
        switch subcommand {
        case "profile":
            return try WorkbenchCLICommands.runProfile(args: subArgs, dbPath: dbPath)
        case "scan":
            return try await WorkbenchCLICommands.runScan(args: subArgs, dbPath: dbPath)
        case "obfuscate-source":
            return try await WorkbenchCLICommands.runObfuscateSource(args: subArgs, dbPath: dbPath)
        case "obfuscate-ipa":
            return try WorkbenchCLICommands.runObfuscateIPA(args: subArgs, dbPath: dbPath)
        case "rename-mapping":
            return try WorkbenchCLICommands.runRenameMapping(args: subArgs)
        case "build-export":
            return try await WorkbenchCLICommands.runBuildExport(args: subArgs)
        case "upload-ipa":
            return try await WorkbenchCLICommands.runUploadIPA(args: subArgs, language: language)
        case "diff-audit":
            return try await WorkbenchCLICommands.runDiffAudit(args: subArgs, dbPath: dbPath, language: language)
        case "verify-integrity":
            return try await WorkbenchCLICommands.runVerifyIntegrity(args: subArgs)
        case "symbolicate":
            return try await WorkbenchCLICommands.runSymbolicate(args: subArgs, dbPath: dbPath)
        case "vocab-extract":
            return try WorkbenchCLICommands.runVocabExtract(args: subArgs, dbPath: dbPath)
        case "rollback":
            return try WorkbenchCLICommands.runRollback(args: subArgs, dbPath: dbPath)
        case "toolbox":
            return try WorkbenchCLICommands.runToolbox(args: subArgs)
        default:
            WorkbenchCLICommands.writeStderr("Error: Unknown subcommand '\(subcommand)'. Run with --help for usage.\n")
            return CLIExitCode.invalidArguments.rawValue
        }
    } catch let argErr as CLIArgumentError {
        WorkbenchCLICommands.writeStderr("Error: \(argErr.message)\n")
        return CLIExitCode.invalidArguments.rawValue
    } catch {
        WorkbenchCLICommands.writeStderr("Error: \(error.localizedDescription)\n")
        return CLIExitCode.failure.rawValue
    }
}

let exitCode = await runCLI()
exit(exitCode)
