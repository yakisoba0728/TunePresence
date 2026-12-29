import AppKit
import QuartzCore
import SwiftUI

/// The slider and read-only timeline use one rail. Only the elapsed part
/// moves, with Core Animation translating one reusable stroke by one period.
enum PlaybackWave: Equatable {
    case flat, still, flowing

    init(playing: Bool, live: Bool, editing: Bool, reduceMotion: Bool, lowPower: Bool) {
        if !playing || editing {
            self = .flat
        } else {
            self = live && !reduceMotion && !lowPower ? .flowing : .still
        }
    }

    static let wavelength: CGFloat = 23
    static let amplitude: CGFloat = 3.5
    static let thickness: CGFloat = 3

    /// A cubic per quarter cycle, using the sine's end values and slopes.
    /// Two extra cycles cover both sides during the entire translation.
    static func path(width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let quarter = wavelength / 4
        let slope = amplitude * .pi / 6
        var x: CGFloat = 0
        var peak = amplitude
        path.move(to: .zero)
        while x < width + wavelength * 2 {
            let rise = peak > 0 ? slope : -slope
            path.addCurve(to: CGPoint(x: x + quarter, y: peak),
                          control1: CGPoint(x: x + quarter / 3, y: rise),
                          control2: CGPoint(x: x + 2 * quarter / 3, y: peak))
            x += quarter
            path.addCurve(to: CGPoint(x: x + quarter, y: 0),
                          control1: CGPoint(x: x + quarter / 3, y: peak),
                          control2: CGPoint(x: x + 2 * quarter / 3, y: rise))
            x += quarter
            peak = -peak
        }
        return path
    }
}

struct WaveProgressTrack: NSViewRepresentable {
    let position: Double
    let duration: Double
    let motion: PlaybackWave
    let tint: Color
    let label: String
    let value: String
    let seek: ((Double) -> Void)?
    let editing: (Bool) -> Void

    func makeNSView(context: Context) -> WaveTrackView {
        WaveTrackView(frame: .zero)
    }

    func updateNSView(_ view: WaveTrackView, context: Context) {
        let dark = context.environment.colorScheme == .dark
        let accent = tint.mix(with: dark ? .white : .black, by: dark ? 0.33 : 0.21)
        let rail = (dark ? Color.white : Color.black).opacity(dark ? 0.22 : 0.17)
        view.configure(self, accent: accent.resolve(in: context.environment).cgColor,
                       rail: rail.resolve(in: context.environment).cgColor)
    }

    static func dismantleNSView(_ view: WaveTrackView, coordinator: ()) {
        view.stop()
    }
}

/// Keep native pointer tracking, keyboard handling, focus ring, VoiceOver
/// adjustment and knob rendering. Only the standard straight track is omitted.
private final class WaveSliderCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {}
}

private final class WaveSlider: NSSlider {
    override class var cellClass: AnyClass? {
        get { WaveSliderCell.self }
        set {}
    }

    var editing: ((Bool) -> Void)?

    override func mouseDown(with event: NSEvent) {
        editing?(true)
        defer { editing?(false) }
        super.mouseDown(with: event)
    }
}

