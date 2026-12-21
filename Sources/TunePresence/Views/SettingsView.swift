import SwiftUI
import TunePresenceCore

/// The settings window (⌘,).
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let settings = model.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsHeader()
                PresenceSettingsCard(settings: settings)
                ArtworkSettingsCard(settings: settings)
                GeneralSettingsCard(settings: settings)
                AdvancedSettingsCard(settings: settings)
                SettingsFooter()
            }
            .padding(20)
        }
        .frame(width: 520, height: 680)
        .background(SettingsBackground())
    }
}

// MARK: - Header / footer

private struct SettingsHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let l10n = model.l10n
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 58, height: 58)
                .shadow(color: Theme.pink.opacity(0.25), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text("TunePresence")
                    .font(.system(size: 20, weight: .bold))
                Text(l10n.t("app.tagline"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ConnectionPill(state: model.controller.connection, l10n: l10n)
                .help(model.controller.lastError ?? "")
        }
        .padding(.bottom, 2)
    }
}

private struct SettingsFooter: View {
    @Environment(AppModel.self) private var model

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var body: some View {
        let l10n = model.l10n
        HStack(spacing: 8) {
            Text("TunePresence \(version)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            Spacer()
            Text(l10n.t("settings.disclaimer"))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

private struct SettingsBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    Theme.purple.opacity(colorScheme == .dark ? 0.10 : 0.06),
                    Theme.pink.opacity(colorScheme == .dark ? 0.07 : 0.04),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Reusable pieces

private struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.pink)
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .kerning(0.5)
            }
            .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 11) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let label: String
    var footnote: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                if let footnote {
                    Text(footnote)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
    }
}

private struct CardDivider: View {
    var body: some View {
        Divider().opacity(0.55)
    }
}

// MARK: - Presence

private struct PresenceSettingsCard: View {
    @Bindable var settings: AppSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        let l10n = model.l10n
        SettingsCard(title: l10n.t("settings.section.presence"), systemImage: "dot.radiowaves.left.and.right") {
            SettingsRow(label: l10n.t("settings.activityKind")) {
                Picker("", selection: $settings.presence.activityKind) {
                    Text(l10n.t("settings.kind.listening")).tag(ActivityKind.listening)
                    Text(l10n.t("settings.kind.playing")).tag(ActivityKind.playing)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.statusDisplay")) {
                Picker("", selection: $settings.presence.statusDisplay) {
                    Text(l10n.t("settings.status.details")).tag(StatusDisplay.details)
                    Text(l10n.t("settings.status.state")).tag(StatusDisplay.state)
                    Text(l10n.t("settings.status.name")).tag(StatusDisplay.name)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 150)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.secondLine")) {
                Picker("", selection: $settings.presence.secondLine) {
                    Text(l10n.t("settings.second.artistAndAlbum")).tag(SecondLineStyle.artistAndAlbum)
                    Text(l10n.t("settings.second.artist")).tag(SecondLineStyle.artist)
                    Text(l10n.t("settings.second.album")).tag(SecondLineStyle.album)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 150)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.showProgress")) {
                Toggle("", isOn: $settings.presence.showProgress)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.showWhenPaused")) {
                Toggle("", isOn: $settings.presence.showWhenPaused)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.buttons")) {
                Picker("", selection: $settings.presence.buttons) {
                    Text(l10n.t("settings.buttons.appleMusic")).tag(LinkButtonStyle.appleMusic)
                    Text(l10n.t("settings.buttons.both")).tag(LinkButtonStyle.both)
                    Text(l10n.t("settings.buttons.spotify")).tag(LinkButtonStyle.spotify)
                    Text(l10n.t("settings.buttons.none")).tag(LinkButtonStyle.none)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 150)
            }
        }
    }
}

// MARK: - Artwork

private struct ArtworkSettingsCard: View {
    @Bindable var settings: AppSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        let l10n = model.l10n
        SettingsCard(title: l10n.t("settings.section.artwork"), systemImage: "photo.on.rectangle.angled") {
            SettingsRow(label: l10n.t("settings.catalogArtwork"), footnote: l10n.t("settings.catalogArtwork.footnote")) {
                Toggle("", isOn: $settings.presence.useCatalogArtwork)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.localArtwork"), footnote: l10n.t("settings.localArtwork.footnote")) {
                Toggle("", isOn: $settings.presence.uploadLocalArtwork)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(!settings.presence.useCatalogArtwork)
            }
        }
    }
}

// MARK: - General

private struct GeneralSettingsCard: View {
    @Bindable var settings: AppSettings
    @Environment(AppModel.self) private var model

    private let intervals: [Double] = [0.5, 1.0, 2.0, 5.0]

    var body: some View {
        let l10n = model.l10n
        SettingsCard(title: l10n.t("settings.section.general"), systemImage: "gearshape") {
            VStack(alignment: .leading, spacing: 4) {
                SettingsRow(label: l10n.t("settings.launchAtLogin")) {
                    Toggle("", isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                }
                if let error = settings.launchAtLoginError {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.refresh")) {
                Picker("", selection: $settings.presence.pollInterval) {
                    ForEach(intervals, id: \.self) { interval in
                        Text(intervalLabel(interval)).tag(interval)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 110)
            }
            CardDivider()
            SettingsRow(label: l10n.t("settings.language")) {
                Picker("", selection: $settings.language) {
                    Text(l10n.t("settings.language.system")).tag(AppLanguage.system)
                    Text("English").tag(AppLanguage.english)
                    Text("한국어").tag(AppLanguage.korean)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 110)
            }
        }
    }

    private func intervalLabel(_ interval: Double) -> String {
        if interval == floor(interval) { return "\(Int(interval)) s" }
        return String(format: "%.1f s", interval)
    }
}

// MARK: - Advanced

private struct AdvancedSettingsCard: View {
    @Bindable var settings: AppSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        let l10n = model.l10n
        SettingsCard(title: l10n.t("settings.section.advanced"), systemImage: "wrench.and.screwdriver") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(l10n.t("settings.clientID"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    TextField("", text: $settings.presence.discordClientID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 168)
                    Button(l10n.t("settings.reset")) {
                        settings.presence.discordClientID = PresenceOptions.defaultClientID
                    }
                    .controlSize(.small)
                    .disabled(settings.presence.discordClientID == PresenceOptions.defaultClientID)
                }
                Text(l10n.t("settings.clientID.footnote"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CardDivider()
            HStack(spacing: 8) {
                Button {
                    model.reconnect()
                } label: {
                    Label(l10n.t("settings.reconnect"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)

                Button {
                    Task { await model.clearCaches() }
                } label: {
                    Label(l10n.t("settings.clearCache"), systemImage: "trash")
                }
                .controlSize(.small)
                .disabled(model.isClearingCache)

                if model.cacheClearedAt != nil {
                    Text(l10n.t("settings.cacheCleared"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.green)
                        .transition(.opacity)
                }
                Spacer()
            }
        }
    }
}
