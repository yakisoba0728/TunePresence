import SwiftUI
import TunePresenceCore

/// The native slider supplies keyboard and VoiceOver adjustment. Read-only
/// sources never render a slider, hover effect, or gesture recognizer.
struct PlaybackProgress: View {
    let item: NowPlaying
    let tint: Color
    let label: String
    let live: Bool
    var onSeek: ((Double) -> Void)?

    @State private var editing = false
    @State private var target: Double?

    var body: some View {
        Group {
            if live {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    progress(at: context.date)
                }
            } else {
                progress(at: .now)
            }
        }
        // Physical playback order remains the same in right-to-left languages.
        .environment(\.layoutDirection, .leftToRight)
        .task(id: editing ? nil : target) {
            guard !editing, let target, let onSeek else { return }
            // Coalesce keyboard repeats. A drag produces one command at release.
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            onSeek(target / item.duration)
            // Keep the thumb in place until the player has received the command.
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { self.target = nil }
        }
        .onChange(of: onSeek == nil) { _, readOnly in
            if readOnly {
                target = nil
                editing = false
            }
        }
    }

    private func progress(at date: Date) -> some View {
        let sampled = item.position(at: date)
        let position = min(item.duration, max(0, target ?? (sampled.isFinite ? sampled : 0)))
        let elapsed = formatTime(position)
        let value = "\(elapsed) / \(formatTime(item.duration))"
        return VStack(spacing: 2) {
            if onSeek != nil {
                Slider(
                    value: Binding(get: { position }, set: { target = $0 }),
                    in: 0...item.duration,
                    onEditingChanged: { editing = $0 }
                )
                .controlSize(.small)
                .tint(tint)
                .accessibilityLabel(label)
                .accessibilityValue(value)
            } else {
                ProgressView(value: position, total: item.duration)
                    .progressViewStyle(.linear)
                    .tint(tint)
                    .accessibilityLabel(label)
                    .accessibilityValue(value)
            }
            HStack {
                Text(elapsed)
                Spacer()
                Text("−\(formatTime(item.duration - position))")
            }
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.primary.opacity(0.72))
            .accessibilityHidden(true)
        }
    }
}
