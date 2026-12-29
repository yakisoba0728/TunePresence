import AppKit
import SwiftUI
import TunePresenceCore

/// The empty state should only suggest apps the user has enabled. A system
/// player may not have a known launch URL, so Sources is always reachable.
struct EmptyPlayer: View {
    @Environment(AppModel.self) private var model
    let chooseSources: () -> Void

    private var players: [MediaSourceKind] {
        let sources = SourcePreferences(options: model.settings.presence)
        return [.appleMusic, .spotify, .tidal, .youtubeMusic].filter { sources.allows($0) }
    }

    var body: some View {
        let l10n = model.l10n
        let options = players
        let enabled = !options.isEmpty || model.settings.presence.sourceOtherApps

        VStack(spacing: 0) {
            record
                .padding(.vertical, 21)
            Text(l10n.t("popover.notPlaying"))
                .font(.system(size: 20, weight: .bold))
            if enabled {
                Text(l10n.t("popover.notPlayingHint"))
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.76))
                    .padding(.top, 5)
            }
            Group {
                if options.count > 1 {
                    Menu {
                        ForEach(options, id: \.self) { option in
                            Button { open(option) } label: {
                                Label(l10n.t("source.\(option.rawValue)"), systemImage: option.symbolName)
                            }
                        }
                        Divider()
                        Button(l10n.t("popover.chooseSources"), action: chooseSources)
                    } label: {
                        Label(l10n.t("popover.openPlayer"), systemImage: "play.fill")
                    }
                    .fixedSize()
                } else if let player = options.first {
                    Button { open(player) } label: {
                        Label(l10n.t("source.\(player.rawValue)"), systemImage: "arrow.up.right")
                    }
                } else {
                    Button(action: chooseSources) {
                        Label(l10n.t("popover.chooseSources"), systemImage: "hifispeaker.2")
                    }
                }
            }
            .controlSize(.large)
            .padding(.top, 18)
            .padding(.bottom, 13)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 26)
    }

    private func open(_ source: MediaSourceKind) {
        switch source {
        case .appleMusic:
            model.openMusic()
        case .spotify:
            launchPlayer(bundleID: "com.spotify.client", webURL: "https://open.spotify.com/")
        case .tidal:
            launchPlayer(bundleID: "com.tidal.desktop", webURL: "https://listen.tidal.com/")
        case .youtubeMusic:
            launchPlayer(bundleID: nil, webURL: "https://music.youtube.com/")
        case .system, .browser:
            chooseSources()
        }
    }

    private func launchPlayer(bundleID: String?, webURL: String) {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else if model.settings.presence.extensionListenerEnabled, let url = URL(string: webURL) {
            model.open(url)
        } else {
            chooseSources()
        }
    }

    private var record: some View {
        let palette = AccentPalette.fallback
        return ZStack {
            Circle()
                .fill(AngularGradient(colors: [.black, Color(white: 0.31), .black, Color(white: 0.21), .black],
                                      center: .center))
                .shadow(color: .black.opacity(0.20), radius: 12, y: 6)
            ForEach(0..<8) { index in
                Circle().inset(by: 5 + CGFloat(index * 6))
                    .stroke(.white.opacity(0.105), lineWidth: 0.8)
            }
            Circle().fill(palette.gradient).frame(width: 64, height: 64)
            Image(systemName: "music.note")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 166, height: 166)
        .accessibilityHidden(true)
    }
}
