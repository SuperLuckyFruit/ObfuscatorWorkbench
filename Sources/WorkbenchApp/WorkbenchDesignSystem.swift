import AppKit
import SwiftUI
import WorkbenchModels

// MARK: - Spacing & Radius Tokens

enum WorkbenchSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
}

enum WorkbenchRadius {
    static let pill: CGFloat = 999
    static let control: CGFloat = 6
    static let card: CGFloat = 10
    static let hero: CGFloat = 16
}

// MARK: - Appearance Mode

enum AppAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .system: return "appearance.system"
        case .light: return "appearance.light"
        case .dark: return "appearance.dark"
        }
    }

    var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func toggleTarget(system: ColorScheme) -> Self {
        (colorScheme ?? system) == .dark ? .light : .dark
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    func localizedTitle(in language: AppLanguage) -> String {
        L10n.tr(titleKey, language)
    }

    static func parse(_ raw: String) -> AppAppearanceMode? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "system", "auto", "default":
            return .system
        case "light", "aqua":
            return .light
        case "dark", "darkaqua", "dark_aqua":
            return .dark
        default:
            return nil
        }
    }
}

/// AppKit owns the window appearance. SwiftUI and its hosted controls inherit it.
@MainActor
@Observable
final class WorkbenchAppearance {
    static let defaultsKey = "ObfuscatorWorkbench.appearance"
    private let defaults: UserDefaults
    private(set) var mode: AppAppearanceMode
    @ObservationIgnored private var pending = false

    init(defaults: UserDefaults = .standard,
         override: String? = ProcessInfo.processInfo.environment["OBF_WORKBENCH_APPEARANCE"]) {
        self.defaults = defaults
        mode = override.flatMap(AppAppearanceMode.parse)
            ?? defaults.string(forKey: Self.defaultsKey).flatMap(AppAppearanceMode.parse)
            ?? .system
    }

    var selection: Binding<AppAppearanceMode> {
        Binding(get: { self.mode }, set: { self.select($0) })
    }

    func select(_ newMode: AppAppearanceMode) {
        // A launch override is temporary until the user explicitly picks a mode.
        if defaults.string(forKey: Self.defaultsKey) != newMode.rawValue {
            defaults.set(newMode.rawValue, forKey: Self.defaultsKey)
        }
        guard newMode != mode else { return }
        mode = newMode
        // Let the current menu or view transaction finish. Several choices during
        // the same turn require only one update, using the most recent selection.
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            self.apply()
        }
    }

    func apply() {
        let desired = mode.nsAppearance
        guard NSApp.appearance?.name != desired?.name else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            NSApp.appearance = desired
        }
    }
}

// MARK: - Adaptive Semantic Theme

enum WorkbenchTheme {
    static func adaptiveColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    static func adaptiveColor(_ day: UInt32, _ night: UInt32,
                              dayAlpha: CGFloat = 1, nightAlpha: CGFloat = 1) -> NSColor {
        func rgb(_ hex: UInt32, _ opacity: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: opacity)
        }
        return adaptiveColor(light: rgb(day, dayAlpha), dark: rgb(night, nightAlpha))
    }

    private static func surface(_ day: UInt32, _ night: UInt32) -> Color {
        Color(nsColor: adaptiveColor(day, night))
    }

    static let canvasBackground = surface(0xF5F8F9, 0x141617)
    static let windowBackground = canvasBackground
    static let cardSurface = surface(0xFFFFFF, 0x1D1F21)
    static let cardHeaderSurface = surface(0xF6F8F9, 0x24272A)
    static let elevatedSurface = surface(0xE6ECEE, 0x303437)
    static let statusBarSurface = elevatedSurface
    static let subtleFill = surface(0xF3F6F7, 0x282C2E)
    static let hairlineBorder = surface(0xDFE7EA, 0x363B3D)
    static let strongBorder = surface(0xC7D2D7, 0x51585B)
    static let specularHighlight = hairlineBorder
    static let codeBackground = surface(0xF7F9FA, 0x181B1D)
    static let ink = surface(0x161B1D, 0xF2F6F7)
    static let muted = surface(0x536269, 0xB2BEC3)
    static let primaryButton = surface(0x192326, 0xEEF4F5)
    static let output = surface(0xE8F4F6, 0x1D373D)
    static let brandIndigo = surface(0x146A7D, 0x74D9EC)
    static let telemetryCyan = brandIndigo
    static let accentPurple = surface(0x5A5190, 0xC0BBF6)
    static let statusSuccess = surface(0x087550, 0x61D7AA)
    static let statusWarning = surface(0x945409, 0xFFBC68)
    static let statusDanger = surface(0xB13032, 0xFF9292)
    static let statusNeutral = muted
}

// MARK: - Visual Asset Catalog

