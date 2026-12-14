import Foundation
import WorkbenchModels

public struct UnpackedIPAContext: Sendable, Equatable {
    public var extractRootURL: URL
    public var payloadURL: URL
    public var appBundleURL: URL
    public var executableURL: URL
    public var bundleIdentifier: String?
    public var bundleName: String?
    public var machOExecutables: [URL]
    public var nibFiles: [URL]
    public var plistFiles: [URL]
    public var jsFiles: [URL]
    public var htmlAndCSSFiles: [URL]
    public var jsonAndTextFiles: [URL]
    public var imageFiles: [URL]
    public var mediaFiles: [URL]

    public init(
        extractRootURL: URL,
        payloadURL: URL,
        appBundleURL: URL,
        executableURL: URL,
        bundleIdentifier: String?,
        bundleName: String?,
        machOExecutables: [URL],
        nibFiles: [URL],
        plistFiles: [URL],
        jsFiles: [URL],
        htmlAndCSSFiles: [URL] = [],
        jsonAndTextFiles: [URL],
        imageFiles: [URL],
        mediaFiles: [URL] = []
    ) {
        self.extractRootURL = extractRootURL
        self.payloadURL = payloadURL
        self.appBundleURL = appBundleURL
        self.executableURL = executableURL
        self.bundleIdentifier = bundleIdentifier
        self.bundleName = bundleName
        self.machOExecutables = machOExecutables
        self.nibFiles = nibFiles
        self.plistFiles = plistFiles
        self.jsFiles = jsFiles
        self.htmlAndCSSFiles = htmlAndCSSFiles
        self.jsonAndTextFiles = jsonAndTextFiles
        self.imageFiles = imageFiles
        self.mediaFiles = mediaFiles
    }
}

public struct IPAPackageHelper: Sendable {
    public init() {}

