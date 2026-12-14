import XCTest
import WorkbenchModels
@testable import ProfileStore

final class ProfileStoreTests_VocabularyEngine: XCTestCase {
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
            .appendingPathComponent("VocabTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    func testLoadDefaultVocabularyIntoDatabase() throws {
        let db = try ProfileDatabase.inMemory()
        let engine = VocabularyEngine(database: db)
        let pack = try engine.loadDefaultVocabulary()

        XCTAssertGreaterThanOrEqual(pack.prefixes.count, 40)
        XCTAssertGreaterThanOrEqual(pack.verbs.count, 40)
        XCTAssertGreaterThanOrEqual(pack.nouns.count, 40)
        XCTAssertGreaterThanOrEqual(pack.domains.count, 40)

        let storedPrefixes = try db.listVocabTokens(packName: VocabularyEngine.builtinPackName, role: VocabRole.prefix.rawValue)
        let storedVerbs = try db.listVocabTokens(packName: VocabularyEngine.builtinPackName, role: VocabRole.verb.rawValue)
        let storedNouns = try db.listVocabTokens(packName: VocabularyEngine.builtinPackName, role: VocabRole.noun.rawValue)
        let storedDomains = try db.listVocabTokens(packName: VocabularyEngine.builtinPackName, role: VocabRole.domain.rawValue)

        XCTAssertEqual(storedPrefixes.count, pack.prefixes.count)
        XCTAssertEqual(storedVerbs.count, pack.verbs.count)
        XCTAssertEqual(storedNouns.count, pack.nouns.count)
        XCTAssertEqual(storedDomains.count, pack.domains.count)
    }

