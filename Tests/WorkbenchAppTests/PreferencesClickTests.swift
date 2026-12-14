import AppKit
import ProfileStore
import SwiftUI
import WorkbenchModels
import XCTest

@testable import WorkbenchApp

@MainActor
final class PreferencesClickTests: XCTestCase {
    func testPanelDismissesWithoutSwallowingClicks() throws {
        let app = NSApplication.shared
        let initial = app.appearance
        let suite = "PreferencesClickTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.appearance = initial
            defaults.removePersistentDomain(forName: suite)
        }
        let model = WorkbenchViewModel(database: try ProfileDatabase.inMemory())
        let appearance = WorkbenchAppearance(defaults: defaults, override: "light")
        let size = CGSize(width: 1080, height: 680)
        let host = NSHostingView(rootView: MainContentView(viewModel: model, appearanceMode: appearance.selection)
            .frame(width: size.width, height: size.height))
        let origin = CGPoint(x: -12000, y: -12000)
        let window = NSWindow(contentRect: CGRect(origin: origin, size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        window.setFrameOrigin(origin)
        defer { window.close() }

        func panelIsOpen(in view: NSView) -> Bool {
            if view is PreferencesClickBoundary.BoundaryView { return true }
            for child in view.subviews where panelIsOpen(in: child) { return true }
            return false
        }

        // Route both phases through this test application's own window. This also
        // exercises the local monitor, unlike calling a button action directly.
        func click(_ x: CGFloat, _ y: CGFloat, opens: Bool = false, line: UInt = #line) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                app.sendEvent(event)
            }
            let deadline = Date().addingTimeInterval(1)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                host.layoutSubtreeIfNeeded()
            } while panelIsOpen(in: host) != opens && Date() < deadline
            XCTAssertEqual(panelIsOpen(in: host), opens, "Click at \(x), \(y)", line: line)
        }

        host.layoutSubtreeIfNeeded()
        for (x, y) in [(100.0, 32.0), (800, 120), (100, 357), (25, 87), (15, 110), (100, 55)] {
            try click(100, 32, opens: true)
            try click(x, y)
        }
        try click(100, 32, opens: true)
        try click(100, size.height - 135)
        XCTAssertEqual(model.selectedSection, .auditAndIntegrity)
        try click(100, 32, opens: true)
        try click(size.width - 33, size.height - 26)
        XCTAssertEqual(appearance.mode, .dark)
        for mode: AppAppearanceMode in [.light, .light, .system] {
            try click(100, 32, opens: true)
            try click(100, mode == .system ? 201 : 165)
            XCTAssertEqual(appearance.mode, mode)
        }
    }
}
