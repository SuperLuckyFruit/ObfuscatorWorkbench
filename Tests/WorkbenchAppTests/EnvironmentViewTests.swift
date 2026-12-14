import AppKit
import ProfileStore
import SwiftUI
import WorkbenchModels
import XCTest
@testable import WorkbenchApp

@MainActor
final class EnvironmentViewTests: XCTestCase {
    @MainActor private final class Fixture {
        let candidate = "/Applications/Xcode.app/Contents/Developer"
        var calls = 0
        func scan(_ directory: String?) -> EnvironmentReport {
            calls += 1
            if let directory {
                return .init(available: Set(EnvironmentTool.allCases).subtracting([.jsCLI]),
                             developerDirectory: directory, xcodeVersion: "27.2")
            }
            return .init(available: EnvironmentTool.system.union(EnvironmentTool.standalone),
                         developerDirectory: "/Library/Developer/CommandLineTools", repairDirectory: candidate)
        }
    }

    func testUploadPageChecksBeforeSelectionAndButtonsRepairAndRecheck() async throws {
        let app = NSApplication.shared
        let suite = "EnvironmentViewTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = Fixture()
        let monitor = EnvironmentMonitor(defaults: defaults, scan: { await fixture.scan($0) },
                                         verify: { $0 == "/Applications/Xcode.app/Contents/Developer" })
        let model = WorkbenchViewModel(database: try ProfileDatabase.inMemory(), environment: monitor)
        model.selectedSection = .ipaUpload
        let size = CGSize(width: 1080, height: 680)
        let origin = CGPoint(x: -12000, y: -12000)
        let window = NSWindow(contentRect: CGRect(origin: origin, size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: MainContentView(viewModel: model).frame(width: size.width, height: size.height))
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        window.setFrameOrigin(origin)
        defer { window.close() }

        func waitFor(_ condition: () -> Bool, line: UInt = #line) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                try await Task.sleep(for: .milliseconds(30))
                host.layoutSubtreeIfNeeded()
            } while !condition() && ContinuousClock.now < deadline
            XCTAssertTrue(condition(), line: line)
        }
        func click(_ x: CGFloat, _ top: CGFloat) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: size.height - top),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                app.sendEvent(event)
            }
        }
        try await waitFor { monitor.report != nil && !monitor.checking }
        XCTAssertEqual(model.uploadBackend, .direct)
        XCTAssertTrue(model.currentUploadReady)
        try click(1000, 101)
        try await waitFor { model.uploadBackend == .altool }
        XCTAssertFalse(model.currentUploadReady)
        XCTAssertEqual(monitor.statusKey, "env.clt")
        XCTAssertTrue(model.uploadIPAPath.isEmpty)
        try click(1000, 203)
        try await waitFor { monitor.canUpload }
        XCTAssertEqual(monitor.directory, fixture.candidate)
        let previous = fixture.calls
        try click(1000, 166)
        try await waitFor { fixture.calls > previous && !monitor.checking }
        XCTAssertEqual(monitor.statusKey, "env.ready")
        XCTAssertNil(monitor.noticeKey)
        XCTAssertNil(model.lastIPAUploadResult)
    }
}
