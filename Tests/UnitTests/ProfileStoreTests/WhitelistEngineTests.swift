import XCTest
import WorkbenchModels
@testable import ProfileStore

final class ProfileStoreTests_WhitelistEngine: XCTestCase {
    func testExactAndWildcardMatchingAcrossScopes() {
        let rules = [
            WhitelistRule(profileId: "p1", scope: .class, pattern: "AppDelegate", isWildcard: false),
            WhitelistRule(profileId: "p1", scope: .class, pattern: "Orchard*", isWildcard: true),
            WhitelistRule(profileId: "p1", scope: .method, pattern: "*Handler", isWildcard: true),
            WhitelistRule(profileId: "p1", scope: .property, pattern: "user*Id", isWildcard: true),
            WhitelistRule(profileId: "p1", scope: .string, pattern: "2 * 3", isWildcard: false),
            WhitelistRule(profileId: "p1", scope: .file, pattern: "Info.plist", isWildcard: false),
            WhitelistRule(profileId: "p1", scope: .dir, pattern: "Pods", isWildcard: false),
            WhitelistRule(profileId: "p1", scope: .resource, pattern: "*.cer", isWildcard: true)
        ]

        let engine = WhitelistEngine(rules: rules)

        // Exact & scope isolation
        XCTAssertTrue(engine.isWhitelisted("AppDelegate", scope: .class))
        XCTAssertFalse(engine.isWhitelisted("AppDelegate", scope: .method))
        XCTAssertFalse(engine.isWhitelisted("SceneDelegate", scope: .class))

        // Wildcards
        XCTAssertTrue(engine.isWhitelisted("OrchardCatalog", scope: .class))
        XCTAssertTrue(engine.isWhitelisted("Orchard", scope: .class))
        XCTAssertFalse(engine.isWhitelisted("MyOrchard", scope: .class))

        XCTAssertTrue(engine.isWhitelisted("tapHandler", scope: .method))
        XCTAssertFalse(engine.isWhitelisted("tapHandlerExtra", scope: .method))

        XCTAssertTrue(engine.isWhitelisted("userAccountId", scope: .property))
        XCTAssertTrue(engine.isWhitelisted("userId", scope: .property))
        XCTAssertFalse(engine.isWhitelisted("accountId", scope: .property))

        // Literal asterisk when isWildcard == false
        XCTAssertTrue(engine.isWhitelisted("2 * 3", scope: .string))
        XCTAssertFalse(engine.isWhitelisted("2 + 3", scope: .string))

        // Regex metacharacters escaped in glob
        XCTAssertTrue(engine.isWhitelisted("root.cer", scope: .resource))
        XCTAssertFalse(engine.isWhitelisted("rootXcer", scope: .resource))

        // Path and symbol helpers
        XCTAssertTrue(engine.isPathWhitelisted("Pods/AFNetworking/AFHTTPSessionManager.m"))
        XCTAssertTrue(engine.isPathWhitelisted("Resources/Info.plist"))
        XCTAssertTrue(engine.isPathWhitelisted("Certs/prod.cer"))
        XCTAssertFalse(engine.isPathWhitelisted("Sources/OrchardCatalog.m"))

        XCTAssertTrue(engine.isSymbolWhitelisted(name: "OrchardLedger", kind: .class))
        XCTAssertTrue(engine.isSymbolWhitelisted(name: "CustomClass", kind: .class, sourceFile: "Pods/Lib/CustomClass.swift"))
        XCTAssertFalse(engine.isSymbolWhitelisted(name: "CustomClass", kind: .class, sourceFile: "Sources/CustomClass.swift"))
    }
}
