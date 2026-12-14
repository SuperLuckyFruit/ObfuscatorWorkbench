import Foundation

/// The GUI can choose a different Xcode without changing xcode-select or the
/// environment of unrelated processes. Commands launched by the CLI inherit
/// their caller's settings unless a directory is explicitly selected.
package enum DeveloperToolchain {
    package static let preferenceKey = "ObfuscatorWorkbench.developerDirectory"

    package static func apply(to process: Process, defaults: UserDefaults = .standard) {
        guard let tool = process.executableURL?.lastPathComponent,
              ["xcrun", "xcodebuild", "lipo", "strip", "libtool", "dsymutil", "ibtool", "atos"].contains(tool),
              let directory = defaults.string(forKey: preferenceKey), !directory.isEmpty else { return }
        var environment = process.environment ?? ProcessInfo.processInfo.environment
        environment["DEVELOPER_DIR"] = directory
        process.environment = environment
    }

    /// GUI apps launched from Finder typically don't have Homebrew in PATH.
    /// Use the same lookup for the optional JS engine and its environment check.
    package static var scriptSearchPath: String {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let entries = path.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return (entries + ["/opt/homebrew/bin", "/usr/local/bin"].filter { !entries.contains($0) }).joined(separator: ":")
    }

    package static func scriptExecutable(_ name: String, path: String = scriptSearchPath) -> String? {
        for directory in path.split(separator: ":") where directory.hasPrefix("/") {
            let candidate = String(directory) + "/" + name
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}
