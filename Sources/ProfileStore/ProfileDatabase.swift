import CryptoKit
import Foundation
import SQLite3
import WorkbenchModels

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class ProfileDatabase: @unchecked Sendable {
    public let databasePath: String
    public let isInMemory: Bool

    private let queue: DispatchQueue
    private var db: OpaquePointer?
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return enc
    }()
    private let decoder = JSONDecoder()

    public convenience init(url: URL) throws {
        try self.init(path: url.path)
    }

    public init(path: String = ResourceLocator.defaultDatabaseURL().path) throws {
        self.databasePath = path
        self.isInMemory = (path == ":memory:" || path.hasPrefix("file::memory:"))
        self.queue = DispatchQueue(label: "com.obfuscatorworkbench.profilestore.sqlite.\(UUID().uuidString)")

        if !isInMemory {
            let parentDir = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let openedDB = handle else {
            let errMsg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed with code \(rc)"
            if let handle {
                sqlite3_close(handle)
            }
            throw WorkbenchError.sqliteFailure(errMsg)
        }
        self.db = openedDB

        do {
            try queue.sync {
                try configureAndMigrateOnQueue()
            }
        } catch {
            sqlite3_close(openedDB)
            self.db = nil
            throw error
        }
    }

    public static func inMemory() throws -> ProfileDatabase {
        try ProfileDatabase(path: ":memory:")
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Schema & Configuration

    private func configureAndMigrateOnQueue() throws {
        dispatchPrecondition(condition: .onQueue(queue))
        try execOnQueue("PRAGMA foreign_keys = ON;")
        try execOnQueue("PRAGMA busy_timeout = 5000;")

        if !isInMemory {
            do {
                try execOnQueue("PRAGMA journal_mode = WAL;")
            } catch {
                // Skip WAL error cleanly if underlying filesystem does not support WAL, though standard APFS/HFS+ supports it.
            }
        } else {
            // On :memory:, WAL is a no-op / returns "memory"; skip errors cleanly if any.
            _ = try? execOnQueue("PRAGMA journal_mode = WAL;")
        }

        let ddlStatements = [
            """
            CREATE TABLE IF NOT EXISTS projects (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                root_path TEXT NOT NULL,
                project_kind TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS profiles (
                id TEXT PRIMARY KEY,
                project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
                name TEXT NOT NULL,
                channel TEXT NOT NULL,
                workspace_mode TEXT NOT NULL,
                compliance_tier TEXT NOT NULL,
                runtime_mode TEXT NOT NULL,
                random_seed TEXT NOT NULL,
                reuse_fixed_mapping INTEGER NOT NULL DEFAULT 1,
                llvm_pass_config_json TEXT,
                options_json TEXT NOT NULL,
                created_at INTEGER NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS snapshots (
                id TEXT PRIMARY KEY,
                project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
                profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
                backup_path TEXT NOT NULL,
                manifest_sha256 TEXT NOT NULL,
                created_at INTEGER NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS symbol_mappings (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
                language TEXT NOT NULL,
                symbol_kind TEXT NOT NULL,
                original_name TEXT NOT NULL,
                obfuscated_name TEXT NOT NULL,
                risk_flags TEXT,
                excluded INTEGER NOT NULL DEFAULT 0,
                source_file TEXT,
                source_line INTEGER,
                UNIQUE(profile_id, language, symbol_kind, original_name)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS resource_mappings (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
                resource_kind TEXT NOT NULL,
                original_path TEXT NOT NULL,
                obfuscated_path TEXT NOT NULL,
                original_sha256 TEXT,
                obfuscated_sha256 TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS whitelist_rules (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
                scope TEXT NOT NULL,
                pattern TEXT NOT NULL,
                is_wildcard INTEGER NOT NULL DEFAULT 0,
                note TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS vocab_tokens (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                pack_name TEXT NOT NULL,
                role TEXT NOT NULL,
                token TEXT NOT NULL,
                UNIQUE(pack_name, role, token)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS audit_reports (
                id TEXT PRIMARY KEY,
                profile_id TEXT REFERENCES profiles(id) ON DELETE SET NULL,
                baseline_path TEXT NOT NULL,
                target_path TEXT NOT NULL,
                diff_score REAL NOT NULL,
                integrity_passed INTEGER NOT NULL,
                privacy_warnings INTEGER NOT NULL,
                report_json_path TEXT NOT NULL,
                report_html_path TEXT,
                created_at INTEGER NOT NULL
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_profiles_project ON profiles(project_id);",
            "CREATE INDEX IF NOT EXISTS idx_snapshots_profile ON snapshots(profile_id);",
            "CREATE INDEX IF NOT EXISTS idx_symbol_mappings_obf ON symbol_mappings(profile_id, obfuscated_name);",
            "CREATE INDEX IF NOT EXISTS idx_resource_mappings_profile ON resource_mappings(profile_id, original_path);",
            "CREATE INDEX IF NOT EXISTS idx_resource_mappings_obf ON resource_mappings(profile_id, obfuscated_path);",
            "CREATE INDEX IF NOT EXISTS idx_whitelist_rules_profile ON whitelist_rules(profile_id, scope);",
            "CREATE INDEX IF NOT EXISTS idx_vocab_tokens_pack ON vocab_tokens(pack_name, role);",
            "CREATE INDEX IF NOT EXISTS idx_audit_reports_profile ON audit_reports(profile_id);"
        ]

        for ddl in ddlStatements {
            try execOnQueue(ddl)
        }
    }

    public func tableNames() throws -> [String] {
        try queue.sync {
            let stmt = try prepareOnQueue("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name;")
            defer { sqlite3_finalize(stmt) }
            var names: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let name = columnText(stmt, index: 0) {
                    names.append(name)
                }
            }
            return names
        }
    }

    public func pragmaForeignKeysEnabled() throws -> Bool {
        try queue.sync {
            let stmt = try prepareOnQueue("PRAGMA foreign_keys;")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
            return sqlite3_column_int64(stmt, 0) == 1
        }
    }

    public func pragmaJournalMode() throws -> String {
        try queue.sync {
            let stmt = try prepareOnQueue("PRAGMA journal_mode;")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return "" }
            return columnText(stmt, index: 0) ?? ""
        }
    }

    // MARK: - 1. Projects CRUD

    public func upsertProject(_ project: ProjectWorkspace) throws {
        try queue.sync {
            try upsertProjectOnQueue(project)
        }
    }

    public func fetchProject(id: String) throws -> ProjectWorkspace? {
        try queue.sync {
            try fetchProjectOnQueue(id: id)
        }
    }

    public func fetchProject(rootPath: String) throws -> ProjectWorkspace? {
        let standardized = URL(fileURLWithPath: rootPath).standardizedFileURL.path
        return try queue.sync {
            try fetchProjectByRootPathOnQueue(standardized)
        }
    }

    public func listProjects() throws -> [ProjectWorkspace] {
        try queue.sync {
            let sql = "SELECT id, name, root_path, project_kind, created_at, updated_at FROM projects ORDER BY updated_at DESC, id ASC;"
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            var results: [ProjectWorkspace] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readProjectRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listProjects step failed")
                }
            }
            return results
        }
    }

    public func deleteProject(id: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM projects WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            try stepDoneOnQueue(stmt, context: "deleteProject")
        }
    }

    // MARK: - 2. Profiles CRUD

    public func upsertProfile(_ profile: ObfuscationProfile) throws {
        try queue.sync {
            try upsertProfileOnQueue(profile)
        }
    }

    public func fetchProfile(id: String) throws -> ObfuscationProfile? {
        try queue.sync {
            try fetchProfileOnQueue(id: id)
        }
    }

    public func listProfiles(projectId: String? = nil) throws -> [ObfuscationProfile] {
        try queue.sync {
            let sql: String
            if projectId != nil {
                sql = """
                SELECT id, project_id, name, channel, workspace_mode, compliance_tier, runtime_mode,
                       random_seed, reuse_fixed_mapping, llvm_pass_config_json, options_json, created_at
                FROM profiles WHERE project_id = ? ORDER BY created_at DESC, id ASC;
                """
            } else {
                sql = """
                SELECT id, project_id, name, channel, workspace_mode, compliance_tier, runtime_mode,
                       random_seed, reuse_fixed_mapping, llvm_pass_config_json, options_json, created_at
                FROM profiles ORDER BY created_at DESC, id ASC;
                """
            }
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            if let projectId {
                bindText(stmt, index: 1, value: projectId)
            }
            var results: [ObfuscationProfile] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readProfileRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listProfiles step failed")
                }
            }
            return results
        }
    }

    public func deleteProfile(id: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM profiles WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            try stepDoneOnQueue(stmt, context: "deleteProfile")
        }
    }

    // MARK: - CLI / Auto-Upsert Helper

    @discardableResult
    public func ensureProjectAndProfile(
        profileId: String?,
        projectPath: String,
        projectKind: ProjectKind,
        channel: ObfuscationChannel,
        seed: String? = nil
    ) throws -> (ProjectWorkspace, ObfuscationProfile) {
        try queue.sync {
            try inTransactionOnQueue {
                let standardizedPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
                let now = Int64(Date().timeIntervalSince1970)

                if let profileId, !profileId.isEmpty, let existingProfile = try fetchProfileOnQueue(id: profileId) {
                    if let existingProject = try fetchProjectOnQueue(id: existingProfile.projectId) {
                        return (existingProject, existingProfile)
                    }
                    let fallbackProject = ProjectWorkspace(
                        id: existingProfile.projectId,
                        name: URL(fileURLWithPath: standardizedPath).lastPathComponent,
                        rootPath: standardizedPath,
                        projectKind: projectKind,
                        createdAt: now,
                        updatedAt: now
                    )
                    try upsertProjectOnQueue(fallbackProject)
                    return (fallbackProject, existingProfile)
                }

                let project: ProjectWorkspace
                if let foundProject = try fetchProjectByRootPathOnQueue(standardizedPath) {
                    project = foundProject
                } else {
                    let projectId = "proj-\(Self.shortSHA256(standardizedPath))"
                    let projectName = URL(fileURLWithPath: standardizedPath).lastPathComponent
                    let created = ProjectWorkspace(
                        id: projectId,
                        name: projectName.isEmpty ? "Workspace" : projectName,
                        rootPath: standardizedPath,
                        projectKind: projectKind,
                        createdAt: now,
                        updatedAt: now
                    )
                    try upsertProjectOnQueue(created)
                    project = created
                }

                let resolvedProfileId: String
                if let profileId, !profileId.isEmpty {
                    resolvedProfileId = profileId
                } else {
                    resolvedProfileId = "prof-\(Self.shortSHA256("\(project.id):\(channel.rawValue)"))"
                }

                if let existingProfile = try fetchProfileOnQueue(id: resolvedProfileId) {
                    return (project, existingProfile)
                }

                let resolvedSeed = (seed?.isEmpty == false) ? seed! : resolvedProfileId
                let newProfile = ObfuscationProfile(
                    id: resolvedProfileId,
                    projectId: project.id,
                    name: resolvedProfileId,
                    channel: channel,
                    workspaceMode: .clone,
                    complianceTier: .appstoreCompliant,
                    runtimeMode: .polymorphicInline,
                    randomSeed: resolvedSeed,
                    reuseFixedMapping: true,
                    llvmPassConfig: nil,
                    options: ObfuscationOptions(),
                    createdAt: now
                )
                try upsertProfileOnQueue(newProfile)
                return (project, newProfile)
            }
        }
    }

    // MARK: - 3. Snapshots CRUD

    public func upsertSnapshot(_ snapshot: SnapshotRecord) throws {
        try queue.sync {
            let sql = """
            INSERT INTO snapshots (id, project_id, profile_id, backup_path, manifest_sha256, created_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                project_id = excluded.project_id,
                profile_id = excluded.profile_id,
                backup_path = excluded.backup_path,
                manifest_sha256 = excluded.manifest_sha256,
                created_at = excluded.created_at;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: snapshot.id)
            bindText(stmt, index: 2, value: snapshot.projectId)
            bindText(stmt, index: 3, value: snapshot.profileId)
            bindText(stmt, index: 4, value: snapshot.backupPath)
            bindText(stmt, index: 5, value: snapshot.manifestSHA256)
            sqlite3_bind_int64(stmt, 6, snapshot.createdAt)
            try stepDoneOnQueue(stmt, context: "upsertSnapshot")
        }
    }

    public func fetchSnapshot(id: String) throws -> SnapshotRecord? {
        try queue.sync {
            let sql = "SELECT id, project_id, profile_id, backup_path, manifest_sha256, created_at FROM snapshots WHERE id = ?;"
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                return readSnapshotRow(stmt)
            } else if rc == SQLITE_DONE {
                return nil
            } else {
                throw sqliteErrorOnQueue("fetchSnapshot step failed")
            }
        }
    }

    public func listSnapshots(projectId: String? = nil, profileId: String? = nil) throws -> [SnapshotRecord] {
        try queue.sync {
            var clauses: [String] = []
            var bindings: [String] = []
            if let projectId {
                clauses.append("project_id = ?")
                bindings.append(projectId)
            }
            if let profileId {
                clauses.append("profile_id = ?")
                bindings.append(profileId)
            }
            let whereClause = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
            let sql = "SELECT id, project_id, profile_id, backup_path, manifest_sha256, created_at FROM snapshots\(whereClause) ORDER BY created_at DESC, id ASC;"
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            for (idx, value) in bindings.enumerated() {
                bindText(stmt, index: Int32(idx + 1), value: value)
            }
            var results: [SnapshotRecord] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(readSnapshotRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listSnapshots step failed")
                }
            }
            return results
        }
    }

    public func deleteSnapshot(id: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM snapshots WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            try stepDoneOnQueue(stmt, context: "deleteSnapshot")
        }
    }

    // MARK: - 4. Symbol Mappings CRUD & Lookups

    public func upsertSymbolMapping(_ entry: SymbolMappingEntry) throws {
        try upsertSymbolMappings([entry])
    }

    public func upsertSymbolMappings(_ entries: [SymbolMappingEntry]) throws {
        guard !entries.isEmpty else { return }
        try queue.sync {
            try inTransactionOnQueue {
                let sql = """
                INSERT INTO symbol_mappings (
                    profile_id, language, symbol_kind, original_name, obfuscated_name,
                    risk_flags, excluded, source_file, source_line
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(profile_id, language, symbol_kind, original_name) DO UPDATE SET
                    obfuscated_name = excluded.obfuscated_name,
                    risk_flags = excluded.risk_flags,
                    excluded = excluded.excluded,
                    source_file = excluded.source_file,
                    source_line = excluded.source_line;
                """
                let stmt = try prepareOnQueue(sql)
                defer { sqlite3_finalize(stmt) }

                for entry in entries {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    bindText(stmt, index: 1, value: entry.profileId)
                    bindText(stmt, index: 2, value: entry.language.rawValue)
                    bindText(stmt, index: 3, value: entry.symbolKind.rawValue)
                    bindText(stmt, index: 4, value: entry.originalName)
                    bindText(stmt, index: 5, value: entry.obfuscatedName)

                    if entry.riskFlags.isEmpty {
                        sqlite3_bind_null(stmt, 6)
                    } else {
                        let json = try encodeJSONString(entry.riskFlags)
                        bindText(stmt, index: 6, value: json)
                    }
                    sqlite3_bind_int64(stmt, 7, entry.excluded ? 1 : 0)
                    bindOptionalText(stmt, index: 8, value: entry.sourceFile)
                    if let sourceLine = entry.sourceLine {
                        sqlite3_bind_int64(stmt, 9, sourceLine)
                    } else {
                        sqlite3_bind_null(stmt, 9)
                    }
                    try stepDoneOnQueue(stmt, context: "upsertSymbolMappings")
                }
            }
        }
    }

    public func existingMapping(
        profileId: String,
        language: SymbolLanguage,
        kind: SymbolKind,
        originalName: String
    ) throws -> SymbolMappingEntry? {
        try queue.sync {
            let sql = """
            SELECT id, profile_id, language, symbol_kind, original_name, obfuscated_name,
                   risk_flags, excluded, source_file, source_line
            FROM symbol_mappings
            WHERE profile_id = ? AND language = ? AND symbol_kind = ? AND original_name = ?;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            bindText(stmt, index: 2, value: language.rawValue)
            bindText(stmt, index: 3, value: kind.rawValue)
            bindText(stmt, index: 4, value: originalName)

            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                return try readSymbolMappingRow(stmt)
            } else if rc == SQLITE_DONE {
                return nil
            } else {
                throw sqliteErrorOnQueue("existingMapping step failed")
            }
        }
    }

    public func listSymbolMappings(
        profileId: String,
        language: SymbolLanguage? = nil,
        kind: SymbolKind? = nil,
        includeExcluded: Bool = true
    ) throws -> [SymbolMappingEntry] {
        try queue.sync {
            var clauses = ["profile_id = ?"]
            var bindings: [String] = [profileId]
            if let language {
                clauses.append("language = ?")
                bindings.append(language.rawValue)
            }
            if let kind {
                clauses.append("symbol_kind = ?")
                bindings.append(kind.rawValue)
            }
            if !includeExcluded {
                clauses.append("excluded = 0")
            }

            let sql = """
            SELECT id, profile_id, language, symbol_kind, original_name, obfuscated_name,
                   risk_flags, excluded, source_file, source_line
            FROM symbol_mappings
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY id ASC;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            for (idx, val) in bindings.enumerated() {
                bindText(stmt, index: Int32(idx + 1), value: val)
            }

            var results: [SymbolMappingEntry] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readSymbolMappingRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listSymbolMappings step failed")
                }
            }
            return results
        }
    }

    public func lookupOriginalSymbol(
        profileId: String,
        obfuscatedName: String,
        language: SymbolLanguage? = nil
    ) throws -> [SymbolMappingEntry] {
        try queue.sync {
            var sql = """
            SELECT id, profile_id, language, symbol_kind, original_name, obfuscated_name,
                   risk_flags, excluded, source_file, source_line
            FROM symbol_mappings
            WHERE profile_id = ? AND obfuscated_name = ?
            """
            if language != nil {
                sql += " AND language = ?"
            }
            sql += " ORDER BY id ASC;"

            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            bindText(stmt, index: 2, value: obfuscatedName)
            if let language {
                bindText(stmt, index: 3, value: language.rawValue)
            }

            var results: [SymbolMappingEntry] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readSymbolMappingRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("lookupOriginalSymbol step failed")
                }
            }
            return results
        }
    }

    public func deleteSymbolMapping(id: Int64) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM symbol_mappings WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            try stepDoneOnQueue(stmt, context: "deleteSymbolMapping")
        }
    }

    public func deleteSymbolMappings(profileId: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM symbol_mappings WHERE profile_id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            try stepDoneOnQueue(stmt, context: "deleteSymbolMappings")
        }
    }

    // MARK: - 5. Resource Mappings CRUD & Lookups

    public func upsertResourceMapping(_ entry: ResourceMappingEntry) throws {
        try upsertResourceMappings([entry])
    }

    public func upsertResourceMappings(_ entries: [ResourceMappingEntry]) throws {
        guard !entries.isEmpty else { return }
        try queue.sync {
            try inTransactionOnQueue {
                let findSQL = """
                SELECT id FROM resource_mappings
                WHERE profile_id = ? AND resource_kind = ? AND original_path = ?
                LIMIT 1;
                """
                let updateSQL = """
                UPDATE resource_mappings
                SET obfuscated_path = ?, original_sha256 = ?, obfuscated_sha256 = ?
                WHERE id = ?;
                """
                let insertSQL = """
                INSERT INTO resource_mappings (
                    profile_id, resource_kind, original_path, obfuscated_path, original_sha256, obfuscated_sha256
                )
                VALUES (?, ?, ?, ?, ?, ?);
                """

                let findStmt = try prepareOnQueue(findSQL)
                let updateStmt = try prepareOnQueue(updateSQL)
                let insertStmt = try prepareOnQueue(insertSQL)
                defer {
                    sqlite3_finalize(findStmt)
                    sqlite3_finalize(updateStmt)
                    sqlite3_finalize(insertStmt)
                }

                for entry in entries {
                    var existingId: Int64? = entry.id
                    if existingId == nil {
                        sqlite3_reset(findStmt)
                        sqlite3_clear_bindings(findStmt)
                        bindText(findStmt, index: 1, value: entry.profileId)
                        bindText(findStmt, index: 2, value: entry.resourceKind.rawValue)
                        bindText(findStmt, index: 3, value: entry.originalPath)
                        let rc = sqlite3_step(findStmt)
                        if rc == SQLITE_ROW {
                            existingId = sqlite3_column_int64(findStmt, 0)
                        } else if rc != SQLITE_DONE {
                            throw sqliteErrorOnQueue("upsertResourceMappings find failed")
                        }
                    }

                    if let rowId = existingId {
                        sqlite3_reset(updateStmt)
                        sqlite3_clear_bindings(updateStmt)
                        bindText(updateStmt, index: 1, value: entry.obfuscatedPath)
                        bindOptionalText(updateStmt, index: 2, value: entry.originalSHA256)
                        bindOptionalText(updateStmt, index: 3, value: entry.obfuscatedSHA256)
                        sqlite3_bind_int64(updateStmt, 4, rowId)
                        try stepDoneOnQueue(updateStmt, context: "upsertResourceMappings update")
                    } else {
                        sqlite3_reset(insertStmt)
                        sqlite3_clear_bindings(insertStmt)
                        bindText(insertStmt, index: 1, value: entry.profileId)
                        bindText(insertStmt, index: 2, value: entry.resourceKind.rawValue)
                        bindText(insertStmt, index: 3, value: entry.originalPath)
                        bindText(insertStmt, index: 4, value: entry.obfuscatedPath)
                        bindOptionalText(insertStmt, index: 5, value: entry.originalSHA256)
                        bindOptionalText(insertStmt, index: 6, value: entry.obfuscatedSHA256)
                        try stepDoneOnQueue(insertStmt, context: "upsertResourceMappings insert")
                    }
                }
            }
        }
    }

    public func existingResourceMapping(
        profileId: String,
        kind: ResourceKind,
        originalPath: String
    ) throws -> ResourceMappingEntry? {
        try queue.sync {
            let sql = """
            SELECT id, profile_id, resource_kind, original_path, obfuscated_path, original_sha256, obfuscated_sha256
            FROM resource_mappings
            WHERE profile_id = ? AND resource_kind = ? AND original_path = ?
            LIMIT 1;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            bindText(stmt, index: 2, value: kind.rawValue)
            bindText(stmt, index: 3, value: originalPath)
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                return try readResourceMappingRow(stmt)
            } else if rc == SQLITE_DONE {
                return nil
            } else {
                throw sqliteErrorOnQueue("existingResourceMapping step failed")
            }
        }
    }

    public func lookupOriginalResource(profileId: String, obfuscatedPath: String) throws -> [ResourceMappingEntry] {
        try queue.sync {
            let sql = """
            SELECT id, profile_id, resource_kind, original_path, obfuscated_path, original_sha256, obfuscated_sha256
            FROM resource_mappings
            WHERE profile_id = ? AND obfuscated_path = ?
            ORDER BY id ASC;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            bindText(stmt, index: 2, value: obfuscatedPath)

            var results: [ResourceMappingEntry] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readResourceMappingRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("lookupOriginalResource step failed")
                }
            }
            return results
        }
    }

    public func listResourceMappings(profileId: String, kind: ResourceKind? = nil) throws -> [ResourceMappingEntry] {
        try queue.sync {
            var sql = """
            SELECT id, profile_id, resource_kind, original_path, obfuscated_path, original_sha256, obfuscated_sha256
            FROM resource_mappings
            WHERE profile_id = ?
            """
            if kind != nil {
                sql += " AND resource_kind = ?"
            }
            sql += " ORDER BY id ASC;"

            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            if let kind {
                bindText(stmt, index: 2, value: kind.rawValue)
            }

            var results: [ResourceMappingEntry] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readResourceMappingRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listResourceMappings step failed")
                }
            }
            return results
        }
    }

    public func deleteResourceMapping(id: Int64) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM resource_mappings WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            try stepDoneOnQueue(stmt, context: "deleteResourceMapping")
        }
    }

    public func deleteResourceMappings(profileId: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM resource_mappings WHERE profile_id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            try stepDoneOnQueue(stmt, context: "deleteResourceMappings")
        }
    }

    // MARK: - 6. Whitelist Rules CRUD

    @discardableResult
    public func insertWhitelistRule(_ rule: WhitelistRule) throws -> WhitelistRule {
        try queue.sync {
            let sql = """
            INSERT INTO whitelist_rules (profile_id, scope, pattern, is_wildcard, note)
            VALUES (?, ?, ?, ?, ?);
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: rule.profileId)
            bindText(stmt, index: 2, value: rule.scope.rawValue)
            bindText(stmt, index: 3, value: rule.pattern)
            sqlite3_bind_int64(stmt, 4, rule.isWildcard ? 1 : 0)
            bindOptionalText(stmt, index: 5, value: rule.note)
            try stepDoneOnQueue(stmt, context: "insertWhitelistRule")

            var created = rule
            created.id = sqlite3_last_insert_rowid(db)
            return created
        }
    }

    public func upsertWhitelistRules(_ rules: [WhitelistRule]) throws {
        guard !rules.isEmpty else { return }
        try queue.sync {
            try inTransactionOnQueue {
                let findSQL = """
                SELECT id FROM whitelist_rules
                WHERE profile_id = ? AND scope = ? AND pattern = ?
                LIMIT 1;
                """
                let updateSQL = """
                UPDATE whitelist_rules
                SET is_wildcard = ?, note = ?
                WHERE id = ?;
                """
                let insertSQL = """
                INSERT INTO whitelist_rules (profile_id, scope, pattern, is_wildcard, note)
                VALUES (?, ?, ?, ?, ?);
                """

                let findStmt = try prepareOnQueue(findSQL)
                let updateStmt = try prepareOnQueue(updateSQL)
                let insertStmt = try prepareOnQueue(insertSQL)
                defer {
                    sqlite3_finalize(findStmt)
                    sqlite3_finalize(updateStmt)
                    sqlite3_finalize(insertStmt)
                }

                for rule in rules {
                    var existingId: Int64? = rule.id
                    if existingId == nil {
                        sqlite3_reset(findStmt)
                        sqlite3_clear_bindings(findStmt)
                        bindText(findStmt, index: 1, value: rule.profileId)
                        bindText(findStmt, index: 2, value: rule.scope.rawValue)
                        bindText(findStmt, index: 3, value: rule.pattern)
                        let rc = sqlite3_step(findStmt)
                        if rc == SQLITE_ROW {
                            existingId = sqlite3_column_int64(findStmt, 0)
                        } else if rc != SQLITE_DONE {
                            throw sqliteErrorOnQueue("upsertWhitelistRules find failed")
                        }
                    }

                    if let rowId = existingId {
                        sqlite3_reset(updateStmt)
                        sqlite3_clear_bindings(updateStmt)
                        sqlite3_bind_int64(updateStmt, 1, rule.isWildcard ? 1 : 0)
                        bindOptionalText(updateStmt, index: 2, value: rule.note)
                        sqlite3_bind_int64(updateStmt, 3, rowId)
                        try stepDoneOnQueue(updateStmt, context: "upsertWhitelistRules update")
                    } else {
                        sqlite3_reset(insertStmt)
                        sqlite3_clear_bindings(insertStmt)
                        bindText(insertStmt, index: 1, value: rule.profileId)
                        bindText(insertStmt, index: 2, value: rule.scope.rawValue)
                        bindText(insertStmt, index: 3, value: rule.pattern)
                        sqlite3_bind_int64(insertStmt, 4, rule.isWildcard ? 1 : 0)
                        bindOptionalText(insertStmt, index: 5, value: rule.note)
                        try stepDoneOnQueue(insertStmt, context: "upsertWhitelistRules insert")
                    }
                }
            }
        }
    }

    public func listWhitelistRules(profileId: String, scope: WhitelistScope? = nil) throws -> [WhitelistRule] {
        try queue.sync {
            var sql = """
            SELECT id, profile_id, scope, pattern, is_wildcard, note
            FROM whitelist_rules
            WHERE profile_id = ?
            """
            if scope != nil {
                sql += " AND scope = ?"
            }
            sql += " ORDER BY id ASC;"

            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            if let scope {
                bindText(stmt, index: 2, value: scope.rawValue)
            }

            var results: [WhitelistRule] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(try readWhitelistRuleRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listWhitelistRules step failed")
                }
            }
            return results
        }
    }

    public func deleteWhitelistRule(id: Int64) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM whitelist_rules WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            try stepDoneOnQueue(stmt, context: "deleteWhitelistRule")
        }
    }

    public func deleteWhitelistRules(profileId: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM whitelist_rules WHERE profile_id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: profileId)
            try stepDoneOnQueue(stmt, context: "deleteWhitelistRules")
        }
    }

    // MARK: - 7. Vocab Tokens CRUD

    public func upsertVocabTokens(_ tokens: [VocabTokenRecord]) throws {
        guard !tokens.isEmpty else { return }
        try queue.sync {
            try inTransactionOnQueue {
                let sql = """
                INSERT INTO vocab_tokens (pack_name, role, token)
                VALUES (?, ?, ?)
                ON CONFLICT(pack_name, role, token) DO NOTHING;
                """
                let stmt = try prepareOnQueue(sql)
                defer { sqlite3_finalize(stmt) }

                for item in tokens {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    bindText(stmt, index: 1, value: item.packName)
                    bindText(stmt, index: 2, value: item.role)
                    bindText(stmt, index: 3, value: item.token)
                    try stepDoneOnQueue(stmt, context: "upsertVocabTokens")
                }
            }
        }
    }

    public func listVocabTokens(packName: String, role: String? = nil) throws -> [VocabTokenRecord] {
        try queue.sync {
            var sql = "SELECT id, pack_name, role, token FROM vocab_tokens WHERE pack_name = ?"
            if role != nil {
                sql += " AND role = ?"
            }
            sql += " ORDER BY id ASC;"

            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: packName)
            if let role {
                bindText(stmt, index: 2, value: role)
            }

            var results: [VocabTokenRecord] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(
                        VocabTokenRecord(
                            id: sqlite3_column_int64(stmt, 0),
                            packName: columnText(stmt, index: 1) ?? "",
                            role: columnText(stmt, index: 2) ?? "",
                            token: columnText(stmt, index: 3) ?? ""
                        )
                    )
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listVocabTokens step failed")
                }
            }
            return results
        }
    }

    public func listVocabPacks() throws -> [String] {
        try queue.sync {
            let stmt = try prepareOnQueue("SELECT DISTINCT pack_name FROM vocab_tokens ORDER BY pack_name ASC;")
            defer { sqlite3_finalize(stmt) }
            var packs: [String] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    if let pack = columnText(stmt, index: 0) {
                        packs.append(pack)
                    }
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listVocabPacks step failed")
                }
            }
            return packs
        }
    }

    public func deleteVocabPack(packName: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM vocab_tokens WHERE pack_name = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: packName)
            try stepDoneOnQueue(stmt, context: "deleteVocabPack")
        }
    }

    // MARK: - 8. Audit Reports CRUD

    public func upsertAuditReport(_ record: AuditReportRecord) throws {
        try queue.sync {
            let sql = """
            INSERT INTO audit_reports (
                id, profile_id, baseline_path, target_path, diff_score,
                integrity_passed, privacy_warnings, report_json_path, report_html_path, created_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                profile_id = excluded.profile_id,
                baseline_path = excluded.baseline_path,
                target_path = excluded.target_path,
                diff_score = excluded.diff_score,
                integrity_passed = excluded.integrity_passed,
                privacy_warnings = excluded.privacy_warnings,
                report_json_path = excluded.report_json_path,
                report_html_path = excluded.report_html_path,
                created_at = excluded.created_at;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: record.id)
            bindOptionalText(stmt, index: 2, value: record.profileId)
            bindText(stmt, index: 3, value: record.baselinePath)
            bindText(stmt, index: 4, value: record.targetPath)
            sqlite3_bind_double(stmt, 5, record.diffScore)
            sqlite3_bind_int64(stmt, 6, record.integrityPassed ? 1 : 0)
            sqlite3_bind_int64(stmt, 7, Int64(record.privacyWarnings))
            bindText(stmt, index: 8, value: record.reportJsonPath)
            bindOptionalText(stmt, index: 9, value: record.reportHtmlPath)
            sqlite3_bind_int64(stmt, 10, record.createdAt)
            try stepDoneOnQueue(stmt, context: "upsertAuditReport")
        }
    }

    public func fetchAuditReport(id: String) throws -> AuditReportRecord? {
        try queue.sync {
            let sql = """
            SELECT id, profile_id, baseline_path, target_path, diff_score,
                   integrity_passed, privacy_warnings, report_json_path, report_html_path, created_at
            FROM audit_reports WHERE id = ?;
            """
            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                return readAuditReportRow(stmt)
            } else if rc == SQLITE_DONE {
                return nil
            } else {
                throw sqliteErrorOnQueue("fetchAuditReport step failed")
            }
        }
    }

    public func listAuditReports(profileId: String? = nil) throws -> [AuditReportRecord] {
        try queue.sync {
            var sql = """
            SELECT id, profile_id, baseline_path, target_path, diff_score,
                   integrity_passed, privacy_warnings, report_json_path, report_html_path, created_at
            FROM audit_reports
            """
            if profileId != nil {
                sql += " WHERE profile_id = ?"
            }
            sql += " ORDER BY created_at DESC, id ASC;"

            let stmt = try prepareOnQueue(sql)
            defer { sqlite3_finalize(stmt) }
            if let profileId {
                bindText(stmt, index: 1, value: profileId)
            }

            var results: [AuditReportRecord] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    results.append(readAuditReportRow(stmt))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw sqliteErrorOnQueue("listAuditReports step failed")
                }
            }
            return results
        }
    }

    public func deleteAuditReport(id: String) throws {
        try queue.sync {
            let stmt = try prepareOnQueue("DELETE FROM audit_reports WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            try stepDoneOnQueue(stmt, context: "deleteAuditReport")
        }
    }

    // MARK: - Private On-Queue Helpers

    private func upsertProjectOnQueue(_ project: ProjectWorkspace) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        let sql = """
        INSERT INTO projects (id, name, root_path, project_kind, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            root_path = excluded.root_path,
            project_kind = excluded.project_kind,
            updated_at = excluded.updated_at;
        """
        let stmt = try prepareOnQueue(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: project.id)
        bindText(stmt, index: 2, value: project.name)
        bindText(stmt, index: 3, value: project.rootPath)
        bindText(stmt, index: 4, value: project.projectKind.rawValue)
        sqlite3_bind_int64(stmt, 5, project.createdAt)
        sqlite3_bind_int64(stmt, 6, project.updatedAt)
        try stepDoneOnQueue(stmt, context: "upsertProject")
    }

    private func fetchProjectOnQueue(id: String) throws -> ProjectWorkspace? {
        dispatchPrecondition(condition: .onQueue(queue))
        let sql = "SELECT id, name, root_path, project_kind, created_at, updated_at FROM projects WHERE id = ?;"
        let stmt = try prepareOnQueue(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
            return try readProjectRow(stmt)
        } else if rc == SQLITE_DONE {
            return nil
        } else {
            throw sqliteErrorOnQueue("fetchProject step failed")
        }
    }

    private func fetchProjectByRootPathOnQueue(_ rootPath: String) throws -> ProjectWorkspace? {
        dispatchPrecondition(condition: .onQueue(queue))
        let sql = "SELECT id, name, root_path, project_kind, created_at, updated_at FROM projects WHERE root_path = ? LIMIT 1;"
        let stmt = try prepareOnQueue(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: rootPath)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
            return try readProjectRow(stmt)
        } else if rc == SQLITE_DONE {
            return nil
        } else {
            throw sqliteErrorOnQueue("fetchProjectByRootPath step failed")
        }
    }

    private func upsertProfileOnQueue(_ profile: ObfuscationProfile) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        let optionsJSON = try encodeJSONString(profile.options)
        let llvmJSON = try profile.llvmPassConfig.map { try encodeJSONString($0) }

        let sql = """
        INSERT INTO profiles (
            id, project_id, name, channel, workspace_mode, compliance_tier, runtime_mode,
            random_seed, reuse_fixed_mapping, llvm_pass_config_json, options_json, created_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            project_id = excluded.project_id,
            name = excluded.name,
            channel = excluded.channel,
            workspace_mode = excluded.workspace_mode,
            compliance_tier = excluded.compliance_tier,
            runtime_mode = excluded.runtime_mode,
            random_seed = excluded.random_seed,
            reuse_fixed_mapping = excluded.reuse_fixed_mapping,
            llvm_pass_config_json = excluded.llvm_pass_config_json,
            options_json = excluded.options_json;
        """
        let stmt = try prepareOnQueue(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: profile.id)
        bindText(stmt, index: 2, value: profile.projectId)
        bindText(stmt, index: 3, value: profile.name)
        bindText(stmt, index: 4, value: profile.channel.rawValue)
        bindText(stmt, index: 5, value: profile.workspaceMode.rawValue)
        bindText(stmt, index: 6, value: profile.complianceTier.rawValue)
        bindText(stmt, index: 7, value: profile.runtimeMode.rawValue)
        bindText(stmt, index: 8, value: profile.randomSeed)
        sqlite3_bind_int64(stmt, 9, profile.reuseFixedMapping ? 1 : 0)
        bindOptionalText(stmt, index: 10, value: llvmJSON)
        bindText(stmt, index: 11, value: optionsJSON)
        sqlite3_bind_int64(stmt, 12, profile.createdAt)
        try stepDoneOnQueue(stmt, context: "upsertProfile")
    }

    private func fetchProfileOnQueue(id: String) throws -> ObfuscationProfile? {
        dispatchPrecondition(condition: .onQueue(queue))
        let sql = """
        SELECT id, project_id, name, channel, workspace_mode, compliance_tier, runtime_mode,
               random_seed, reuse_fixed_mapping, llvm_pass_config_json, options_json, created_at
        FROM profiles WHERE id = ?;
        """
        let stmt = try prepareOnQueue(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
            return try readProfileRow(stmt)
        } else if rc == SQLITE_DONE {
            return nil
        } else {
            throw sqliteErrorOnQueue("fetchProfile step failed")
        }
    }

    private func inTransactionOnQueue<T>(_ body: () throws -> T) throws -> T {
        dispatchPrecondition(condition: .onQueue(queue))
        try execOnQueue("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let result = try body()
            try execOnQueue("COMMIT TRANSACTION;")
            return result
        } catch {
            _ = try? execOnQueue("ROLLBACK TRANSACTION;")
            throw error
        }
    }

    private func execOnQueue(_ sql: String) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let db else {
            throw WorkbenchError.sqliteFailure("Database connection is closed")
        }
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let message = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errPtr)
            throw WorkbenchError.sqliteFailure(message)
        }
    }

    private func prepareOnQueue(_ sql: String) throws -> OpaquePointer {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let db else {
            throw WorkbenchError.sqliteFailure("Database connection is closed")
        }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let prepared = stmt else {
            throw sqliteErrorOnQueue("prepare failed for SQL: \(sql)")
        }
        return prepared
    }

    private func stepDoneOnQueue(_ stmt: OpaquePointer, context: String) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE {
            throw sqliteErrorOnQueue("\(context) failed (code \(rc))")
        }
    }

    private func sqliteErrorOnQueue(_ context: String) -> WorkbenchError {
        if let db {
            return .sqliteFailure("\(context): \(String(cString: sqlite3_errmsg(db)))")
        }
        return .sqliteFailure(context)
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func bindOptionalText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: ptr)
    }

    private func columnOptionalInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else {
            return nil
        }
        return sqlite3_column_int64(stmt, index)
    }

    private func encodeJSONString<T: Encodable>(_ value: T) throws -> String {
        let data = try encoder.encode(value)
        guard let str = String(data: data, encoding: .utf8) else {
            throw WorkbenchError.sqliteFailure("Failed to encode JSON string as UTF-8")
        }
        return str
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        guard let data = text.data(using: .utf8) else {
            throw WorkbenchError.sqliteFailure("Invalid UTF-8 JSON text in database")
        }
        return try decoder.decode(T.self, from: data)
    }

    private func readProjectRow(_ stmt: OpaquePointer) throws -> ProjectWorkspace {
        let rawKind = columnText(stmt, index: 3) ?? ProjectKind.iosNative.rawValue
        let kind = ProjectKind(rawValue: rawKind) ?? .iosNative
        return ProjectWorkspace(
            id: columnText(stmt, index: 0) ?? "",
            name: columnText(stmt, index: 1) ?? "",
            rootPath: columnText(stmt, index: 2) ?? "",
            projectKind: kind,
            createdAt: sqlite3_column_int64(stmt, 4),
            updatedAt: sqlite3_column_int64(stmt, 5)
        )
    }

    private func readProfileRow(_ stmt: OpaquePointer) throws -> ObfuscationProfile {
        let channelRaw = columnText(stmt, index: 3) ?? ObfuscationChannel.source.rawValue
        let workspaceRaw = columnText(stmt, index: 4) ?? WorkspaceMode.clone.rawValue
        let tierRaw = columnText(stmt, index: 5) ?? ComplianceTier.appstoreCompliant.rawValue
        let runtimeRaw = columnText(stmt, index: 6) ?? RuntimeProtectionMode.polymorphicInline.rawValue

        let llvmConfig: LLVMPassConfig?
        if let llvmText = columnText(stmt, index: 9), !llvmText.isEmpty {
            llvmConfig = try decodeJSON(LLVMPassConfig.self, from: llvmText)
        } else {
            llvmConfig = nil
        }

        let optionsText = columnText(stmt, index: 10) ?? "{}"
        let options = try decodeJSON(ObfuscationOptions.self, from: optionsText)

        return ObfuscationProfile(
            id: columnText(stmt, index: 0) ?? "",
            projectId: columnText(stmt, index: 1) ?? "",
            name: columnText(stmt, index: 2) ?? "",
            channel: ObfuscationChannel(rawValue: channelRaw) ?? .source,
            workspaceMode: WorkspaceMode(rawValue: workspaceRaw) ?? .clone,
            complianceTier: ComplianceTier(rawValue: tierRaw) ?? .appstoreCompliant,
            runtimeMode: RuntimeProtectionMode(rawValue: runtimeRaw) ?? .polymorphicInline,
            randomSeed: columnText(stmt, index: 7) ?? "",
            reuseFixedMapping: sqlite3_column_int64(stmt, 8) != 0,
            llvmPassConfig: llvmConfig,
            options: options,
            createdAt: sqlite3_column_int64(stmt, 11)
        )
    }

    private func readSnapshotRow(_ stmt: OpaquePointer) -> SnapshotRecord {
        SnapshotRecord(
            id: columnText(stmt, index: 0) ?? "",
            projectId: columnText(stmt, index: 1) ?? "",
            profileId: columnText(stmt, index: 2) ?? "",
            backupPath: columnText(stmt, index: 3) ?? "",
            manifestSHA256: columnText(stmt, index: 4) ?? "",
            createdAt: sqlite3_column_int64(stmt, 5)
        )
    }

    private func readSymbolMappingRow(_ stmt: OpaquePointer) throws -> SymbolMappingEntry {
        let langRaw = columnText(stmt, index: 2) ?? SymbolLanguage.swift.rawValue
        let kindRaw = columnText(stmt, index: 3) ?? SymbolKind.class.rawValue
        let riskFlags: [SymbolRiskFlag]
        if let flagsText = columnText(stmt, index: 6), !flagsText.isEmpty {
            if flagsText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") {
                riskFlags = try decodeJSON([SymbolRiskFlag].self, from: flagsText)
            } else {
                riskFlags = flagsText.split(separator: ",").compactMap {
                    SymbolRiskFlag(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        } else {
            riskFlags = []
        }

        return SymbolMappingEntry(
            id: sqlite3_column_int64(stmt, 0),
            profileId: columnText(stmt, index: 1) ?? "",
            language: SymbolLanguage(rawValue: langRaw) ?? .swift,
            symbolKind: SymbolKind(rawValue: kindRaw) ?? .class,
            originalName: columnText(stmt, index: 4) ?? "",
            obfuscatedName: columnText(stmt, index: 5) ?? "",
            riskFlags: riskFlags,
            excluded: sqlite3_column_int64(stmt, 7) != 0,
            sourceFile: columnText(stmt, index: 8),
            sourceLine: columnOptionalInt64(stmt, index: 9)
        )
    }

    private func readResourceMappingRow(_ stmt: OpaquePointer) throws -> ResourceMappingEntry {
        let kindRaw = columnText(stmt, index: 2) ?? ResourceKind.image.rawValue
        return ResourceMappingEntry(
            id: sqlite3_column_int64(stmt, 0),
            profileId: columnText(stmt, index: 1) ?? "",
            resourceKind: ResourceKind(rawValue: kindRaw) ?? .image,
            originalPath: columnText(stmt, index: 3) ?? "",
            obfuscatedPath: columnText(stmt, index: 4) ?? "",
            originalSHA256: columnText(stmt, index: 5),
            obfuscatedSHA256: columnText(stmt, index: 6)
        )
    }

    private func readWhitelistRuleRow(_ stmt: OpaquePointer) throws -> WhitelistRule {
        let scopeRaw = columnText(stmt, index: 2) ?? WhitelistScope.class.rawValue
        return WhitelistRule(
            id: sqlite3_column_int64(stmt, 0),
            profileId: columnText(stmt, index: 1) ?? "",
            scope: WhitelistScope(rawValue: scopeRaw) ?? .class,
            pattern: columnText(stmt, index: 3) ?? "",
            isWildcard: sqlite3_column_int64(stmt, 4) != 0,
            note: columnText(stmt, index: 5)
        )
    }

    private func readAuditReportRow(_ stmt: OpaquePointer) -> AuditReportRecord {
        AuditReportRecord(
            id: columnText(stmt, index: 0) ?? "",
            profileId: columnText(stmt, index: 1),
            baselinePath: columnText(stmt, index: 2) ?? "",
            targetPath: columnText(stmt, index: 3) ?? "",
            diffScore: sqlite3_column_double(stmt, 4),
            integrityPassed: sqlite3_column_int64(stmt, 5) != 0,
            privacyWarnings: Int(sqlite3_column_int64(stmt, 6)),
            reportJsonPath: columnText(stmt, index: 7) ?? "",
            reportHtmlPath: columnText(stmt, index: 8),
            createdAt: sqlite3_column_int64(stmt, 9)
        )
    }

    // MARK: - Portable Profile Export / Import

    public func exportPortableProfile(profileId: String) throws -> Data {
        guard let profile = try fetchProfile(id: profileId) else {
            throw WorkbenchError.fileNotFound("Profile \(profileId)")
        }
        let rules = try listWhitelistRules(profileId: profileId)
        let symMappings = try listSymbolMappings(profileId: profileId, includeExcluded: true)
        let resMappings = try listResourceMappings(profileId: profileId)
        let packName = profile.options.vocabularyPackName
        let vocab = (try? listVocabTokens(packName: packName)) ?? []

        let bundle = PortableProfileBundle(
            profile: profile,
            whitelistRules: rules,
            symbolMappings: symMappings,
            resourceMappings: resMappings,
            vocabTokens: vocab
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(bundle)
    }

    @discardableResult
    public func importPortableProfile(data: Data, intoProjectId: String? = nil) throws -> ObfuscationProfile {
        let bundle = try JSONDecoder().decode(PortableProfileBundle.self, from: data)
        var importedProfile = bundle.profile
        if let targetProjectId = intoProjectId, !targetProjectId.isEmpty {
            importedProfile.projectId = targetProjectId
        }
        if try fetchProject(id: importedProfile.projectId) == nil {
            let placeholder = ProjectWorkspace(
                id: importedProfile.projectId,
                name: importedProfile.name,
                rootPath: "",
                projectKind: importedProfile.channel == .ipa ? .ipaOnly : .iosNative
            )
            try upsertProject(placeholder)
        }
        try upsertProfile(importedProfile)

        if !bundle.whitelistRules.isEmpty {
            let remappedRules = bundle.whitelistRules.map { rule -> WhitelistRule in
                var copy = rule
                copy.id = nil
                copy.profileId = importedProfile.id
                return copy
            }
            try upsertWhitelistRules(remappedRules)
        }
        if !bundle.symbolMappings.isEmpty {
            let remapped = bundle.symbolMappings.map { entry -> SymbolMappingEntry in
                var copy = entry
                copy.id = nil
                copy.profileId = importedProfile.id
                return copy
            }
            try upsertSymbolMappings(remapped)
        }
        if !bundle.resourceMappings.isEmpty {
            let remapped = bundle.resourceMappings.map { entry -> ResourceMappingEntry in
                var copy = entry
                copy.id = nil
                copy.profileId = importedProfile.id
                return copy
            }
            try upsertResourceMappings(remapped)
        }
        if !bundle.vocabTokens.isEmpty {
            try upsertVocabTokens(bundle.vocabTokens)
        }
        return importedProfile
    }

    private static func shortSHA256(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
