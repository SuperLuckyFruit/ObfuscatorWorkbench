import SwiftUI
import WorkbenchModels

struct DeskButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, link, danger }
    var kind: Kind
    var compact: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @State private var hovered = false

    init(_ kind: Kind = .secondary, compact: Bool = false) {
        self.kind = kind
        self.compact = compact
    }

    func makeBody(configuration: Configuration) -> some View {
        let small = compact || size == .small || size == .mini
        let filled = kind == .primary || kind == .danger
        let ink =
            kind == .primary
            ? WorkbenchTheme.canvasBackground
            : kind == .link
                ? WorkbenchTheme.brandIndigo
                : kind == .quiet ? WorkbenchTheme.muted : kind == .danger ? WorkbenchTheme.cardSurface : WorkbenchTheme.ink
        let bg =
            kind == .primary
            ? WorkbenchTheme.primaryButton
            : kind == .danger
                ? WorkbenchTheme.statusDanger
                : configuration.isPressed
                    ? WorkbenchTheme.elevatedSurface
                    : hovered ? WorkbenchTheme.subtleFill : kind == .secondary ? WorkbenchTheme.cardSurface : Color.clear
        configuration.label
            .font(.system(size: small ? 12 : 13, weight: filled ? .semibold : .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, kind == .link ? 3 : small ? 9 : 13)
            .frame(minHeight: small ? 28 : 34)
            .background(bg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6).strokeBorder(
                    kind == .secondary ? WorkbenchTheme.strongBorder : .clear)
            )
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : filled && configuration.isPressed ? 0.65 : filled && hovered ? 0.87 : 1)
            .onHover { hovered = $0 }
    }
}

struct DeskInputStyle: TextFieldStyle {
    @FocusState private var focused: Bool
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(WorkbenchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(focused ? WorkbenchTheme.brandIndigo : WorkbenchTheme.strongBorder, lineWidth: focused ? 1.5 : 1))
    }
}

struct DeskSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack {
                Capsule()
                    .fill(configuration.isOn ? WorkbenchTheme.brandIndigo : WorkbenchTheme.strongBorder)
                    .frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(WorkbenchTheme.cardSurface).padding(3)
                    }
            }
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

struct DeskHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 23, weight: .semibold))
                .tracking(-0.4)
                .lineLimit(1).truncationMode(.middle).help(title)
                .accessibilityAddTraits(.isHeader)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.system(size: 14)).foregroundStyle(WorkbenchTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct DeskRow<Accessory: View>: View {
    let title: String
    var detail: String = ""
    var isPath = false
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(2).truncationMode(.middle).help(title)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13)).foregroundStyle(WorkbenchTheme.muted)
                        .lineLimit(isPath ? 1 : nil).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true).help(detail)
                }
            }
            Spacer(minLength: 0)
            accessory().layoutPriority(1)
        }
        .padding(.vertical, 13)
        .frame(minHeight: 60)
        .overlay(alignment: .bottom) { Rectangle().fill(WorkbenchTheme.hairlineBorder).frame(height: 1) }
    }
}

struct DeskNote: View {
    let text: String
    var tone: StatusPill.Tone = .info

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: tone == .warning || tone == .danger ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(tone.foreground)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tone.foreground.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct DeskFeedback: View {
    @Bindable var viewModel: WorkbenchViewModel

    var body: some View {
        if let message = viewModel.errorMessage ?? viewModel.statusMessage {
            let isError = viewModel.errorMessage != nil
            let color = isError ? WorkbenchTheme.statusDanger : WorkbenchTheme.statusSuccess
            HStack(spacing: 9) {
                Image(systemName: isError ? "exclamationmark.triangle" : "checkmark.circle").foregroundStyle(color)
                Text(message).font(.system(size: 13)).lineLimit(3)
                    .textSelection(.enabled).help(message)
                Spacer(minLength: 4)
                if isError {
                    if viewModel.canReselectInput {
                        Button(viewModel.tr("desk.reselect")) { Task { await viewModel.reselectInput() } }
                            .buttonStyle(DeskButtonStyle(.link, compact: true))
                    }
                    Button(viewModel.tr("common.copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.redacted(message), forType: .string)
                    }.buttonStyle(DeskButtonStyle(.quiet, compact: true))
                }
                Button {
                    viewModel.clearAlerts()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(DeskButtonStyle(.quiet, compact: true))
                .accessibilityLabel(viewModel.tr("common.dismiss"))
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(color.opacity(0.08))
            .task(id: message) {
                guard !isError else { return }
                do {
                    try await Task.sleep(for: .seconds(4))
                    if viewModel.statusMessage == message { viewModel.statusMessage = nil }
                } catch {}
            }
        }
    }
}

struct DeskNavRow: View {
    var name: String
    var icon: String
    var selected: Bool
    var recent = false
    var action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 15)).frame(width: 18)
                Text(name).font(.system(size: recent ? 13 : 14, weight: selected ? .semibold : .medium))
                    .lineLimit(recent ? 1 : 2).truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(selected ? (recent ? WorkbenchTheme.brandIndigo : WorkbenchTheme.ink) : WorkbenchTheme.muted)
            .padding(.horizontal, 12)
            .frame(height: recent ? 36 : 39)
            .background(
                selected && !recent ? WorkbenchTheme.elevatedSurface : hovered ? WorkbenchTheme.ink.opacity(0.045) : .clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
