import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// Tabs of the settings window.
enum SettingsTab: String, CaseIterable, Hashable {
    case general
    case sources
    case presence
    case artwork
    case advanced
    case about
}

/// The settings window (⌘,).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: SettingsTab

    init(initialTab: SettingsTab = .general) {
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        let l10n = model.l10n
        TabView(selection: $tab) {
            GeneralSettingsTab()
                .tabItem { Label(l10n.t("settings.tab.general"), systemImage: "gearshape") }
                .tag(SettingsTab.general)
            SourcesSettingsTab()
                .tabItem { Label(l10n.t("settings.tab.sources"), systemImage: "hifispeaker.2") }
                .tag(SettingsTab.sources)
            PresenceSettingsTab()
                .tabItem { Label(l10n.t("settings.tab.presence"), systemImage: "dot.radiowaves.left.and.right") }
                .tag(SettingsTab.presence)
            ArtworkSettingsTab()
                .tabItem { Label(l10n.t("settings.tab.artwork"), systemImage: "photo.on.rectangle.angled") }
                .tag(SettingsTab.artwork)
            AdvancedSettingsTab()
                .tabItem { Label(l10n.t("settings.tab.advanced"), systemImage: "wrench.and.screwdriver") }
                .tag(SettingsTab.advanced)
            AboutSettingsTab()
                .tabItem { Label(l10n.t("settings.tab.about"), systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 600, height: 560)
        .localizedLayoutDirection(l10n)
    }
}

// MARK: - Shared building blocks

/// Scrollable tab page with the settings background.
struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SettingsBackground())
    }
}

struct SettingsBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    Theme.violet.opacity(colorScheme == .dark ? 0.10 : 0.05),
                    Theme.pink.opacity(colorScheme == .dark ? 0.07 : 0.035),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}

struct SettingsHero: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let l10n = model.l10n
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 62, height: 62)
                .shadow(color: Theme.pink.opacity(0.28), radius: 9, y: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text("TunePresence")
                    .font(.system(size: 22, weight: .bold))
                Text(l10n.t("app.tagline"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ConnectionPill(state: model.controller.connection, l10n: l10n)
                .help(model.controller.lastError ?? "")
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(nsColor: .controlBackgroundColor).opacity(0.78),
                            Theme.violet.opacity(0.10),
                            Theme.pink.opacity(0.06),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.07), lineWidth: 0.5)
        )
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    var tint: Color = Theme.pink
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                    )
                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.primary.opacity(0.85))
            }
            .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
    }
}

struct SettingsRow<Control: View>: View {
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

struct SettingsToggle: View {
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .disabled(disabled)
    }
}

struct CardDivider: View {
    var body: some View {
        Divider().opacity(0.55)
    }
}

struct SettingsFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @Environment(AppModel.self) private var model

    private let intervals: [Double] = [0.5, 1.0, 2.0, 5.0]

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsHero()

            SettingsCard(title: l10n.t("settings.section.general"), systemImage: "gearshape", tint: Theme.indigo) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.menuBar")) {
                        Picker("", selection: $settings.menuBarMode) {
                            Text(l10n.t("settings.menubar.always")).tag(MenuBarIconMode.always)
                            Text(l10n.t("settings.menubar.whilePlaying")).tag(MenuBarIconMode.whilePlaying)
                            Text(l10n.t("settings.menubar.hidden")).tag(MenuBarIconMode.hidden)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 200)
                    }
                    SettingsFootnote(text: l10n.t("settings.menuBar.footnote"))
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 4) {
                    SettingsRow(label: l10n.t("settings.launchAtLogin")) {
                        SettingsToggle(isOn: Binding(
                            get: { settings.launchAtLogin },
                            set: { settings.setLaunchAtLogin($0) }
                        ))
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

            HStack {
                Spacer()
                Button(role: .destructive) {
                    model.quit()
                } label: {
                    Label(l10n.t("settings.quit"), systemImage: "power")
                }
                .controlSize(.regular)
            }
        }
    }

    private func intervalLabel(_ interval: Double) -> String {
        if interval == floor(interval) { return "\(Int(interval)) s" }
        return String(format: "%.1f s", interval)
    }
}

// MARK: - Sources