    public static func unpackIPA(at ipaURL: URL, to extractRootURL: URL) throws -> UnpackedIPAContext {
        let fm = FileManager.default
        guard fm.fileExists(atPath: ipaURL.path) else {
            throw WorkbenchError.fileNotFound(ipaURL.path)
        }

        if fm.fileExists(atPath: extractRootURL.path) {
            try fm.removeItem(at: extractRootURL)
        }
        try fm.createDirectory(at: extractRootURL, withIntermediateDirectories: true)

        let dittoRes = try runProcess("/usr/bin/ditto", arguments: ["-x", "-k", ipaURL.path, extractRootURL.path])
        if dittoRes.exitCode != 0 {
            let unzipRes = try runProcess("/usr/bin/unzip", arguments: ["-q", "-o", ipaURL.path, "-d", extractRootURL.path])
            if unzipRes.exitCode != 0 {
                throw WorkbenchError.compilerInvocationFailed(
                    tool: "ditto/unzip",
                    exitCode: unzipRes.exitCode,
                    stderr: unzipRes.stderr.isEmpty ? dittoRes.stderr : unzipRes.stderr
                )
            }
        }

        let payloadURL = extractRootURL.appendingPathComponent("Payload", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: payloadURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.unsupportedFormat("IPA missing Payload directory at \(ipaURL.path)")
        }

        let payloadEntries = try fm.contentsOfDirectory(at: payloadURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        guard let appBundleURL = payloadEntries
            .filter({ $0.pathExtension.lowercased() == "app" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            .first else {
            throw WorkbenchError.unsupportedFormat("IPA Payload contains no .app bundle at \(ipaURL.path)")
        }

        let infoPlistURL = appBundleURL.appendingPathComponent("Info.plist", isDirectory: false)
        var bundleExecutableName: String?
        var bundleIdentifier: String?
        var bundleName: String?

        if fm.fileExists(atPath: infoPlistURL.path),
           let plistData = try? Data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] {
            bundleExecutableName = plist["CFBundleExecutable"] as? String
            bundleIdentifier = plist["CFBundleIdentifier"] as? String
            bundleName = (plist["CFBundleName"] as? String) ?? (plist["CFBundleDisplayName"] as? String)
        }

        let candidateExeName = bundleExecutableName ?? appBundleURL.deletingPathExtension().lastPathComponent
        var executableURL = appBundleURL.appendingPathComponent(candidateExeName, isDirectory: false)
        if !fm.fileExists(atPath: executableURL.path) {
            // Fallback: find any Mach-O regular file directly inside .app
            let topFiles = (try? fm.contentsOfDirectory(at: appBundleURL, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
            if let found = topFiles.first(where: { MachOInspector.isMachO(at: $0) }) {
                executableURL = found
            } else {
                throw WorkbenchError.fileNotFound(executableURL.path)
            }
        }

        var machOExecutables: [URL] = [executableURL]
        var nibFiles: [URL] = []
        var plistFiles: [URL] = []
        var jsFiles: [URL] = []
        var htmlAndCSSFiles: [URL] = []
        var jsonAndTextFiles: [URL] = []
        var imageFiles: [URL] = []
        var mediaFiles: [URL] = []

        if let enumerator = fm.enumerator(
            at: appBundleURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
                guard values?.isRegularFile == true else { continue }

                let ext = fileURL.pathExtension.lowercased()
                switch ext {
                case "nib":
                    nibFiles.append(fileURL)
                case "plist":
                    plistFiles.append(fileURL)
                case "js":
                    jsFiles.append(fileURL)
                case "html", "htm", "css":
                    htmlAndCSSFiles.append(fileURL)
                case "json", "strings", "txt":
                    jsonAndTextFiles.append(fileURL)
                case "png", "jpg", "jpeg", "gif", "webp":
                    imageFiles.append(fileURL)
                case "wav", "caf", "mp4", "m4a", "mov", "mp3":
                    mediaFiles.append(fileURL)
                case "dylib":
                    if MachOInspector.isMachO(at: fileURL) {
                        machOExecutables.append(fileURL)
                    }
                default:
                    if fileURL != executableURL,
                       ext.isEmpty,
                       (fileURL.path.contains("/Frameworks/") || fileURL.path.contains("/PlugIns/")),
                       MachOInspector.isMachO(at: fileURL) {
                        machOExecutables.append(fileURL)
                    }
                }
            }
        }

        return UnpackedIPAContext(
            extractRootURL: extractRootURL,
            payloadURL: payloadURL,
            appBundleURL: appBundleURL,
            executableURL: executableURL,
            bundleIdentifier: bundleIdentifier,
            bundleName: bundleName ?? appBundleURL.deletingPathExtension().lastPathComponent,
            machOExecutables: machOExecutables.sorted(by: { $0.path < $1.path }),
            nibFiles: nibFiles.sorted(by: { $0.path < $1.path }),
            plistFiles: plistFiles.sorted(by: { $0.path < $1.path }),
            jsFiles: jsFiles.sorted(by: { $0.path < $1.path }),
            htmlAndCSSFiles: htmlAndCSSFiles.sorted(by: { $0.path < $1.path }),
            jsonAndTextFiles: jsonAndTextFiles.sorted(by: { $0.path < $1.path }),
            imageFiles: imageFiles.sorted(by: { $0.path < $1.path }),
            mediaFiles: mediaFiles.sorted(by: { $0.path < $1.path })
        )
    }

    public static func repackIPA(fromExtractRoot extractRootURL: URL, to outputIPAURL: URL, replaceExisting: Bool = true) throws {
        let fm = FileManager.default
        let payloadURL = extractRootURL.appendingPathComponent("Payload", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: payloadURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(payloadURL.path)
        }

        let parentDir = outputIPAURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        if !replaceExisting {
            // Stage on the same volume. Publishing a completed archive must never
            // remove another file that appeared after the user picked this name.
            let staging = parentDir.appendingPathComponent(".workbench-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: staging) }
            let archive = staging.appendingPathComponent("result.ipa")
            try repackIPA(fromExtractRoot: extractRootURL, to: archive)
            try fm.moveItem(at: archive, to: outputIPAURL)
            return
        }
        if fm.fileExists(atPath: outputIPAURL.path) {
            try fm.removeItem(at: outputIPAURL)
        }

        let res = try runProcess(
            "/usr/bin/ditto",
            arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", payloadURL.path, outputIPAURL.path]
        )
        guard res.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(
                tool: "ditto",
                exitCode: res.exitCode,
                stderr: res.stderr
            )
        }
    }

    public static func codesign(
        appBundleURL: URL,
        identity: String,
        entitlementsURL: URL? = nil,
        keychainPath: String? = nil
    ) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: appBundleURL.path) else {
            throw WorkbenchError.fileNotFound(appBundleURL.path)
        }

        // Sign nested code artifacts inside-out before signing the main .app bundle.
        var nestedTargets: [URL] = []
        for subdir in ["Frameworks", "PlugIns", "Watch"] {
            let subURL = appBundleURL.appendingPathComponent(subdir, isDirectory: true)
            if fm.fileExists(atPath: subURL.path),
               let children = try? fm.contentsOfDirectory(at: subURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for child in children {
                    let ext = child.pathExtension.lowercased()
                    if ext == "framework" || ext == "dylib" || ext == "appex" || ext == "bundle" || ext == "app" {
                        nestedTargets.append(child)
                    }
                }
            }
        }

        for target in nestedTargets.sorted(by: { $0.path.count > $1.path.count }) {
            var nestedArgs = ["--force", "--sign", identity]
            if let keychainPath, !keychainPath.isEmpty {
                nestedArgs.append(contentsOf: ["--keychain", keychainPath])
            }
            nestedArgs.append(target.path)
            let res = try runProcess("/usr/bin/codesign", arguments: nestedArgs)
            if res.exitCode != 0 {
                throw WorkbenchError.compilerInvocationFailed(
                    tool: "codesign",
                    exitCode: res.exitCode,
                    stderr: res.stderr
                )
            }
        }

        var mainArgs = ["--force", "--deep", "--sign", identity]
        if let entitlementsURL, fm.fileExists(atPath: entitlementsURL.path) {
            mainArgs.append(contentsOf: ["--entitlements", entitlementsURL.path])
        }
        if let keychainPath, !keychainPath.isEmpty {
            mainArgs.append(contentsOf: ["--keychain", keychainPath])
        }
        mainArgs.append(appBundleURL.path)

        let mainRes = try runProcess("/usr/bin/codesign", arguments: mainArgs)
        guard mainRes.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(
                tool: "codesign",
                exitCode: mainRes.exitCode,
                stderr: mainRes.stderr
            )
        }
    }

    public static func verifyCodesign(appBundleURL: URL) throws -> Bool {
        let res = try runProcess(
            "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appBundleURL.path]
        )
        return res.exitCode == 0
    }

    private static func runProcess(_ executable: String, arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
