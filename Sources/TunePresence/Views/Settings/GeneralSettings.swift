import SwiftUI
import TunePresenceCore
import TunePresenceL10n

struct GeneralSettingsTab: View {
    @Environment(AppModel.self) private var model
    let showStatus: Bool

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.general"), systemImage: "gearshape", tint: Theme.indigo) {
                if showStatus {
                    SharingRow()
                    CardDivider()
                }

                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.menuBar")) {
                        Picker(l10n.t("settings.menuBar"), selection: $settings.menuBarMode) {
                            Text(l10n.t("settings.menubar.always")).tag(MenuBarIconMode.always)
                            Text(l10n.t("settings.menubar.whilePlaying")).tag(MenuBarIconMode.whilePlaying)
                            Text(l10n.t("settings.menubar.hidden")).tag(MenuBarIconMode.hidden)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 224)
                    }
                    SettingsFootnote(text: l10n.t("settings.menuBar.footnote"))
                }
                CardDivider()

                VStack(alignment: .leading, spacing: 4) {
                    SettingsSwitch(label: l10n.t("settings.launchAtLogin"), isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    ))
                    if let error = settings.launchAtLoginError {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                CardDivider()

                SettingsRow(label: l10n.t("settings.refresh")) {
                    Picker(l10n.t("settings.refresh"), selection: $settings.presence.pollInterval) {
                        ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { interval in
                            Text("\(interval.formatted(.number.precision(.fractionLength(0...1)))) s").tag(interval)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 104)
                }
                SettingsFootnote(text: l10n.t("settings.refresh.footnote"))
                CardDivider()

                SettingsRow(label: l10n.t("settings.language")) {
                    Picker(l10n.t("settings.language"), selection: $settings.language) {
                        Text(l10n.t("settings.language.system")).tag(AppLanguage.system)
                        Divider()
                        ForEach(AppLanguage.allCases.filter { $0 != .system }) { language in
                            Text(language.nativeName).tag(language)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 180)
                }
            }

            SettingsCard(title: l10n.t("settings.shortcuts"), systemImage: "keyboard", tint: Theme.violet) {
                shortcut("\(l10n.t("popover.play")) / \(l10n.t("popover.pause"))", keys: l10n.t("settings.spaceKey"))
                shortcut(l10n.t("popover.previous"), keys: "⌘ ←")
                shortcut(l10n.t("popover.next"), keys: "⌘ →")
                shortcut(l10n.t("popover.settings"), keys: "⌘ ,")
            }
        }
        .onChange(of: showStatus, initial: true) { _, visible in
            if visible { settings.refreshLaunchAtLoginStatus() }
        }
    }

    private func shortcut(_ title: String, keys: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12.5))
            Spacer()
            Text(keys)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 8)
                .frame(minWidth: 45, minHeight: 20)
                .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 5))
                .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .combine)
    }
}
