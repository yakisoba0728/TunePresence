import AppKit
import SwiftUI
import TunePresenceCore

/// The main menu bar panel.
struct PopoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme

    private var l10n: L10n { model.l10n }
    private var controller: PresenceController { model.controller }

    private var snapshot: NowPlaying? {
        guard let np = controller.nowPlaying, np.state != .stopped else { return nil }
        return np
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            Group {
                if let snapshot {
                    playingContent(snapshot)
                } else {
                    emptyContent
                }
            }
            .padding(.horizontal, 16)

            Divider()
                .opacity(0.6)
                .padding(.top, 12)

            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(width: 344)
        .background(
            PopoverBackground(backdrop: model.artworkStore.backdrop(for: snapshot))
                .ignoresSafeArea()
        )
        .task(id: snapshot?.trackKey) {
            model.artworkStore.load(for: snapshot)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            AppMark(size: 22)
            Text("TunePresence")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.9))
            Spacer()
            ConnectionPill(state: controller.connection, l10n: l10n)
                .help(connectionHelp)
            HoverIconButton(
                systemName: "gearshape.fill",
                size: 12.5,
                frameSize: 28,
                help: l10n.t("popover.settings")
            ) {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
        }
    }

    private var connectionHelp: String {
        switch controller.connection {
        case .connected(let user):
            if let user { return "Discord: \(user.displayName)" }
            return "Discord"
        case .failed(let message):
            return message
        default:
            return controller.lastError ?? ""
        }
    }

    // MARK: Playing

    private func playingContent(_ np: NowPlaying) -> some View {
        VStack(spacing: 13) {
            artwork(np)

            VStack(spacing: 3) {
                Text(np.title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(np.artist.isEmpty ? " " : np.artist)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !np.album.isEmpty {
                    Text(np.album)
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)

            if controller.options.showProgress && np.duration > 0 {
                ProgressSection(snapshot: np)
            }

            transportControls(np)

            if let link = controller.trackLink {
                Link(destination: link) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                        Text(l10n.t("popover.listen"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.primary.opacity(0.9))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.primary.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
                }
                .buttonStyle(PressButtonStyle())
            }
        }
    }

    private func artwork(_ np: NowPlaying) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.purple.opacity(0.85), Theme.pink.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "music.note")
                .font(.system(size: 64, weight: .bold))
                .foregroundStyle(.white.opacity(0.35))

            if let image = model.artworkStore.image(for: np) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity.animation(.easeInOut(duration: 0.3)))
            }
        }
        .frame(width: 248, height: 248)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.3), lineWidth: 1)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.22), radius: 18, x: 0, y: 10)
        .overlay(alignment: .bottomTrailing) {
            EqualizerBadge(playing: np.state == .playing)
        }
        .animation(.easeInOut(duration: 0.3), value: np.trackKey)
    }

    private func transportControls(_ np: NowPlaying) -> some View {
        HStack(spacing: 26) {
            HoverIconButton(
                systemName: "backward.fill",
                size: 18,
                frameSize: 40,
                help: l10n.t("popover.previous")
            ) {
                Task { await model.previousTrack() }
            }

            Button {
                Task { await model.togglePlayPause() }
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 52, height: 52)
                        .shadow(color: Theme.pink.opacity(0.4), radius: 10, x: 0, y: 4)
                    Image(systemName: np.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: np.state == .playing ? 0 : 1.5)
                }
                .contentShape(Circle())
            }
            .buttonStyle(PressButtonStyle())
            .help(np.state == .playing ? l10n.t("popover.pause") : l10n.t("popover.play"))

            HoverIconButton(
                systemName: "forward.fill",
                size: 18,
                frameSize: 40,
                help: l10n.t("popover.next")
            ) {
                Task { await model.nextTrack() }
            }
        }
        .padding(.top, 2)
    }

    // MARK: Empty state

    private var emptyContent: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Theme.indigo.opacity(0.55),
                                Theme.purple.opacity(0.5),
                                Theme.pink.opacity(0.45),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Theme.pink.opacity(0.75), Theme.pink.opacity(0.0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 110
                        )
                    )
                    .frame(width: 220, height: 220)
                    .offset(x: 70, y: 80)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Theme.indigo.opacity(0.8), Theme.indigo.opacity(0.0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 110
                        )
                    )
                    .frame(width: 220, height: 220)
                    .offset(x: -70, y: -80)
                Image(systemName: "music.note.list")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            }
            .frame(width: 248, height: 248)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.18), radius: 18, x: 0, y: 10)

            VStack(spacing: 5) {
                Text(l10n.t("popover.notPlaying"))
                    .font(.system(size: 18, weight: .bold))
                Text(controller.isMusicRunning ? l10n.t("popover.notPlayingHint") : l10n.t("popover.musicNotRunning"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }

            Button {
                model.openMusic()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 12, weight: .bold))
                    Text(l10n.t("popover.openMusic"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Capsule().fill(Theme.accent))
                .shadow(color: Theme.pink.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(PressButtonStyle())
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: footerStatus.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(footerStatus.color)
            Text(footerStatus.text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            HoverIconButton(
                systemName: "power",
                size: 11.5,
                frameSize: 24,
                help: l10n.t("popover.quit")
            ) {
                model.quit()
            }
        }
    }

    private var footerStatus: (icon: String, color: Color, text: String) {
        let c = model.controller
        if let np = snapshot {
            switch np.state {
            case .playing:
                switch c.connection {
                case .connected:
                    return ("checkmark.circle.fill", Theme.green, l10n.t("popover.showing"))
                case .connecting:
                    return ("arrow.triangle.2.circlepath", Theme.yellow, l10n.t("popover.connecting"))
                case .waitingForDiscord:
                    return ("exclamationmark.circle.fill", Theme.orange, l10n.t("popover.discordNotRunning"))
                case .failed(let message):
                    return ("exclamationmark.triangle.fill", Theme.red, message)
                case .disconnected:
                    return ("circle.dashed", .secondary, l10n.t("header.off"))
                }
            case .paused:
                if !c.options.showWhenPaused {
                    return ("pause.circle.fill", .secondary, l10n.t("popover.pausedHidden"))
                }
                switch c.connection {
                case .connected:
                    return ("pause.circle.fill", .secondary, l10n.t("popover.pausedShown"))
                case .waitingForDiscord:
                    return ("exclamationmark.circle.fill", Theme.orange, l10n.t("popover.discordNotRunning"))
                case .failed(let message):
                    return ("exclamationmark.triangle.fill", Theme.red, message)
                case .connecting:
                    return ("arrow.triangle.2.circlepath", Theme.yellow, l10n.t("popover.connecting"))
                case .disconnected:
                    return ("circle.dashed", .secondary, l10n.t("header.off"))
                }
            case .stopped:
                break
            }
        }
        if !c.isMusicRunning {
            return ("music.note", .secondary, l10n.t("popover.musicNotRunning"))
        }
        return ("music.note", .secondary, l10n.t("popover.notPlaying"))
    }
}

/// Blurred album artwork + material behind the popover content.
struct PopoverBackground: View {
    let backdrop: NSImage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let backdrop {
                Image(nsImage: backdrop)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(minWidth: 400, minHeight: 720)
                    .saturation(1.7)
                    .opacity(colorScheme == .dark ? 0.75 : 0.5)
                Color(nsColor: .windowBackgroundColor)
                    .opacity(colorScheme == .dark ? 0.34 : 0.5)
            } else {
                blob(Theme.pink, opacity: colorScheme == .dark ? 0.34 : 0.2, size: 420, x: 150, y: 250)
                blob(Theme.indigo, opacity: colorScheme == .dark ? 0.36 : 0.18, size: 420, x: -150, y: -260)
            }
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(colorScheme == .dark ? 0.55 : 0.6)
        }
        .clipped()
    }

    /// Soft radial-gradient glow that renders reliably everywhere (no blur filter needed).
    private func blob(_ color: Color, opacity: Double, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(opacity * 0.45), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }
}

/// Live progress bar + elapsed/remaining labels.
struct ProgressSection: View {
    let snapshot: NowPlaying

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let now = context.date
            let position = snapshot.position(at: now)
            let duration = snapshot.duration
            let fraction = duration > 0 ? min(max(position / duration, 0), 1) : 0

            VStack(spacing: 5) {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.primary.opacity(0.12))
                        Capsule()
                            .fill(Theme.accentHorizontal)
                            .frame(width: max(6, width * fraction))
                        Circle()
                            .fill(.white)
                            .frame(width: 9, height: 9)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                            .offset(x: max(0, min(width - 9, width * fraction - 4.5)))
                    }
                }
                .frame(height: 9)
                .animation(.linear(duration: 0.25), value: fraction)

                HStack {
                    Text(formatTime(position))
                    Spacer()
                    Text("-\(formatTime(max(0, duration - position)))")
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }
}
