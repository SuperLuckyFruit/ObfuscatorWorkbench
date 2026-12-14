import Foundation
import WorkbenchModels

enum CLIExitCode: Int32 {
    case success = 0
    case failure = 1
    case invalidArguments = 2
}

struct CLIArgumentError: Error, LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

enum CLIOptionKind {
    case flag
    case value
}

struct CLIOptionSpec {
    let names: [String]
    let kind: CLIOptionKind

    init(_ names: String..., kind: CLIOptionKind) {
        self.names = names
        self.kind = kind
    }
}

struct ParsedCLIOptions {
    var flags: Set<String> = []
    var values: [String: String] = [:]
    var positionals: [String] = []

    func hasFlag(_ canonical: String) -> Bool {
        flags.contains(canonical)
    }

    func value(_ canonical: String) -> String? {
        values[canonical]
    }

    func requiredValue(_ canonical: String, usageHint: String? = nil) throws -> String {
        guard let val = values[canonical], !val.isEmpty else {
            let suffix = usageHint.map { " (\($0))" } ?? ""
            throw CLIArgumentError("Missing required option \(canonical)\(suffix)")
        }
        return val
    }
}

enum CLIArgumentParser {
    /// Extracts the database, language and help options before subcommand dispatch,
    /// returning remaining tokens for subcommand parsing.
    static func extractGlobals(from rawArgs: [String]) throws -> (
        dbPath: String?,
        language: AppLanguage,
        helpRequested: Bool,
        remaining: [String]
    ) {
        var dbPath: String?
        var parsedLanguage: AppLanguage?
        let languageCodes = AppLanguage.allCases.map(\.rawValue).joined(separator: ", ")
        var helpRequested = false
        var remaining: [String] = []
        var i = 0

        while i < rawArgs.count {
            let arg = rawArgs[i]
            if arg == "--" {
                remaining.append(contentsOf: rawArgs[i...])
                break
            }
            if arg == "--help" || arg == "-h" {
                helpRequested = true
                i += 1
                continue
            }
            if arg == "--lang" {
                guard i + 1 < rawArgs.count else {
                    throw CLIArgumentError("Missing value for --lang (expected: \(languageCodes))")
                }
                let rawVal = rawArgs[i + 1]
                guard let lang = AppLanguage.parse(rawVal) else {
                    throw CLIArgumentError("Unsupported --lang '\(rawVal)'. Expected: \(languageCodes)")
                }
                parsedLanguage = lang
                i += 2
                continue
            }
            if arg.hasPrefix("--lang=") {
                let rawVal = String(arg.dropFirst("--lang=".count))
                guard let lang = AppLanguage.parse(rawVal) else {
                    throw CLIArgumentError("Unsupported --lang '\(rawVal)'. Expected: \(languageCodes)")
                }
                parsedLanguage = lang
                i += 1
                continue
            }
            if arg == "--db" {
                guard i + 1 < rawArgs.count else {
                    throw CLIArgumentError("Missing value for --db")
                }
                let val = rawArgs[i + 1]
                guard !val.isEmpty else {
                    throw CLIArgumentError("--db path cannot be empty")
                }
                dbPath = val
                i += 2
                continue
            }
            if arg.hasPrefix("--db=") {
                let val = String(arg.dropFirst("--db=".count))
                guard !val.isEmpty else {
                    throw CLIArgumentError("--db path cannot be empty")
                }
                dbPath = val
                i += 1
                continue
            }
            remaining.append(arg)
            i += 1
        }

        let resolvedLanguage = parsedLanguage
            ?? ProcessInfo.processInfo.environment["OBF_WORKBENCH_LANG"].flatMap(AppLanguage.parse)
            ?? AppLanguage.detectSystemDefault()

        return (dbPath, resolvedLanguage, helpRequested, remaining)
    }

    static func parse(
        _ args: [String],
        specs: [CLIOptionSpec],
        maxPositionals: Int,
        minPositionals: Int = 0
    ) throws -> ParsedCLIOptions {
        var nameToCanonical: [String: (canonical: String, kind: CLIOptionKind)] = [:]
        for spec in specs {
            guard let canonical = spec.names.first else { continue }
            for name in spec.names {
                nameToCanonical[name] = (canonical, spec.kind)
            }
        }

        var parsed = ParsedCLIOptions()
        var i = 0
        var acceptOptions = true

        while i < args.count {
            let token = args[i]
            if acceptOptions && token == "--" {
                acceptOptions = false
                i += 1
                continue
            }

            if acceptOptions && token.hasPrefix("-") && token != "-" {
                if let eqIdx = token.firstIndex(of: "="), token.hasPrefix("--") {
                    let optName = String(token[..<eqIdx])
                    let optVal = String(token[token.index(after: eqIdx)...])
                    guard let entry = nameToCanonical[optName] else {
                        throw CLIArgumentError("Unknown option: \(optName)")
                    }
                    guard entry.kind == .value else {
                        throw CLIArgumentError("Flag \(optName) does not take a value")
                    }
                    parsed.values[entry.canonical] = optVal
                    i += 1
                    continue
                }

                guard let entry = nameToCanonical[token] else {
                    throw CLIArgumentError("Unknown option: \(token)")
                }
                switch entry.kind {
                case .flag:
                    parsed.flags.insert(entry.canonical)
                    i += 1
                case .value:
                    guard i + 1 < args.count else {
                        throw CLIArgumentError("Missing value for option \(token)")
                    }
                    parsed.values[entry.canonical] = args[i + 1]
                    i += 2
                }
            } else {
                parsed.positionals.append(token)
                i += 1
            }
        }

        if parsed.positionals.count < minPositionals {
            throw CLIArgumentError("Missing required positional argument(s)")
        }
        if parsed.positionals.count > maxPositionals {
            let extra = parsed.positionals.dropFirst(maxPositionals).joined(separator: " ")
            throw CLIArgumentError("Unexpected positional argument(s): \(extra)")
        }

        return parsed
    }
}