enum WorkbenchAsset: String, CaseIterable, Sendable {
    // Brand & Heroes
    case appLogo = "Brand/app_logo.png"
    case heroWorkbenchOnboarding = "Heroes/hero_workbench_onboarding.png"
    case heroPipelineOverview = "Heroes/hero_pipeline_overview.png"

    // Empty States
    case emptyProjectWorkspace = "EmptyStates/empty_project_workspace.png"
    case emptySymbolScan = "EmptyStates/empty_symbol_scan.png"
    case emptyAuditReport = "EmptyStates/empty_audit_report.png"
    case emptySnapshotsWhitelist = "EmptyStates/empty_snapshots_whitelist.png"

    // Pipeline Stages — Source Obfuscation
    case stageSourceScan = "PipelineStages/stage_source_scan.png"
    case stageSourcePlan = "PipelineStages/stage_source_plan.png"
    case stageSourceTransform = "PipelineStages/stage_source_transform.png"
    case stageSourceStructure = "PipelineStages/stage_source_structure.png"
    case stageSourceVerify = "PipelineStages/stage_source_verify.png"

    // Pipeline Stages — IPA Obfuscation
    case stageIpaUnpack = "PipelineStages/stage_ipa_unpack.png"
    case stageIpaMapping = "PipelineStages/stage_ipa_mapping.png"
    case stageIpaMacho = "PipelineStages/stage_ipa_macho.png"
    case stageIpaResources = "PipelineStages/stage_ipa_resources.png"
    case stageIpaCodesign = "PipelineStages/stage_ipa_codesign.png"

    // Pipeline Stages — Xcode Build & Export
    case stageBuildPrepare = "PipelineStages/stage_build_prepare.png"
    case stageBuildArchive = "PipelineStages/stage_build_archive.png"
    case stageBuildExport = "PipelineStages/stage_build_export.png"
    case stageBuildVerify = "PipelineStages/stage_build_verify.png"

    var relativePath: String { rawValue }

    var sfSymbolFallback: String {
        switch self {
        case .appLogo: return "cube.transparent"
        case .heroWorkbenchOnboarding: return "shippingbox.and.arrow.backward.fill"
        case .heroPipelineOverview: return "gearshape.2.fill"
        case .emptyProjectWorkspace: return "folder.badge.plus"
        case .emptySymbolScan: return "magnifyingglass.circle"
        case .emptyAuditReport: return "checkmark.shield"
        case .emptySnapshotsWhitelist: return "clock.arrow.circlepath"
        case .stageSourceScan: return "doc.text.magnifyingglass"
        case .stageSourcePlan: return "list.bullet.rectangle"
        case .stageSourceTransform: return "chevron.left.forwardslash.chevron.right"
        case .stageSourceStructure: return "cube.transparent"
        case .stageSourceVerify: return "checkmark.seal"
        case .stageIpaUnpack: return "shippingbox"
        case .stageIpaMapping: return "arrow.left.arrow.right.square"
        case .stageIpaMacho: return "cpu"
        case .stageIpaResources: return "photo.stack"
        case .stageIpaCodesign: return "signature"
        case .stageBuildPrepare: return "checklist"
        case .stageBuildArchive: return "hammer"
        case .stageBuildExport: return "square.and.arrow.up.on.square"
        case .stageBuildVerify: return "checkmark.shield"
        }
    }

    static func fromPipelineAssetName(_ assetName: String) -> WorkbenchAsset? {
        let normalized = assetName.hasSuffix(".png") ? assetName : "\(assetName).png"
        return Self.allCases.first { asset in
            asset.rawValue == normalized || asset.rawValue == "PipelineStages/\(normalized)"
        }
    }
}

@MainActor
enum WorkbenchImageCatalog {
    private static var cache: [WorkbenchAsset: NSImage] = [:]

    static func nsImage(for asset: WorkbenchAsset) -> NSImage? {
        if let cached = cache[asset] {
            return cached
        }
        guard let url = ResourceLocator.optionalVisualAssetURL(named: asset.relativePath),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        cache[asset] = image
        return image
    }

    static func image(for asset: WorkbenchAsset) -> Image? {
        guard let nsImage = nsImage(for: asset) else { return nil }
        return Image(nsImage: nsImage)
    }

    @ViewBuilder
    static func assetOrSymbol(
        _ asset: WorkbenchAsset,
        size: CGFloat? = nil,
        symbolColor: Color = WorkbenchTheme.brandIndigo
    ) -> some View {
        if let image = image(for: asset) {
            if let size {
                image
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                image
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
        } else {
            Image(systemName: asset.sfSymbolFallback)
                .font(.system(size: (size ?? 32) * 0.65, weight: .medium))
                .foregroundStyle(symbolColor)
                .frame(width: size, height: size)
        }
    }
}
