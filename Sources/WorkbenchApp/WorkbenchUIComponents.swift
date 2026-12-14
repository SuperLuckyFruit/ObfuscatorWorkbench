import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchModels

// MARK: - Plain-Language Page Guide Banner

struct WorkbenchPageGuideBanner<Accessory: View>: View {
    let text: String
    var systemImage: String = "lightbulb.fill"
    @ViewBuilder let accessory: () -> Accessory

    init(
        text: String,
        systemImage: String = "lightbulb.fill",
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.text = text
        self.systemImage = systemImage
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .center, spacing: WorkbenchSpacing.sm) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(WorkbenchTheme.brandIndigo)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            accessory()
        }
        .padding(.horizontal, WorkbenchSpacing.md)
        .padding(.vertical, 8)
        .background(WorkbenchTheme.brandIndigo.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                .strokeBorder(WorkbenchTheme.brandIndigo.opacity(0.22), lineWidth: 0.75)
        )
    }
}

// MARK: - Section icon

struct SectionIcon: View {
    let systemImage: String
    var tint: Color = WorkbenchTheme.brandIndigo
    var size: CGFloat = 28
    var isProminent: Bool = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: min(19, size * 0.61), weight: .medium))
            .foregroundStyle(isProminent ? WorkbenchTheme.brandIndigo : tint)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct FeatureToggleTile: View {
    let title: String
    @Binding var isOn: Bool
    var tint: Color = WorkbenchTheme.brandIndigo

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
        .tint(WorkbenchTheme.brandIndigo)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .padding(.horizontal, 6)
    }
}

struct InspectorFieldBox<Content: View>: View {
    let label: String
    var systemImage: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            content()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkbenchTheme.elevatedSurface.opacity(0.42))
        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
        )
    }
}

// MARK: - Checkerboard Backdrop (Transparency Grid for Image Assets)

struct CheckerboardBackdrop: View {
    var tileSize: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let cols = Int(ceil(size.width / tileSize))
            let rows = Int(ceil(size.height / tileSize))
            for r in 0..<rows {
                for c in 0..<cols where (r + c).isMultiple(of: 2) {
                    let rect = CGRect(
                        x: CGFloat(c) * tileSize,
                        y: CGFloat(r) * tileSize,
                        width: tileSize,
                        height: tileSize
                    )
                    context.fill(Path(rect), with: .color(Color.primary.opacity(0.05)))
                }
            }
        }
        .background(WorkbenchTheme.codeBackground)
    }
}

// MARK: - ImHex 22pt Code Inspector Footer Bar

struct CodeInspectorFooterBar: View {
    let languageHint: String?
    let text: String
    var highlightedLine: Int? = nil

    private var lineCount: Int {
        guard !text.isEmpty else { return 0 }
        return text.reduce(1) { $0 + ($1 == "\n" ? 1 : 0) }
    }

    private var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file)
    }

    var body: some View {
        HStack(spacing: 10) {
            Text("UTF-8")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)

            if let lang = languageHint, !lang.isEmpty {
                Rectangle()
                    .fill(WorkbenchTheme.hairlineBorder)
                    .frame(width: 1, height: 10)
                Text(lang.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(WorkbenchTheme.telemetryCyan)
            }

            Spacer(minLength: 4)

            if let line = highlightedLine {
                Text("LN \(line)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(WorkbenchTheme.brandIndigo)
                Rectangle()
                    .fill(WorkbenchTheme.hairlineBorder)
                    .frame(width: 1, height: 10)
            }

            Text("\(lineCount) LINES")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)

            Rectangle()
                .fill(WorkbenchTheme.hairlineBorder)
                .frame(width: 1, height: 10)

            Text(formattedBytes)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, WorkbenchSpacing.md)
        .frame(height: 22)
        .background(WorkbenchTheme.statusBarSurface)
        .overlay(
            Rectangle()
                .fill(WorkbenchTheme.hairlineBorder)
                .frame(height: 1),
            alignment: .top
        )
    }
}

// MARK: - ImHex Recessed Search Field

struct RecessedSearchField: View {
    let placeholder: String
    @Binding var text: String
    var minWidth: CGFloat = 150
    var maxWidth: CGFloat? = 240

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.callout)
                .frame(minWidth: minWidth, maxWidth: maxWidth ?? .infinity)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(WorkbenchTheme.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
        )
    }
}

// MARK: - Status Pill

struct StatusPill: View {
    enum Tone {
        case success
        case warning
        case danger
        case accent
        case info
        case purple
        case neutral

        var foreground: Color {
            switch self {
            case .success: return WorkbenchTheme.statusSuccess
            case .warning: return WorkbenchTheme.statusWarning
            case .danger: return WorkbenchTheme.statusDanger
            case .accent: return WorkbenchTheme.brandIndigo
            case .info: return WorkbenchTheme.telemetryCyan
            case .purple: return WorkbenchTheme.accentPurple
            case .neutral: return WorkbenchTheme.statusNeutral
            }
        }

