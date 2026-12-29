import SwiftUI
import TunePresenceCore
import TunePresenceL10n

struct ArtworkSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        let hasKey = !settings.presence.imgbbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.artwork"), systemImage: "photo.on.rectangle.angled", tint: Theme.coral) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsSwitch(label: l10n.t("settings.catalogArtwork"), isOn: $settings.presence.useCatalogArtwork)
                    SettingsFootnote(text: l10n.t("settings.catalogArtwork.footnote"))
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.catalogRegion")) {
                    Picker(l10n.t("settings.catalogRegion"), selection: $settings.presence.catalogRegion) {
                        Text(l10n.t("settings.region.auto")).tag(CatalogRegion.automatic)
                        Text(l10n.t("settings.region.us")).tag(CatalogRegion.unitedStates)
                        Text(l10n.t("settings.region.jp")).tag(CatalogRegion.japan)
                        Text(l10n.t("settings.region.kr")).tag(CatalogRegion.southKorea)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 216)
                    .disabled(!settings.presence.useCatalogArtwork)
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsSwitch(label: l10n.t("settings.preloadAppleMusicArtwork"), isOn: $settings.preloadAppleMusicArtwork)
                        .disabled(!settings.canPreloadAppleMusicArtwork)
                    SettingsFootnote(text: l10n.t("settings.preloadAppleMusicArtwork.footnote"))
                }
            }

            SettingsCard(title: l10n.t("settings.section.hosting"), systemImage: "arrow.up.to.line.circle", tint: Theme.violet) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsSwitch(label: l10n.t("settings.localArtwork"), isOn: $settings.presence.uploadLocalArtwork)
                    SettingsFootnote(text: l10n.t("settings.localArtwork.footnote"))
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.artworkHost")) {
                    Picker(l10n.t("settings.artworkHost"), selection: $settings.presence.artworkHost) {
                        Text(l10n.t("settings.artworkHost.litterbox")).tag(ArtworkHost.litterbox)
                        Text(l10n.t("settings.artworkHost.imgbb")).tag(ArtworkHost.imgbb)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 232)
                    .disabled(!settings.presence.uploadLocalArtwork)
                }
                CardDivider()
                // Animated artwork uses the same key even if local uploads are off.
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.imgbbKey")) {
                        SettingsField(label: l10n.t("settings.imgbbKey"), placeholder: l10n.t("settings.imgbbKey"),
                                      secure: true, value: $settings.presence.imgbbAPIKey)
                            .frame(width: 232)
                    }
                    if !hasKey, settings.presence.artworkHost == .imgbb, settings.presence.uploadLocalArtwork {
                        Label(l10n.t("settings.artworkHost.imgbb"), systemImage: "exclamationmark.triangle")
                            .font(.callout)
                    }
                    SettingsFootnote(text: l10n.t("settings.imgbbKey.footnote"))
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsSwitch(label: l10n.t("settings.animatedArtwork"), isOn: $settings.presence.animatedArtwork)
                        .disabled(!hasKey || !settings.presence.useCatalogArtwork)
                    SettingsFootnote(text: l10n.t("settings.animatedArtwork.footnote"))
                }
            }

            SettingsCard(title: l10n.t("settings.section.discordImages"), systemImage: "photo.stack", tint: Theme.magenta) {
                imageOverride("settings.largeImageOverride", value: $settings.presence.largeImageOverride)
                CardDivider()
                imageOverride("settings.smallImage", value: $settings.presence.smallImageURL)
            }
        }
    }

    private func imageOverride(_ key: String, value: Binding<String>) -> some View {
        let label = model.l10n.t(key)
        return VStack(alignment: .leading, spacing: 6) {
            SettingsRow(label: label) {
                SettingsField(label: label, placeholder: "https://…", value: value)
                    .frame(width: 232)
            }
            SettingsFootnote(text: model.l10n.t("\(key).footnote"))
        }
    }
}
