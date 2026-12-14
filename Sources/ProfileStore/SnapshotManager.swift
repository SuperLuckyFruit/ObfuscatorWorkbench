import CryptoKit
import Foundation
import WorkbenchModels

public final class SnapshotManager: Sendable {
    private let database: ProfileDatabase?

    public init(database: ProfileDatabase? = nil) {
        self.database = database
    }

    // MARK: - Clone Workspace

    public func cloneWorkspace(source: URL, destination: URL, excludeBuildArtifacts: Bool = false, replaceExisting: Bool = true) throws {
        let fm = FileManager.default
        let stdSource = source.standardizedFileURL.resolvingSymlinksInPath()
        let stdDest = destination.standardizedFileURL.resolvingSymlinksInPath()

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: stdSource.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(source.path)
        }

        if stdSource.path == stdDest.path {
            throw WorkbenchError.invalidArguments("Clone destination cannot be identical to source: \(stdDest.path)")
        }
        if stdDest.path.hasPrefix(stdSource.path + "/") {
            throw WorkbenchError.invalidArguments("Clone destination cannot be inside source directory: \(stdDest.path)")
        }
        if stdSource.path.hasPrefix(stdDest.path + "/") {
            throw WorkbenchError.invalidArguments("Clone destination cannot be an ancestor of source directory: \(stdDest.path)")
        }

        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        if replaceExisting && fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }

        if !excludeBuildArtifacts {
            try fm.copyItem(at: source, to: destination)
            return
        }

        // A copy requested by the desktop app must claim its root exclusively, even
        // when another process creates the destination after the confirmation.
        if !replaceExisting {
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        }
        try copyDirectoryExcludingBuildArtifacts(from: source, to: destination)
    }

    private static let ephemeralBuildDirNames: Set<String> = [
        ".build", "DerivedData", "xcuserdata", ".swiftpm"
    ]

    private func copyDirectoryExcludingBuildArtifacts(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let children = try fm.contentsOfDirectory(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        )
        for child in children {
            let name = child.lastPathComponent
            let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let destChild = destination.appendingPathComponent(name, isDirectory: vals?.isDirectory == true)
            if vals?.isSymbolicLink == true {
                try fm.copyItem(at: child, to: destChild)
                continue
            }
            if vals?.isDirectory == true {
                if Self.ephemeralBuildDirNames.contains(name) {
                    continue
                }
                try copyDirectoryExcludingBuildArtifacts(from: child, to: destChild)
            } else {
                try fm.copyItem(at: child, to: destChild)
            }
        }
    }

    // MARK: - Create Snapshot

    public func createSnapshot(
        projectDir: URL,
        projectId: String,
        profileId: String,
        backupRoot: URL
    ) throws -> SnapshotRecord {
        guard let database else {
            throw WorkbenchError.sqliteFailure("SnapshotManager requires a ProfileDatabase for createSnapshot")
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkbenchError.fileNotFound(projectDir.path)
        }

        try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)

        let snapshotId = "snap-\(UUID().uuidString.lowercased())"
        let snapshotBackupDir = backupRoot.appendingPathComponent(snapshotId, isDirectory: true)
        try cloneWorkspace(source: projectDir, destination: snapshotBackupDir)

        let (fileEntries, directories) = try Self.collectManifestEntries(in: snapshotBackupDir)
        let now = Int64(Date().timeIntervalSince1970)
        let manifest = SnapshotManifest(
            snapshotId: snapshotId,
            projectId: projectId,
            profileId: profileId,
            sourcePath: projectDir.standardizedFileURL.path,
            createdAt: now,
            files: fileEntries,
            directories: directories
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let manifestData = try encoder.encode(manifest)
        let manifestSHA256 = Self.sha256Hex(of: manifestData)

        let manifestFileURL = Self.manifestURL(forBackupPath: snapshotBackupDir.path)
        try manifestData.write(to: manifestFileURL, options: [.atomic])

        let record = SnapshotRecord(
            id: snapshotId,
            projectId: projectId,
            profileId: profileId,
            backupPath: snapshotBackupDir.path,
            manifestSHA256: manifestSHA256,
            createdAt: now
        )
        try database.upsertSnapshot(record)
        return record
    }

    // MARK: - Rollback Snapshot

    @discardableResult
    public func rollback(snapshotId: String, targetDir: URL? = nil) throws -> SnapshotRecord {
        guard let database else {
            throw WorkbenchError.sqliteFailure("SnapshotManager requires a ProfileDatabase for rollback")
        }
        guard let record = try database.fetchSnapshot(id: snapshotId) else {
            throw WorkbenchError.fileNotFound("Snapshot \(snapshotId)")
        }

        let fm = FileManager.default
        let backupURL = URL(fileURLWithPath: record.backupPath, isDirectory: true)
        var backupIsDir: ObjCBool = false
        guard fm.fileExists(atPath: backupURL.path, isDirectory: &backupIsDir), backupIsDir.boolValue else {
            throw WorkbenchError.snapshotIntegrityMismatch("Backup directory missing at \(backupURL.path)")
        }

        let manifestFileURL = Self.manifestURL(forBackupPath: record.backupPath)
        guard fm.fileExists(atPath: manifestFileURL.path) else {
            throw WorkbenchError.snapshotIntegrityMismatch("Manifest file missing at \(manifestFileURL.path)")
        }

        let manifestData = try Data(contentsOf: manifestFileURL)
        let actualManifestSHA = Self.sha256Hex(of: manifestData)
        guard actualManifestSHA == record.manifestSHA256 else {
            throw WorkbenchError.snapshotIntegrityMismatch(
                "Manifest SHA-256 mismatch for snapshot \(snapshotId): expected \(record.manifestSHA256), got \(actualManifestSHA)"
            )
        }

        let manifest = try JSONDecoder().decode(SnapshotManifest.self, from: manifestData)

        // Verify backup payload files match recorded per-file SHA-256 hashes before modifying target.
        let actualBackupHashes = try Self.computeDirectoryFileHashes(in: backupURL)
        guard actualBackupHashes.count == manifest.files.count else {
            throw WorkbenchError.snapshotIntegrityMismatch(
                "Backup file count mismatch for snapshot \(snapshotId): expected \(manifest.files.count), found \(actualBackupHashes.count)"
            )
        }
        for entry in manifest.files {
            guard let actualHash = actualBackupHashes[entry.relativePath], actualHash == entry.sha256 else {
                throw WorkbenchError.snapshotIntegrityMismatch(
                    "Backup payload file corrupted or missing: \(entry.relativePath)"
                )
            }
        }

        let resolvedTargetURL: URL
        if let targetDir {
            resolvedTargetURL = targetDir
        } else if let project = try database.fetchProject(id: record.projectId) {
            resolvedTargetURL = URL(fileURLWithPath: project.rootPath, isDirectory: true)
        } else {
            resolvedTargetURL = URL(fileURLWithPath: manifest.sourcePath, isDirectory: true)
        }

        try fm.createDirectory(at: resolvedTargetURL, withIntermediateDirectories: true)

        let expectedFiles = Set(manifest.files.map(\.relativePath))
        let expectedDirectories = Set(manifest.directories)

        // Remove any files/symlinks/directories added after snapshot creation.
        let (existingFiles, existingDirs) = try Self.collectRelativePaths(in: resolvedTargetURL)
        for relFile in existingFiles where !expectedFiles.contains(relFile) {
            let fileURL = resolvedTargetURL.appendingPathComponent(relFile)
            try fm.removeItem(at: fileURL)
        }
        // Remove extra directories deepest-first.
        for relDir in existingDirs.sorted(by: { $0.count > $1.count }) where !expectedDirectories.contains(relDir) {
            let dirURL = resolvedTargetURL.appendingPathComponent(relDir, isDirectory: true)
            if fm.fileExists(atPath: dirURL.path) {
                try fm.removeItem(at: dirURL)
            }
        }

        // Recreate expected directories shallowest-first.
        for relDir in manifest.directories.sorted(by: { $0.count < $1.count }) {
            let dirURL = resolvedTargetURL.appendingPathComponent(relDir, isDirectory: true)
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        }

        // Restore every file from verified backup payload.
        for entry in manifest.files {
            let srcFile = backupURL.appendingPathComponent(entry.relativePath)
            let dstFile = resolvedTargetURL.appendingPathComponent(entry.relativePath)
            try fm.createDirectory(at: dstFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dstFile.path) {
                try fm.removeItem(at: dstFile)
            }
            try fm.copyItem(at: srcFile, to: dstFile)
            if let perms = entry.posixPermissions {
                try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: dstFile.path)
            }
        }

        // Post-restore 100% SHA-256 verification.
        let restoredHashes = try Self.computeDirectoryFileHashes(in: resolvedTargetURL)
        guard restoredHashes.count == manifest.files.count else {
            throw WorkbenchError.snapshotIntegrityMismatch(
                "Post-rollback file count mismatch: expected \(manifest.files.count), found \(restoredHashes.count)"
            )
        }
        for entry in manifest.files {
            guard let restoredHash = restoredHashes[entry.relativePath], restoredHash == entry.sha256 else {
                throw WorkbenchError.snapshotIntegrityMismatch(
                    "Post-rollback SHA-256 mismatch at \(entry.relativePath)"
                )
            }
        }

        return record
    }

    // MARK: - Hashing & Directory Inspection Helpers

    public static func manifestURL(forBackupPath backupPath: String) -> URL {
        let backupURL = URL(fileURLWithPath: backupPath, isDirectory: true)
        let parent = backupURL.deletingLastPathComponent()
        let snapshotId = backupURL.lastPathComponent
        return parent.appendingPathComponent("\(snapshotId).manifest.json", isDirectory: false)
    }

    public static func computeDirectoryFileHashes(in directory: URL) throws -> [String: String] {
        let (entries, _) = try collectManifestEntries(in: directory)
        var map: [String: String] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            map[entry.relativePath] = entry.sha256
        }
        return map
    }

    public static func sha256Hex(ofFile url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func collectManifestEntries(in root: URL) throws -> ([SnapshotFileEntry], [String]) {
        let fm = FileManager.default
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            throw WorkbenchError.fileNotFound(root.path)
        }

        var files: [SnapshotFileEntry] = []
        var directories: [String] = []

        while let itemURL = enumerator.nextObject() as? URL {
            let resolvedItem = itemURL.standardizedFileURL.resolvingSymlinksInPath()
            let itemPath = itemURL.standardizedFileURL.path
            let rawPrefix = resolvedRoot.path
            let relPath: String
            if itemPath.hasPrefix(rootPrefix) {
                relPath = String(itemPath.dropFirst(rootPrefix.count))
            } else if resolvedItem.path.hasPrefix(rootPrefix) {
                relPath = String(resolvedItem.path.dropFirst(rootPrefix.count))
            } else if itemPath.hasPrefix(rawPrefix + "/") {
                relPath = String(itemPath.dropFirst(rawPrefix.count + 1))
            } else {
                relPath = itemURL.lastPathComponent
            }

            let values = try itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isDirectory == true {
                directories.append(relPath)
            } else if values.isRegularFile == true {
                let hash = try sha256Hex(ofFile: itemURL)
                let size = Int64(values.fileSize ?? 0)
                let attrs = try? fm.attributesOfItem(atPath: itemURL.path)
                let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue
                files.append(SnapshotFileEntry(relativePath: relPath, sha256: hash, sizeBytes: size, posixPermissions: perms))
            }
        }

        files.sort { $0.relativePath < $1.relativePath }
        directories.sort()
        return (files, directories)
    }

    private static func collectRelativePaths(in root: URL) throws -> ([String], [String]) {
        let fm = FileManager.default
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            throw WorkbenchError.fileNotFound(root.path)
        }

        var files: [String] = []
        var dirs: [String] = []

        while let itemURL = enumerator.nextObject() as? URL {
            let itemPath = itemURL.standardizedFileURL.path
            let relPath: String
            if itemPath.hasPrefix(rootPrefix) {
                relPath = String(itemPath.dropFirst(rootPrefix.count))
            } else {
                relPath = itemURL.lastPathComponent
            }
            let values = try itemURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                files.append(relPath)
            } else if values.isDirectory == true {
                dirs.append(relPath)
            } else {
                files.append(relPath)
            }
        }

        return (files, dirs)
    }
}
