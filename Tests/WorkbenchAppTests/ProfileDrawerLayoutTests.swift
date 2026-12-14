import AppKit
import ProfileStore
import SwiftUI
import WorkbenchModels
import XCTest

@testable import WorkbenchApp

@MainActor
final class ProfileDrawerLayoutTests: XCTestCase {
    func testProfileDrawerHasNoDividerAcrossItsMiddle() throws {
        _ = NSApplication.shared
        let model = WorkbenchViewModel(database: try ProfileDatabase.inMemory())
        let project = ProjectWorkspace(id: "sample", name: "Sample.ipa", rootPath: "/example/Sample.ipa",
                                       projectKind: .ipaOnly, createdAt: 0, updatedAt: 0)
        let profile = ObfuscationProfile(id: "prof-sample", projectId: project.id, name: "prof-sample", channel: .ipa)
        model.projects = [project]
        model.selectedProjectId = project.id
        model.profiles = [profile]
        model.selectedProfileId = profile.id
        model.openProfileEditor()
        XCTAssertTrue(model.showProfileEditor)

        // The 1440 × 920 window has 891 points of content below the title bar.
        let size = CGSize(width: 1440, height: 891)
        let host = NSHostingView(rootView: MainContentView(viewModel: model)
            .preferredColorScheme(.light)
            .frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)

        // The drawer's side padding should be uninterrupted, even next to a row separator.
        let middle = bitmap.pixelsHigh / 2
        let inset = Int(20 * CGFloat(bitmap.pixelsWide) / size.width)
        let x = bitmap.pixelsWide - inset
        let background = try XCTUnwrap(bitmap.colorAt(x: x, y: middle - 6))
        XCTAssertNotEqual(background, bitmap.colorAt(x: inset, y: middle - 6), "Expected a drawer over a dimmed window")
        for y in (middle - 3)...(middle + 3) {
            XCTAssertEqual(bitmap.colorAt(x: x, y: y), background, "Unexpected drawer divider at row \(y)")
        }
    }
}
