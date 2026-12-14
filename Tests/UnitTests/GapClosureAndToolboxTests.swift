import BinaryIPAPipeline
import CoreGraphics
import Foundation
import ImageIO
import LanguageEngines
import ProfileStore
import ProjectAndAssetSync
import StructureAndRuntime
import UniformTypeIdentifiers
import WorkbenchModels
import XCTest

final class GapClosureAndToolboxTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("GapClosureTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. Localization .strings Key Obfuscation

    func testLocalizationStringsSynchronizerAcrossLocalesAndSources() throws {
        let enDir = tempRoot.appendingPathComponent("en.lproj", isDirectory: true)
        let zhDir = tempRoot.appendingPathComponent("zh-Hans.lproj", isDirectory: true)
        try FileManager.default.createDirectory(at: enDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: zhDir, withIntermediateDirectories: true)

        try "\"home_welcome_title\" = \"Welcome\";\n\"checkout_submit\" = \"Submit\";\n"
            .write(to: enDir.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        try "\"home_welcome_title\" = \"欢迎\";\n\"checkout_submit\" = \"提交\";\n"
            .write(to: zhDir.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        // InfoPlist.strings must remain untouched
        try "\"NSCameraUsageDescription\" = \"Camera access\";\n"
            .write(to: enDir.appendingPathComponent("InfoPlist.strings"), atomically: true, encoding: .utf8)

        let swiftFile = tempRoot.appendingPathComponent("WelcomeView.swift")
        try """
        import Foundation
        let a = NSLocalizedString("home_welcome_title", comment: "")
        let b = String(localized: "checkout_submit")
        """.write(to: swiftFile, atomically: true, encoding: .utf8)

        let objcFile = tempRoot.appendingPathComponent("LegacyBanner.m")
        try """
        #import <Foundation/Foundation.h>
        NSString *t = NSLocalizedString(@"home_welcome_title", nil);
        """.write(to: objcFile, atomically: true, encoding: .utf8)

        let result = try LocalizationStringsSynchronizer.obfuscateLocalizableStrings(
            in: tempRoot,
            seed: "l10n-seed-1"
        )

        XCTAssertEqual(result.keyMappings.count, 2)
        let mappedWelcome = try XCTUnwrap(result.keyMappings["home_welcome_title"])
        let mappedSubmit = try XCTUnwrap(result.keyMappings["checkout_submit"])
        XCTAssertNotEqual(mappedWelcome, "home_welcome_title")
        XCTAssertNotEqual(mappedSubmit, "checkout_submit")

        let enText = try String(contentsOf: enDir.appendingPathComponent("Localizable.strings"), encoding: .utf8)
        let zhText = try String(contentsOf: zhDir.appendingPathComponent("Localizable.strings"), encoding: .utf8)
        XCTAssertTrue(enText.contains("\"\(mappedWelcome)\" = \"Welcome\";"))
        XCTAssertTrue(zhText.contains("\"\(mappedWelcome)\" = \"欢迎\";"))
        XCTAssertTrue(zhText.contains("\"\(mappedSubmit)\" = \"提交\";"))

        let infoPlistStrings = try String(contentsOf: enDir.appendingPathComponent("InfoPlist.strings"), encoding: .utf8)
        XCTAssertTrue(infoPlistStrings.contains("\"NSCameraUsageDescription\""))

        let swiftUpdated = try String(contentsOf: swiftFile, encoding: .utf8)
        let objcUpdated = try String(contentsOf: objcFile, encoding: .utf8)
        XCTAssertTrue(swiftUpdated.contains("NSLocalizedString(\"\(mappedWelcome)\""))
        XCTAssertTrue(swiftUpdated.contains("String(localized: \"\(mappedSubmit)\""))
        XCTAssertTrue(objcUpdated.contains("NSLocalizedString(@\"\(mappedWelcome)\""))
    }

    // MARK: - 2. Offline Web Resource AES-256-GCM Encryption & Round-Trip

    func testOfflineResourceEncryptorRoundTripAndWebAssets() throws {
        let plain = Data("{\"api\":\"https://harbor.example.com\",\"token\":42}".utf8)
        let encrypted = try OfflineResourceEncryptor.encryptData(plain, passphraseOrSeed: "seed-aes-1")
        XCTAssertTrue(OfflineResourceEncryptor.isEncryptedPacket(encrypted))
        XCTAssertNotEqual(encrypted, plain)
        let decrypted = try OfflineResourceEncryptor.decryptData(encrypted, passphraseOrSeed: "seed-aes-1")
        XCTAssertEqual(decrypted, plain)

        let wwwDir = tempRoot.appendingPathComponent("www", isDirectory: true)
        try FileManager.default.createDirectory(at: wwwDir, withIntermediateDirectories: true)
        let configURL = wwwDir.appendingPathComponent("app.json")
        try plain.write(to: configURL)

        let res = try OfflineResourceEncryptor.encryptWebAssets(
            in: tempRoot,
            seed: "seed-web-42",
            generateNativeStub: true
        )
        XCTAssertEqual(res.encryptedFiles, ["www/app.json"])
        XCTAssertEqual(res.manifestRelativePath, "ow_encrypted_manifest.json")
        XCTAssertEqual(res.generatedHelperRelativePath, "ObfuscatedRuntime/OWOfflineAssetDecryptor.swift")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("ObfuscatedRuntime/OWOfflineAssetDecryptor.swift").path))

        let onDisk = try Data(contentsOf: configURL)
        XCTAssertTrue(OfflineResourceEncryptor.isEncryptedPacket(onDisk))
        let restored = try OfflineResourceEncryptor.decryptData(onDisk, passphraseOrSeed: "seed-web-42")
        XCTAssertEqual(restored, plain)
    }

    // MARK: - 3. UIColorPerturber & Independent Method Order Shuffling

    func testUIColorPerturberAndShuffleMethodsOnly() throws {
        let swiftFile = tempRoot.appendingPathComponent("PaletteCard.swift")
        try """
        import Foundation
        final class PaletteCard {
            let tint = UIColor(red: 0.2500, green: 0.5000, blue: 0.7500, alpha: 1.0)
            func alphaStep() -> Int {
                return 1
            }
            func betaStep() -> Int {
                return 2
            }
        }
        """.write(to: swiftFile, atomically: true, encoding: .utf8)

        let colorRes = try UIColorPerturber().perturbColors(in: tempRoot, seed: "color-seed-7")
        XCTAssertEqual(colorRes.perturbedColorCount, 1)
        let afterColor = try String(contentsOf: swiftFile, encoding: .utf8)
        XCTAssertFalse(afterColor.contains("red: 0.2500, green: 0.5000, blue: 0.7500"))

        let cfgRes = try ControlFlowTransformer().transform(in: tempRoot, seed: "shuffle-seed-7", shuffleMethodsOnly: true)
        XCTAssertEqual(cfgRes.shuffledTypesCount, 1)
        XCTAssertEqual(cfgRes.flattenedFunctionsCount, 0)
        XCTAssertEqual(cfgRes.opaquePredicatesInjected, 0)
        let afterShuffle = try String(contentsOf: swiftFile, encoding: .utf8)
        let betaIdx = try XCTUnwrap(afterShuffle.range(of: "func betaStep")?.lowerBound)
        let alphaIdx = try XCTUnwrap(afterShuffle.range(of: "func alphaStep")?.lowerBound)
        XCTAssertLessThan(betaIdx, alphaIdx)
    }

    // MARK: - 4. Source File Renaming, Cross-Whitelisted Reference Sync & Bundle Metadata Renovation

    func testSourceFileRenamingCrossWhitelistSyncAndBundleMetadata() async throws {
        let projectDir = tempRoot.appendingPathComponent("MiniApp", isDirectory: true)
        let excludedDir = projectDir.appendingPathComponent("ExcludedVendor", isDirectory: true)
        try FileManager.default.createDirectory(at: excludedDir, withIntermediateDirectories: true)

        try """
        #import <Foundation/Foundation.h>
        @interface OrchardLedger : NSObject
        - (NSInteger)tallyHarvest;
        @end
        """.write(to: projectDir.appendingPathComponent("OrchardLedger.h"), atomically: true, encoding: .utf8)

        try """
        #import "OrchardLedger.h"
        @implementation OrchardLedger
        - (NSInteger)tallyHarvest { return 42; }
        @end
        """.write(to: projectDir.appendingPathComponent("OrchardLedger.m"), atomically: true, encoding: .utf8)

        // Whitelisted file references OrchardLedger and imports OrchardLedger.h
        try """
        #import "OrchardLedger.h"
        @interface VendorBridge : NSObject
        - (NSInteger)readCount;
        @end
        @implementation VendorBridge
        - (NSInteger)readCount {
            OrchardLedger *ledger = [[OrchardLedger alloc] init];
            return [ledger tallyHarvest];
        }
        @end
        """.write(to: excludedDir.appendingPathComponent("VendorBridge.m"), atomically: true, encoding: .utf8)

        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": "com.old.orchard",
            "CFBundleDisplayName": "OldOrchard",
            "CFBundleShortVersionString": "1.0.0",
            "CFBundleVersion": "1"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: projectDir.appendingPathComponent("Info.plist"))

        let dbPath = tempRoot.appendingPathComponent("test.sqlite3").path
        let db = try ProfileDatabase(path: dbPath)
        let project = ProjectWorkspace(id: "p1", name: "MiniApp", rootPath: projectDir.path, projectKind: .iosNative)
        try db.upsertProject(project)
        let opts = ObfuscationOptions(
            renameFilesAndDirectories: true,
            regenerateProjectUUIDs: false,
            encryptStrings: false,
            antiDCEInjection: false,
            mutateImages: false,
            syncReferencesInWhitelistedFiles: true,
            newBundleIdentifier: "com.new.meadow",
            newDisplayName: "NewMeadow",
            newMarketingVersion: "2.1.0",
            newBuildVersion: "9"
        )
        let profile = ObfuscationProfile(id: "prof1", projectId: "p1", name: "Test", randomSeed: "rename-seed", options: opts)
        try db.upsertProfile(profile)
        _ = try db.insertWhitelistRule(WhitelistRule(profileId: "prof1", scope: .dir, pattern: "ExcludedVendor", isWildcard: false))

        let outDir = tempRoot.appendingPathComponent("MiniApp-Obf", isDirectory: true)
        let coordinator = SourceObfuscationCoordinator(database: db)
        let summary = try await coordinator.obfuscateSource(SourceObfuscationRequest(
            sourceProjectPath: projectDir,
            outputDirectory: outDir,
            profileId: "prof1",
            workspaceMode: .clone
        ))

        let ledgerMapping = try XCTUnwrap(summary.appliedMappings.first(where: { $0.originalName == "OrchardLedger" }))
        let newClass = ledgerMapping.obfuscatedName
        XCTAssertNotEqual(newClass, "OrchardLedger")

        // Source files renamed on disk
        XCTAssertFalse(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("OrchardLedger.h").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("\(newClass).h").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("\(newClass).m").path))

        // Whitelisted file preserved its own VendorBridge class name, while updating #import and OrchardLedger reference
        let vendorCode = try String(contentsOf: outDir.appendingPathComponent("ExcludedVendor/VendorBridge.m"), encoding: .utf8)
        XCTAssertTrue(vendorCode.contains("@interface VendorBridge"))
        XCTAssertTrue(vendorCode.contains("#import \"\(newClass).h\""))
        XCTAssertTrue(vendorCode.contains(newClass))

        // Info.plist metadata renovated
        let updatedPlistData = try Data(contentsOf: outDir.appendingPathComponent("Info.plist"))
        let updatedPlist = try XCTUnwrap(PropertyListSerialization.propertyList(from: updatedPlistData, format: nil) as? [String: Any])
        XCTAssertEqual(updatedPlist["CFBundleIdentifier"] as? String, "com.new.meadow")
        XCTAssertEqual(updatedPlist["CFBundleDisplayName"] as? String, "NewMeadow")
        XCTAssertEqual(updatedPlist["CFBundleShortVersionString"] as? String, "2.1.0")
        XCTAssertEqual(updatedPlist["CFBundleVersion"] as? String, "9")
    }

    // MARK: - 5. Provisioning Profile Inspection & Keychain Identity Parser

    func testProvisioningProfileInspectionAndIdentityParser() throws {
        let sampleSecurityOutput = """
          1) 0123456789ABCDEF0123456789ABCDEF01234567 "Apple Development: Dev Name (TEAM9876AB)"
          2) FEDCBA9876543210FEDCBA9876543210FEDCBA98 "Apple Distribution: Company LLC (TEAM9876AB)"
             2 valid identities found
        """
        let identities = IPASigningAndDeviceService.parseCodesignIdentities(from: sampleSecurityOutput)
        XCTAssertEqual(identities.count, 2)
        XCTAssertEqual(identities[0].teamID, "TEAM9876AB")
        XCTAssertEqual(identities[1].commonName, "Apple Distribution: Company LLC (TEAM9876AB)")

        // Synthetic CMS-wrapped .mobileprovision fixture
        let profileDict: [String: Any] = [
            "UUID": "11111111-2222-3333-4444-555555555555",
            "Name": "Wildcard Dev Profile",
            "TeamName": "Acme Corp",
            "TeamIdentifier": ["TEAM9876AB"],
            "AppIDName": "Wildcard",
            "Entitlements": [
                "application-identifier": "TEAM9876AB.*",
                "keychain-access-groups": ["TEAM9876AB.*"],
                "get-task-allow": true
            ]
        ]
        let xmlData = try PropertyListSerialization.data(fromPropertyList: profileDict, format: .xml, options: 0)
        var cmsWrapped = Data([0x30, 0x82, 0x01, 0x00])
        cmsWrapped.append(xmlData)
        cmsWrapped.append(Data([0x00, 0x01, 0x02]))
        let mpURL = tempRoot.appendingPathComponent("test.mobileprovision")
        try cmsWrapped.write(to: mpURL)

        let info = try IPASigningAndDeviceService.inspectProvisioningProfile(at: mpURL)
        XCTAssertEqual(info.id, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(info.name, "Wildcard Dev Profile")
        XCTAssertEqual(info.teamIdentifier, "TEAM9876AB")
        XCTAssertTrue(info.isWildcard)

        let effEntData = try IPASigningAndDeviceService.buildEffectiveEntitlementsData(
            from: info,
            effectiveBundleIdentifier: "com.acme.harbor"
        )
        let effEnt = try XCTUnwrap(PropertyListSerialization.propertyList(from: effEntData, format: nil) as? [String: Any])
        XCTAssertEqual(effEnt["application-identifier"] as? String, "TEAM9876AB.com.acme.harbor")
    }

    // MARK: - 6. Developer Toolbox (All 5 Tools)

    func testDeveloperToolboxAllFiveTools() throws {
        // Tool 1: Prefix Replacer
        let projDir = tempRoot.appendingPathComponent("ToolboxProj", isDirectory: true)
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        try "final class WHCOrderManager { let x = WHCOrderItem() }\n"
            .write(to: projDir.appendingPathComponent("WHCOrderManager.swift"), atomically: true, encoding: .utf8)

        let dryRes = try DeveloperToolboxService.replacePrefix(in: projDir, oldPrefix: "WHC", newPrefix: "MDW", renameFiles: true, dryRun: true)
        XCTAssertEqual(dryRes.totalReplacements, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projDir.appendingPathComponent("WHCOrderManager.swift").path))

        let applyRes = try DeveloperToolboxService.replacePrefix(in: projDir, oldPrefix: "WHC", newPrefix: "MDW", renameFiles: true, dryRun: false)
        XCTAssertEqual(applyRes.renamedFilesCount, 1)
        let renamedContent = try String(contentsOf: projDir.appendingPathComponent("MDWOrderManager.swift"), encoding: .utf8)
        XCTAssertTrue(renamedContent.contains("MDWOrderManager"))
        XCTAssertTrue(renamedContent.contains("MDWOrderItem"))

        // Tool 2: Unused Resource & Duplicate File Scanner
        let pngData = try createTestPNGData(width: 8, height: 8)
        try pngData.write(to: projDir.appendingPathComponent("unused_banner.png"))
        try pngData.write(to: projDir.appendingPathComponent("unused_banner_copy.png"))
        let cleanup = try DeveloperToolboxService.scanUnusedAndDuplicates(in: projDir)
        XCTAssertEqual(cleanup.unusedResources.count, 2)
        XCTAssertFalse(cleanup.duplicateGroups.isEmpty)
        let removed = try DeveloperToolboxService.removeItems(["unused_banner_copy.png"], in: projDir)
        XCTAssertEqual(removed, 1)

        // Tool 3: Manual String Cipher & Standalone Junk Files
        let snippets = DeveloperToolboxService.generateEncryptedStringSnippets(plaintext: "Secret-API-Key-2026", seed: "s1")
        XCTAssertEqual(snippets.verifiedRoundTrip, "Secret-API-Key-2026")
        XCTAssertTrue(snippets.swiftSnippet.contains("UInt8"))
        XCTAssertTrue(snippets.objcSnippet.contains("NSString"))
        XCTAssertTrue(snippets.dartSnippet.contains("utf8.decode"))
        XCTAssertTrue(snippets.jsSnippet.contains("fromCharCode"))

        let junkDir = tempRoot.appendingPathComponent("JunkOut", isDirectory: true)
        let junkFiles = try DeveloperToolboxService.generateStandaloneJunkFiles(in: junkDir, language: .objc, fileCount: 2, classPrefix: "MDW", seed: "j1")
        XCTAssertEqual(junkFiles.count, 4) // 2 pairs of .h + .m

        // Tool 4: DFA Sensitive Word Scanner & Sanitizer
        try "let endpoint = \"http://staging.example.com/casino\"\n"
            .write(to: projDir.appendingPathComponent("Config.swift"), atomically: true, encoding: .utf8)
        let dfaRes = try DeveloperToolboxService.scanSensitiveWords(in: projDir, keywords: ["casino", "staging."], replaceWith: "safe")
        XCTAssertEqual(dfaRes.hits.count, 2)
        XCTAssertEqual(dfaRes.replacedCount, 2)
        let sanitized = try String(contentsOf: projDir.appendingPathComponent("Config.swift"), encoding: .utf8)
        XCTAssertFalse(sanitized.contains("casino"))

        // Tool 5: Batch Image Processing & File AES-GCM Crypto
        let imgOutDir = tempRoot.appendingPathComponent("ImgOut", isDirectory: true)
        let imgRes = try DeveloperToolboxService.processImages(
            in: projDir.appendingPathComponent("unused_banner.png"),
            outputDir: imgOutDir,
            scaleFactor: 2.0,
            tintRed: 0.2,
            tintGreen: 0.5,
            tintBlue: 0.9,
            tintStrength: 0.25,
            outputFormat: "png"
        )
        XCTAssertEqual(imgRes.processedFiles.count, 1)
        let outImgURL = URL(fileURLWithPath: imgRes.processedFiles[0])
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(outImgURL as CFURL, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(cg.width, 16)
        XCTAssertEqual(cg.height, 16)

        let encFile = tempRoot.appendingPathComponent("config.owgcm")
        let decFile = tempRoot.appendingPathComponent("config.dec.swift")
        try DeveloperToolboxService.encryptOrDecryptFile(
            inputURL: projDir.appendingPathComponent("Config.swift"),
            outputURL: encFile,
            passphrase: "my-secret-pass",
            decrypt: false
        )
        try DeveloperToolboxService.encryptOrDecryptFile(
            inputURL: encFile,
            outputURL: decFile,
            passphrase: "my-secret-pass",
            decrypt: true
        )
        XCTAssertEqual(try Data(contentsOf: decFile), try Data(contentsOf: projDir.appendingPathComponent("Config.swift")))
    }

    // MARK: - 7. Binary IPA Bundle Metadata Override, HTML/CSS Minification, Pandora WWW Sync & Mobileprovision

    func testBinaryIPABundleOverrideWebMinifyPandoraRenameAndProvisioningProfile() throws {
        // Build a minimal valid IPA with a real arm64 Mach-O binary, Info.plist, and Pandora/apps/H5APP/www assets
        let stageDir = tempRoot.appendingPathComponent("IPAStage", isDirectory: true)
        let appDir = stageDir.appendingPathComponent("Payload/DemoApp.app", isDirectory: true)
        let wwwDir = appDir.appendingPathComponent("Pandora/apps/H5APP/www", isDirectory: true)
        try FileManager.default.createDirectory(at: wwwDir, withIntermediateDirectories: true)

        // Copy /usr/bin/true as a valid Mach-O executable
        let exeURL = appDir.appendingPathComponent("DemoApp")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: exeURL)

        let infoPlist: [String: Any] = [
            "CFBundleExecutable": "DemoApp",
            "CFBundleIdentifier": "com.old.demo",
            "CFBundleName": "DemoApp",
            "CFBundleDisplayName": "DemoApp",
            "CFBundleShortVersionString": "1.0.0",
            "CFBundleVersion": "1"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: appDir.appendingPathComponent("Info.plist"))

        try "<html><!-- comment -->\n  <head><link href=\"style.css\"></head>\n  <body><img src=\"hero.png\"></body>\n</html>"
            .write(to: wwwDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "/* css comment */\nbody { color: #111;   margin: 0; }\n"
            .write(to: wwwDir.appendingPathComponent("style.css"), atomically: true, encoding: .utf8)
        try createTestPNGData(width: 4, height: 4).write(to: wwwDir.appendingPathComponent("hero.png"))

        let inputIPA = tempRoot.appendingPathComponent("DemoInput.ipa")
        try IPAPackageHelper.repackIPA(fromExtractRoot: stageDir, to: inputIPA)

        // Create synthetic .mobileprovision
        let profileDict: [String: Any] = [
            "UUID": "AAAA1111-2222-3333-4444-555566667777",
            "Name": "Demo Wildcard Profile",
            "TeamName": "Demo Team",
            "TeamIdentifier": ["TEAM123456"],
            "Entitlements": [
                "application-identifier": "TEAM123456.*",
                "get-task-allow": true
            ]
        ]
        let mpURL = tempRoot.appendingPathComponent("demo.mobileprovision")
        try PropertyListSerialization.data(fromPropertyList: profileDict, format: .xml, options: 0).write(to: mpURL)

        let outputIPA = tempRoot.appendingPathComponent("DemoOutput.ipa")
        let coordinator = BinaryIPAPipelineCoordinator()
        let result = try coordinator.run(
            inputIPA: inputIPA,
            outputIPA: outputIPA,
            options: BinaryIPAPipelineOptions(
                codesignIdentity: "-",
                seed: "ipa-gap-seed",
                autoGenerateEqualLengthMappings: false,
                patchMachO: false,
                syncNIBs: false,
                syncPlists: false,
                syncJSONAndText: false,
                obfuscateJS: false,
                mutateImages: false,
                bundleIdOverride: "com.new.resigned",
                displayNameOverride: "ResignedDemo",
                shortVersionOverride: "3.2.1",
                buildVersionOverride: "88",
                provisioningProfilePath: mpURL.path,
                compressHTMLCSSJS: true,
                renameResourcesAndPandoraWWW: true
            )
        )

        XCTAssertEqual(result.bundleIdentifier, "com.new.resigned")
        XCTAssertEqual(result.appName, "ResignedDemo")
        XCTAssertEqual(result.embeddedProvisioningProfileName, "Demo Wildcard Profile")
        XCTAssertFalse(result.minifiedWebFiles.isEmpty)
        XCTAssertFalse(result.renamedResourceFiles.isEmpty)
        XCTAssertTrue(result.codesignApplied)

        // Unpack output IPA and verify Info.plist, embedded.mobileprovision, minified HTML & renamed Pandora assets
        let verifyDir = tempRoot.appendingPathComponent("VerifyIPA", isDirectory: true)
        let unpacked = try IPAPackageHelper.unpackIPA(at: outputIPA, to: verifyDir)
        XCTAssertEqual(unpacked.bundleIdentifier, "com.new.resigned")
        XCTAssertTrue(FileManager.default.fileExists(atPath: unpacked.appBundleURL.appendingPathComponent("embedded.mobileprovision").path))
        let outHTML = try String(contentsOf: unpacked.appBundleURL.appendingPathComponent("Pandora/apps/H5APP/www/index.html"), encoding: .utf8)
        XCTAssertFalse(outHTML.contains("<!-- comment -->"))
        XCTAssertFalse(outHTML.contains("hero.png"))
        XCTAssertFalse(outHTML.contains("style.css"))
    }

    // MARK: - 9. Workspace Root Normalization, MediaMutator, Project Rename, 12-Pass IR & String Decryption

    func testWorkspaceRootNormalizationUnwrapsXcodeprojAndXcworkspace() {
        let proj = URL(fileURLWithPath: "/tmp/DemoApp/DemoApp.xcodeproj")
        let ws = URL(fileURLWithPath: "/tmp/DemoApp/DemoApp.xcworkspace")
        let pbx = URL(fileURLWithPath: "/tmp/DemoApp/DemoApp.xcodeproj/project.pbxproj")
        let dir = URL(fileURLWithPath: "/tmp/DemoApp")

        XCTAssertEqual(ResourceLocator.resolveWorkspaceRoot(for: proj).path, "/tmp/DemoApp")
        XCTAssertEqual(ResourceLocator.resolveWorkspaceRoot(for: ws).path, "/tmp/DemoApp")
        XCTAssertEqual(ResourceLocator.resolveWorkspaceRoot(for: pbx).path, "/tmp/DemoApp")
        XCTAssertEqual(ResourceLocator.resolveWorkspaceRoot(for: dir).path, "/tmp/DemoApp")
    }

    func testMediaMutatorMutatesWAVCAFMP4MP3DeterministicallyAndPreservesHeaders() throws {
        // Minimal valid WAV header (RIFF + size + WAVE + fmt  + data)
        var wav = Data("RIFF".utf8)
        wav.append(contentsOf: [36, 0, 0, 0])
        wav.append(contentsOf: Data("WAVE".utf8))
        wav.append(contentsOf: Data("fmt ".utf8))
        wav.append(contentsOf: [16, 0, 0, 0, 1, 0, 1, 0, 0x44, 0xAC, 0, 0, 0x88, 0x58, 0x01, 0, 2, 0, 16, 0])
        wav.append(contentsOf: Data("data".utf8))
        wav.append(contentsOf: [0, 0, 0, 0])

        let wavURL = tempRoot.appendingPathComponent("tone.wav")
        try wav.write(to: wavURL)
        XCTAssertTrue(try MediaMutator.mutateFile(at: wavURL, seed: "media-seed-1"))
        let mutatedWAV = try Data(contentsOf: wavURL)
        XCTAssertNotEqual(mutatedWAV, wav)
        XCTAssertEqual(Array(mutatedWAV.prefix(4)), Array("RIFF".utf8))
        XCTAssertEqual(Array(mutatedWAV[8..<12]), Array("WAVE".utf8))
        XCTAssertTrue(mutatedWAV.range(of: Data("JUNK".utf8)) != nil)

        // Minimal valid CAF header
        var caf = Data("caff".utf8)
        caf.append(contentsOf: [0, 1, 0, 0])
        let cafURL = tempRoot.appendingPathComponent("ambience.caf")
        try caf.write(to: cafURL)
        XCTAssertTrue(try MediaMutator.mutateFile(at: cafURL, seed: "media-seed-1"))
        let mutatedCAF = try Data(contentsOf: cafURL)
        XCTAssertNotEqual(mutatedCAF, caf)
        XCTAssertEqual(Array(mutatedCAF.prefix(4)), Array("caff".utf8))
        XCTAssertTrue(mutatedCAF.range(of: Data("free".utf8)) != nil)

        // Minimal valid MP4 ftyp atom
        var mp4 = Data([0, 0, 0, 12])
        mp4.append(contentsOf: Data("ftyp".utf8))
        mp4.append(contentsOf: Data("isom".utf8))
        let mp4URL = tempRoot.appendingPathComponent("clip.mp4")
        try mp4.write(to: mp4URL)
        XCTAssertTrue(try MediaMutator.mutateFile(at: mp4URL, seed: "media-seed-1"))
        let mutatedMP4 = try Data(contentsOf: mp4URL)
        XCTAssertNotEqual(mutatedMP4, mp4)
        XCTAssertTrue(mutatedMP4.range(of: Data("free".utf8)) != nil)

        // Minimal MP3 frame
        let mp3 = Data([0xFF, 0xFB, 0x90, 0x64, 0x00, 0x00, 0x00, 0x00])
        let mp3URL = tempRoot.appendingPathComponent("track.mp3")
        try mp3.write(to: mp3URL)
        XCTAssertTrue(try MediaMutator.mutateFile(at: mp3URL, seed: "media-seed-1"))
        let mutatedMP3 = try Data(contentsOf: mp3URL)
        XCTAssertNotEqual(mutatedMP3, mp3)
        XCTAssertEqual(Array(mutatedMP3.prefix(3)), Array("ID3".utf8))
    }

    func testManualStringCipherExtendedLanguagesAndRoundTripDecryption() throws {
        let snippets = DeveloperToolboxService.generateEncryptedStringSnippets(
            plaintext: "FogHarbor://v1/beacon",
            seed: "cipher-v2"
        )
        XCTAssertEqual(snippets.verifiedRoundTrip, "FogHarbor://v1/beacon")
        XCTAssertTrue(snippets.cCppSnippet.contains("std::string"))
        XCTAssertTrue(snippets.csharpSnippet.contains("System.Text.Encoding.UTF8"))
        XCTAssertTrue(snippets.luaSnippet.contains("table.concat"))

        // Extract the `= [0x.., ...]` byte array from swiftSnippet to verify exact decryption
        let marker = try XCTUnwrap(snippets.swiftSnippet.range(of: "= ["))
        let endIdx = try XCTUnwrap(snippets.swiftSnippet[marker.upperBound...].firstIndex(of: "]"))
        let arraySlice = String(snippets.swiftSnippet[marker.upperBound..<endIdx])
        let exactPlaintext = try DeveloperToolboxService.decryptByteArraySnippet(arraySlice, xorKey: snippets.xorKey)
        XCTAssertEqual(exactPlaintext, "FogHarbor://v1/beacon")

        // Also verify pasting full generated snippets directly across all 7 supported languages
        for fullSnippet in [
            snippets.swiftSnippet,
            snippets.objcSnippet,
            snippets.cCppSnippet,
            snippets.dartSnippet,
            snippets.jsSnippet,
            snippets.csharpSnippet,
            snippets.luaSnippet
        ] {
            let decoded = try DeveloperToolboxService.decryptByteArraySnippet(fullSnippet, xorKey: snippets.xorKey)
            XCTAssertEqual(decoded, "FogHarbor://v1/beacon")
        }
    }

    func testMediaMutatorHandlesCAFMinusOneDataChunkAndID3v22AndID3v24Footer() throws {
        // 1. CAF with trailing `data` chunk whose mChunkSize == -1 (extends to EOF)
        var caf = Data("caff".utf8)
        caf.append(contentsOf: [0x00, 0x01, 0x00, 0x00]) // version 1, flags 0
        caf.append(contentsOf: Array("data".utf8))
        var minusOneBE = Int64(-1).bigEndian
        withUnsafeBytes(of: &minusOneBE) { caf.append(contentsOf: $0) }
        let audioPayload = Data([0x00, 0x00, 0x00, 0x00, 0x11, 0x22, 0x33, 0x44]) // editCount(4) + 4 audio bytes
        caf.append(audioPayload)

        let mutatedCAF = try MediaMutator.mutateCAF(caf, seed: "caf-minus1")
        // Verify data chunk size at offset 12..20 was finalized to 8 (not left as -1)
        var patchedSizeBE: Int64 = 0
        _ = withUnsafeMutableBytes(of: &patchedSizeBE) { dst in
            mutatedCAF.copyBytes(to: dst, from: 12..<20)
        }
        XCTAssertEqual(Int64(bigEndian: patchedSizeBE), Int64(audioPayload.count))
        XCTAssertEqual(Array(mutatedCAF[28..<32]), Array("free".utf8))

        // 2. MP3 with ID3v2.2 header must emit 3-byte TXX frame, not 4-byte PRIV
        var mp3v22 = Data("ID3".utf8)
        mp3v22.append(contentsOf: [0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) // ID3v2.2, tag size 0
        mp3v22.append(contentsOf: [0xFF, 0xFB, 0x90, 0x64])
        let mutatedV22 = try MediaMutator.mutateMP3(mp3v22, seed: "mp3-v22")
        XCTAssertTrue(mutatedV22.range(of: Data("TXX".utf8)) != nil)
        XCTAssertNil(mutatedV22.range(of: Data("PRIV".utf8)))
        XCTAssertEqual(Array(mutatedV22.suffix(4)), [0xFF, 0xFB, 0x90, 0x64])

        // 3. MP3 with ID3v2.4 header + footer flag (0x10) must preserve "3DI" footer before audio frames
        var mp3v24 = Data("ID3".utf8)
        mp3v24.append(contentsOf: [0x04, 0x00, 0x10, 0x00, 0x00, 0x00, 0x00]) // ID3v2.4, footer present, size 0
        mp3v24.append(contentsOf: Array("3DI".utf8))
        mp3v24.append(contentsOf: [0x04, 0x00, 0x10, 0x00, 0x00, 0x00, 0x00]) // 10-byte footer
        mp3v24.append(contentsOf: [0xFF, 0xFB, 0x90, 0x64])
        let mutatedV24 = try MediaMutator.mutateMP3(mp3v24, seed: "mp3-v24")
        let footerRange = try XCTUnwrap(mutatedV24.range(of: Data("3DI".utf8)))
        let privRange = try XCTUnwrap(mutatedV24.range(of: Data("PRIV".utf8)))
        XCTAssertLessThan(privRange.lowerBound, footerRange.lowerBound)
        // Header synchsafe size and footer synchsafe size must match
        XCTAssertEqual(Array(mutatedV24[6..<10]), Array(mutatedV24[(footerRange.lowerBound + 6)..<(footerRange.lowerBound + 10)]))
        XCTAssertEqual(Array(mutatedV24.suffix(4)), [0xFF, 0xFB, 0x90, 0x64])
    }

    func testRenameProjectUpdatesTestHostTargetNameDependenciesAndWorkspace() throws {
        let projDir = tempRoot.appendingPathComponent("OldApp.xcodeproj", isDirectory: true)
        let wsDir = tempRoot.appendingPathComponent("OldApp.xcworkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)

        let pbx: [String: Any] = [
            "archiveVersion": "1",
            "objectVersion": "56",
            "rootObject": "PROJ00000000000000000001",
            "objects": [
                "PROJ00000000000000000001": [
                    "isa": "PBXProject",
                    "targets": ["TGT000000000000000000001", "TST000000000000000000001"]
                ],
                "PROD00000000000000000001": [
                    "isa": "PBXFileReference",
                    "path": "OldApp.app"
                ],
                "TGT000000000000000000001": [
                    "isa": "PBXNativeTarget",
                    "name": "OldApp",
                    "productName": "OldApp",
                    "productReference": "PROD00000000000000000001"
                ],
                "DEP000000000000000000001": [
                    "isa": "PBXTargetDependency",
                    "name": "OldApp"
                ],
                "PRX000000000000000000001": [
                    "isa": "PBXContainerItemProxy",
                    "remoteInfo": "OldApp"
                ],
                "CFG000000000000000000001": [
                    "isa": "XCBuildConfiguration",
                    "name": "Debug",
                    "buildSettings": [
                        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/OldApp.app/OldApp",
                        "TEST_TARGET_NAME": "OldApp"
                    ]
                ]
            ]
        ]
        let pbxData = try PropertyListSerialization.data(fromPropertyList: pbx, format: .xml, options: 0)
        try pbxData.write(to: projDir.appendingPathComponent("project.pbxproj"))

        let wsXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Workspace version="1.0">
           <FileRef location="group:OldApp.xcodeproj"></FileRef>
        </Workspace>
        """
        let wsDataURL = wsDir.appendingPathComponent("contents.xcworkspacedata")
        try wsXML.write(to: wsDataURL, atomically: true, encoding: .utf8)

        try PbxprojSynchronizer.renameProjectAndTargets(in: projDir, projectRename: "NewApp")

        let newProjDir = tempRoot.appendingPathComponent("NewApp.xcodeproj", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: newProjDir.path))
        let updatedText = try String(contentsOf: newProjDir.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        XCTAssertTrue(updatedText.contains("$(BUILT_PRODUCTS_DIR)/NewApp.app/NewApp"))
        XCTAssertFalse(updatedText.contains("OldApp.app/OldApp"))
        XCTAssertFalse(updatedText.contains("<string>OldApp</string>"))

        let updatedWS = try String(contentsOf: wsDataURL, encoding: .utf8)
        XCTAssertTrue(updatedWS.contains("group:NewApp.xcodeproj"))
        XCTAssertFalse(updatedWS.contains("OldApp.xcodeproj"))
    }

    func testSwiftFunctionSplitterSkipsGenericFreeFunctions() throws {
        let src = """
        func combineValues<T: Numeric>(_ a: T, _ b: T) -> T {
            let first: T = a
            let second: T = b
            let sum: T = first + second
            return sum
        }
        """
        var prng = SeededPRNG(seed: "generic-skip-seed")
        let res = FunctionSplitter().splitSwiftSource(src, prng: &prng)
        XCTAssertEqual(res.splitCount, 0)
        XCTAssertEqual(res.skippedCount, 1)
        XCTAssertFalse(res.code.contains("_obfSplitHelper_"))
    }

    func testDFAScanSuppressesAppleXMLDTDFalsePositives() throws {
        let plistURL = tempRoot.appendingPathComponent("Info.plist")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>CFBundleName</key><string>CleanApp</string></dict></plist>
        """.write(to: plistURL, atomically: true, encoding: .utf8)

        let res = try DeveloperToolboxService.scanSensitiveWords(
            in: tempRoot,
            keywords: DeveloperToolboxService.defaultSensitiveKeywords
        )
        XCTAssertTrue(res.hits.isEmpty, "Apple XML DTD URL must not trigger http:// sensitive word false positive")
    }

    func testLLVMPassInjectorEmits12PassIRConfigJSON() throws {
        let ir = LLVMIRPassFlags(
            controlFlowFlattening: true,
            bogusControlFlow: true,
            instructionSubstitution: true,
            stringEncryption: true,
            antiDebug: true
        )
        XCTAssertEqual(ir.enabledPassNames, ["fla", "bcf", "sub", "sobf", "adbg"])

        let cfg = LLVMPassConfig(
            dylibPath: "/opt/obf/libObfPass.dylib",
            mllvmFlags: ["-fla", "-bcf"],
            enabled: true,
            irPasses: ir
        )
        let res = try LLVMPassConfigInjector().inject(config: cfg, into: tempRoot)
        XCTAssertEqual(res.xcconfigRelativePath, "ObfuscatorPass.xcconfig")
        XCTAssertEqual(res.irConfigRelativePath, "ir_obf_config.json")
        let irURL = tempRoot.appendingPathComponent("ir_obf_config.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: irURL.path))
        let decoded = try JSONDecoder().decode(LLVMIRPassFlags.self, from: Data(contentsOf: irURL))
        XCTAssertEqual(decoded, ir)
    }

    func testSwiftFunctionSplitterSkipsMemberMethodsWithImplicitSelf() throws {
        let src = """
        struct HarborLedger {
            var count: Int = 0
            mutating func recordStep(delta: Int) {
                let before: Int = count
                count += delta
                count += 1
                let _ = before
            }
        }
        """
        var prng = SeededPRNG(seed: "member-skip-seed")
        let res = FunctionSplitter().splitSwiftSource(src, prng: &prng)
        XCTAssertEqual(res.splitCount, 0)
        XCTAssertEqual(res.skippedCount, 1)
        XCTAssertFalse(res.code.contains("_obfSplitHelper_"))
    }

    func testParseXORKeyAndDecryptRoundTripAcrossAllSevenLanguages() throws {
        // Valid hex & decimal keys including boundaries and surrounding whitespace
        XCTAssertEqual(DeveloperToolboxService.parseXORKey("0"), 0)
        XCTAssertEqual(DeveloperToolboxService.parseXORKey("255"), 255)
        XCTAssertEqual(DeveloperToolboxService.parseXORKey(" 122 \n"), 122)
        XCTAssertEqual(DeveloperToolboxService.parseXORKey("0x00"), 0)
        XCTAssertEqual(DeveloperToolboxService.parseXORKey("0xFF"), 255)
        XCTAssertEqual(DeveloperToolboxService.parseXORKey("0X7a"), 0x7A)
        XCTAssertEqual(DeveloperToolboxService.parseXORKey("  0x4F  "), 0x4F)

        // Invalid keys
        XCTAssertNil(DeveloperToolboxService.parseXORKey(""))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("   "))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("-1"))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("+10"))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("256"))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("0x"))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("0x100"))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("0xGG"))
        XCTAssertNil(DeveloperToolboxService.parseXORKey("abc"))

        // Round-trip all 7 generated language snippets using parsed hex and decimal keys
        let secret = "https://harbor.example.com/v2/auth?token=中文_123"
        let snippets = DeveloperToolboxService.generateEncryptedStringSnippets(plaintext: secret, seed: "gui-decrypt-seed")
        let hexKey = try XCTUnwrap(DeveloperToolboxService.parseXORKey(String(format: "0x%02X", snippets.xorKey)))
        let decKey = try XCTUnwrap(DeveloperToolboxService.parseXORKey("\(snippets.xorKey)"))
        XCTAssertEqual(hexKey, snippets.xorKey)
        XCTAssertEqual(decKey, snippets.xorKey)

        let allSnippets = [
            snippets.swiftSnippet,
            snippets.objcSnippet,
            snippets.cCppSnippet,
            snippets.dartSnippet,
            snippets.jsSnippet,
            snippets.csharpSnippet,
            snippets.luaSnippet
        ]
        for snippet in allSnippets {
            XCTAssertEqual(DeveloperToolboxService.extractXORKey(from: snippet), snippets.xorKey)
            XCTAssertEqual(try DeveloperToolboxService.decryptByteArraySnippet(snippet, xorKey: hexKey), secret)
            XCTAssertEqual(try DeveloperToolboxService.decryptByteArraySnippet(snippet, xorKey: decKey), secret)
        }
        XCTAssertNil(DeveloperToolboxService.extractXORKey(from: "0x12, 0x34, 0x56"))
    }

    func testDecryptByteArraySnippetEdgeCasesEmptyArraysEarlierInitializersAndOutOfRangeHex() throws {
        // 1. Empty plaintext snippets across all 7 languages must throw instead of decoding $0 / xorKey as garbage
        let emptySnippets = DeveloperToolboxService.generateEncryptedStringSnippets(plaintext: "", seed: "empty-seed")
        for snippet in [
            emptySnippets.swiftSnippet,
            emptySnippets.objcSnippet,
            emptySnippets.cCppSnippet,
            emptySnippets.dartSnippet,
            emptySnippets.jsSnippet,
            emptySnippets.csharpSnippet,
            emptySnippets.luaSnippet
        ] {
            XCTAssertThrowsError(
                try DeveloperToolboxService.decryptByteArraySnippet(snippet, xorKey: emptySnippets.xorKey),
                "Empty snippet must throw instead of returning garbage bytes"
            )
        }

        // 2. Earlier unrelated/empty array initializer must not shadow the encrypted byte array
        let key = 0x5A
        let helloBytes = Array("HarborOK".utf8).map { String(format: "0x%02X", $0 ^ UInt8(key)) }.joined(separator: ", ")
        let multiArraySnippet = """
        let header: [UInt8] = []
        let tags = ["alpha", "beta"]
        let enc: [UInt8] = [\(helloBytes)]
        let dec = enc.map { $0 ^ 0x5A }
        """
        XCTAssertEqual(DeveloperToolboxService.extractXORKey(from: multiArraySnippet), key)
        XCTAssertEqual(try DeveloperToolboxService.decryptByteArraySnippet(multiArraySnippet, xorKey: key), "HarborOK")

        // 3. Out-of-range hex tokens (> 0xFF) must NOT be silently truncated to 2 hex digits
        XCTAssertThrowsError(try DeveloperToolboxService.decryptByteArraySnippet("0x100, 0x1234", xorKey: 0))
        XCTAssertEqual(try DeveloperToolboxService.decryptByteArraySnippet("0x100, 0x41, 0x1234, 0x42", xorKey: 0), "AB")
    }

    // MARK: - Helpers

    private func createTestPNGData(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw WorkbenchError.unsupportedFormat("Failed to create CGContext")
        }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
}
