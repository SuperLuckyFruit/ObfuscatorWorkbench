import Foundation
import WorkbenchModels

public enum IPAUploadAuthMode: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case appleIDPassword = "apple_id"
    case apiKey = "api_key"

    public var id: String { rawValue }

    public func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .appleIDPassword:
            return L10n.tr("upload.auth.appleID", language)
        case .apiKey:
            return L10n.tr("upload.auth.apiKey", language)
        }
    }
}

public enum IPAUploadTransport: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case httpsDefault = "https"
    case aspera = "Aspera"
    case signiant = "Signiant"

    public var id: String { rawValue }

    public func localizedTitle(in language: AppLanguage) -> String {
        switch self {
        case .httpsDefault:
            return L10n.tr("upload.transport.https", language)
        case .aspera:
            return L10n.tr("upload.transport.aspera", language)
        case .signiant:
            return L10n.tr("upload.transport.signiant", language)
        }
    }
}

public enum IPAUploadAction: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case checkAccess = "check_access"
    case validateOnly = "validate"
    case uploadToAppStore = "upload"
}

public enum IPAUploadBackend: String, CaseIterable, Sendable {
    case direct
    case altool
}

public struct IPABuildStatus: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable {
        case awaitingUpload = "AWAITING_UPLOAD"
        case processing = "PROCESSING"
        case complete = "COMPLETE"
        case failed = "FAILED"
        // A committed file and a processed build are distinct Apple receipts.
        case received = "RECEIVED"
        case unconfirmed = "UNCONFIRMED"
    }
    public var state: State
    public var warnings: [String] = []
    public var errors: [String] = []
}

public struct IPAPackageInspection: Codable, Sendable, Equatable, Hashable {
    public var ipaPath: String
    public var fileSizeBytes: Int64
    public var appDisplayName: String
    public var bundleIdentifier: String
    public var shortVersion: String
    public var buildVersion: String
    public var minimumOSVersion: String
    public var architectures: [String]
    public var signingAuthority: String?
    public var teamIdentifier: String?
    public var teamName: String?
    public var provisioningProfileName: String?
    public var provisioningExpirationTimestamp: TimeInterval?
    public var isAppStoreDistributionProfile: Bool
    public var hasEmbeddedMobileProvision: Bool
    public var hasAppStoreInfoPlist: Bool
    public var isEncryptedBinary: Bool
    public var readinessWarnings: [String]
    public var isReadyForAppStoreUpload: Bool

    public init(
        ipaPath: String,
        fileSizeBytes: Int64,
        appDisplayName: String,
        bundleIdentifier: String,
        shortVersion: String,
        buildVersion: String,
        minimumOSVersion: String,
        architectures: [String] = [],
        signingAuthority: String? = nil,
        teamIdentifier: String? = nil,
        teamName: String? = nil,
        provisioningProfileName: String? = nil,
        provisioningExpirationTimestamp: TimeInterval? = nil,
        isAppStoreDistributionProfile: Bool = false,
        hasEmbeddedMobileProvision: Bool = false,
        hasAppStoreInfoPlist: Bool = false,
        isEncryptedBinary: Bool = false,
        readinessWarnings: [String] = [],
        isReadyForAppStoreUpload: Bool = false
    ) {
        self.ipaPath = ipaPath
        self.fileSizeBytes = fileSizeBytes
        self.appDisplayName = appDisplayName
        self.bundleIdentifier = bundleIdentifier
        self.shortVersion = shortVersion
        self.buildVersion = buildVersion
        self.minimumOSVersion = minimumOSVersion
        self.architectures = architectures
        self.signingAuthority = signingAuthority
        self.teamIdentifier = teamIdentifier
        self.teamName = teamName
        self.provisioningProfileName = provisioningProfileName
        self.provisioningExpirationTimestamp = provisioningExpirationTimestamp
        self.isAppStoreDistributionProfile = isAppStoreDistributionProfile
        self.hasEmbeddedMobileProvision = hasEmbeddedMobileProvision
        self.hasAppStoreInfoPlist = hasAppStoreInfoPlist
        self.isEncryptedBinary = isEncryptedBinary
        self.readinessWarnings = readinessWarnings
        self.isReadyForAppStoreUpload = isReadyForAppStoreUpload
    }
}

public struct IPAUploadRequest: Codable, Sendable, Equatable, Hashable {
    public var ipaPath: String
    public var action: IPAUploadAction
    public var authMode: IPAUploadAuthMode
    public var appleID: String
    public var appSpecificPassword: String
    public var useKeychainItem: Bool
    public var keychainItemName: String
    public var apiKeyID: String
    public var apiIssuerID: String
    public var p8FilePath: String
    public var providerPublicID: String
    public var transport: IPAUploadTransport
    public var throttleKbps: Int?
    public var waitForProcessing: Bool

    public init(
        ipaPath: String,
        action: IPAUploadAction = .uploadToAppStore,
        authMode: IPAUploadAuthMode = .appleIDPassword,
        appleID: String = "",
        appSpecificPassword: String = "",
        useKeychainItem: Bool = false,
        keychainItemName: String = "AC_PASSWORD",
        apiKeyID: String = "",
        apiIssuerID: String = "",
        p8FilePath: String = "",
        providerPublicID: String = "",
        transport: IPAUploadTransport = .httpsDefault,
        throttleKbps: Int? = nil,
        waitForProcessing: Bool = false
    ) {
        self.ipaPath = ipaPath
        self.action = action
        self.authMode = authMode
        self.appleID = appleID
        self.appSpecificPassword = appSpecificPassword
        self.useKeychainItem = useKeychainItem
        self.keychainItemName = keychainItemName
        self.apiKeyID = apiKeyID
        self.apiIssuerID = apiIssuerID
        self.p8FilePath = p8FilePath
        self.providerPublicID = providerPublicID
        self.transport = transport
        self.throttleKbps = throttleKbps
        self.waitForProcessing = waitForProcessing
    }
}

public struct IPAUploadResult: Codable, Sendable, Equatable, Hashable {
    public var buildStatus: IPABuildStatus?
    public var succeeded: Bool
    public var action: IPAUploadAction
    public var ipaPath: String
    public var inspection: IPAPackageInspection?
    public var deliveryUUID: String?
    public var averageSpeedDescription: String?
    public var elapsedSeconds: Double
    public var errors: [String]
    public var warnings: [String]

    public init(
        succeeded: Bool,
        action: IPAUploadAction,
        ipaPath: String,
        inspection: IPAPackageInspection? = nil,
        deliveryUUID: String? = nil,
        averageSpeedDescription: String? = nil,
        elapsedSeconds: Double = 0,
        errors: [String] = [],
        warnings: [String] = []
    ) {
        self.succeeded = succeeded
        self.action = action
        self.ipaPath = ipaPath
        self.inspection = inspection
        self.deliveryUUID = deliveryUUID
        self.averageSpeedDescription = averageSpeedDescription
        self.elapsedSeconds = elapsedSeconds
        self.errors = errors
        self.warnings = warnings
    }
}