        var background: Color {
            switch self {
            case .success: return WorkbenchTheme.statusSuccess.opacity(0.13)
            case .warning: return WorkbenchTheme.statusWarning.opacity(0.14)
            case .danger: return WorkbenchTheme.statusDanger.opacity(0.13)
            case .accent: return WorkbenchTheme.brandIndigo.opacity(0.14)
            case .info: return WorkbenchTheme.telemetryCyan.opacity(0.13)
            case .purple: return WorkbenchTheme.accentPurple.opacity(0.14)
            case .neutral: return Color.secondary.opacity(0.11)
            }
        }

        var border: Color {
            switch self {
            case .success: return WorkbenchTheme.statusSuccess.opacity(0.30)
            case .warning: return WorkbenchTheme.statusWarning.opacity(0.32)
            case .danger: return WorkbenchTheme.statusDanger.opacity(0.30)
            case .accent: return WorkbenchTheme.brandIndigo.opacity(0.32)
            case .info: return WorkbenchTheme.telemetryCyan.opacity(0.30)
            case .purple: return WorkbenchTheme.accentPurple.opacity(0.32)
            case .neutral: return Color.secondary.opacity(0.22)
            }
        }
    }

    let text: String
    var systemImage: String? = nil
    var tone: Tone = .neutral
    var isMonospaced: Bool = false
    var showDot: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage { Image(systemName: systemImage) } else if showDot { Circle().frame(width: 5, height: 5) }
            Text(text)
                .font(isMonospaced ? .system(size: 12, design: .monospaced) : .system(size: 12, weight: .medium))
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .foregroundStyle(tone.foreground)
        .help(text)
    }
}

struct WorkbenchCard<HeaderAccessory: View, Content: View>: View {
    let title: String
    var systemImage: String? = nil
    var accentTone: StatusPill.Tone? = nil
    @ViewBuilder let headerAccessory: () -> HeaderAccessory
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        systemImage: String? = nil,
        accentTone: StatusPill.Tone? = nil,
        @ViewBuilder headerAccessory: @escaping () -> HeaderAccessory = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accentTone = accentTone
        self.headerAccessory = headerAccessory
        self.content = content
    }

    private var iconTint: Color {
        accentTone?.foreground ?? WorkbenchTheme.brandIndigo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let systemImage { Image(systemName: systemImage).foregroundStyle(iconTint) }
                Text(title).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                headerAccessory()
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkbenchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(WorkbenchTheme.hairlineBorder))
    }
}

struct WorkbenchEmptyStateView: View {
    let asset: WorkbenchAsset
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var actionSystemImage: String = "sparkles"
    var action: (() -> Void)? = nil

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: WorkbenchSpacing.md) {
                    Image(systemName: asset.sfSymbolFallback)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(WorkbenchTheme.brandIndigo)
                        .accessibilityHidden(true)

                    VStack(spacing: 6) {
                        Text(title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)

                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 440)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let actionTitle, let action {
                        Button(action: action) {
                            Label(actionTitle, systemImage: actionSystemImage)
                                .padding(.horizontal, WorkbenchSpacing.xs)
                        }
                        .buttonStyle(DeskButtonStyle(.primary))
                        .controlSize(.regular)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.top, WorkbenchSpacing.xs)
                    }
                }
                .padding(WorkbenchSpacing.xl)
                .frame(maxWidth: .infinity, minHeight: max(proxy.size.height, 260), alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Summary metrics

struct MetricTileCard: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    let systemImage: String
    var tone: StatusPill.Tone = .accent
    var isSelected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(WorkbenchTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(.system(size: 18, weight: .semibold)).monospacedDigit()
                .foregroundStyle(WorkbenchTheme.ink)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.system(size: 12)).foregroundStyle(WorkbenchTheme.muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? WorkbenchTheme.output : WorkbenchTheme.subtleFill,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? tone.foreground : .clear))
    }
}

// MARK: - Wrapping controls

struct WorkbenchFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let isMinWidthProbe = (proposal.width != nil && proposal.width! <= 40)
        let maxWidth: CGFloat =
            isMinWidthProbe
            ? .greatestFiniteMagnitude
            : (proposal.width ?? .greatestFiniteMagnitude)
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                usedWidth = max(usedWidth, currentX - horizontalSpacing)
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        if currentX > 0 {
            usedWidth = max(usedWidth, currentX - horizontalSpacing)
        }
        let finalWidth = isMinWidthProbe ? (proposal.width ?? 0) : min(maxWidth, usedWidth)
        return CGSize(width: finalWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct WorkbenchSegmentedTabStrip<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let label: (Tab) -> String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 3) {
                tabButtons
            }
            .padding(3)
            .background(WorkbenchTheme.codeBackground)
            .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                    .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
            )

            WorkbenchFlowLayout(horizontalSpacing: 3, verticalSpacing: 3) {
                tabButtons
            }
            .padding(3)
            .background(WorkbenchTheme.codeBackground)
            .clipShape(RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: WorkbenchRadius.control, style: .continuous)
                    .strokeBorder(WorkbenchTheme.hairlineBorder, lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private var tabButtons: some View {
        ForEach(tabs, id: \.self) { tab in
            let isSelected = selection == tab
            Button {
                selection = tab
            } label: {
                Text(label(tab))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? WorkbenchTheme.ink : WorkbenchTheme.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? WorkbenchTheme.cardSurface : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isSelected ? WorkbenchTheme.brandIndigo.opacity(0.42) : Color.clear,
                                lineWidth: 0.9
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
}