private struct SourcesSettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var status: ExtensionBridge.Status = .stopped
    @State private var info = ExtensionBridge.ConnectionInfo()

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.sources"), systemImage: "hifispeaker.2", tint: Theme.pink) {
                sourceToggle(symbol: "music.note", label: l10n.t("source.appleMusic"), isOn: $settings.presence.sourceAppleMusic)
                CardDivider()
                sourceToggle(symbol: "waveform", label: l10n.t("source.spotify"), isOn: $settings.presence.sourceSpotify)
                CardDivider()
                sourceToggle(symbol: "drop.fill", label: l10n.t("source.tidal"), isOn: $settings.presence.sourceTidal)
                CardDivider()
                sourceToggle(symbol: "play.rectangle.fill", label: l10n.t("source.youtubeMusic"), isOn: $settings.presence.sourceYouTubeMusic)
                CardDivider()
                sourceToggle(symbol: "speaker.wave.2.fill", label: l10n.t("source.otherApps"), isOn: $settings.presence.sourceOtherApps)
                CardDivider()
                SettingsFootnote(text: l10n.t("settings.sources.footnote"))
            }

            SettingsCard(title: l10n.t("settings.sources.extension"), systemImage: "puzzlepiece.extension.fill", tint: Theme.violet) {
                HStack(spacing: 10) {
                    Text(l10n.t("settings.sources.listener"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    SettingsToggle(isOn: $settings.presence.extensionListenerEnabled)
                }
                CardDivider()
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(statusColor.opacity(0.18))
                            .frame(width: 30, height: 30)
                        Image(systemName: statusIcon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(statusColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle(l10n))
                            .font(.system(size: 13, weight: .semibold))
                        Text(statusDetail(l10n))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                SettingsFootnote(text: l10n.t("settings.sources.extensionFootnote"))
            }
        }
        .task {
            while !Task.isCancelled {
                refreshStatus()
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
        .onAppear { refreshStatus() }
    }

    private func sourceToggle(symbol: String, label: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.pink)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            SettingsToggle(isOn: isOn)
        }
    }

    private func refreshStatus() {
        guard let coordinator = model.coordinator else {
            status = .listening(port: ExtensionBridge.defaultPort)
            info = ExtensionBridge.ConnectionInfo()
            return
        }
        status = coordinator.extensionStatus
        info = coordinator.extensionConnectionInfo
    }

    private var isConnected: Bool {
        guard let last = info.lastUpdate else { return false }
        return Date().timeIntervalSince(last) < 12 && info.lastSourceName != nil
    }

    private var listenerEnabled: Bool { model.settings.presence.extensionListenerEnabled }

    private var statusColor: Color {
        if !listenerEnabled { return .secondary }
        switch status {
        case .failed: return Theme.red
        case .listening: return isConnected ? Theme.green : Theme.orange
        case .stopped: return .secondary
        }
    }

    private var statusIcon: String {
        if !listenerEnabled { return "pause" }
        switch status {
        case .failed: return "exclamationmark"
        case .listening: return isConnected ? "checkmark" : "dot.radiowaves.left.and.right"
        case .stopped: return "pause"
        }
    }

    private func statusTitle(_ l10n: L10n) -> String {
        if !listenerEnabled { return l10n.t("settings.sources.listenerOff") }
        switch status {
        case .failed: return l10n.t("settings.sources.extensionError")
        case .listening(let port):
            return String(format: l10n.t("settings.sources.listening"), String(port))
        case .stopped:
            return l10n.t("settings.sources.extensionIdle")
        }
    }

    private func statusDetail(_ l10n: L10n) -> String {
        if !listenerEnabled { return l10n.t("settings.sources.extensionFootnote") }
        switch status {
        case .failed(let message): return message
        case .listening:
            if isConnected, let name = info.lastSourceName {
                return String(format: l10n.t("settings.sources.extensionConnected"), name)
            }
            return l10n.t("settings.sources.extensionIdle")
        case .stopped:
            return l10n.t("settings.sources.extensionFootnote")
        }
    }
}

// MARK: - Presence

private struct PresenceSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.presence"), systemImage: "dot.radiowaves.left.and.right", tint: Theme.pink) {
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
                    .frame(width: 160)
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
                    .frame(width: 160)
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
                    .frame(width: 160)
                }
            }

            SettingsCard(title: l10n.t("settings.section.display"), systemImage: "slider.horizontal.3", tint: Theme.violet) {
                SettingsRow(label: l10n.t("settings.showProgress")) {
                    SettingsToggle(isOn: $settings.presence.showProgress)
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.showWhenPaused")) {
                    SettingsToggle(isOn: $settings.presence.showWhenPaused)
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.includeAirPlay")) {
                        SettingsToggle(isOn: $settings.presence.mentionAirPlayDevice)
                    }
                    SettingsFootnote(text: l10n.t("settings.includeAirPlay.footnote"))
                }
            }

            SettingsCard(title: l10n.t("settings.customTemplate"), systemImage: "textformat", tint: Theme.coral) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.customTemplate")) {
                        SettingsToggle(isOn: $settings.presence.useCustomTemplate)
                    }
                    SettingsFootnote(text: l10n.t("settings.customTemplate.footnote"))
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.templateDetails")) {
                    TextField("{title}", text: $settings.presence.detailsTemplate)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 220)
                        .disabled(!settings.presence.useCustomTemplate)
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.templateState")) {
                    TextField("{artist} • {album}", text: $settings.presence.stateTemplate)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 220)
                        .disabled(!settings.presence.useCustomTemplate)
                }
            }
        }
    }
}

