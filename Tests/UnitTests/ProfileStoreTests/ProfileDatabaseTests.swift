import XCTest
import WorkbenchModels
@testable import ProfileStore

final class ProfileStoreTests_Database: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProfileDBTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    func testSchemaEightTablesAndPragmas() throws {
        let memDB = try ProfileDatabase.inMemory()
        XCTAssertTrue(try memDB.pragmaForeignKeysEnabled())
        let tables = Set(try memDB.tableNames())
        XCTAssertEqual(
            tables,
            [
                "projects",
                "profiles",
                "snapshots",
                "symbol_mappings",
                "resource_mappings",
                "whitelist_rules",
                "vocab_tokens",
                "audit_reports"
            ]
        )

        let tempDir = try makeTempDir()
        let fileDBURL = tempDir.appendingPathComponent("nested/test.sqlite3")
        let fileDB = try ProfileDatabase(url: fileDBURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileDBURL.path))
        XCTAssertTrue(try fileDB.pragmaForeignKeysEnabled())
        XCTAssertEqual(try fileDB.pragmaJournalMode().lowercased(), "wal")
    }

    func testAllEightTablesCRUDAndLookups() throws {
        let db = try ProfileDatabase.inMemory()

        // 1. projects
        let project = ProjectWorkspace(
            id: "proj-orchard",
            name: "OrchardProbe",
            rootPath: "/tmp/OrchardProbe",
            projectKind: .iosNative,
            createdAt: 1000,
            updatedAt: 1001
        )
        try db.upsertProject(project)
        XCTAssertEqual(try db.fetchProject(id: "proj-orchard"), project)
        XCTAssertEqual(try db.fetchProject(rootPath: "/tmp/OrchardProbe"), project)
        XCTAssertEqual(try db.listProjects().count, 1)

        // 2. profiles
        let llvm = LLVMPassConfig(
            dylibPath: "/opt/pass.dylib",
            otherCFlags: ["-fpass-plugin=/opt/pass.dylib"],
            otherCPlusPlusFlags: [],
            otherSwiftFlags: ["-Xllvm", "-obf"],
            mllvmFlags: ["-mllvm", "-fla"],
            enabled: true
        )
        let options = ObfuscationOptions(
            functionSplitting: true,
            antiDCEClassCount: 4,
            imageMutationMode: .lsbWatermark,
            lsbWatermarkText: "orchard-wm",
            namingStrategy: .prefixSuffix,
            customPrefix: "MW"
        )
        let profile = ObfuscationProfile(
            id: "prof-a",
            projectId: project.id,
            name: "VariantA",
            channel: .source,
            workspaceMode: .clone,
            complianceTier: .enterpriseHardened,
            runtimeMode: .standaloneSDK,
            randomSeed: "seed-123",
            reuseFixedMapping: true,
            llvmPassConfig: llvm,
            options: options,
            createdAt: 1002
        )
        try db.upsertProfile(profile)
        XCTAssertEqual(try db.fetchProfile(id: "prof-a"), profile)
        XCTAssertEqual(try db.listProfiles(projectId: project.id), [profile])

        // 3. snapshots
        let snapshot = SnapshotRecord(
            id: "snap-1",
            projectId: project.id,
            profileId: profile.id,
            backupPath: "/tmp/backups/snap-1",
            manifestSHA256: "abc123def456",
            createdAt: 1003
        )
        try db.upsertSnapshot(snapshot)
        XCTAssertEqual(try db.fetchSnapshot(id: "snap-1"), snapshot)
        XCTAssertEqual(try db.listSnapshots(projectId: project.id, profileId: profile.id), [snapshot])

        // 4. symbol_mappings (bulk upsert + conflict update + existingMapping + reverse lookup)
        let sym1 = SymbolMappingEntry(
            profileId: profile.id,
            language: .objc,
            symbolKind: .class,
            originalName: "OrchardCatalog",
            obfuscatedName: "MeadowRegistry",
            riskFlags: [.objcBridged, .kvcOrReflection],
            excluded: false,
            sourceFile: "OrchardCatalog.h",
            sourceLine: 10
        )
        let sym2 = SymbolMappingEntry(
            profileId: profile.id,
            language: .objc,
            symbolKind: .method,
            originalName: "countOrchardPebbles:",
            obfuscatedName: "fetchBasketTokens:",
            riskFlags: [],
            excluded: false,
            sourceFile: "OrchardCatalog.m",
            sourceLine: 24
        )
        try db.upsertSymbolMappings([sym1, sym2])

        let fetchedSym1 = try db.existingMapping(
            profileId: profile.id,
            language: .objc,
            kind: .class,
            originalName: "OrchardCatalog"
        )
        XCTAssertNotNil(fetchedSym1?.id)
        XCTAssertEqual(fetchedSym1?.obfuscatedName, "MeadowRegistry")
        XCTAssertEqual(fetchedSym1?.riskFlags, [.objcBridged, .kvcOrReflection])
        XCTAssertEqual(fetchedSym1?.sourceLine, 10)

        // Update existing symbol mapping via UNIQUE conflict
        var updatedSym1 = sym1
        updatedSym1.obfuscatedName = "HarborLedger"
        try db.upsertSymbolMapping(updatedSym1)
        let refetched = try db.existingMapping(
            profileId: profile.id,
            language: .objc,
            kind: .class,
            originalName: "OrchardCatalog"
        )
        XCTAssertEqual(refetched?.obfuscatedName, "HarborLedger")
        XCTAssertEqual(try db.lookupOriginalSymbol(profileId: profile.id, obfuscatedName: "HarborLedger").first?.originalName, "OrchardCatalog")
        XCTAssertEqual(try db.listSymbolMappings(profileId: profile.id).count, 2)

        // 5. resource_mappings
        let res1 = ResourceMappingEntry(
            profileId: profile.id,
            resourceKind: .image,
            originalPath: "Assets/pebble.png",
            obfuscatedPath: "Assets/cobble.png",
            originalSHA256: "111",
            obfuscatedSHA256: "222"
        )
        try db.upsertResourceMappings([res1])
        let fetchedRes = try db.existingResourceMapping(profileId: profile.id, kind: .image, originalPath: "Assets/pebble.png")
        XCTAssertEqual(fetchedRes?.obfuscatedPath, "Assets/cobble.png")
        XCTAssertEqual(try db.lookupOriginalResource(profileId: profile.id, obfuscatedPath: "Assets/cobble.png").first?.originalPath, "Assets/pebble.png")

        // Update resource mapping without creating duplicate
        var res1Updated = res1
        res1Updated.obfuscatedSHA256 = "333"
        try db.upsertResourceMapping(res1Updated)
        XCTAssertEqual(try db.listResourceMappings(profileId: profile.id).count, 1)
        XCTAssertEqual(try db.existingResourceMapping(profileId: profile.id, kind: .image, originalPath: "Assets/pebble.png")?.obfuscatedSHA256, "333")

        // 6. whitelist_rules
        let insertedRule = try db.insertWhitelistRule(
            WhitelistRule(profileId: profile.id, scope: .class, pattern: "Orchard*", isWildcard: true, note: "Keep prefix")
        )
        XCTAssertNotNil(insertedRule.id)
        try db.upsertWhitelistRules([
            WhitelistRule(profileId: profile.id, scope: .file, pattern: "AppDelegate.swift", isWildcard: false)
        ])
        XCTAssertEqual(try db.listWhitelistRules(profileId: profile.id).count, 2)
        XCTAssertEqual(try db.listWhitelistRules(profileId: profile.id, scope: .class).count, 1)

        // 7. vocab_tokens
        try db.upsertVocabTokens([
            VocabTokenRecord(packName: "custom_pack", role: .prefix, token: "Alpine"),
            VocabTokenRecord(packName: "custom_pack", role: .prefix, token: "Alpine"),
            VocabTokenRecord(packName: "custom_pack", role: .noun, token: "Compass")
        ])
        XCTAssertEqual(try db.listVocabTokens(packName: "custom_pack").count, 2)
        XCTAssertEqual(try db.listVocabPacks(), ["custom_pack"])

        // 8. audit_reports
        let reportRec = AuditReportRecord(
            id: "rep-1",
            profileId: profile.id,
            baselinePath: "/tmp/base.ipa",
            targetPath: "/tmp/target.ipa",
            diffScore: 68.5,
            integrityPassed: true,
            privacyWarnings: 2,
            reportJsonPath: "/tmp/report.json",
            reportHtmlPath: "/tmp/report.html",
            createdAt: 1004
        )
        try db.upsertAuditReport(reportRec)
        XCTAssertEqual(try db.fetchAuditReport(id: "rep-1"), reportRec)
        XCTAssertEqual(try db.listAuditReports(profileId: profile.id), [reportRec])
    }

    func testForeignKeyCascadesAndSetNull() throws {
        let db = try ProfileDatabase.inMemory()

        // Inserting profile without parent project must fail foreign key check.
        let orphanProfile = ObfuscationProfile(id: "orphan", projectId: "missing-proj", name: "Orphan")
        XCTAssertThrowsError(try db.upsertProfile(orphanProfile)) { error in
            guard case WorkbenchError.sqliteFailure = error else {
                XCTFail("Expected sqliteFailure, got \(error)")
                return
            }
        }

        let project = ProjectWorkspace(id: "proj-1", name: "App", rootPath: "/tmp/App", projectKind: .iosNative)
        try db.upsertProject(project)
        let profile = ObfuscationProfile(id: "prof-1", projectId: project.id, name: "P1", randomSeed: "seed")
        try db.upsertProfile(profile)
        try db.upsertSnapshot(SnapshotRecord(id: "snap-1", projectId: project.id, profileId: profile.id, backupPath: "/tmp/s1", manifestSHA256: "abc"))
        try db.upsertSymbolMapping(SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .class, originalName: "A", obfuscatedName: "B"))
        try db.upsertResourceMapping(ResourceMappingEntry(profileId: profile.id, resourceKind: .image, originalPath: "a.png", obfuscatedPath: "b.png"))
        try db.insertWhitelistRule(WhitelistRule(profileId: profile.id, scope: .class, pattern: "Keep"))
        try db.upsertAuditReport(AuditReportRecord(id: "rep-1", profileId: profile.id, baselinePath: "b", targetPath: "t", diffScore: 10, integrityPassed: true, privacyWarnings: 0, reportJsonPath: "r.json"))

        // Deleting project cascades to profile, snapshots, symbol_mappings, resource_mappings, whitelist_rules,
        // and sets audit_reports.profile_id = NULL.
        try db.deleteProject(id: project.id)

        XCTAssertNil(try db.fetchProject(id: project.id))
        XCTAssertNil(try db.fetchProfile(id: profile.id))
        XCTAssertNil(try db.fetchSnapshot(id: "snap-1"))
        XCTAssertTrue(try db.listSymbolMappings(profileId: profile.id).isEmpty)
        XCTAssertTrue(try db.listResourceMappings(profileId: profile.id).isEmpty)
        XCTAssertTrue(try db.listWhitelistRules(profileId: profile.id).isEmpty)

        let reportAfterCascade = try db.fetchAuditReport(id: "rep-1")
        XCTAssertNotNil(reportAfterCascade)
        XCTAssertNil(reportAfterCascade?.profileId)
    }

    func testEnsureProjectAndProfileAutoUpsert() throws {
        let db = try ProfileDatabase.inMemory()

        let (proj1, prof1) = try db.ensureProjectAndProfile(
            profileId: "cli-profile",
            projectPath: "/tmp/ProbeSource",
            projectKind: .iosNative,
            channel: .source,
            seed: "seed-x"
        )
        XCTAssertEqual(prof1.id, "cli-profile")
        XCTAssertEqual(prof1.randomSeed, "seed-x")
        XCTAssertEqual(proj1.rootPath, "/tmp/ProbeSource")

        // Calling again with same profileId returns existing records.
        let (proj2, prof2) = try db.ensureProjectAndProfile(
            profileId: "cli-profile",
            projectPath: "/tmp/ProbeSource",
            projectKind: .iosNative,
            channel: .source,
            seed: "different-seed"
        )
        XCTAssertEqual(proj2.id, proj1.id)
        XCTAssertEqual(prof2.randomSeed, "seed-x")

        // Calling with nil profileId creates deterministic default profile under same project.
        let (proj3, prof3) = try db.ensureProjectAndProfile(
            profileId: nil,
            projectPath: "/tmp/ProbeSource",
            projectKind: .iosNative,
            channel: .ipa,
            seed: nil
        )
        XCTAssertEqual(proj3.id, proj1.id)
        XCTAssertEqual(prof3.channel, .ipa)
        XCTAssertNotEqual(prof3.id, prof1.id)
    }

    func testConcurrentAccessSafety() async throws {
        let tempDir = try makeTempDir()
        let db = try ProfileDatabase(url: tempDir.appendingPathComponent("concurrent.sqlite3"))
        let (_, profile) = try db.ensureProjectAndProfile(
            profileId: "concurrent-prof",
            projectPath: "/tmp/Concurrent",
            projectKind: .iosNative,
            channel: .source,
            seed: "seed-c"
        )

        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                group.addTask {
                    try db.upsertSymbolMapping(
                        SymbolMappingEntry(
                            profileId: profile.id,
                            language: .swift,
                            symbolKind: .class,
                            originalName: "Class\(i)",
                            obfuscatedName: "ObfClass\(i)"
                        )
                    )
                    _ = try db.existingMapping(
                        profileId: profile.id,
                        language: .swift,
                        kind: .class,
                        originalName: "Class\(i)"
                    )
                }
            }
            try await group.waitForAll()
        }

        let all = try db.listSymbolMappings(profileId: profile.id)
        XCTAssertEqual(all.count, 40)
    }
}
