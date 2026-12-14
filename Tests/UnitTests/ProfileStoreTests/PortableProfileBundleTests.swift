import XCTest
@testable import ProfileStore
import WorkbenchModels

final class PortableProfileBundleTests: XCTestCase {
    func testExportAndImportPortableProfileRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("PortableProf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db1 = try ProfileDatabase(path: tmpDir.appendingPathComponent("db1.sqlite3").path)
        let project = ProjectWorkspace(id: "proj-1", name: "OrchardProbe",
                                       rootPath: tmpDir.appendingPathComponent("OrchardProbe").path, projectKind: .iosNative)
        try db1.upsertProject(project)
        var profile = ObfuscationProfile(
            id: "prof-export-1",
            projectId: project.id,
            name: "Variant-A",
            channel: .source,
            workspaceMode: .clone,
            complianceTier: .appstoreCompliant,
            runtimeMode: .polymorphicInline,
            randomSeed: "seed-999"
        )
        profile.options.customPrefix = "OP"
        try db1.upsertProfile(profile)

        _ = try db1.insertWhitelistRule(WhitelistRule(profileId: profile.id, scope: .class, pattern: "HarborCore"))
        try db1.upsertSymbolMappings([
            SymbolMappingEntry(profileId: profile.id, language: .swift, symbolKind: .class, originalName: "HarborState", obfuscatedName: "ProfileSource")
        ])

        let bundleData = try db1.exportPortableProfile(profileId: profile.id)

        // Import into a brand-new database under a new project ID
        let db2 = try ProfileDatabase(path: tmpDir.appendingPathComponent("db2.sqlite3").path)
        let imported = try db2.importPortableProfile(data: bundleData, intoProjectId: "proj-2")
        XCTAssertEqual(imported.projectId, "proj-2")
        XCTAssertEqual(imported.randomSeed, "seed-999")
        XCTAssertEqual(imported.options.customPrefix, "OP")

        let importedRules = try db2.listWhitelistRules(profileId: imported.id)
        XCTAssertEqual(importedRules.count, 1)
        XCTAssertEqual(importedRules.first?.pattern, "HarborCore")

        let importedMappings = try db2.listSymbolMappings(profileId: imported.id, includeExcluded: true)
        XCTAssertEqual(importedMappings.count, 1)
        XCTAssertEqual(importedMappings.first?.obfuscatedName, "ProfileSource")
    }
}