// MARK: - Artwork

private struct ArtworkSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.artwork"), systemImage: "photo.on.rectangle.angled", tint: Theme.coral) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.catalogArtwork")) {
                        SettingsToggle(isOn: $settings.presence.useCatalogArtwork)
                    }
                    SettingsFootnote(text: l10n.t("settings.catalogArtwork.footnote"))
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.localArtwork")) {
                        SettingsToggle(isOn: $settings.presence.uploadLocalArtwork)
                    }
                    SettingsFootnote(text: l10n.t("settings.localArtwork.footnote"))
                }
                CardDivider()
                SettingsRow(label: l10n.t("settings.catalogRegion")) {
                    Picker("", selection: $settings.presence.catalogRegion) {
                        Text(l10n.t("settings.region.auto")).tag(CatalogRegion.automatic)
                        Text(l10n.t("settings.region.us")).tag(CatalogRegion.unitedStates)
                        Text(l10n.t("settings.region.jp")).tag(CatalogRegion.japan)
                        Text(l10n.t("settings.region.kr")).tag(CatalogRegion.southKorea)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 200)
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.animatedArtwork")) {
                        SettingsToggle(
                            isOn: $settings.presence.animatedArtwork,
                            disabled: settings.presence.imgbbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !settings.presence.useCatalogArtwork
                        )
                    }
                    SettingsFootnote(text: l10n.t("settings.animatedArtwork.footnote"))
                }
            }

            SettingsCard(title: l10n.t("settings.section.hosting"), systemImage: "arrow.up.to.line.circle", tint: Theme.violet) {
                SettingsRow(label: l10n.t("settings.artworkHost")) {
                    Picker("", selection: $settings.presence.artworkHost) {
                        Text(l10n.t("settings.artworkHost.litterbox")).tag(ArtworkHost.litterbox)
                        Text(l10n.t("settings.artworkHost.imgbb")).tag(ArtworkHost.imgbb)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 220)
                    .disabled(!settings.presence.uploadLocalArtwork)
                }
                if settings.presence.artworkHost == .imgbb {
                    CardDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        SettingsRow(label: l10n.t("settings.imgbbKey")) {
                            SecureField("API key", text: $settings.presence.imgbbAPIKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 220)
                        }
                        SettingsFootnote(text: l10n.t("settings.imgbbKey.footnote"))
                    }
                }
            }

            SettingsCard(title: l10n.t("settings.section.discordImages"), systemImage: "photo.stack", tint: Theme.magenta) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.largeImageOverride")) {
                        TextField("https://…", text: $settings.presence.largeImageOverride)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 220)
                    }
                    SettingsFootnote(text: l10n.t("settings.largeImageOverride.footnote"))
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(label: l10n.t("settings.smallImage")) {
                        TextField("https://…", text: $settings.presence.smallImageURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 220)
                    }
                    SettingsFootnote(text: l10n.t("settings.smallImage.footnote"))
                }
            }
        }
    }
}

// MARK: - Advanced

private struct AdvancedSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let l10n = model.l10n
        SettingsPage {
            SettingsCard(title: l10n.t("settings.section.advanced"), systemImage: "wrench.and.screwdriver", tint: Theme.indigo) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(l10n.t("settings.clientID"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 8)
                        TextField("", text: $settings.presence.discordClientID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 170)
                        Button(l10n.t("settings.reset")) {
                            settings.presence.discordClientID = PresenceOptions.defaultClientID
                        }
                        .controlSize(.small)
                        .disabled(settings.presence.discordClientID == PresenceOptions.defaultClientID)
                    }
                    SettingsFootnote(text: l10n.t("settings.clientID.footnote"))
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

                    Button {
                        Task { await model.copyDiagnostics() }
                    } label: {
                        Label(l10n.t("settings.copyDiagnostics"), systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)
                    .disabled(model.isCopyingDiagnostics)

                    Spacer()
                }
                if model.cacheClearedAt != nil || model.diagnosticsCopiedAt != nil {
                    HStack(spacing: 10) {
                        if model.cacheClearedAt != nil {
                            Text(l10n.t("settings.cacheCleared"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.green)
                                .transition(.opacity)
                        }
                        if model.diagnosticsCopiedAt != nil {
                            Text(l10n.t("settings.diagnosticsCopied"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.green)
                                .transition(.opacity)
                        }
                        Spacer()
                    }
                }
                CardDivider()
                HStack(spacing: 10) {
                    ConnectionPill(state: model.controller.connection, l10n: l10n)
                    if let error = model.controller.lastError {
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                }
            }
        }
    }
}

