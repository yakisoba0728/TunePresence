import AppKit
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// Shared by the menu bar panel and the standalone player. The observer stays
/// mounted even when the panel is covered, while the entire live player sleeps.
struct PopoverView: View {
    @Environment(AppModel.self) private var model
    @State private var hostID = UUID()
    @State private var visible: Bool?
    @State private var height: CGFloat?

    var topInset: CGFloat = 0
    #if DEBUG
    var rendersFixture = false
    #endif

    private var ready: Bool {
        #if DEBUG
        if rendersFixture { return true }
        #endif
        return visible == true && model.isPanelReady(hostID)
    }

    var body: some View {
        ZStack {
            if ready {
                PlayerPanel(topInset: topInset, active: visible == true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            } else {
                // A retained menu window can draw before AppKit reports visibility.
                // Keep its size, never its old title, artwork or transport controls.
                Color.clear
                    .frame(height: height ?? (555 + topInset))
                    .overlay { if visible == true { PendingPlayback() } }
            }
        }
        .frame(width: 364)
        .background {
            WindowVisibility { isVisible in
                visible = isVisible
                model.setPanelVisible(isVisible, id: hostID)
            }
            .allowsHitTesting(false)
        }
        .onAppear {
            if visible == true { model.setPanelVisible(true, id: hostID) }
        }
        .onDisappear { model.setPanelVisible(false, id: hostID) }
    }
}

/// Most local reads finish in a few milliseconds. Only show a spinner on slow reads.
private struct PendingPlayback: View {
    @State private var showIndicator = false

    var body: some View {
        Color.clear
            .overlay { if showIndicator { ProgressView().controlSize(.small) } }
            .task {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                showIndicator = true
            }
    }
}

private struct PlayerPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme
    @State private var copiedAt: Date?

    let topInset: CGFloat
    let active: Bool

    private var controller: PresenceController { model.controller }
    private var l10n: L10n { model.l10n }
    private var snapshot: NowPlaying? {
        guard let item = controller.nowPlaying, item.state != .stopped else { return nil }
        return item
    }

