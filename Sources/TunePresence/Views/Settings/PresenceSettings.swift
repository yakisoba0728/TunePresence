import SwiftUI
import TunePresenceCore
import TunePresenceL10n

struct PresenceSettingsTab: View {
    @Environment(AppModel.self) private var model
    let showPreview: Bool

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.presence"), systemImage: "dot.radiowaves.left.and.right") {
                if showPreview {
                    PresencePreview()
                    CardDivider()
                }
                SettingsRow(label: l10n.t("settings.activityKind")) {
                    Picker(l10n.t("settings.activityKind"), selection: $settings.presence.activityKind) {
                        Text(l10n.t("settings.kind.listening")).tag(ActivityKind.listening)
                        Text(l10n.t("settings.kind.playing")).tag(ActivityKind.playing)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 232)
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.statusDisplay")) {
                    Picker(l10n.t("settings.statusDisplay"), selection: $settings.presence.statusDisplay) {
                        Text(l10n.t("settings.status.details")).tag(StatusDisplay.details)
                        Text(l10n.t("settings.status.state")).tag(StatusDisplay.state)
                        Text(l10n.t("settings.status.name")).tag(StatusDisplay.name)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 190)
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.secondLine")) {
                    Picker(l10n.t("settings.secondLine"), selection: $settings.presence.secondLine) {
                        Text(l10n.t("settings.second.artistAndAlbum")).tag(SecondLineStyle.artistAndAlbum)
                        Text(l10n.t("settings.second.artist")).tag(SecondLineStyle.artist)
                        Text(l10n.t("settings.second.album")).tag(SecondLineStyle.album)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 190)
                    .disabled(settings.presence.useCustomTemplate)
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.buttons")) {
                    Picker(l10n.t("settings.buttons"), selection: $settings.presence.buttons) {
                        Text(l10n.t("settings.buttons.appleMusic")).tag(LinkButtonStyle.appleMusic)
                        Text(l10n.t("settings.buttons.both")).tag(LinkButtonStyle.both)
                        Text(l10n.t("settings.buttons.spotify")).tag(LinkButtonStyle.spotify)
                        Text(l10n.t("settings.buttons.none")).tag(LinkButtonStyle.none)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 190)
                }
            }

            SettingsCard(title: l10n.t("settings.section.display"), systemImage: "slider.horizontal.3", tint: Theme.violet) {
                SettingsSwitch(label: l10n.t("settings.showProgress"), isOn: $settings.presence.showProgress)
                CardDivider()
                SettingsSwitch(label: l10n.t("settings.showWhenPaused"), isOn: $settings.presence.showWhenPaused)
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsSwitch(label: l10n.t("settings.includeAirPlay"), isOn: $settings.presence.mentionAirPlayDevice)
                        .disabled(!settings.presence.sourceAppleMusic)
                    SettingsFootnote(text: l10n.t("settings.includeAirPlay.footnote"))
                }
            }

            SettingsCard(title: l10n.t("settings.customTemplate"), systemImage: "textformat", tint: Theme.coral) {
                SettingsSwitch(label: l10n.t("settings.customTemplate"), isOn: $settings.presence.useCustomTemplate)
                if settings.presence.useCustomTemplate {
                    SettingsFootnote(text: l10n.t("settings.customTemplate.footnote"))
                    CardDivider()
                    SettingsRow(label: l10n.t("settings.templateDetails")) {
                        SettingsField(label: l10n.t("settings.templateDetails"), placeholder: "{title}",
                                      value: $settings.presence.detailsTemplate)
                            .frame(width: 232)
                    }
                    SettingsRow(label: l10n.t("settings.templateState")) {
                        SettingsField(label: l10n.t("settings.templateState"), placeholder: "{artist} • {album}",
                                      value: $settings.presence.stateTemplate)
                            .frame(width: 232)
                    }
                    if showPreview {
                        CardDivider()
                        PresencePreview()
                    }
                }
            }
        }
    }
}

/// Derive the preview from exactly the same renderer used by Discord IPC.
/// Previewing a configuration never publishes it or fetches artwork.
private struct PresencePreview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let l10n = model.l10n
        let options = model.settings.presence
        let item = model.controller.nowPlaying
        let activity = item.flatMap {
            ActivityBuilder.activity(for: $0, artwork: nil, options: options,
                                     airPlayDevice: $0.source == .appleMusic ? model.controller.airPlayOutput : nil)
        }
        HStack(spacing: 12) {
            Group {
                if let artwork = model.artworkStore.image(for: item), activity != nil {
                    Image(decorative: artwork, scale: 2).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 52, height: 52)
            .background(.primary.opacity(0.065))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(l10n.t("settings.preview"))
                    if !model.settings.sharingEnabled {
                        Text("·")
                        Text(l10n.t("sharing.private"))
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                if let activity {
                    Text(activity.details ?? "").font(.system(size: 13.5, weight: .semibold))
                    if let state = activity.state {
                        Text(state).font(.system(size: 12.5))
                    }
                } else {
                    Text(l10n.t(item?.state == .paused ? "popover.pausedHidden" : "sharing.ready"))
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
