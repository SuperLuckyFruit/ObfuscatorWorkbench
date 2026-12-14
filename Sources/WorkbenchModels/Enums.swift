import Foundation

public enum ProjectKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case iosNative = "ios_native"
    case flutter = "flutter"
    case uniapp = "uniapp"
    case unity = "unity"
    case cocos = "cocos"
    case reactNative = "rn"
    case ipaOnly = "ipa_only"
}

public enum ObfuscationChannel: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case source = "source"
    case ipa = "ipa"
}

public enum WorkspaceMode: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case clone = "clone"
    case inplaceWithSnapshot = "inplace_with_snapshot"
}

public enum ComplianceTier: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case appstoreCompliant = "appstore_compliant"
    case enterpriseHardened = "enterprise_hardened"
}

public enum RuntimeProtectionMode: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case polymorphicInline = "polymorphic_inline"
    case standaloneSDK = "standalone_sdk"
}

public enum SymbolLanguage: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case objc = "objc"
    case swift = "swift"
    case cCpp = "c_cpp"
    case dart = "dart"
    case jsTs = "js_ts"
    case csharp = "csharp"
    case lua = "lua"
}

public enum SymbolKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case `class` = "class"
    case method = "method"
    case property = "property"
    case `protocol` = "protocol"
    case `enum` = "enum"
    case localVar = "local_var"
    case macro = "macro"
}

public enum SymbolRiskFlag: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case objcBridged = "objc_bridged"
    case kvcOrReflection = "kvc_or_reflection"
    case codableProperty = "codable_property"
    case plusLoadMethod = "plus_load_method"
    case ibOutletOrAction = "ib_outlet_or_action"
    case systemAPI = "system_api"
    case crossPlatformBridge = "cross_platform_bridge"
    case staticSDKPublicSymbol = "static_sdk_public_symbol"
}

public enum ResourceKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case sourceFile = "source_file"
    case image = "image"
    case xcasset = "xcasset"
    case xib = "xib"
    case storyboard = "storyboard"
    case sks = "sks"
    case js = "js"
    case dir = "dir"
    case plist = "plist"
    case strings = "strings"
}

public enum WhitelistScope: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case `class` = "class"
    case method = "method"
    case property = "property"
    case file = "file"
    case dir = "dir"
    case string = "string"
    case resource = "resource"
}

public enum ImageMutationMode: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case containerMetadata
    case lsbWatermark
    case pixelPerturbation
}

public enum NamingStrategy: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case naturalVocabulary
    case equalLengthRandom
    case prefixSuffix
    case customPack
}

public enum SigningMode: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case automatic
    case adHoc = "adhoc"
    case unsigned
}

public enum SignatureStatus: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case unsigned
    case adHocSigned = "adhoc_signed"
    case certSigned = "cert_signed"
    case invalid
}

public enum GateStatus: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case passed
    case failed
    case notApplicable = "not_applicable"
}

public enum GateKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case assetCatalog = "asset_catalog"
    case interfaceBuilder = "interface_builder"
    case projectAndPlist = "project_and_plist"
    case packageAndSignature = "package_and_signature"
}

public enum PrivacySeverity: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case info
    case warning
    case critical
}

public enum PrivacyCategory: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case residualPrefix
    case sensitiveKeyword
    case hardcodedSecret
    case privateAPI
    case missingUsageDescription
    case missingPrivacyManifest
    case thirdPartySDK
}