    func testExtractVocabularyFromReferenceProject() throws {
        let projectDir = try makeTempDir()
        let swiftSrc = """
        final class TelemetryBeaconScheduler {
            func dispatchWeatherForecast(stationId: String) {
                let humidity_reading_value = 42
                _ = humidity_reading_value
            }
        }
        """
        let dartSrc = """
        class LedgerParcelTracker {
          void reconcileInvoiceBatch() {}
        }
        """
        let ignoredDir = projectDir.appendingPathComponent("Pods", isDirectory: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try "class IgnoredPodSymbol {}".write(
            to: ignoredDir.appendingPathComponent("Ignored.swift"),
            atomically: true,
            encoding: .utf8
        )
        try swiftSrc.write(to: projectDir.appendingPathComponent("Beacon.swift"), atomically: true, encoding: .utf8)
        try dartSrc.write(to: projectDir.appendingPathComponent("tracker.dart"), atomically: true, encoding: .utf8)

        let db = try ProfileDatabase.inMemory()
        let engine = VocabularyEngine(database: db)
        let records = try engine.extractVocabulary(from: projectDir, packName: "ref_pack")

        let allTokens = Set(records.map(\.token))
        XCTAssertTrue(allTokens.contains("Telemetry"))
        XCTAssertTrue(allTokens.contains("Beacon"))
        XCTAssertTrue(allTokens.contains("Scheduler"))
        XCTAssertTrue(allTokens.contains("dispatch"))
        XCTAssertTrue(allTokens.contains("Weather"))
        XCTAssertTrue(allTokens.contains("Forecast"))
        XCTAssertTrue(allTokens.contains("reconcile"))
        XCTAssertTrue(allTokens.contains("Parcel"))
        XCTAssertFalse(allTokens.contains("Ignored"))

        let dbTokens = try db.listVocabTokens(packName: "ref_pack")
        XCTAssertEqual(dbTokens.count, records.count)

        // Generate identifiers using the custom pack.
        var prng = SeededPRNG(seed: "custom-pack-seed")
        var used = Set<String>()
        let customClass = try engine.generateIdentifier(
            for: "OldClass",
            kind: .class,
            strategy: .customPack,
            packName: "ref_pack",
            prng: &prng,
            usedIdentifiers: &used
        )
        XCTAssertFalse(customClass.isEmpty)
        XCTAssertTrue(customClass.first?.isUppercase == true)
    }

    func testDeterministicCollisionFreeGenerationAcrossStrategies() throws {
        let db = try ProfileDatabase.inMemory()
        let engine = VocabularyEngine(database: db)
        try engine.loadDefaultVocabulary()

        var prng1 = SeededPRNG(seed: "seed-one")
        var prng2 = SeededPRNG(seed: "seed-one")
        var prngOther = SeededPRNG(seed: "seed-two")
        var used1 = Set<String>()
        var used2 = Set<String>()
        var usedOther = Set<String>()

        var generated1: [String] = []
        var generated2: [String] = []
        var generatedOther: [String] = []

        for i in 0..<40 {
            let orig = "BusinessModel\(i)"
            let n1 = try engine.generateIdentifier(for: orig, kind: .class, strategy: .naturalVocabulary, prng: &prng1, usedIdentifiers: &used1)
            let n2 = try engine.generateIdentifier(for: orig, kind: .class, strategy: .naturalVocabulary, prng: &prng2, usedIdentifiers: &used2)
            let nOther = try engine.generateIdentifier(for: orig, kind: .class, strategy: .naturalVocabulary, prng: &prngOther, usedIdentifiers: &usedOther)
            generated1.append(n1)
            generated2.append(n2)
            generatedOther.append(nOther)
            XCTAssertTrue(n1.first?.isUppercase == true)
        }

        XCTAssertEqual(generated1, generated2)
        XCTAssertEqual(Set(generated1).count, 40)
        XCTAssertNotEqual(generated1, generatedOther)

        // ObjC selector colon preservation
        let sel1 = try engine.generateIdentifier(
            for: "countOrchardPebbles:",
            kind: .method,
            language: .objc,
            strategy: .naturalVocabulary,
            prng: &prng1,
            usedIdentifiers: &used1
        )
        XCTAssertEqual(sel1.filter { $0 == ":" }.count, 1)
        XCTAssertTrue(sel1.hasSuffix(":"))

        let sel2 = try engine.generateIdentifier(
            for: "saveItem:toFolder:",
            kind: .method,
            language: .objc,
            strategy: .prefixSuffix,
            customPrefix: "mw",
            prng: &prng1,
            usedIdentifiers: &used1
        )
        XCTAssertEqual(sel2.filter { $0 == ":" }.count, 2)
        XCTAssertTrue(sel2.hasSuffix(":"))
        XCTAssertTrue(sel2.hasPrefix("mw"))
    }

    func testEqualLengthIdentifierStrictlyPreservesUTF8ByteLength() throws {
        var prng = SeededPRNG(seed: "eq-len-seed")
        var used = Set<String>()

        let samples: [(String, SymbolLanguage, SymbolKind)] = [
            ("OrchardCatalog", .objc, .class),
            ("countOrchardPebbles:", .objc, .method),
            ("setItem:forKey:", .objc, .method),
            ("x", .swift, .localVar),
            ("测试函数", .swift, .method),       // 12 UTF-8 bytes
            ("🍎Probe", .swift, .class)         // 9 UTF-8 bytes
        ]

        for (orig, lang, kind) in samples {
            let mapped = try VocabularyEngine.generateEqualLengthIdentifier(
                matching: orig,
                language: lang,
                kind: kind,
                prng: &prng,
                usedIdentifiers: &used
            )
            XCTAssertEqual(mapped.utf8.count, orig.utf8.count, "Byte length mismatch for \(orig) -> \(mapped)")
            XCTAssertNotEqual(mapped, orig)
            if orig.contains(":") {
                XCTAssertEqual(mapped.filter { $0 == ":" }.count, orig.filter { $0 == ":" }.count)
            }
        }

        XCTAssertThrowsError(
            try VocabularyEngine.generateEqualLengthIdentifier(
                matching: "",
                prng: &prng,
                usedIdentifiers: &used
            )
        )
    }
}
