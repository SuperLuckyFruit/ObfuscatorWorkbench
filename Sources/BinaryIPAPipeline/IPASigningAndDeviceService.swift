import Foundation
import WorkbenchModels

public struct CodesignIdentityInfo: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var commonName: String
    public var teamID: String?
    public var displayLabel: String

    public init(id: String, commonName: String, teamID: String? = nil, displayLabel: String? = nil) {
        self.id = id
        self.commonName = commonName
        self.teamID = teamID
        self.displayLabel = displayLabel ?? commonName
    }
}

public struct ProvisioningProfileInfo: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var teamName: String
    public var teamIdentifier: String?
    public var appIDName: String?
    public var bundleIdentifierPattern: String?
    public var expirationDate: Date?
    public var isWildcard: Bool
    public var entitlementsSummary: [String: String]
    public var rawEntitlementsPlistData: Data
    public var filePath: String

    public init(
        id: String,
        name: String,
        teamName: String,
        teamIdentifier: String? = nil,
        appIDName: String? = nil,
        bundleIdentifierPattern: String? = nil,
        expirationDate: Date? = nil,
        isWildcard: Bool = false,
        entitlementsSummary: [String: String] = [:],
        rawEntitlementsPlistData: Data = Data(),
        filePath: String
    ) {
        self.id = id
        self.name = name
        self.teamName = teamName
        self.teamIdentifier = teamIdentifier
        self.appIDName = appIDName
        self.bundleIdentifierPattern = bundleIdentifierPattern
        self.expirationDate = expirationDate
        self.isWildcard = isWildcard
        self.entitlementsSummary = entitlementsSummary
        self.rawEntitlementsPlistData = rawEntitlementsPlistData
        self.filePath = filePath
    }
}

public struct ConnectedIOSDevice: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var model: String
    public var osVersion: String
    public var connectionType: String

    public init(id: String, name: String, model: String, osVersion: String, connectionType: String) {
        self.id = id
        self.name = name
        self.model = model
        self.osVersion = osVersion
        self.connectionType = connectionType
    }
}

public struct IPASigningAndDeviceService: Sendable {
    public init() {}

    // MARK: - Keychain Code-Signing Identity Discovery

    public static func discoverCodesignIdentities() -> [CodesignIdentityInfo] {
        guard let res = try? runProcess("/usr/bin/security", arguments: ["find-identity", "-v", "-p", "codesigning"]),
              res.exitCode == 0 else {
            return []
        }
        return parseCodesignIdentities(from: res.stdout)
    }

    public static func parseCodesignIdentities(from output: String) -> [CodesignIdentityInfo] {
        // Matches lines like: `  1) 0123456789ABCDEF... "Apple Development: Name (TEAMID1234)"`
        guard let regex = try? NSRegularExpression(pattern: #"^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)""#, options: [.anchorsMatchLines]) else {
            return []
        }
        let teamRegex = try? NSRegularExpression(pattern: #"\(([A-Z0-9]{6,12})\)\s*$"#)
        let ns = output as NSString
        var seen = Set<String>()
        var results: [CodesignIdentityInfo] = []

        for match in regex.matches(in: output, range: NSRange(location: 0, length: ns.length)) {
            let sha1 = ns.substring(with: match.range(at: 1)).uppercased()
            let commonName = ns.substring(with: match.range(at: 2))
            guard seen.insert(sha1).inserted else { continue }

            var teamID: String?
            if let teamRegex {
                let cns = commonName as NSString
                if let tm = teamRegex.firstMatch(in: commonName, range: NSRange(location: 0, length: cns.length)) {
                    teamID = cns.substring(with: tm.range(at: 1))
                }
            }
            results.append(CodesignIdentityInfo(
                id: sha1,
                commonName: commonName,
                teamID: teamID,
                displayLabel: commonName
            ))
        }
        return results
    }

    // MARK: - .mobileprovision Inspection & Discovery

    public static func inspectProvisioningProfile(at url: URL) throws -> ProvisioningProfileInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkbenchError.fileNotFound(url.path)
        }
        let rawData = try Data(contentsOf: url)
        let plistData: Data
        if let extracted = extractXMLPlistSlice(from: rawData) {
            plistData = extracted
        } else if let cmsRes = try? runProcess("/usr/bin/security", arguments: ["cms", "-D", "-i", url.path]),
                  cmsRes.exitCode == 0,
                  let data = cmsRes.stdout.data(using: .utf8), !data.isEmpty {
            plistData = data
        } else {
            throw WorkbenchError.unsupportedFormat("Unable to decode .mobileprovision plist payload at \(url.path)")
        }

