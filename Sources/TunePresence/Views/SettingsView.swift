import SwiftUI
import TunePresenceL10n

enum SettingsTab: String, CaseIterable, Hashable {
    case general, sources, presence, artwork, advanced, about

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .sources: return "hifispeaker.2"
        case .presence: return "dot.radiowaves.left.and.right"
        case .artwork: return "photo.on.rectangle.angled"
        case .advanced: return "wrench.and.screwdriver"
        case .about: return "info.circle"
        }
    }
}

/// Only the selected pane is mounted. Closing or covering the window also
/// suspends its live preview and browser connection checks.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: SettingsTab
    @State private var visible: Bool?

    init(initialTab: SettingsTab = .general) {
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        let l10n = model.l10n
        HStack(spacing: 0) {
            sidebar(l10n)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 730, height: 554)
        .background(Color(nsColor: .windowBackgroundColor))
        .background { WindowVisibility { visible = $0 }.allowsHitTesting(false) }
        .localizedLayoutDirection(l10n)
        .onChange(of: model.requestedSettingsTab, initial: true) { _, requested in
            guard let requested else { return }
            tab = requested
            model.requestedSettingsTab = nil
        }
    }

    @ViewBuilder private var detail: some View {
        switch tab {
        case .general: GeneralSettingsTab(showStatus: visible != false)
        case .sources: SourcesSettingsTab(active: visible == true)
        case .presence: PresenceSettingsTab(showPreview: visible != false)
        case .artwork: ArtworkSettingsTab()
        case .advanced: AdvancedSettingsTab()
        case .about: AboutSettingsTab(active: visible == true)
        }
    }

    private func sidebar(_ l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("TunePresence").font(.system(size: 13.5, weight: .bold))
                    Text(model.currentVersion)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 14)
            .padding(.top, 19)
            .padding(.bottom, 17)

            List(selection: $tab) {
                ForEach(SettingsTab.allCases, id: \.self) { item in
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(item == tab ? Color.primary : Color.secondary)
                            .frame(width: 19)
                            .accessibilityHidden(true)
                        Text(l10n.t("settings.tab.\(item.rawValue)"))
                            .font(.system(size: 13, weight: item == tab ? .semibold : .regular))
                            .fixedSize(horizontal: false, vertical: true)
                        if item == .about, model.updateAvailable {
                            Spacer(minLength: 2)
                            Circle().fill(Theme.green).frame(width: 7, height: 7)
                        }
                    }
                    .frame(minHeight: 27)
                    .tag(item)
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.sidebar)
            .accessibilityLabel(l10n.t("popover.settings"))

            Divider().padding(.horizontal, 15)
            Button(action: model.quit) {
                Label(l10n.t("settings.quit"), systemImage: "power")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .padding(16)
            }
            .buttonStyle(.plain)
        }
        .frame(width: 174)
        .background(LinearGradient(colors: [Theme.violet.opacity(0.06), Theme.pink.opacity(0.025)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
