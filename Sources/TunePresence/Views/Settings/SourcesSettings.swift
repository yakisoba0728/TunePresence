import SwiftUI
import TunePresenceCore
import TunePresenceL10n

struct SourcesSettingsTab: View {
    @Environment(AppModel.self) private var model
    let active: Bool
    @State private var status: ExtensionBridge.Status = .stopped
    @State private var connectedSource: String?

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.sources"), systemImage: "hifispeaker.2") {
                SettingsSwitch(label: l10n.t("source.appleMusic"), symbol: "music.note",
                               isOn: $settings.presence.sourceAppleMusic)
                CardDivider()
                SettingsSwitch(label: l10n.t("source.spotify"), symbol: "waveform",
                               isOn: $settings.presence.sourceSpotify)
                CardDivider()
                SettingsSwitch(label: l10n.t("source.tidal"), symbol: "drop.fill",
                               isOn: $settings.presence.sourceTidal)
                CardDivider()
                SettingsSwitch(label: l10n.t("source.youtubeMusic"), symbol: "play.rectangle.fill",
                               isOn: $settings.presence.sourceYouTubeMusic)
                CardDivider()
                SettingsSwitch(label: l10n.t("source.otherApps"), symbol: "speaker.wave.2.fill",
                               isOn: $settings.presence.sourceOtherApps)
                SettingsFootnote(text: l10n.t("settings.sources.footnote"))
            }

            SettingsCard(title: l10n.t("settings.sources.extension"), systemImage: "puzzlepiece.extension.fill",
                         tint: Theme.violet) {
                SettingsSwitch(label: l10n.t("settings.sources.listener"),
                               isOn: $settings.presence.extensionListenerEnabled)
                if settings.presence.extensionListenerEnabled {
                    CardDivider()
                    listenerStatus(l10n)
                }
                Link(destination: AppLinks.extensionGuide) {
                    Label(l10n.t("settings.sources.guide"), systemImage: "arrow.up.right")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .help(l10n.t("settings.sources.extensionFootnote"))
            }
        }
        .task(id: active && settings.presence.extensionListenerEnabled) {
            guard active, settings.presence.extensionListenerEnabled, let coordinator = model.coordinator else { return }
            while !Task.isCancelled {
                let next = coordinator.extensionStatus
                if next != status { status = next }
                let info = coordinator.extensionConnectionInfo
                let current = info.lastUpdate.map { Date().timeIntervalSince($0) < 12 } == true
                    ? info.lastSourceName : nil
                if connectedSource != current { connectedSource = current }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @ViewBuilder private func listenerStatus(_ l10n: L10n) -> some View {
        switch status {
        case .failed(let message):
            Label(l10n.t("settings.sources.extensionError"), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            SettingsFootnote(text: message)
        case .listening(let port):
            HStack(spacing: 9) {
                Image(systemName: connectedSource == nil ? "dot.radiowaves.left.and.right" : "checkmark.circle.fill")
                    .foregroundStyle(connectedSource == nil ? Color.secondary : Color.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text(connectedSource.map { String(format: l10n.t("settings.sources.extensionConnected"), $0) }
                         ?? l10n.t("settings.sources.extensionIdle"))
                    SettingsFootnote(text: String(format: l10n.t("settings.sources.listening"), String(port)))
                }
            }
        case .stopped:
            Label(l10n.t("settings.sources.extensionIdle"), systemImage: "dot.radiowaves.left.and.right")
                .foregroundStyle(.secondary)
        }
    }
}
