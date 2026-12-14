import Foundation
import WorkbenchModels

extension ProfilePreset {
    var template: ObfuscationProfile {
        applying(to: ObfuscationProfile(id: "", projectId: "", name: "", randomSeed: "", createdAt: 0))
    }

    func matches(_ profile: ObfuscationProfile) -> Bool {
        let expected = template
        return expected.channel == profile.channel && expected.workspaceMode == profile.workspaceMode
            && expected.complianceTier == profile.complianceTier && expected.runtimeMode == profile.runtimeMode
            && expected.options == profile.options && profile.llvmPassConfig == nil && profile.reuseFixedMapping
    }

    func applying(to original: ObfuscationProfile) -> ObfuscationProfile {
        var profile = original
        var opts = profile.options
        switch self {
        case .appStore43:
            profile.channel = .source
            profile.workspaceMode = .clone
            profile.complianceTier = .appstoreCompliant
            profile.runtimeMode = .polymorphicInline
            opts.namingStrategy = .naturalVocabulary
            opts.renameClasses = true
            opts.renameMethods = true
            opts.renameProperties = true
            opts.renameLocalVariables = false
            opts.renameFilesAndDirectories = true
            opts.regenerateProjectUUIDs = true
            opts.encryptStrings = true
            opts.functionSplitting = false
            opts.controlFlowObfuscation = false
            opts.antiDCEInjection = true
            opts.antiDCEClassCount = 2
            opts.stripComments = true
            opts.stripDWARF = false
            opts.obfuscateJS = true
            opts.compressHTMLCSSJS = true
            opts.syncCodableCodingKeys = true
            opts.mutateImages = true
            opts.imageMutationMode = .containerMetadata
        case .safeMinimal:
            profile.channel = .source
            profile.workspaceMode = .clone
            profile.complianceTier = .appstoreCompliant
            profile.runtimeMode = .polymorphicInline
            opts.namingStrategy = .naturalVocabulary
            opts.renameClasses = true
            opts.renameMethods = true
            opts.renameProperties = true
            opts.renameLocalVariables = false
            opts.renameFilesAndDirectories = false
            opts.regenerateProjectUUIDs = false
            opts.encryptStrings = false
            opts.functionSplitting = false
            opts.controlFlowObfuscation = false
            opts.antiDCEInjection = false
            opts.stripComments = true
            opts.stripDWARF = false
            opts.obfuscateJS = false
            opts.compressHTMLCSSJS = false
            opts.syncCodableCodingKeys = true
            opts.mutateImages = true
            opts.imageMutationMode = .containerMetadata
        case .enterpriseHardened:
            profile.channel = .source
            profile.workspaceMode = .clone
            profile.complianceTier = .enterpriseHardened
            profile.runtimeMode = .polymorphicInline
            opts.namingStrategy = .naturalVocabulary
            opts.renameClasses = true
            opts.renameMethods = true
            opts.renameProperties = true
            opts.renameLocalVariables = true
            opts.renameFilesAndDirectories = true
            opts.regenerateProjectUUIDs = true
            opts.encryptStrings = true
            opts.functionSplitting = true
            opts.controlFlowObfuscation = true
            opts.antiDCEInjection = true
            opts.antiDCEClassCount = 6
            opts.stripComments = true
            opts.stripDWARF = true
            opts.obfuscateJS = true
            opts.compressHTMLCSSJS = true
            opts.syncCodableCodingKeys = true
            opts.mutateImages = true
            opts.imageMutationMode = .lsbWatermark
        case .ipaQuick:
            profile.channel = .ipa
            profile.complianceTier = .appstoreCompliant
            opts.namingStrategy = .equalLengthRandom
            opts.mutateImages = true
            opts.imageMutationMode = .containerMetadata
            opts.obfuscateJS = true
            profile.workspaceMode = .clone
            profile.runtimeMode = .standaloneSDK
        }
        profile.options = opts
        return profile
    }
}
