import SwiftUI

// The building blocks of the settings (iOS): one section look, one look per kind of row, one footnote for states. DESIGN.md
// › Settings has the rules; the sheets and pages that settings open use the same blocks.

/// A section of the settings in the look of the list's section heads (`ListHeader`): a bold title over a hairline,
/// rows on the white page. The only way a section title is drawn in Settings.
struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            // The same section head as in the list: bold title over a hairline.
            VStack(alignment: .leading, spacing: Space.s) {
                Text(title)
                    .font(.sectionHeading)
                    .foregroundStyle(Color.accentColor)
                Rectangle().fill(Look.hairline).frame(height: 0.5)
            }
            .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Space.l) {
                content
            }
            .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CardDivider: View {
    var body: some View {
        Rectangle()
            .fill(Look.hairline)
            .frame(height: 0.5)
    }
}

/// A row's title on the left and its control on the right; with the accessibility text sizes the control goes under
/// the title, so neither is cut.
struct SettingsRowLayout<Leading: View, Trailing: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: spacing) {
                leading
                Spacer(minLength: spacing)
                trailing
            }
        }
    }
}

/// A row's title with an optional second line (caption, secondary).
struct SettingsRowTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(title).font(.body)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A switch: the title in Title Case, an optional second line, sky when on.
struct SettingsToggle: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        _isOn = isOn
    }

    var body: some View {
        Group {
            if let subtitle {
                Toggle(isOn: $isOn) { SettingsRowTitle(title: title, subtitle: subtitle) }
            } else {
                Toggle(title, isOn: $isOn)
            }
        }
        .font(.body)
        .tint(Color.brandSky)
    }
}

/// A value that is only shown (secondary).
struct ValueRow: View {
    let title: String
    let value: String

    var body: some View {
        SettingsRowLayout {
            Text(title).font(.body)
        } trailing: {
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// A choice from a menu: the title outside the menu, the chosen option in the accent color.
struct MenuRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    /// The title stays outside the menu: a menu fades its whole label while it is open.
    var body: some View {
        SettingsRowLayout(spacing: Space.s) {
            Text(title).font(.body)
        } trailing: {
            Menu {
                ForEach(options, id: \.value) { option in
                    Button {
                        selection = option.value
                    } label: {
                        if option.value == selection {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: Space.s) {
                    Text(options.first { $0.value == selection }?.title ?? "")
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(Color.accentColor)
                .contentShape(Rectangle())
            }
        }
        .foregroundStyle(.primary)
    }
}

/// What a row that leads somewhere shows: the title, an optional value, the chevron.
struct SettingsLinkLabel: View {
    let title: String
    var value: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.s) {
            // With the accessibility text sizes the value goes under the title; the chevron stays at the end.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title).font(.body).foregroundStyle(.primary)
                    if let value { Text(value).font(.body).foregroundStyle(.secondary) }
                }
                Spacer(minLength: Space.s)
            } else {
                Text(title).font(.body).foregroundStyle(.primary)
                Spacer(minLength: Space.m)
                if let value { Text(value).font(.body).foregroundStyle(.secondary) }
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

/// A row that leads to a page: title, optional value, chevron.
struct SettingsLinkRow: View {
    let title: String
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsLinkLabel(title: title, value: value)
        }
        .buttonStyle(.plain)
    }
}

/// A row that does something: the title, an optional second line, the pill on the right.
struct SettingsActionRow<Control: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var button: Control

    var body: some View {
        SettingsRowLayout {
            SettingsRowTitle(title: title, subtitle: subtitle)
        } trailing: {
            button.buttonStyle(PillButtonStyle())
        }
    }
}

/// The quiet line under a control: a state, a warning or what is wrong (an error in red); never what the control does
/// (owner, 2026-12-03: "Verzichte in den kompletten Settings auf die erklärtexte"; DESIGN.md › Settings).
struct SettingsFootnote: View {
    let text: String
    var isError = false

    init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    var body: some View {
        Text(text)
            .font(.note)
            .foregroundStyle(isError ? AnyShapeStyle(Color.brandDangerText) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A model on the device or in the cloud: its name and where it is, then what can be done (download, a check mark
/// and the trash once it is there, the progress while it comes, Retry after a failure).
struct ModelRow: View {
    let title: String
    let subtitle: String
    let state: ModelManager.State
    /// Shown as a trash button once the model is on the device.
    var onDelete: (() -> Void)?
    /// A long press on the row stops the download while it runs, after asking.
    var onCancel: (() -> Void)?
    let action: () -> Void

    @State private var confirmCancel = false

    private var canCancel: Bool {
        if case .downloading = state { onCancel != nil } else { false }
    }

    var body: some View {
        SettingsRowLayout(spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(.body)
                Text(canCancel ? String(localized: "Press and hold to cancel") : subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if case .failed(let message) = state {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color.brandDangerText)
                        .lineLimit(3)
                }
            }
        } trailing: {
            HStack(spacing: Space.m) { controls }
        }
        .contentShape(Rectangle())
        .gesture(
            LongPressGesture(minimumDuration: 0.6).onEnded { _ in confirmCancel = true },
            including: canCancel ? .all : .subviews
        )
        .accessibilityAction(named: "Cancel Download") { if canCancel { confirmCancel = true } }
        .alert("Cancel Download of \(title)?", isPresented: $confirmCancel) {
            Button("Keep Downloading", role: .cancel) {}
            Button("Cancel Download", role: .destructive) {
                // It may have finished while the question was open: then there is nothing to stop, and the model stays.
                if canCancel { onCancel?() }
            }
        } message: {
            Text("What has been downloaded so far will be deleted.")
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch state {
        case .notInstalled:
            Button("Download", action: action).buttonStyle(PillButtonStyle())
        case .installed, .ready, .loading:
            // On the device. Whether it is in memory yet (loading, ready) is nothing to show here; it is not
            // deleted while it loads.
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.brandSkyText)
            if let onDelete, state != .loading {
                Button(action: onDelete) {
                    Image(systemName: "trash").foregroundStyle(Color.brandDangerText)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete")
            }
        case .downloading(let progress):
            ProgressView(value: progress)
                .tint(Color.brandSky)
                .frame(width: 80)
        case .failed:
            // A normal pill: the failure is said in red above, the way on is not a warning.
            Button("Retry", action: action).buttonStyle(PillButtonStyle())
        }
    }
}

/// Small capsule button: a wash of the color, like the main buttons.
struct PillButtonStyle: ButtonStyle {
    var fill: Color = .brandSky
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let destructive = configuration.role == .destructive
        configuration.label
            .font(.control)
            .foregroundStyle(destructive ? Color.brandDangerText : Color.brandNavy)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .background((destructive ? Color.red : fill).opacity(pressed ? 0.3 : 0.18), in: Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.snappy(duration: 0.12), value: pressed)
    }
}

extension View {
    /// Text input with a hairline.
    func brandField() -> some View {
        self
            .foregroundStyle(.primary)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.m)
            .background(Color.appSecondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Look.hairline, lineWidth: Look.outline))
    }
}

/// "3 templates", or "None added" without any: the counter of a templates row.
func settingsTemplateCount(_ count: Int) -> String {
    switch count {
    case 0: String(localized: "None added")
    case 1: String(localized: "1 template")
    default: String(localized: "\(count) templates")
    }
}
