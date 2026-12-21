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

    private var accent: AccentPalette {
        model.artworkStore.palette(for: snapshot)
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
            PopoverBackground(
                backdrop: model.artworkStore.backdrop(for: snapshot),
                accent: accent
            )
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
            .overlay(alignment: .topTrailing) {
                if model.updateAvailable {
                    Circle()
                        .fill(Theme.green)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2))
                        .offset(x: -3, y: 3)
                        .help(updateBadgeHelp)
                }
            }
        }
    }

    private var updateBadgeHelp: String {
        if case .available(let release) = model.updateState {
            return String(format: l10n.t("settings.update.availableBadge"), release.version)
        }
        return ""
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
        let palette = accent
        return VStack(spacing: 0) {
            artwork(np, palette: palette)

            VStack(spacing: 3) {
                Text(np.title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(np.artist.isEmpty ? " " : np.artist)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textColor(for: colorScheme))
                    .lineLimit(1)
                if !np.album.isEmpty {
                    Text(np.album)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    chip(icon: np.source.symbolName, text: sourceLabel(np))
                    if np.source == .appleMusic, !selectableAirPlayDevices.isEmpty {
                        airPlayMenu
                    }
                }
                .padding(.top, 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)

            let controllable = controller.canControlPlayback && np.isControllable
            if controller.options.showProgress && np.duration > 0 {
                ProgressSection(snapshot: np, accent: palette, onSeek: controllable ? { fraction in
                    Task { await model.seek(toFraction: fraction) }
                } : nil)
                .padding(.top, 12)
            }

            if controllable {
                transportControls(np, palette: palette)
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

    private var selectableAirPlayDevices: [MusicBridge.AirPlayDevice] {
        controller.airPlayDevices.filter { $0.isAvailable && !$0.name.isEmpty }
    }

    /// Output picker: lists the Mac and every available AirPlay device Music reports.
    private var airPlayMenu: some View {
        let devices = selectableAirPlayDevices
        let active = devices.first(where: { $0.isActive })
        let title: String = {
            if let active, !active.isComputer {
                return String(format: l10n.t("popover.playingOn"), active.name)
            }
            return "AirPlay"
        }()
        return Menu {
            ForEach(devices, id: \.name) { device in
                Toggle(isOn: Binding(
                    get: { device.isActive },
                    set: { _ in
                        Task { await model.selectAirPlayDevice(named: device.isComputer ? nil : device.name) }
                    }
                )) {
                    Text(device.name)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 9.5, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(.primary.opacity(0.055)))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("AirPlay")
    }

    private func sourceLabel(_ np: NowPlaying) -> String {
        if let name = np.sourceName, !name.isEmpty { return name }
        return l10n.t("source.\(np.source.rawValue)")
    }

    private func chip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .bold))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(.primary.opacity(0.055)))
        .overlay(Capsule().strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
    }

    private func linkButton(title: String, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9.5, weight: .heavy))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
        }
        .buttonStyle(PressButtonStyle())
    }

    private func artwork(_ np: NowPlaying, palette: AccentPalette) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(palette.gradient)
            Image(systemName: "music.note")
                .font(.system(size: 64, weight: .bold))
                .foregroundStyle(.white.opacity(0.32))

            if let image = model.artworkStore.image(for: np) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity.animation(.easeInOut(duration: 0.35)))
            }

            if np.state == .paused {
                Color.black.opacity(0.24)
                    .transition(.opacity)
            }
        }
        .frame(width: 256, height: 256)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.13 : 0.32), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if np.state == .paused {
                HStack(spacing: 4) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8.5, weight: .bold))
                    Text(l10n.t("popover.pausedBadge"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(Color.black.opacity(0.42), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .padding(11)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            EqualizerBadge(playing: np.state == .playing)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.2), radius: 20, x: 0, y: 12)
        .shadow(color: palette.primaryColor.opacity(colorScheme == .dark ? 0.22 : 0.14), radius: 30, x: 0, y: 18)
        .animation(.easeInOut(duration: 0.3), value: np.trackKey)
        .animation(.easeInOut(duration: 0.2), value: np.state)
    }

    private func transportControls(_ np: NowPlaying, palette: AccentPalette) -> some View {
        HStack(spacing: 30) {
            HoverIconButton(
                systemName: "backward.fill",
                size: 18,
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
                        .fill(palette.gradient)
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.28), .white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                    Circle()
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
                    Image(systemName: np.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: np.state == .playing ? 0 : 2)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 56, height: 56)
                .shadow(color: palette.primaryColor.opacity(0.4), radius: 12, x: 0, y: 6)
                .contentShape(Circle())
            }
            .buttonStyle(PressButtonStyle())
            .help(np.state == .playing ? l10n.t("popover.pause") : l10n.t("popover.play"))

            HoverIconButton(
                systemName: "forward.fill",
                size: 18,
                frameSize: 42,
                help: l10n.t("popover.next")
            ) {
                Task { await model.nextTrack() }
            }
        }
    }

    // MARK: Empty state

    private var emptyContent: some View {
        let palette = AccentPalette.fallback
        return VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.10, green: 0.10, blue: 0.17),
                                Color(red: 0.13, green: 0.11, blue: 0.22),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                // Soft accent glow in the corner, sampled from the default palette.
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [palette.primaryColor.opacity(0.42), palette.primaryColor.opacity(0.0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 150
                        )
                    )
                    .frame(width: 300, height: 300)
                    .offset(x: 92, y: 104)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [palette.secondaryColor.opacity(0.34), palette.secondaryColor.opacity(0.0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 140
                        )
                    )
                    .frame(width: 280, height: 280)
                    .offset(x: -96, y: -104)

                // A quiet vinyl record illustration.
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.10), Color.white.opacity(0.035)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 178, height: 178)
                    ForEach([148.0, 128.0, 108.0], id: \.self) { diameter in
                        Circle()
                            .strokeBorder(.white.opacity(0.07), lineWidth: 1)
                            .frame(width: diameter, height: diameter)
                    }
                    Circle()
                        .fill(palette.gradient)
                        .frame(width: 74, height: 74)
                        .overlay(
                            Circle()
                                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                        )
                        .shadow(color: palette.primaryColor.opacity(0.45), radius: 12, y: 4)
                    Image(systemName: "music.note")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .rotationEffect(.degrees(-12))
            }
            .frame(width: 256, height: 256)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.2), radius: 20, x: 0, y: 12)

            VStack(spacing: 5) {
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
                        .font(.system(size: 11.5, weight: .bold))
                    Text(l10n.t("popover.openMusic"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Capsule().fill(palette.gradient))
                .overlay(
                    Capsule().fill(
                        LinearGradient(colors: [.white.opacity(0.2), .clear], startPoint: .top, endPoint: .center)
                    )
                )
                .shadow(color: palette.primaryColor.opacity(0.32), radius: 9, y: 4)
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
    let accent: AccentPalette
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
                    .saturation(1.55)
                    .opacity(colorScheme == .dark ? 0.72 : 0.46)
                Color(nsColor: .windowBackgroundColor)
                    .opacity(colorScheme == .dark ? 0.34 : 0.52)
            } else {
                blob(accent.primaryColor, opacity: colorScheme == .dark ? 0.26 : 0.14, size: 460, x: 170, y: 300)
                blob(accent.secondaryColor, opacity: colorScheme == .dark ? 0.24 : 0.12, size: 460, x: -170, y: -300)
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
    var accent: AccentPalette = .fallback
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
                            .fill(.primary.opacity(0.10))
                            .frame(height: 5)
                        Capsule()
                            .fill(accent.horizontalGradient)
                            .frame(width: max(knobSize, width * fraction), height: 5)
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
    }
}
