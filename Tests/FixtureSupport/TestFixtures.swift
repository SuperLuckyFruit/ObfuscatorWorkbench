import CryptoKit
import Foundation

/// Test-only resources. Xcode and the app under test always work on disposable copies.
public enum TestFixtures {
    public static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true)
    public static let probeSourceURL = root.appendingPathComponent("ProbeSource")
    public static let interfaceBuilderURL = root.appendingPathComponent("InterfaceBuilder")
    public static let catalogURL = root.appendingPathComponent("Probe.xcassets")

    public static var nodeExecutableURL: URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("node") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static let scratch: URL = {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchFixtures-\(UUID().uuidString)", isDirectory: true)
        atexit { try? FileManager.default.removeItem(at: TestFixtures.scratch) }
        return folder
    }()

    private static let mixedProject = Result<URL, Error> {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let directory = scratch.appendingPathComponent("SwiftCompare")
        try FileManager.default.copyItem(at: probeSourceURL, to: directory)
        let ledger = directory.appendingPathComponent("OrchardLedger.swift")
        let source = try Data(contentsOf: ledger) + Data(contentsOf: root.appendingPathComponent("ExtraTypes.swift"))
        try source.write(to: ledger)
        return directory
    }

    public static var swiftCompareURL: URL {
        get throws { try mixedProject.get() }
    }

    // The first IPA test builds one pair per test process. Source-only tests require no IPA.
    private static let builtPackages = Result<URL, Error> {
        let folder = scratch.appendingPathComponent("packages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/bin/bash")
        command.arguments = [root.appendingPathComponent("build-ipa.sh").path, folder.path]
        let log = Pipe()
        command.standardOutput = log
        command.standardError = log
        try command.run()
        let output = log.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        guard command.terminationStatus == 0 else {
            throw NSError(domain: "FixtureSupport", code: Int(command.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Could not build the unsigned iOS fixtures. Check Xcode and the iOS SDK.\n"
                    + String(decoding: output, as: UTF8.self)
            ])
        }

        // Hash files before extraction. Mach-O hashes vary with the local SDK and build path.
        let unchanged = ["Info.plist", "PkgInfo"]
        let changed = ["OrchardProbe", "pebble.png", "probe.js", "references.json"]
        let results: [[String: Any]] = try (unchanged + changed).map { name in
            let member = "Payload/OrchardProbe.app/" + name
            func digest(_ variant: String) throws -> String {
                let url = folder.appendingPathComponent(variant).appendingPathComponent(member)
                return try SHA256.hash(data: Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            }
            return [
                "member": member, "changed": changed.contains(name),
                "base_sha256": try digest("OrchardProbe"), "variant_sha256": try digest("OrchardVariant")
            ]
        }
        try JSONSerialization.data(withJSONObject: ["file_results": results])
            .write(to: folder.appendingPathComponent("expected.json"))
        return folder
    }

    public static var orchardProbeIPAURL: URL {
        get throws { try builtPackages.get().appendingPathComponent("OrchardProbe.ipa") }
    }
    public static var orchardVariantIPAURL: URL {
        get throws { try builtPackages.get().appendingPathComponent("OrchardVariant.ipa") }
    }
    public static var expectedComparisonJSONURL: URL {
        get throws { try builtPackages.get().appendingPathComponent("expected.json") }
    }
}
