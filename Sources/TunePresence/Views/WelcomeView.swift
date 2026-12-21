import AppKit
import SwiftUI
import TunePresenceCore

/// First-launch onboarding window content.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    var onFinish: () -> Void

    var body: some View {
        let l10n = model.l10n
        VStack(spacing: 0) {
                Spacer(minLength: 30)

                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .shadow(color: Theme.pink.opacity(0.45), radius: 22, y: 10)

                Text(l10n.t("welcome.title"))
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.top, 16)

                Text(l10n.t("welcome.subtitle"))
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 46)
                    .padding(.top, 7)

                VStack(alignment: .leading, spacing: 13) {
                    featureRow(
                        icon: "menubar.rectangle",
                        title: l10n.t("welcome.feature1.title"),
                        body: l10n.t("welcome.feature1.body")
                    )
                    featureRow(
                        icon: "photo.on.rectangle.angled",
                        title: l10n.t("welcome.feature2.title"),
                        body: l10n.t("welcome.feature2.body")
                    )
                    featureRow(
                        icon: "lock.shield.fill",
                        title: l10n.t("welcome.feature3.title"),
                        body: l10n.t("welcome.feature3.body")
                    )
                }
                .padding(.horizontal, 44)
                .padding(.top, 24)

                Spacer(minLength: 16)

                permissionCard(l10n)
                    .padding(.horizontal, 30)

                Text(l10n.t("welcome.note"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.top, 10)

                Button(action: onFinish) {
                    Text(l10n.t("welcome.start"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.accent)
                        )
                        .shadow(color: Theme.pink.opacity(0.4), radius: 12, y: 5)
                }
                .buttonStyle(PressButtonStyle())
                .padding(.horizontal, 30)
                .padding(.top, 14)
                .padding(.bottom, 28)
        }
        .frame(width: 480, height: 660)
        .background(WelcomeBackground())
        .environment(\.colorScheme, .dark)
        .task {
            model.refreshAccessStatus()
        }
    }

    private func featureRow(icon: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.white.opacity(0.10))
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.pink)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func permissionCard(_ l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    Circle()
                        .fill(permissionTint.opacity(0.18))
                    Image(systemName: permissionIcon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(permissionTint)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 3) {
                    Text(permissionTitle(l10n))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(permissionBody(l10n))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if model.musicAccessGranted != true {
                Button {
                    Task { await model.requestMusicAccess() }
                } label: {
                    HStack(spacing: 6) {
                        if model.isRequestingAccess {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text(l10n.t("welcome.permission.button"))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                }
                .buttonStyle(PressButtonStyle())
                .disabled(model.isRequestingAccess)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
        )
    }

    private var permissionTint: Color {
        switch model.musicAccessGranted {
        case .some(true): return Theme.green
        case .some(false): return Theme.red
        case .none: return Theme.orange
        }
    }

    private var permissionIcon: String {
        switch model.musicAccessGranted {
        case .some(true): return "checkmark"
        case .some(false): return "exclamationmark"
        case .none: return "lock.open.fill"
        }
    }

    private func permissionTitle(_ l10n: L10n) -> String {
        switch model.musicAccessGranted {
        case .some(true): return l10n.t("welcome.permission.granted")
        case .some(false): return l10n.t("welcome.permission.denied")
        case .none: return l10n.t("welcome.permission.title")
        }
    }

    private func permissionBody(_ l10n: L10n) -> String {
        switch model.musicAccessGranted {
        case .some(true): return l10n.t("welcome.permission.grantedBody")
        case .some(false): return l10n.t("welcome.permission.deniedBody")
        case .none: return l10n.t("welcome.permission.body")
        }
    }
}

private struct WelcomeBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.10, green: 0.07, blue: 0.18),
                    Color(red: 0.05, green: 0.05, blue: 0.11),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            glow(Theme.pink, opacity: 0.55, size: 620, x: 180, y: -240)
            glow(Theme.indigo, opacity: 0.6, size: 620, x: -190, y: 260)
            glow(Theme.purple, opacity: 0.35, size: 460, x: 50, y: 30)
        }
        .ignoresSafeArea()
        .clipped()
    }

    private func glow(_ color: Color, opacity: Double, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(opacity * 0.5), color.opacity(opacity * 0.12), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }
}

/// Hosts `WelcomeView` in a standalone window for first launch.
@MainActor
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 660),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "TunePresence"
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(red: 0.06, green: 0.05, blue: 0.12, alpha: 1)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        // The root view needs `self` so its finish action can close the window.
        let finishAction: () -> Void = { [weak self] in self?.finish() }
        window.contentView = NSHostingView(rootView: WelcomeView(onFinish: finishAction).environment(model))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        model.settings.hasCompletedOnboarding = true
        close()
    }

    func windowWillClose(_ notification: Notification) {
        // Closing the welcome window manually also counts as completing onboarding.
        model.settings.hasCompletedOnboarding = true
    }
}
