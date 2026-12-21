import AppKit
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// First-launch onboarding window content.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    var onFinish: () -> Void

    var body: some View {
        let l10n = model.l10n
        VStack(spacing: 0) {
            Spacer(minLength: 34)

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 100, height: 100)
                .shadow(color: Theme.pink.opacity(0.5), radius: 24, y: 12)

            Text(l10n.t("welcome.title"))
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.top, 18)

            Text(l10n.t("welcome.subtitle"))
                .font(.system(size: 13.5))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 48)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 14) {
                featureRow(
                    icon: "menubar.rectangle",
                    tint: Theme.coral,
                    title: l10n.t("welcome.feature1.title"),
                    body: l10n.t("welcome.feature1.body")
                )
                featureRow(
                    icon: "photo.on.rectangle.angled",
                    tint: Theme.pink,
                    title: l10n.t("welcome.feature2.title"),
                    body: l10n.t("welcome.feature2.body")
                )
                featureRow(
                    icon: "lock.shield.fill",
                    tint: Theme.violet,
                    title: l10n.t("welcome.feature3.title"),
                    body: l10n.t("welcome.feature3.body")
                )
            }
            .padding(.horizontal, 44)
            .padding(.top, 26)

            Spacer(minLength: 16)

            permissionCard(l10n)
                .padding(.horizontal, 30)

            Toggle(isOn: Binding(
                get: { model.settings.launchAtLogin },
                set: { model.settings.setLaunchAtLogin($0) }
            )) {
                Text(l10n.t("welcome.launchAtLogin"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
            }
            .toggleStyle(.checkbox)
            .padding(.top, 14)

            Text(l10n.t("welcome.note"))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.48))
                .multilineTextAlignment(.center)
                .padding(.top, 8)

            Button(action: onFinish) {
                Text(l10n.t("welcome.start"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12.5)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Theme.accent)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(
                                LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.0)], startPoint: .top, endPoint: .center)
                            )
                    )
                    .shadow(color: Theme.pink.opacity(0.4), radius: 14, y: 6)
            }
            .buttonStyle(PressButtonStyle())
            .padding(.horizontal, 30)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .frame(width: 500, height: 680)
        .background(WelcomeBackground())
        .environment(\.colorScheme, .dark)
        .localizedLayoutDirection(l10n)
        .task {
            model.refreshAccessStatus()
        }
    }

    private func featureRow(icon: String, tint: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(0.07))
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.09), lineWidth: 0.5)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.64))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func permissionCard(_ l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    Circle()
                        .fill(permissionTint.opacity(0.2))
                    Image(systemName: permissionIcon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(permissionTint)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 3) {
                    Text(permissionTitle(l10n))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(permissionBody(l10n))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.64))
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
                    .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                }
                .buttonStyle(PressButtonStyle())
                .disabled(model.isRequestingAccess)
            }
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.11), lineWidth: 0.5)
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
                    Color(red: 0.075, green: 0.07, blue: 0.115),
                    Color(red: 0.042, green: 0.042, blue: 0.07),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            glow(Theme.coral, opacity: 0.34, size: 780, x: 220, y: -310)
            glow(Theme.violet, opacity: 0.30, size: 720, x: -230, y: 330)
        }
        .ignoresSafeArea()
        .clipped()
    }

    private func glow(_ color: Color, opacity: Double, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(opacity * 0.45), color.opacity(opacity * 0.1), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }
}
