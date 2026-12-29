import AppKit
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// First-run choices are drafts. Nothing is persisted or activated until Start.
struct SetupChoices {
    var options: PresenceOptions = {
        var options = PresenceOptions()
        options.sourceOtherApps = false
        return options
    }()
    var sharing = true
    var updates = true
    var login = false

    var hasPlayer: Bool {
        options.sourceAppleMusic || options.sourceSpotify || options.sourceTidal
            || options.sourceYouTubeMusic || options.sourceOtherApps
    }

    @MainActor
    func apply(to settings: AppSettings) {
        var choices = options
        if !sharing { choices.useCatalogArtwork = false }
        if !choices.useCatalogArtwork { choices.uploadLocalArtwork = false }
        settings.presence = choices
        settings.sharingEnabled = sharing
        settings.checkForUpdatesAutomatically = updates
        if login != settings.launchAtLogin { settings.setLaunchAtLogin(login) }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var choices = SetupChoices()
    @State private var showingSharing = false
    var onFinish: () -> Void

    init(showSharing: Bool = false, onFinish: @escaping () -> Void) {
        _showingSharing = State(initialValue: showSharing)
        self.onFinish = onFinish
    }

    private var l10n: L10n { model.l10n }
    private var copy: SetupCopy { .localized(l10n.resolved) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("TunePresence").font(.system(size: 25, weight: .bold))
                    Text(l10n.t("app.tagline")).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Text(showingSharing ? "2 / 2" : "1 / 2")
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.top, 36)
            .padding(.bottom, 20)
            HStack(spacing: 6) {
                Capsule().fill(Theme.accentHorizontal)
                Capsule().fill(showingSharing ? AnyShapeStyle(Theme.accentHorizontal) : AnyShapeStyle(Color.white.opacity(0.16)))
            }
            .frame(height: 3)
            .accessibilityHidden(true)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(l10n.t(showingSharing ? "settings.section.presence" : "settings.section.sources"))
                        .font(.system(size: 19, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    if showingSharing { sharingPage } else { playersPage }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
            }
            .id(showingSharing)

            HStack(spacing: 14) {
                if showingSharing {
                    Button(copy.back) { showingSharing = false }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                }
                Button {
                    if showingSharing {
                        choices.apply(to: model.settings)
                        onFinish()
                    } else {
                        showingSharing = true
                    }
                } label: {
                    Text(showingSharing ? l10n.t("welcome.start") : copy.next)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 43)
                        .background(Theme.accentHorizontal, in: RoundedRectangle(cornerRadius: 13))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!choices.hasPlayer || model.isRequestingAccess)
                .opacity(choices.hasPlayer && !model.isRequestingAccess ? 1 : 0.5)
            }
            .padding(.top, 12)
            .padding(.bottom, 26)
        }
        .padding(.horizontal, 30)
        .frame(width: 520, height: 640)
        .foregroundStyle(.white)
        .background {
            LinearGradient(colors: [Color(red: 0.16, green: 0.12, blue: 0.22),
                                    Color(red: 0.065, green: 0.058, blue: 0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(RadialGradient(colors: [Theme.pink.opacity(0.23), .clear],
                                        center: .topTrailing, startRadius: 0, endRadius: 345))
                .ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .localizedLayoutDirection(l10n)
        .onAppear { choices.login = model.settings.launchAtLogin }
    }

    @ViewBuilder private var playersPage: some View {
        card {
            option("source.appleMusic", symbol: "music.note", value: $choices.options.sourceAppleMusic)
            Divider()
            option("source.spotify", symbol: "waveform.circle", value: $choices.options.sourceSpotify)
            Divider()
            option("source.tidal", symbol: "diamond.fill", value: $choices.options.sourceTidal)
            Divider()
            option("source.youtubeMusic", symbol: "play.rectangle.fill", value: $choices.options.sourceYouTubeMusic)
            Divider()
            option("source.otherApps", symbol: "speaker.wave.2", value: $choices.options.sourceOtherApps)
            Divider()
            option("settings.sources.extension", symbol: "puzzlepiece.extension", value: $choices.options.extensionListenerEnabled)
        }

        if !choices.hasPlayer {
            Label(l10n.t("popover.chooseSources"), systemImage: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(.orange)
        } else if choices.options.sourceAppleMusic {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t(model.musicAccessGranted == true ? "welcome.permission.granted" : "welcome.permission.title"))
                        .fontWeight(.semibold)
                    Text(l10n.t(permissionDescription))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if model.musicAccessGranted == true {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green)
                } else {
                    Button(l10n.t("welcome.permission.button")) {
                        Task { await model.requestMusicAccess() }
                    }
                    .disabled(model.isRequestingAccess)
                }
            }
        } else {
            note("settings.sources.footnote")
        }

        if choices.options.extensionListenerEnabled {
            Link(destination: AppLinks.extensionGuide) {
                Label(l10n.t("settings.sources.guide"), systemImage: "arrow.up.right")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.9))
            }
            .help(l10n.t("settings.sources.extensionFootnote"))
        }
    }

    private var permissionDescription: String {
        switch model.musicAccessGranted {
        case .some(true): return "welcome.permission.grantedBody"
        case .some(false): return "welcome.permission.deniedBody"
        case .none: return "welcome.permission.body"
        }
    }

    @ViewBuilder private var sharingPage: some View {
        card {
            option("sharing.enabled", symbol: "person.crop.circle", value: $choices.sharing, detail: copy.share)
            if choices.sharing {
                Divider()
                option("settings.catalogArtwork", symbol: "photo", value: $choices.options.useCatalogArtwork, detail: copy.catalog)
                if choices.options.useCatalogArtwork {
                    Divider()
                    option("settings.localArtwork", symbol: "icloud.and.arrow.up", value: $choices.options.uploadLocalArtwork, detail: copy.upload)
                }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            Toggle(l10n.t("settings.update.auto") + " (GitHub)", isOn: $choices.updates)
            Toggle(l10n.t("welcome.launchAtLogin"), isOn: $choices.login)
        }
        .toggleStyle(.checkbox)
        .padding(.leading, 4)
        note(choices.sharing ? "welcome.note" : "sharing.private")
    }

    private func note(_ key: String) -> some View {
        Text(l10n.t(key))
            .font(.callout)
            .foregroundStyle(.white.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 15)
            .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.10), lineWidth: 1))
    }

    private func option(_ key: String, symbol: String, value: Binding<Bool>, detail: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color(red: 1, green: 0.60, blue: 0.78))
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(l10n.t(key)).fontWeight(.medium)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(l10n.t(key), isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityHint(detail ?? "")
        }
        .padding(.vertical, 10)
    }
}
