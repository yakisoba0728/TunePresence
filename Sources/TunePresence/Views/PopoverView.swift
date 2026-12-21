import AppKit
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// The main panel: shown in the menu bar popover and in the standalone window.
struct PopoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme

    /// Extra top padding used when the panel is hosted in a regular window (clears the traffic lights).
    var topInset: CGFloat = 0

    private var l10n: L10n { model.l10n }
    private var controller: PresenceController { model.controller }

    private var snapshot: NowPlaying? {
        guard let np = controller.nowPlaying, np.state != .stopped else { return nil }
        return np
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 18)
                .padding(.top, 14 + topInset)
                .padding(.bottom, 12)

            Group {
                if let snapshot {
                    playingContent(snapshot)
                } else {
                    emptyContent
                }
            }
            .padding(.horizontal, 18)

            footer
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .background(alignment: .top) {
                    LinearGradient(
                        colors: [.primary.opacity(0.10), .primary.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 1)
                }
        }
        .frame(width: 364)
        .background(
            PopoverBackground(backdrop: model.artworkStore.backdrop(for: snapshot))
                .ignoresSafeArea()
        )
        .localizedLayoutDirection(l10n)
        .task(id: snapshot?.trackKey) {
            model.artworkStore.load(for: snapshot, remoteURL: controller.artworkURL)
        }
        .onAppear { model.isPanelVisible = true }
        .onDisappear { model.isPanelVisible = false }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            AppMark(size: 23)
            Text("TunePresence")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.92))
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
        VStack(spacing: 0) {
            artwork(np)

            VStack(spacing: 3) {
                Text(np.title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(np.artist.isEmpty ? " " : np.artist)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.78))
                    .lineLimit(1)
                if !np.album.isEmpty {
                    Text(np.album)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    chip(icon: np.source.symbolName, text: sourceLabel(np))
                    if np.source == .appleMusic, let device = controller.airPlayOutput {
                        chip(icon: "airplayaudio", text: String(format: l10n.t("popover.playingOn"), device))
                    }
                }
                .padding(.top, 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)

            let controllable = controller.canControlPlayback && np.isControllable
            if controller.options.showProgress && np.duration > 0 {
                ProgressSection(snapshot: np, onSeek: controllable ? { fraction in
                    Task { await model.seek(toFraction: fraction) }
                } : nil)
                .padding(.top, 12)
            }

            if controllable {
                transportControls(np)
                    .padding(.top, 12)
            }

            if let link = controller.trackLink {
                linkButton(title: l10n.t("popover.listen"), url: link)
                    .padding(.top, 13)
            } else if let sourceURL = np.sourceURL.flatMap({ URL(string: $0) }), sourceURL.scheme?.lowercased() == "https" {
                linkButton(title: String(format: l10n.t("popover.openIn"), sourceLabel(np)), url: sourceURL)
                    .padding(.top, 13)
            }
        }
    }

    private func sourceLabel(_ np: NowPlaying) -> String {
        if let name = np.sourceName, !name.isEmpty { return name }
        return l10n.t("source.\(np.source.rawValue)")
    }

    private func chip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
    }

    private func linkButton(title: String, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .heavy))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary.opacity(0.88))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(.primary.opacity(0.07)))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.5))
        }
        .buttonStyle(PressButtonStyle())
    }

    private func artwork(_ np: NowPlaying) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.violet.opacity(0.85), Theme.pink.opacity(0.85)],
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
                    .transition(.opacity.animation(.easeInOut(duration: 0.35)))
            }

            if np.state == .paused {
                Color.black.opacity(0.22)
                    .transition(.opacity)
            }
        }
        .frame(width: 264, height: 264)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.35), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if np.state == .paused {
                HStack(spacing: 4) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(l10n.t("popover.pausedBadge"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .padding(12)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            EqualizerBadge(playing: np.state == .playing)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.48 : 0.24), radius: 22, x: 0, y: 12)
        .animation(.easeInOut(duration: 0.3), value: np.trackKey)
        .animation(.easeInOut(duration: 0.2), value: np.state)
    }

    private func transportControls(_ np: NowPlaying) -> some View {
        HStack(spacing: 30) {
            HoverIconButton(
                systemName: "backward.fill",
                size: 19,
                frameSize: 42,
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
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.30), .white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                    Circle()
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
                    Image(systemName: np.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: np.state == .playing ? 0 : 2)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 58, height: 58)
                .shadow(color: Theme.pink.opacity(0.45), radius: 13, x: 0, y: 6)
                .contentShape(Circle())
            }
            .buttonStyle(PressButtonStyle())
            .help(np.state == .playing ? l10n.t("popover.pause") : l10n.t("popover.play"))

            HoverIconButton(
                systemName: "forward.fill",
                size: 19,
                frameSize: 42,
                help: l10n.t("popover.next")
            ) {
                Task { await model.nextTrack() }
            }
        }
    }

    // MARK: Empty state

    private var emptyContent: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.15, green: 0.13, blue: 0.42),
                                Color(red: 0.36, green: 0.16, blue: 0.58),
                                Color(red: 0.76, green: 0.15, blue: 0.46),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Theme.coral.opacity(0.75), Theme.coral.opacity(0.0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 130
                        )
                    )
                    .frame(width: 260, height: 260)
                    .offset(x: 84, y: 92)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Theme.indigo.opacity(0.9), Theme.indigo.opacity(0.0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 130
                        )
                    )
                    .frame(width: 260, height: 260)
                    .offset(x: -84, y: -92)
                Circle()
                    .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                    .frame(width: 196, height: 196)
                Circle()
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                    .frame(width: 146, height: 146)
                Image(systemName: "music.note")
                    .font(.system(size: 60, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
            }
            .frame(width: 264, height: 264)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.2), radius: 22, x: 0, y: 12)

            VStack(spacing: 6) {
                Text(l10n.t("popover.notPlaying"))
                    .font(.system(size: 19, weight: .bold))
                Text(controller.isMusicRunning ? l10n.t("popover.notPlayingHint") : l10n.t("popover.musicNotRunning"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }
            .padding(.top, 16)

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
                .overlay(
                    Capsule().fill(
                        LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
                    )
                )
                .shadow(color: Theme.pink.opacity(0.35), radius: 9, y: 4)
            }
            .buttonStyle(PressButtonStyle())
            .padding(.top, 16)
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

/// Smooth ambient backdrop derived from the album artwork + material.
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
                    .frame(minWidth: 420, minHeight: 780)
                    .saturation(1.7)
                    .opacity(colorScheme == .dark ? 0.78 : 0.52)
                Color(nsColor: .windowBackgroundColor)
                    .opacity(colorScheme == .dark ? 0.32 : 0.5)
            } else {
                blob(Theme.pink, opacity: colorScheme == .dark ? 0.34 : 0.2, size: 440, x: 160, y: 280)
                blob(Theme.indigo, opacity: colorScheme == .dark ? 0.36 : 0.18, size: 440, x: -160, y: -280)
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

/// Live progress bar with elapsed/remaining labels. Click or drag to seek.
struct ProgressSection: View {
    let snapshot: NowPlaying
    var onSeek: ((Double) -> Void)?

    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let now = context.date
            let duration = snapshot.duration
            let livePosition = snapshot.position(at: now)
            let position = dragFraction.map { $0 * duration } ?? livePosition
            let fraction = dragFraction ?? (duration > 0 ? min(max(livePosition / duration, 0), 1) : 0)

            VStack(spacing: 3) {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let knobSize: CGFloat = (hovering || dragFraction != nil) ? 14 : 10
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.primary.opacity(0.11))
                            .frame(height: 6)
                        Capsule()
                            .fill(Theme.accentHorizontal)
                            .frame(width: max(knobSize, width * fraction), height: 6)
                        Circle()
                            .fill(.white)
                            .frame(width: knobSize, height: knobSize)
                            .shadow(color: .black.opacity(0.3), radius: 3, x: 0, y: 1)
                            .offset(x: max(0, min(width - knobSize, width * fraction - knobSize / 2)))
                    }
                    .frame(width: width, height: 18)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragFraction = min(max(value.location.x / max(width, 1), 0), 1)
                            }
                            .onEnded { value in
                                let target = min(max(value.location.x / max(width, 1), 0), 1)
                                dragFraction = nil
                                onSeek?(target)
                            }
                    )
                    .onHover { hovering = $0 }
                }
                .frame(height: 18)

                HStack {
                    Text(formatTime(position))
                    Spacer()
                    Text("-\(formatTime(max(0, duration - position)))")
                }
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .animation(.easeOut(duration: 0.18), value: fraction)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        // Keep the timeline physically left-to-right even in right-to-left languages.
        .environment(\.layoutDirection, .leftToRight)
        .help(onSeek == nil ? "" : " ")
    }
}
