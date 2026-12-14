import XCTest
@testable import LanguageEngines
import WorkbenchModels

final class RealWorldSwiftRegressionTests: XCTestCase {
    func testShorthandClosureArgDotPropertyNotSwallowedByNumberLexer() {
        let source = """
        struct Ledger {
            var exchange: Int
            var atlas: Int
            var cost: Double
            var expires: Double
            var route: Int
        }
        func check(_ items: [Ledger]) -> Bool {
            let route = 1
            return items.allSatisfy { $0.exchange > 0 && $0.atlas > 0 && $0.cost < 10.5 && $0.expires > 0 && $0.route != route }
        }
        """
        let input = SwiftRewriteInput(
            typeRenameMap: ["Ledger": "HarborDoc"],
            methodRenameMap: [:],
            propertyRenameMap: [
                "exchange": "saffronDoc",
                "atlas": "solaceMap",
                "cost": "digestVal",
                "expires": "harborSink",
                "route": "sequoiaPath"
            ]
        )
        let rewritten = SwiftSourceRewriter().rewrite(source: source, typesInFile: [], input: input).code
        XCTAssertTrue(rewritten.contains("$0.saffronDoc > 0"))
        XCTAssertTrue(rewritten.contains("$0.solaceMap > 0"))
        XCTAssertTrue(rewritten.contains("$0.digestVal < 10.5"))
        XCTAssertTrue(rewritten.contains("$0.harborSink > 0"))
        XCTAssertTrue(rewritten.contains("$0.sequoiaPath != route"))
    }

    func testShorthandOptionalUnwrapAndTernaryMemberAccessAndDictKey() {
        let source = """
        // swift-tools-version: 5.9
        struct Weather {
            var induced: Int?
            var treatmentUnits: Int
            func run(previous: Weather, preserving: Bool, level: Int) -> Int {
                if let induced, induced > 0 {
                    let map: [Weather: Int] = [:]
                    let _ = map.count
                    let units = preserving ? previous.treatmentUnits : 0
                    return units + (preserving ? level : 0)
                }
                return 0
            }
        }
        """
        let input = SwiftRewriteInput(
            typeRenameMap: ["Weather": "BrookCmd"],
            propertyRenameMap: [
                "induced": "guardProj",
                "treatmentUnits": "harborUnits",
                "level": "scaleTransport"
            ],
            stripComments: true
        )
        let rewritten = SwiftSourceRewriter().rewrite(source: source, typesInFile: [], input: input).code
        XCTAssertTrue(rewritten.contains("// swift-tools-version: 5.9"))
        XCTAssertTrue(rewritten.contains("if let guardProj, guardProj > 0"))
        XCTAssertTrue(rewritten.contains("[BrookCmd: Int]"))
        XCTAssertTrue(rewritten.contains("preserving ? previous.harborUnits : 0"))
        XCTAssertTrue(rewritten.contains("preserving ? level : 0"))
    }

    func testParsePureSwiftFallbackPreservesTypeWithInnerLocalLets() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftFallback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("SurveyMark.swift")
        try """
        import NonExistentModuleForFallbackTest
        public struct SurveyMark: Identifiable {
            public let id: Int
            public let parents: [Int]
            public static let coastal: [Self] = (0..<2).map { idx in
                let offset = idx * 2
                return Self(id: offset, parents: [])
            }
        }
        """.write(to: file, atomically: true, encoding: .utf8)

        let module = try SwiftASTParser().parseModule(swiftFiles: [file], context: PbxprojCompileContext(projectRoot: tmpDir))
        let mark = module.types.first { $0.name == "SurveyMark" }
        XCTAssertNotNil(mark, "SurveyMark must not be popped off typeStack by inner `let offset`")
        XCTAssertEqual(mark?.hasExplicitInit, false)
        XCTAssertTrue(mark?.properties.contains(where: { $0.name == "parents" && $0.isStored }) == true)
    }

    func testDictionaryTupleKeyAndValueAreProtectedSystemSymbols() {
        let filter = SystemSymbolFilter.shared
        XCTAssertTrue(filter.isSystemSymbol("key", language: .swift))
        XCTAssertTrue(filter.isSystemSymbol("value", language: .swift))
        XCTAssertTrue(filter.isSystemSymbol("visible", language: .swift))
        XCTAssertTrue(filter.isSystemSymbol("active", language: .swift))
        XCTAssertTrue(filter.isSystemSymbol("background", language: .swift))
        XCTAssertTrue(filter.isSystemSymbol("date", language: .swift))
    }
}