        guard let root = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            throw WorkbenchError.unsupportedFormat("Invalid provisioning profile dictionary at \(url.path)")
        }

        let uuid = (root["UUID"] as? String) ?? UUID().uuidString
        let name = (root["Name"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let teamName = (root["TeamName"] as? String) ?? ""
        let teamID = (root["TeamIdentifier"] as? [String])?.first
            ?? (root["ApplicationIdentifierPrefix"] as? [String])?.first
        let appIDName = root["AppIDName"] as? String
        let expirationDate = root["ExpirationDate"] as? Date

        let entitlementsDict = (root["Entitlements"] as? [String: Any]) ?? [:]
        var entitlementsSummary: [String: String] = [:]
        for (k, v) in entitlementsDict {
            entitlementsSummary[k] = String(describing: v)
        }

        var bundlePattern: String?
        if let appIdentifier = entitlementsDict["application-identifier"] as? String {
            if let dotIdx = appIdentifier.firstIndex(of: ".") {
                bundlePattern = String(appIdentifier[appIdentifier.index(after: dotIdx)...])
            } else {
                bundlePattern = appIdentifier
            }
        }
        let isWildcard = bundlePattern?.contains("*") ?? false
        let rawEntitlementsData = (try? PropertyListSerialization.data(fromPropertyList: entitlementsDict, format: .xml, options: 0)) ?? Data()

        return ProvisioningProfileInfo(
            id: uuid,
            name: name,
            teamName: teamName,
            teamIdentifier: teamID,
            appIDName: appIDName,
            bundleIdentifierPattern: bundlePattern,
            expirationDate: expirationDate,
            isWildcard: isWildcard,
            entitlementsSummary: entitlementsSummary,
            rawEntitlementsPlistData: rawEntitlementsData,
            filePath: url.path
        )
    }

    public static func discoverInstalledProvisioningProfiles() -> [ProvisioningProfileInfo] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let candidateDirs = [
            home.appendingPathComponent("Library/MobileDevice/Provisioning Profiles", isDirectory: true),
            home.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles", isDirectory: true)
        ]

        var profiles: [ProvisioningProfileInfo] = []
        var seenUUIDs = Set<String>()

        for dir in candidateDirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items where item.pathExtension.lowercased() == "mobileprovision" {
                if let info = try? inspectProvisioningProfile(at: item),
                   seenUUIDs.insert(info.id).inserted {
                    profiles.append(info)
                }
            }
        }

        return profiles.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func buildEffectiveEntitlementsData(
        from profile: ProvisioningProfileInfo,
        effectiveBundleIdentifier: String?
    ) throws -> Data {
        guard !profile.rawEntitlementsPlistData.isEmpty,
              var dict = try PropertyListSerialization.propertyList(
                from: profile.rawEntitlementsPlistData,
                options: [.mutableContainersAndLeaves],
                format: nil
              ) as? [String: Any] else {
            return profile.rawEntitlementsPlistData
        }

        if let bid = effectiveBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bid.isEmpty,
           let teamID = profile.teamIdentifier,
           !teamID.isEmpty,
           profile.isWildcard {
            dict["application-identifier"] = "\(teamID).\(bid)"
            if let groups = dict["keychain-access-groups"] as? [String] {
                dict["keychain-access-groups"] = groups.map { group in
                    group.hasSuffix(".*") ? "\(teamID).\(bid)" : group
                }
            }
        }
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    // MARK: - Temporary Isolated .p12 Keychain Signing Helper

    public static func withTemporaryP12Keychain<T>(
        p12URL: URL,
        password: String,
        body: (_ identity: String, _ keychainPath: String) throws -> T
    ) throws -> T {
        let fm = FileManager.default
        guard fm.fileExists(atPath: p12URL.path) else {
            throw WorkbenchError.fileNotFound(p12URL.path)
        }
        let tempKeychainURL = fm.temporaryDirectory.appendingPathComponent("obf-p12-\(UUID().uuidString).keychain-db")
        let tempPassword = UUID().uuidString

        defer {
            _ = try? runProcess("/usr/bin/security", arguments: ["delete-keychain", tempKeychainURL.path])
            try? fm.removeItem(at: tempKeychainURL)
        }

        let createRes = try runProcess("/usr/bin/security", arguments: ["create-keychain", "-p", tempPassword, tempKeychainURL.path])
        guard createRes.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(tool: "security create-keychain", exitCode: createRes.exitCode, stderr: createRes.stderr)
        }

        _ = try? runProcess("/usr/bin/security", arguments: ["set-keychain-settings", "-lut", "1800", tempKeychainURL.path])
        let unlockRes = try runProcess("/usr/bin/security", arguments: ["unlock-keychain", "-p", tempPassword, tempKeychainURL.path])
        guard unlockRes.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(tool: "security unlock-keychain", exitCode: unlockRes.exitCode, stderr: unlockRes.stderr)
        }

        let importRes = try runProcess(
            "/usr/bin/security",
            arguments: ["import", p12URL.path, "-k", tempKeychainURL.path, "-P", password, "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"]
        )
        guard importRes.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(tool: "security import (.p12)", exitCode: importRes.exitCode, stderr: importRes.stderr)
        }

        _ = try? runProcess(
            "/usr/bin/security",
            arguments: ["set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", tempPassword, tempKeychainURL.path]
        )

        let findRes = try runProcess("/usr/bin/security", arguments: ["find-identity", "-v", "-p", "codesigning", tempKeychainURL.path])
        let identities = parseCodesignIdentities(from: findRes.stdout)
        guard let first = identities.first else {
            throw WorkbenchError.invalidArguments("No valid code-signing identity found inside \(p12URL.lastPathComponent)")
        }

        return try body(first.id, tempKeychainURL.path)
    }

    // MARK: - Connected iOS Device Discovery & IPA Installation (`xcrun devicectl`)

    public static func discoverConnectedIOSDevices() -> [ConnectedIOSDevice] {
        let fm = FileManager.default
        let tempJSON = fm.temporaryDirectory.appendingPathComponent("devicectl-\(UUID().uuidString).json")
        defer { try? fm.removeItem(at: tempJSON) }

        guard let res = try? runProcess("/usr/bin/xcrun", arguments: ["devicectl", "list", "devices", "--json-output", tempJSON.path]),
              res.exitCode == 0,
              let data = try? Data(contentsOf: tempJSON),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let devices = result["devices"] as? [[String: Any]] else {
            return []
        }

        var found: [ConnectedIOSDevice] = []
        for dev in devices {
            let props = dev["deviceProperties"] as? [String: Any] ?? [:]
            let hw = dev["hardwareProperties"] as? [String: Any] ?? [:]
            let conn = dev["connectionProperties"] as? [String: Any] ?? [:]

            let platform = (hw["platform"] as? String ?? "").lowercased()
            if !platform.isEmpty && platform != "ios" && platform != "ipados" {
                continue
            }
            let identifier = (dev["identifier"] as? String) ?? (hw["udid"] as? String) ?? ""
            guard !identifier.isEmpty else { continue }

            let name = (props["name"] as? String) ?? "iOS Device"
            let model = (hw["marketingName"] as? String) ?? (hw["productType"] as? String) ?? "iPhone/iPad"
            let osVersion = (props["osVersionNumber"] as? String) ?? ""
            let transport = (conn["transportType"] as? String) ?? (conn["tunnelState"] as? String) ?? "usb"

            found.append(ConnectedIOSDevice(
                id: identifier,
                name: name,
                model: model,
                osVersion: osVersion,
                connectionType: transport
            ))
        }
        return found
    }

    public static func installIPA(_ ipaURL: URL, toDeviceIdentifier deviceID: String) throws -> String {
        guard FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw WorkbenchError.fileNotFound(ipaURL.path)
        }
        let trimmedID = deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw WorkbenchError.invalidArguments("Device identifier is required to install IPA")
        }

        let res = try runProcess(
            "/usr/bin/xcrun",
            arguments: ["devicectl", "device", "install", "app", "--device", trimmedID, ipaURL.path]
        )
        guard res.exitCode == 0 else {
            throw WorkbenchError.compilerInvocationFailed(
                tool: "xcrun devicectl device install app",
                exitCode: res.exitCode,
                stderr: res.stderr.isEmpty ? res.stdout : res.stderr
            )
        }
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    private static func extractXMLPlistSlice(from rawData: Data) -> Data? {
        let startMarker = Data("<?xml".utf8)
        let altStartMarker = Data("<plist".utf8)
        let endMarker = Data("</plist>".utf8)

        let startRange = rawData.range(of: startMarker) ?? rawData.range(of: altStartMarker)
        guard let start = startRange?.lowerBound,
              let endRange = rawData.range(of: endMarker, options: [], in: start..<rawData.endIndex) else {
            return nil
        }
        return rawData[start..<endRange.upperBound]
    }

    private static func runProcess(_ executable: String, arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        DeveloperToolchain.apply(to: proc)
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
