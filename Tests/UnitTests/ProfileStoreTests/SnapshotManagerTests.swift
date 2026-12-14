import XCTest
import WorkbenchModels
@testable import ProfileStore

final class ProfileStoreTests_SnapshotManager: XCTestCase {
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
            .appendingPathComponent("SnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func createSampleProject(at root: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Sources/Models", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("EmptySubdir", isDirectory: true), withIntermediateDirectories: true)
        try "final class OrchardCatalog {}".write(
            to: root.appendingPathComponent("Sources/OrchardCatalog.swift"),
            atomically: true,
            encoding: .utf8
        )
        try "struct OrchardCrate { let count: Int }".write(
            to: root.appendingPathComponent("Sources/Models/OrchardCrate.swift"),
            atomically: true,
            encoding: .utf8
        )
        // Include a manifest.json inside project (like Uni-app) to ensure snapshot sidecar does not collide.
        try "{\"id\":\"app\"}".write(
            to: root.appendingPathComponent("manifest.json"),
            atomically: true,
            encoding: .utf8
        )
    }

    func testCloneWorkspaceDoesNotModifySource() throws {
        let root = try makeTempDir()
        let source = root.appendingPathComponent("SourceProj", isDirectory: true)
        let dest = root.appendingPathComponent("ClonedProj", isDirectory: true)
        try createSampleProject(at: source)

        let originalHashes = try SnapshotManager.computeDirectoryFileHashes(in: source)
        let manager = SnapshotManager()
        try manager.cloneWorkspace(source: source, destination: dest)

        let clonedHashes = try SnapshotManager.computeDirectoryFileHashes(in: dest)
        XCTAssertEqual(clonedHashes, originalHashes)

        // Mutate clone and verify source remains unchanged.
        try "mutated".write(to: dest.appendingPathComponent("Sources/OrchardCatalog.swift"), atomically: true, encoding: .utf8)
        let sourceHashesAfter = try SnapshotManager.computeDirectoryFileHashes(in: source)
        XCTAssertEqual(sourceHashesAfter, originalHashes)

        // Reject invalid clone inside source.
        XCTAssertThrowsError(
            try manager.cloneWorkspace(source: source, destination: source.appendingPathComponent("Nested"))
        )
    }

    func testCreateSnapshotAndRollbackExactSHA256Restoration() throws {
        let root = try makeTempDir()
        let projectDir = root.appendingPathComponent("InPlaceProj", isDirectory: true)
        let backupRoot = root.appendingPathComponent("Backups", isDirectory: true)
        try createSampleProject(at: projectDir)

        let originalHashes = try SnapshotManager.computeDirectoryFileHashes(in: projectDir)

        let db = try ProfileDatabase.inMemory()
        let (project, profile) = try db.ensureProjectAndProfile(
            profileId: "snap-prof",
            projectPath: projectDir.path,
            projectKind: .iosNative,
            channel: .source,
            seed: "snap-seed"
        )

        let manager = SnapshotManager(database: db)
        let record = try manager.createSnapshot(
            projectDir: projectDir,
            projectId: project.id,
            profileId: profile.id,
            backupRoot: backupRoot
        )

        XCTAssertEqual(try db.fetchSnapshot(id: record.id), record)
        let backupHashes = try SnapshotManager.computeDirectoryFileHashes(in: URL(fileURLWithPath: record.backupPath))
        XCTAssertEqual(backupHashes, originalHashes)

        // Simulate in-place obfuscation mutations: modify, delete, and add files + directories.
        try "final class MeadowRegistry {}".write(
            to: projectDir.appendingPathComponent("Sources/OrchardCatalog.swift"),
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("Sources/Models/OrchardCrate.swift"))
        let addedDir = projectDir.appendingPathComponent("AntiDCE/Generated", isDirectory: true)
        try FileManager.default.createDirectory(at: addedDir, withIntermediateDirectories: true)
        try "class FakeNoise {}".write(to: addedDir.appendingPathComponent("FakeNoise.swift"), atomically: true, encoding: .utf8)
        try "OTHER_CFLAGS = -O2".write(to: projectDir.appendingPathComponent("ObfuscatorPass.xcconfig"), atomically: true, encoding: .utf8)

        let mutatedHashes = try SnapshotManager.computeDirectoryFileHashes(in: projectDir)
        XCTAssertNotEqual(mutatedHashes, originalHashes)

        // Rollback must restore exact files + SHA-256 and remove added files/directories.
        try manager.rollback(snapshotId: record.id)

        let restoredHashes = try SnapshotManager.computeDirectoryFileHashes(in: projectDir)
        XCTAssertEqual(restoredHashes, originalHashes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("AntiDCE").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("ObfuscatorPass.xcconfig").path))
    }

    func testRollbackRejectsTamperedSnapshotManifestOrPayload() throws {
        let root = try makeTempDir()
        let projectDir = root.appendingPathComponent("Proj", isDirectory: true)
        let backupRoot = root.appendingPathComponent("Backups", isDirectory: true)
        try createSampleProject(at: projectDir)

        let db = try ProfileDatabase.inMemory()
        let (project, profile) = try db.ensureProjectAndProfile(
            profileId: "tamper-prof",
            projectPath: projectDir.path,
            projectKind: .iosNative,
            channel: .source,
            seed: "t"
        )
        let manager = SnapshotManager(database: db)
        let record = try manager.createSnapshot(
            projectDir: projectDir,
            projectId: project.id,
            profileId: profile.id,
            backupRoot: backupRoot
        )

        // Tamper with a file inside the backup payload.
        let backupFile = URL(fileURLWithPath: record.backupPath).appendingPathComponent("Sources/OrchardCatalog.swift")
        try "tampered".write(to: backupFile, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try manager.rollback(snapshotId: record.id)) { error in
            guard case WorkbenchError.snapshotIntegrityMismatch = error else {
                XCTFail("Expected snapshotIntegrityMismatch, got \(error)")
                return
            }
        }

        // Also verify manifest SHA-256 tampering check.
        let manifestURL = SnapshotManager.manifestURL(forBackupPath: record.backupPath)
        try "{\"corrupt\":true}".write(to: manifestURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try manager.rollback(snapshotId: record.id)) { error in
            guard case WorkbenchError.snapshotIntegrityMismatch = error else {
                XCTFail("Expected snapshotIntegrityMismatch, got \(error)")
                return
            }
        }
    }
}