final class WaveTrackView: NSView {
    private let remainder = CALayer()
    private let elapsed = CALayer()
    private let stroke = CAShapeLayer()
    private let fade = CAGradientLayer()
    private var pathWidth: CGFloat = 0
    private var slider: WaveSlider?
    private var progress: WaveProgressTrack?
    private var dragging = false
    private static let animationKey = "flow"

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(remainder)
        layer?.addSublayer(elapsed)
        elapsed.addSublayer(stroke)
        remainder.cornerRadius = PlaybackWave.thickness / 2
        elapsed.masksToBounds = true
        stroke.anchorPoint = .zero
        stroke.lineWidth = PlaybackWave.thickness
        stroke.fillColor = nil
        stroke.lineCap = .round
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        let opaque = NSColor.black.cgColor
        let transparent = NSColor.clear.cgColor
        fade.colors = [transparent, opaque, opaque, transparent]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ progress: WaveProgressTrack, accent: CGColor, rail: CGColor) {
        self.progress = progress
        if progress.seek != nil {
            if slider == nil {
                let control = WaveSlider(frame: bounds)
                control.controlSize = .small
                control.isVertical = false
                control.userInterfaceLayoutDirection = .leftToRight
                control.isContinuous = true
                control.target = self
                control.action = #selector(scrub(_:))
                control.editing = { [weak self] value in
                    guard let self else { return }
                    dragging = value
                    updateLayers()
                    self.progress?.editing(value)
                }
                addSubview(control)
                slider = control
            }
            if !dragging {
                slider?.maxValue = progress.duration
                slider?.doubleValue = progress.position
            }
            setAccessibilityElement(false)
            // AppKit exposes NSSliderCell itself as the AXSlider element.
            slider?.cell?.setAccessibilityLabel(progress.label)
            slider?.cell?.setAccessibilityValueDescription(progress.value)
        } else {
            slider?.removeFromSuperview()
            slider = nil
            dragging = false
            setAccessibilityElement(true)
            setAccessibilityRole(.progressIndicator)
            setAccessibilityLabel(progress.label)
            setAccessibilityValue(progress.position)
            setAccessibilityMinValue(0)
            setAccessibilityMaxValue(progress.duration)
            setAccessibilityValueDescription(progress.value)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        remainder.backgroundColor = rail
        stroke.strokeColor = accent
        CATransaction.commit()
        needsLayout = true
    }

    @objc private func scrub(_ sender: NSSlider) {
        updateLayers()
        progress?.seek?(sender.doubleValue)
    }

    override func layout() {
        super.layout()
        slider?.frame = bounds
        updateLayers()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
        else { needsLayout = true }
    }

    private func updateLayers() {
        guard let progress, bounds.width > 0, bounds.height > 0 else {
            stop()
            return
        }
        let motion = dragging ? PlaybackWave.flat : progress.motion
        let split, tail: CGFloat
        if let slider, let cell = slider.cell as? NSSliderCell {
            // The native thumb is translucent when the window is inactive.
            let knob = cell.knobRect(flipped: slider.isFlipped)
            split = max(0, knob.minX)
            tail = min(bounds.width, knob.maxX)
        } else {
            split = bounds.width * min(1, max(0, progress.position / progress.duration))
            tail = min(bounds.width, split + (split > 0 && motion != .flat ? 2 : 0))
        }
        let thickness = PlaybackWave.thickness
        let middle = bounds.midY

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        remainder.frame = CGRect(x: tail, y: middle - thickness / 2,
                                 width: bounds.width - tail, height: thickness)
        if motion == .flat {
            elapsed.frame = CGRect(x: 0, y: middle - thickness / 2, width: split, height: thickness)
            elapsed.cornerRadius = thickness / 2
            elapsed.backgroundColor = stroke.strokeColor
            elapsed.mask = nil
            stroke.isHidden = true
            stop()
            return
        }

        elapsed.frame = CGRect(x: 0, y: 0, width: split, height: bounds.height)
        elapsed.cornerRadius = 0
        elapsed.backgroundColor = nil
        stroke.isHidden = false
        if pathWidth != bounds.width {
            pathWidth = bounds.width
            stroke.path = PlaybackWave.path(width: pathWidth)
        }
        stroke.bounds = CGRect(x: 0, y: -middle, width: pathWidth + PlaybackWave.wavelength * 2, height: bounds.height)
        stroke.position = CGPoint(x: -PlaybackWave.wavelength, y: 0)
        stroke.contentsScale = window?.backingScaleFactor ?? 2
        // Feather both ends without rebuilding the sine path as the song advances.
        let edge = min(0.5, 4 / max(split, 1))
        fade.frame = elapsed.bounds
        fade.locations = [0, NSNumber(value: Double(edge)), NSNumber(value: Double(1 - edge)), 1]
        elapsed.mask = fade
        if motion == .flowing, split > 4, progress.position < progress.duration,
           window?.occlusionState.contains(.visible) == true, !isHiddenOrHasHiddenAncestor {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        guard stroke.animation(forKey: Self.animationKey) == nil else { return }
        let flow = CABasicAnimation(keyPath: "transform.translation.x")
        flow.fromValue = 0
        flow.toValue = PlaybackWave.wavelength
        flow.timingFunction = CAMediaTimingFunction(name: .linear)
        flow.duration = 1.55
        flow.repeatCount = .infinity
        flow.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        stroke.add(flow, forKey: Self.animationKey)
    }

    func stop() {
        stroke.removeAnimation(forKey: Self.animationKey)
    }
}
