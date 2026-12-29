import SwiftUI
import TunePresenceCore
import TunePresenceL10n

struct AboutSettingsTab: View {
    @Environment(AppModel.self) private var model
    let active: Bool

    var body: some View {
        let l10n = model.l10n
        @Bindable var settings = model.settings
        SettingsPage {
            HStack(spacing: 11) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 74, height: 74)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("TunePresence")
                        .font(.system(size: 22, weight: .bold))
                    Text(l10n.t("app.tagline"))
                        .foregroundStyle(.secondary)
                    Text("\(l10n.t("settings.about.madeWith")) · \(model.currentVersion)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            SettingsCard(title: l10n.t("settings.section.updates"), systemImage: "arrow.triangle.2.circlepath",
                         tint: Theme.green) {
                HStack(spacing: 10) {
                    checkButton(l10n)
                    if let status = updateStatus(l10n) {
                        Text(status)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.80))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if case .available(let release) = model.updateState {
                    CardDivider()
                    updateOptions(l10n, release: release)
                }
                CardDivider()
                SettingsSwitch(label: l10n.t("settings.update.auto"), isOn: $settings.checkForUpdatesAutomatically)
            }

            Link(destination: AppLinks.repository) {
                Label(l10n.t("settings.about.github"), systemImage: "arrow.up.right")
            }
            VStack(alignment: .leading, spacing: 4) {
                SettingsFootnote(text: l10n.t("settings.about.license"))
                SettingsFootnote(text: l10n.t("settings.disclaimer"))
            }
        }
        .task(id: active && settings.checkForUpdatesAutomatically) {
            guard active, settings.checkForUpdatesAutomatically else { return }
            await model.checkForUpdates(force: false)
        }
    }

    private func checkButton(_ l10n: L10n) -> some View {
        Button {
            Task { await model.checkForUpdates(force: true) }
        } label: {
            HStack(spacing: 6) {
                if model.updateState == .checking {
                    ProgressView().controlSize(.small)
                }
                Text(l10n.t("settings.update.check"))
            }
        }
        .disabled(model.updateState == .checking || model.updateInstallPhase == .installing)
    }

    @ViewBuilder private func updateOptions(_ l10n: L10n, release: UpdateRelease) -> some View {
        Text(String(format: l10n.t("settings.update.available"), release.version))
            .font(.system(size: 13, weight: .semibold))
        if model.isHomebrewInstall {
            SettingsFootnote(text: l10n.t("settings.update.homebrew"))
            HStack(spacing: 8) {
                Text("brew upgrade --cask tunepresence")
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .environment(\.layoutDirection, .leftToRight)
                Button(model.updateCommandCopiedAt != nil ? l10n.t("settings.update.copied") : l10n.t("settings.update.copyCommand")) {
                    model.copyHomebrewUpdateCommand()
                }
                .controlSize(.small)
            }
        } else if release.downloadURL != nil {
            Button {
                Task { await model.installAvailableUpdate() }
            } label: {
                if model.updateInstallPhase == .installing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(l10n.t("settings.update.installing"))
                    }
                } else {
                    Label(l10n.t("settings.update.install"), systemImage: "arrow.down.circle")
                }
            }
            .disabled(model.updateInstallPhase == .installing)
            SettingsFootnote(text: l10n.t("settings.update.installFootnote"))
            if case .failed(let message) = model.updateInstallPhase {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Link(destination: release.releaseURL) {
            Label(l10n.t("settings.update.viewRelease"), systemImage: "arrow.up.right")
        }
    }

    private func updateStatus(_ l10n: L10n) -> String? {
        switch model.updateState {
        case .idle, .available: return nil
        case .checking: return l10n.t("settings.update.checking")
        case .upToDate: return l10n.t("settings.update.upToDate")
        case .failed(let message): return message.isEmpty ? l10n.t("settings.update.failed") : message
        }
    }
}
