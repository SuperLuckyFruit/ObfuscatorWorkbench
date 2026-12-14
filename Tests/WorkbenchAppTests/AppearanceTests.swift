import AppKit
import ProfileStore
import SwiftUI
import WorkbenchModels
import XCTest

@testable import WorkbenchApp

@MainActor
final class AppearanceTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "WorkbenchAppearanceTests." + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    func testLaunchOverrideDoesNotReplaceSavedChoice() throws {
        let defaults = try isolatedDefaults()
        defaults.set("dark", forKey: WorkbenchAppearance.defaultsKey)
        let preferences = WorkbenchAppearance(defaults: defaults, override: "light")
        XCTAssertEqual(preferences.mode, .light)
        XCTAssertEqual(WorkbenchAppearance(defaults: defaults, override: nil).mode, .dark)
        preferences.select(.light)
        XCTAssertEqual(WorkbenchAppearance(defaults: defaults, override: nil).mode, .light)
        defaults.set("unknown", forKey: WorkbenchAppearance.defaultsKey)
        XCTAssertEqual(WorkbenchAppearance(defaults: defaults, override: "unsupported").mode, .system)
    }

    func testTraditionalChineseSelectionPersistsAcrossLaunchesAndRespectsTemporaryOverride() throws {
        let defaults = try isolatedDefaults()
        func launch(_ language: String? = nil) throws -> WorkbenchViewModel {
            WorkbenchViewModel(database: try ProfileDatabase.inMemory(), preferences: defaults,
                               languageOverride: language)
        }
        let savedKey = "ObfuscatorWorkbench.appLanguage"
        defaults.set("zh-Hans", forKey: savedKey)
        let model = try launch()
        XCTAssertEqual(model.appLanguage, .simplifiedChinese)
        model.appLanguage = .traditionalChinese
        XCTAssertEqual(model.tr("menu.language"), "語言")
        XCTAssertEqual(model.tr("section.ipaUpload"), "上傳 IPA")
        XCTAssertEqual(defaults.string(forKey: savedKey), "zh-Hant")
        XCTAssertEqual(try launch("ja").appLanguage, .japanese)
        XCTAssertEqual(try launch().appLanguage, .traditionalChinese)
        model.appLanguage = .simplifiedChinese
        XCTAssertEqual(try launch("zh_TW").appLanguage, .traditionalChinese)
        XCTAssertEqual(try launch().tr("section.ipaUpload"), "上传 IPA")
    }

    func testQuickSwitchUsesEffectiveSystemAppearance() {
        XCTAssertEqual(AppAppearanceMode.system.toggleTarget(system: .light), .dark)
        XCTAssertEqual(AppAppearanceMode.system.toggleTarget(system: .dark), .light)
        XCTAssertEqual(AppAppearanceMode.dark.toggleTarget(system: .light), .light)
        XCTAssertEqual(AppAppearanceMode.light.toggleTarget(system: .dark), .dark)
    }

    func testSwitchesAreDeferredAndTheLastSelectionWins() async throws {
        let app = NSApplication.shared
        let original = app.appearance
        defer { app.appearance = original }
        let preferences = WorkbenchAppearance(defaults: try isolatedDefaults(), override: "light")
        preferences.apply()
        for _ in 0..<20 {
            preferences.selection.wrappedValue = .dark
            preferences.selection.wrappedValue = .system
        }
        preferences.select(.dark)
        XCTAssertEqual(app.appearance?.name, .aqua)
        await nextEvent()
        XCTAssertEqual(app.appearance?.name, .darkAqua)
        preferences.select(.system)
        await nextEvent()
        XCTAssertNil(app.appearance)
        XCTAssertEqual(preferences.mode, .system)
    }

    private func nextEvent() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func testSwitchingDoesNotRebuildOrScrollLongLogs() async throws {
        let app = NSApplication.shared
        let original = app.appearance
        defer { app.appearance = original }
        let preferences = WorkbenchAppearance(defaults: try isolatedDefaults(), override: "light")
        preferences.apply()
        let logs = String(repeating: "[INFO] Sample task completed\n", count: 2_000)
        let host = NSHostingView(rootView: CodeTextViewer(text: logs, highlightLogLevels: true, autoScrollToEnd: true)
            .frame(width: 640, height: 300))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        await nextEvent()
        func findScroll(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.documentView is NSTextView { return scroll }
            for child in view.subviews {
                if let match = findScroll(child) { return match }
            }
            return nil
        }
        let scroll = try XCTUnwrap(findScroll(host))
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        let ruler = try XCTUnwrap(scroll.verticalRulerView as? LineNumberRulerView)
        let storage = try XCTUnwrap(text.textStorage)
        let token = NSAttributedString.Key("AppearanceTestMarker")
        let selection = NSRange(location: 225, length: 7)
        storage.addAttribute(token, value: "intact", range: selection)
        text.setSelectedRange(selection)
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: 90))
        let start = scroll.contentView.bounds.origin
        XCTAssertGreaterThan(start.y, 0)
        for mode: AppAppearanceMode in [.dark, .light, .dark, .system] {
            preferences.select(mode)
            await nextEvent()
            host.layoutSubtreeIfNeeded()
            await nextEvent()
            let dark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if mode != .system { XCTAssertEqual(dark, mode == .dark) }
            XCTAssertEqual(ruler.isDark, dark)
            XCTAssertEqual(storage.attribute(token, at: selection.location, effectiveRange: nil) as? String, "intact")
            XCTAssertEqual(text.selectedRange(), selection)
            XCTAssertEqual(scroll.contentView.bounds.minY, start.y, accuracy: 1)
            let ink = try XCTUnwrap(storage.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor)
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                let foreground = ink.usingColorSpace(.sRGB)?.redComponent ?? -1
                let background = text.backgroundColor.usingColorSpace(.sRGB)?.redComponent ?? -1
                XCTAssertGreaterThan(abs(foreground - background), 0.5)
                XCTAssertEqual(background < 0.5, dark)
            }
        }
    }

    func testBundledMarkAndMultiSizeIconCanBeLoaded() throws {
        let mark = try XCTUnwrap(WorkbenchImageCatalog.nsImage(for: .appLogo))
        XCTAssertTrue(mark.isValid)
        let icon = try XCTUnwrap(NSImage(contentsOf: ResourceLocator.appIconURL()))
        let dimensions = Set(icon.representations.map(\.pixelsWide))
        XCTAssertTrue(Set([16, 32, 64, 128, 256, 512, 1024]).isSubset(of: dimensions))
    }
}