    var body: some View {
        let item = snapshot
        let palette = model.artworkStore.palette(for: item)
        VStack(spacing: 0) {
            header(item)
                .padding(.horizontal, 17)
                .padding(.top, topInset + 11)
                .padding(.bottom, 12)

            if let item {
                playingContent(item, palette: palette)
            } else {
                EmptyPlayer { showSettings(.sources) }
            }

            Divider().padding(.top, 16)
            SharingRow()
                .padding(.horizontal, 21)
                .padding(.vertical, 13)
                .background(.primary.opacity(0.022))
        }
        .background {
            PlayerBackground(backdrop: model.artworkStore.backdrop(for: item), palette: palette)
                .ignoresSafeArea()
        }
        .localizedLayoutDirection(l10n)
        .task(id: active ? item?.trackKey : nil) {
            guard active else { return }
            model.artworkStore.load(for: item, remoteURL: model.settings.sharingEnabled ? controller.artworkURL : nil)
        }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copiedAt = nil }
        }
    }

    // MARK: Header

    private func header(_ item: NowPlaying?) -> some View {
        HStack(spacing: 6) {
            if let item {
                source(item)
                if item.source == .appleMusic, !availableDevices.isEmpty {
                    airPlayMenu
                }
            } else {
                AppMark(size: 21)
                Text("TunePresence").font(.system(size: 13, weight: .semibold))
            }

            Spacer(minLength: 3)
            if copiedAt != nil {
                Label(l10n.t("settings.update.copied"), systemImage: "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HoverIconButton(systemName: "gearshape", size: 15, help: l10n.t("popover.settings")) {
                showSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            .overlay(alignment: .topTrailing) {
                if model.updateAvailable {
                    Circle().fill(Theme.green)
                        .frame(width: 7, height: 7)
                        .offset(x: -2, y: 1)
                        .allowsHitTesting(false)
                }
            }
            actions(item)
        }
    }

    @ViewBuilder private func source(_ item: NowPlaying) -> some View {
        let name = sourceName(item)
        let destination = sourceURL(item) ?? (item.source == .appleMusic ? catalogURL : nil)
        let label = HStack(spacing: 6) {
            Image(systemName: item.source.symbolName).font(.system(size: 13, weight: .semibold))
            Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if destination != nil {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        if let destination {
            Link(destination: destination) { label }
                .buttonStyle(.plain)
                .help(String(format: l10n.t("popover.openIn"), name))
                .accessibilityLabel(String(format: l10n.t("popover.openIn"), name))
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    private var catalogURL: URL? {
        guard model.settings.sharingEnabled, let link = controller.trackLink,
              link.scheme?.lowercased() == "https" else { return nil }
        return link
    }

    private func sourceURL(_ item: NowPlaying) -> URL? {
        guard let url = item.sourceURL.flatMap(URL.init(string:)),
              url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    private func sourceName(_ item: NowPlaying) -> String {
        if let name = item.sourceName, !name.isEmpty { return name }
        return l10n.t("source.\(item.source.rawValue)")
    }

    private func actions(_ item: NowPlaying?) -> some View {
        Menu {
            if let item {
                Button {
                    copy([item.title, item.artist].filter { !$0.isEmpty }.joined(separator: " — "))
                } label: {
                    Label(l10n.t("popover.copyTrack"), systemImage: "doc.on.doc")
                }
                if let link = sourceURL(item) ?? catalogURL {
                    Button {
                        copy(link.absoluteString)
                    } label: {
                        Label(l10n.t("popover.copyLink"), systemImage: "link")
                    }
                }
                if let link = catalogURL {
                    Link(destination: link) {
                        Label(l10n.t("popover.listen"), systemImage: "arrow.up.right")
                    }
                }
                Divider()
            }

            Button { showSettings(.sources) } label: {
                Label(l10n.t("popover.chooseSources"), systemImage: "hifispeaker.2")
            }
            if case .available(let release) = model.updateState {
                Button { showSettings(.about) } label: {
                    Label(String(format: l10n.t("settings.update.availableBadge"), release.version),
                          systemImage: "arrow.down.circle")
                }
            }
            Divider()
            Button(action: model.quit) {
                Label(l10n.t("popover.quit"), systemImage: "power")
            }
            .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(l10n.t("popover.more"))
        .accessibilityLabel(l10n.t("popover.more"))
    }

    private func showSettings(_ tab: SettingsTab? = nil) {
        model.requestedSettingsTab = tab
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) { copiedAt = Date() }
    }

    private var availableDevices: [MusicBridge.AirPlayDevice] {
        controller.airPlayDevices.filter { $0.isAvailable && !$0.name.isEmpty }
    }

    private var airPlayMenu: some View {
        let devices = availableDevices
        let device = devices.first { $0.isActive && !$0.isComputer }
        let title = device.map { String(format: l10n.t("popover.playingOn"), $0.name) } ?? "AirPlay"
        return Menu {
            ForEach(devices, id: \.name) { item in
                Button {
                    Task { await model.selectAirPlayDevice(named: item.isComputer ? nil : item.name) }
                } label: {
                    if item.isActive { Label(item.name, systemImage: "checkmark") }
                    else { Text(item.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "airplayaudio")
                if let device {
                    Text(device.name).lineLimit(1).truncationMode(.tail)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 7)
            .frame(height: 25)
            .background(.primary.opacity(0.065), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: device == nil ? 40 : 115)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: The player

    private func playingContent(_ item: NowPlaying, palette: AccentPalette) -> some View {
        let controllable = controller.canControlPlayback && item.isControllable
        return VStack(spacing: 0) {
            cover(item, palette: palette)

            VStack(spacing: 3) {
                Text(item.title)
                    .font(.system(size: 20, weight: .bold))
                    .lineLimit(2)
                    .help(item.title)
                if !item.artist.isEmpty {
                    Text(item.artist)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textColor(for: colorScheme))
                        .lineLimit(1)
                        .help(item.artist)
                }
                if !item.album.isEmpty {
                    Text(item.album)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.74))
                        .lineLimit(1)
                        .help(item.album)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .padding(.top, 17)

            if controller.options.showProgress, item.duration.isFinite, item.duration > 0 {
                PlaybackProgress(
                    item: item,
                    tint: palette.primaryColor,
                    label: l10n.t("popover.progress"),
                    live: active && item.state == .playing,
                    onSeek: controllable ? { fraction in
                        Task {
                            guard controller.nowPlaying?.trackKey == item.trackKey else { return }
                            await model.seek(toFraction: fraction)
                        }
                    } : nil
                )
                .id(item.trackKey)
                .padding(.top, 12)
            }

            if controllable {
                transportControls(item)
                    .padding(.top, 11)
            } else if let url = sourceURL(item) {
                Link(destination: url) {
                    Label(String(format: l10n.t("popover.openIn"), sourceName(item)), systemImage: "arrow.up.right")
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .padding(.top, 12)
            }
        }
        .padding(.horizontal, 24)
    }

    private func cover(_ item: NowPlaying, palette: AccentPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack {
            if let image = model.artworkStore.image(for: item) {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                palette.gradient
                Image(systemName: "music.note")
                    .font(.system(size: 64, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: 238, height: 238)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.16), radius: 12, y: 6)
        .accessibilityHidden(true)
        .overlay(alignment: .topLeading) {
            if item.state == .paused {
                Label(l10n.t("popover.pausedBadge"), systemImage: "pause.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.68), in: Capsule())
                    .padding(11)
            }
        }
    }

    private func transportControls(_ item: NowPlaying) -> some View {
        let action = l10n.t(item.state == .playing ? "popover.pause" : "popover.play")
        return HStack(spacing: 25) {
            HoverIconButton(systemName: "backward.fill", size: 19, frameSize: 42, help: l10n.t("popover.previous")) {
                Task { await model.previousTrack() }
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            Button {
                Task { await model.togglePlayPause() }
            } label: {
                Image(systemName: item.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .offset(x: item.state == .playing ? 0 : 1)
                    .frame(width: 52, height: 52)
                    .background(.primary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressButtonStyle())
            .keyboardShortcut(.space, modifiers: [])
            .help(action)
            .accessibilityLabel(action)
            HoverIconButton(systemName: "forward.fill", size: 19, frameSize: 42, help: l10n.t("popover.next")) {
                Task { await model.nextTrack() }
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// A consistent control for the main panel and General settings. An open
/// connection alone does not imply that Discord is displaying a track.
struct SharingRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var settings = model.settings
        let status = self.status
        let title = model.l10n.t("sharing.enabled")
        HStack(spacing: 11) {
            Image(systemName: status.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(colorScheme == .dark ? status.tint : status.tint.mix(with: .black, by: 0.36))
                .frame(width: 32, height: 32)
                .background(status.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(status.text)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.72))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 3)
            Toggle(title, isOn: $settings.sharingEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel(title)
                .accessibilityHint(status.text)
        }
        .help(status.help ?? status.text)
    }

    private var status: (icon: String, tint: Color, text: String, help: String?) {
        let l10n = model.l10n
        guard model.settings.sharingEnabled else {
            return ("lock.fill", .secondary, l10n.t("sharing.private"), nil)
        }
        let controller = model.controller
        guard let item = controller.nowPlaying, item.state != .stopped else {
            return ("music.note", .secondary, l10n.t("sharing.ready"), nil)
        }
        if item.state == .paused, !controller.options.showWhenPaused {
            return ("pause.fill", .secondary, l10n.t("popover.pausedHidden"), nil)
        }
        switch controller.connection {
        case .connected(let user) where controller.isPresenceActive:
            let label = l10n.t(item.state == .paused ? "popover.pausedShown" : "popover.showing")
            return ("dot.radiowaves.left.and.right", Theme.green, label, user?.displayName)
        case .waitingForDiscord:
            return ("exclamationmark.circle", Theme.orange, l10n.t("popover.discordNotRunning"), nil)
        case .failed(let message):
            return ("exclamationmark.triangle", Theme.red, l10n.t("header.failed"), message)
        case .disconnected, .connecting, .connected:
            return ("arrow.triangle.2.circlepath", .secondary, l10n.t("popover.connecting"), nil)
        }
    }
}

/// A static wash sampled from the current cover. No live material, blur
/// filters, or continuous animations are needed for the artwork.
private struct PlayerBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let backdrop: NSImage?
    let palette: AccentPalette

    var body: some View {
        let base = Color(nsColor: .windowBackgroundColor)
        let dark = colorScheme == .dark
        base.overlay {
            if !reduceTransparency, contrast == .standard {
                ZStack {
                    if let backdrop {
                        Image(nsImage: backdrop)
                            .resizable()
                            .interpolation(.high)
                            .opacity(dark ? 0.48 : 0.27)
                    }
                    LinearGradient(colors: [palette.primaryColor.opacity(dark ? 0.24 : 0.15),
                                            palette.secondaryColor.opacity(dark ? 0.22 : 0.10)],
                                   startPoint: .topLeading, endPoint: .trailing)
                    LinearGradient(stops: [.init(color: base.opacity(0.36), location: 0),
                                           .init(color: base.opacity(0.06), location: 0.30),
                                           .init(color: base.opacity(0.78), location: 0.62),
                                           .init(color: base, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }
}
