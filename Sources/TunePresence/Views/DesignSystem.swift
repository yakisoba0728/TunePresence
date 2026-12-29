import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// External links shown in the app.
enum AppLinks {
    static let repository = URL(string: "https://github.com/yakisoba0728/TunePresence")!
    static let extensionGuide = repository.appendingPathComponent("tree/main/extension")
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
        primaryColor.mix(with: scheme == .dark ? .white : .black, by: scheme == .dark ? 0.55 : 0.44)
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
        .accessibilityHidden(true)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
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
                .foregroundStyle(.primary.opacity(hovering ? 1.0 : 0.78))
                .frame(width: frameSize, height: frameSize)
                .background(Circle().fill(.primary.opacity(hovering ? 0.075 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(help)
        .help(help)
    }
}

/// Formats seconds as `m:ss` (or `h:mm:ss` for long tracks).
func formatTime(_ time: TimeInterval) -> String {
    guard time.isFinite, time >= 0, time < Double(Int32.max) else { return "0:00" }
    let total = Int(time)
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
