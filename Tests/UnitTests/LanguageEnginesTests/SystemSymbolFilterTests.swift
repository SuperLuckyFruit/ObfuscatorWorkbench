import XCTest
import WorkbenchModels
@testable import LanguageEngines

final class LanguageEnginesTests_SystemSymbolFilter: XCTestCase {
    func testLoadsSystemSymbolListsAndProtectsAppleSymbols() throws {
        let filter = try SystemSymbolFilter.loadDefault()

        XCTAssertTrue(filter.objcClasses.contains("UIViewController"))
        XCTAssertTrue(filter.objcClasses.contains("NSObject"))
        XCTAssertTrue(filter.objcSelectors.contains("initWithFrame:"))
        XCTAssertTrue(filter.objcSelectors.contains("attributes"))
        XCTAssertTrue(filter.swiftSymbols.contains("Codable"))
        XCTAssertTrue(filter.swiftSymbols.contains("String"))

        // Critical Apple system parameter labels & selectors must never be mis-renamed
        XCTAssertTrue(filter.isSystemSelector("attributes:"))
        XCTAssertTrue(filter.isSystemSelector("forKey:"))
        XCTAssertTrue(filter.isSystemSelector("init"))
        XCTAssertTrue(filter.isSystemSelector("dealloc"))
        XCTAssertTrue(filter.isSystemSelector("application:didFinishLaunchingWithOptions:"))
        XCTAssertTrue(filter.isSystemSymbol("UIViewController", language: .objc))
        XCTAssertTrue(filter.isSystemSymbol("WKWebView", language: .swift))
        XCTAssertTrue(filter.isSystemSymbol("CodingKeys", language: .swift))

        // Business symbols must NOT be filtered as system symbols
        XCTAssertFalse(filter.isSystemSymbol("OrchardCatalog", language: .objc))
        XCTAssertFalse(filter.isSystemSelector("countOrchardPebbles:"))
        XCTAssertFalse(filter.isSystemSymbol("OrchardCrate", language: .swift))
        XCTAssertFalse(filter.isSystemSymbol("pearCount", language: .swift))

        // 3rd-party SDK prefix detection
        XCTAssertEqual(filter.detectThirdPartySDKPrefix(for: "AFHTTPSessionManager"), "AFHTTPSessionManager")
        XCTAssertEqual(filter.detectThirdPartySDKPrefix(for: "SDWebImageDownloader"), "SDWebImage")
    }
}