// MARK: - About

private struct AboutSettingsTab: View {
    @Environment(AppModel.self) private var model

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.5.0"
    }

    var body: some View {
        let l10n = model.l10n
        @Bindable var settings = model.settings
        SettingsPage {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .shadow(color: Theme.pink.opacity(0.3), radius: 14, y: 7)
                Text("TunePresence")
                    .font(.system(size: 24, weight: .bold))
                Text("\(l10n.t("settings.about.madeWith")) · v\(version)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(l10n.t("app.tagline"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            Link(destination: AppLinks.repository) {
                HStack(spacing: 11) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LinearGradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.28), Color(red: 0.10, green: 0.11, blue: 0.15)], startPoint: .top, endPoint: .bottom))
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l10n.t("settings.about.github"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("github.com/yakisoba0728/TunePresence")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(13)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.primary.opacity(0.07), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)

            updatesCard(l10n, settings: settings)

            VStack(spacing: 4) {
                Text(l10n.t("settings.about.license"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(l10n.t("settings.disclaimer"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        }
        .task {
            // Refresh the update status when the About tab is opened (automatic checks are throttled).
            await model.checkForUpdates(force: false)
        }
    }

    // MARK: Updates

    @ViewBuilder
    private func updatesCard(_ l10n: L10n, settings: AppSettings) -> some View {
        @Bindable var settings = settings
        SettingsCard(title: l10n.t("settings.section.updates"), systemImage: "arrow.triangle.2.circlepath", tint: Theme.green) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TunePresence \(version)")
                        .font(.system(size: 13, weight: .semibold))
                    if let status = updateStatus(l10n) {
                        Text(status.text)
                            .font(.system(size: 11.5, weight: status.emphasized ? .semibold : .regular))
                            .foregroundStyle(status.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    Task { await model.checkForUpdates(force: true) }
                } label: {
                    if model.updateState == .checking {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(l10n.t("settings.update.check"))
                    }
                }
                .controlSize(.small)
                .disabled(model.updateState == .checking)
            }

            if case .available(let release) = model.updateState {
                CardDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(format: l10n.t("settings.update.available"), release.version))
                        .font(.system(size: 13, weight: .semibold))
                    if model.isHomebrewInstall {
                        HStack(spacing: 8) {
                            Text("brew upgrade --cask tunepresence")
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.primary.opacity(0.06)))
                            Button(model.updateCommandCopiedAt != nil ? l10n.t("settings.update.copied") : l10n.t("settings.update.copyCommand")) {
                                model.copyHomebrewUpdateCommand()
                            }
                            .controlSize(.small)
                            Spacer(minLength: 0)
                        }
                        SettingsFootnote(text: l10n.t("settings.update.homebrew"))
                    } else {
                        HStack(spacing: 10) {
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
                            .controlSize(.regular)
                            .disabled(model.updateInstallPhase == .installing)

                            Link(destination: release.releaseURL) {
                                Label(l10n.t("settings.update.viewRelease"), systemImage: "arrow.up.right")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        SettingsFootnote(text: l10n.t("settings.update.installFootnote"))
                        if case .failed(let message) = model.updateInstallPhase {
                            Text(message)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            CardDivider()
            SettingsRow(label: l10n.t("settings.update.auto")) {
                SettingsToggle(isOn: $settings.checkForUpdatesAutomatically)
            }
        }
    }

    private func updateStatus(_ l10n: L10n) -> (text: String, color: Color, emphasized: Bool)? {
        switch model.updateState {
        case .idle:
            return nil
        case .checking:
            return (l10n.t("settings.update.checking"), .secondary, false)
        case .upToDate:
            return (l10n.t("settings.update.upToDate"), Theme.green, false)
        case .available:
            // The bold heading in the update section below already announces the new version.
            return nil
        case .failed(let message):
            return (message.isEmpty ? l10n.t("settings.update.failed") : message, Theme.orange, false)
        }
    }
}
