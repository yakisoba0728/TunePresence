import SwiftUI
import TunePresenceCore
import TunePresenceL10n

struct AdvancedSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.advanced"), systemImage: "wrench.and.screwdriver", tint: Theme.indigo) {
                HStack(spacing: 8) {
                    Text(l10n.t("settings.clientID"))
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                    Spacer(minLength: 4)
                    SettingsField(
                        label: l10n.t("settings.clientID"),
                        validation: { DiscordIPCClient.isValidClientID($0) ? nil : l10n.t("settings.clientID.invalid") },
                        value: $settings.presence.discordClientID
                    )
                        .frame(width: 185)
                    Button(l10n.t("settings.reset")) {
                        settings.presence.discordClientID = PresenceOptions.defaultClientID
                    }
                    .controlSize(.small)
                    .disabled(settings.presence.discordClientID == PresenceOptions.defaultClientID)
                }
                SettingsFootnote(text: l10n.t("settings.clientID.footnote"))
                CardDivider()

                HStack(spacing: 10) {
                    if settings.sharingEnabled {
                        ConnectionPill(state: model.controller.connection, l10n: l10n)
                    } else {
                        Label(l10n.t("sharing.private"), systemImage: "lock.fill")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.reconnect()
                    } label: {
                        Label(l10n.t("settings.reconnect"), systemImage: "arrow.clockwise")
                    }
                    .disabled(!settings.sharingEnabled)
                }
                if settings.sharingEnabled, let error = model.controller.lastError {
                    SettingsFootnote(text: error)
                }
                CardDivider()

                HStack {
                    Button {
                        Task { await model.clearCaches() }
                    } label: {
                        Label(l10n.t("settings.clearCache"), systemImage: "trash")
                    }
                    .disabled(model.isClearingCache)
                    if model.cacheClearedAt != nil {
                        Spacer()
                        Label(l10n.t("settings.cacheCleared"), systemImage: "checkmark")
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button {
                        Task { await model.copyDiagnostics() }
                    } label: {
                        Label(l10n.t("settings.copyDiagnostics"), systemImage: "doc.on.doc")
                    }
                    .disabled(model.isCopyingDiagnostics)
                    if model.diagnosticsCopiedAt != nil {
                        Spacer()
                        Label(l10n.t("settings.diagnosticsCopied"), systemImage: "checkmark")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
