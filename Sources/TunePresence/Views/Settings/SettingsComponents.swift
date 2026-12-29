import SwiftUI

struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                content
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    var tint: Color = Theme.pink
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label {
                Text(title).font(.system(size: 14, weight: .semibold))
            } icon: {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint.mix(with: colorScheme == .dark ? .white : .black, by: 0.26))
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 3)

            VStack(alignment: .leading, spacing: 11) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(.primary.opacity(0.11), lineWidth: 0.5)
            }
        }
    }
}

struct SettingsRow<Control: View>: View {
    let label: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Spacer(minLength: 4)
            control.accessibilityLabel(label)
        }
    }
}

struct SettingsSwitch: View {
    let label: String
    var symbol: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 9) {
                if let symbol {
                    Image(systemName: symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityLabel(label)
    }
}

struct CardDivider: View {
    var body: some View {
        Divider().opacity(0.65)
    }
}

struct SettingsFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.primary.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Avoid reconnecting Discord, writing a key, or changing a shared URL
/// while the user is still typing it. Commit on Return or focus loss.
struct SettingsField: View {
    let label: String
    var placeholder: String = ""
    var secure = false
    var validation: ((String) -> String?)?
    @Environment(AppModel.self) private var model
    @Binding var value: String
    @State private var draft: String?
    @FocusState private var editing: Bool

    private var input: Binding<String> {
        Binding(get: { draft ?? value }, set: { draft = $0 })
    }

    var body: some View {
        let error = draft.flatMap { validation?($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Group {
                    if secure {
                        SecureField(placeholder, text: input)
                    } else {
                        TextField(placeholder, text: input)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .accessibilityLabel(label)
                .focused($editing)
                .onSubmit { commit() }
                if draft != nil {
                    let title = model.l10n.t("settings.apply")
                    Button(action: commit) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.tint)
                    }
                    .buttonStyle(.plain)
                    .disabled(error != nil)
                    .help(title)
                    .accessibilityLabel(title)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: editing) { _, focused in
            if !focused { commit() }
        }
        .onChange(of: value) { _, _ in draft = nil }
        .onDisappear { commit() }
    }

    private func commit() {
        guard let draft else { return }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validation?(trimmed) == nil else { return }
        if value != trimmed { value = trimmed }
        self.draft = nil
    }
}
