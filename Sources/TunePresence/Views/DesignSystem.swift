import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// External links shown in the app.
enum AppLinks {
    static let repository = URL(string: "https://github.com/yakisoba0728/TunePresence")!
}


/// Accent colours sampled from the current album artwork so the panel quietly adapts to each cover.
struct AccentPalette: Equatable {
    let primary: NSColor
    let secondary: NSColor

    static let fallback = AccentPalette(
        primary: NSColor(srgbRed: 0.97, green: 0.27, blue: 0.40, alpha: 1),
        secondary: NSColor(srgbRed: 0.52, green: 0.30, blue: 0.93, alpha: 1)
    )

    var primaryColor: Color { Color(nsColor: primary) }
    var secondaryColor: Color { Color(nsColor: secondary) }

    var gradient: LinearGradient {
        LinearGradient(colors: [primaryColor, secondaryColor], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var horizontalGradient: LinearGradient {
        LinearGradient(colors: [primaryColor, secondaryColor], startPoint: .leading, endPoint: .trailing)
    }

    /// A readable tint of the accent for text on the given appearance.
    func textColor(for scheme: ColorScheme) -> Color {
        primaryColor.mix(with: scheme == .dark ? .white : .black, by: scheme == .dark ? 0.34 : 0.16)
    }
}

/// Shared visual language for TunePresence.
enum Theme {
    static let coral = Color(red: 1.00, green: 0.24, blue: 0.36)
    static let pink = Color(red: 0.95, green: 0.18, blue: 0.45)
    static let magenta = Color(red: 0.78, green: 0.20, blue: 0.68)
    static let violet = Color(red: 0.48, green: 0.25, blue: 0.96)
    static let indigo = Color(red: 0.33, green: 0.32, blue: 0.95)

    static let accent = LinearGradient(
        colors: [coral, pink, magenta, violet],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let accentHorizontal = LinearGradient(
        colors: [coral, violet],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let green = Color(red: 0.20, green: 0.80, blue: 0.36)
    static let orange = Color(red: 1.0, green: 0.62, blue: 0.04)
    static let yellow = Color(red: 1.0, green: 0.80, blue: 0.10)
    static let red = Color(red: 1.0, green: 0.27, blue: 0.23)
}

/// A small rounded app mark used in headers.
struct AppMark: View {
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(Theme.accent)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.pink.opacity(0.35), radius: size * 0.25, y: size * 0.1)
    }
}

/// Capsule showing the Discord connection state.
struct ConnectionPill: View {
    let state: DiscordConnectionState
    let l10n: L10n
    var showsText: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.7), radius: 2)
            if showsText {
                Text(text)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, showsText ? 9 : 6)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(.primary.opacity(0.055)))
        .overlay(Capsule().strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
    }

    private var color: Color {
        switch state {
        case .connected: return Theme.green
        case .connecting: return Theme.yellow
        case .waitingForDiscord: return Theme.orange
        case .failed: return Theme.red
        case .disconnected: return .secondary
        }
    }

    private var text: String {
        switch state {
        case .connected: return l10n.t("header.connected")
        case .connecting: return l10n.t("header.connecting")
        case .waitingForDiscord: return l10n.t("header.waiting")
        case .failed: return l10n.t("header.failed")
        case .disconnected: return l10n.t("header.off")
        }
    }
}

/// Button style that gently shrinks while pressed.
struct PressButtonStyle: SwiftUI.ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

/// Circular hover-highlighted icon button.
struct HoverIconButton: View {
    let systemName: String
    var size: CGFloat = 13
    var frameSize: CGFloat = 28
    var help: String = ""
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.primary.opacity(hovering ? 0.95 : 0.58))
                .frame(width: frameSize, height: frameSize)
                .background(Circle().fill(.primary.opacity(hovering ? 0.075 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(help)
    }
}

/// Animated three-bar equalizer used as a badge over the artwork.
struct EqualizerBadge: View {
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !playing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = Double(index) * 1.3
                    let wave = playing ? (sin(t * (5.0 + Double(index) * 1.1) + phase) * 0.5 + 0.5) : 0.12
                    Capsule()
                        .fill(.white)
                        .frame(width: 2.5, height: 4 + 10 * wave)
                }
            }
            .frame(width: 34, height: 26)
            .background(Color.black.opacity(0.36), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        }
        .padding(11)
    }
}

/// Formats seconds as `m:ss` (or `h:mm:ss` for long tracks).
func formatTime(_ time: TimeInterval) -> String {
    let total = Int(max(0, time).rounded(.down))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let seconds = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, seconds)
    }
    return String(format: "%d:%02d", minutes, seconds)
}

/// Applies the interface layout direction for right-to-left languages.
extension View {
    func localizedLayoutDirection(_ l10n: L10n) -> some View {
        environment(\.layoutDirection, l10n.resolved.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}
