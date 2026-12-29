import AppKit
import QuartzCore
import SwiftUI

/// The slider and read-only timeline use one rail. Only the elapsed part
/// moves, with Core Animation translating a small set of reusable curves.
enum PlaybackWave: Equatable {
    case flat, still, flowing

    init(playing: Bool, live: Bool, editing: Bool, reduceMotion: Bool, lowPower: Bool) {
        if !playing || editing {
            self = .flat
        } else {
            self = live && !reduceMotion && !lowPower ? .flowing : .still
        }
    }

    static let thickness: CGFloat = 2.5
    static let period: TimeInterval = 12
    static let span: CGFloat = 304
    static let bands: [CGFloat] = [-1, -0.5, 0, 0.5, 1]

    /// The lines follow the same swell. A changeable gap between them makes
    /// them meet at some crests and fan out at others. All harmonics meet
    /// exactly at the ends of the strip, so the loop has no visible seam.
    static func height(at x: CGFloat, band: CGFloat) -> CGFloat {
        let t = x * (2 * .pi / span)
        let phase = 5 * t + 0.72 * sin(2 * t - 0.6) + 0.36 * sin(3 * t)
        let swell = (4.4 + 1.2 * sin(2 * t + 0.55)) * sin(phase)
        let spread = 3.4 * cos(phase + 0.44) + 0.82 * sin(3 * t + 0.6)
        let ripple = 0.80 * sin(8 * t + 1.3 * band - 0.9)
        return swell + band * spread + ripple
    }

    static func path(width: CGFloat, band: CGFloat) -> CGPath {
        let path = CGMutablePath()
        // Catmull–Rom tangents keep the curves smooth at every display scale.
        let step: CGFloat = 4
        let segments = Int(ceil((width + span) / step))
        let ys = (-1...segments + 1).map { height(at: CGFloat($0) * step, band: band) }
        path.move(to: CGPoint(x: 0, y: ys[1]))
        for i in 0..<segments {
            let x = CGFloat(i) * step
            path.addCurve(to: CGPoint(x: x + step, y: ys[i + 2]),
                          control1: CGPoint(x: x + step / 3, y: ys[i + 1] + (ys[i + 2] - ys[i]) / 6),
                          control2: CGPoint(x: x + step * 2 / 3, y: ys[i + 2] - (ys[i + 3] - ys[i + 1]) / 6))
        }
        return path
    }

    /// Small differences in speed let the lines drift without losing their shared shape.
    /// Core Animation interpolates the keyframes, so no per-frame timers are needed.
    static func offset(at fraction: CGFloat, band: CGFloat) -> CGFloat {
        let t = 2 * CGFloat.pi * fraction
        let drift = band * 3.4 * sin(3 * t) + 1.3 * sin(2 * t) * cos(3 * t + 1.7 * band)
        return span * fraction + drift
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
    private let strokes = PlaybackWave.bands.map { _ in CAShapeLayer() }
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
        remainder.cornerRadius = PlaybackWave.thickness / 2
        elapsed.masksToBounds = true
        for (stroke, band) in zip(strokes, PlaybackWave.bands) {
            stroke.anchorPoint = .zero
            stroke.lineWidth = band == 0 ? 0.9 : 0.65
            stroke.opacity = 1 - Float(abs(band)) * 0.43
            stroke.fillColor = nil
            stroke.lineCap = .round
            elapsed.addSublayer(stroke)
        }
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
        for stroke in strokes { stroke.strokeColor = accent }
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
            elapsed.backgroundColor = strokes.first?.strokeColor
            elapsed.mask = nil
            for stroke in strokes { stroke.isHidden = true }
            stop()
            return
        }

        elapsed.frame = CGRect(x: 0, y: 0, width: split, height: bounds.height)
        elapsed.cornerRadius = 0
        elapsed.backgroundColor = nil
        let width = bounds.width
        for (stroke, band) in zip(strokes, PlaybackWave.bands) {
            stroke.isHidden = false
            if pathWidth != width { stroke.path = PlaybackWave.path(width: width, band: band) }
            stroke.bounds = CGRect(x: 0, y: -middle, width: width + PlaybackWave.span, height: bounds.height)
            stroke.position = CGPoint(x: -PlaybackWave.span, y: 0)
            stroke.contentsScale = window?.backingScaleFactor ?? 2
        }
        pathWidth = width
        // Feather both ends without rebuilding paths as the song advances.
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
        guard strokes.first?.animation(forKey: Self.animationKey) == nil else { return }
        for (stroke, band) in zip(strokes, PlaybackWave.bands) {
            let flow = CAKeyframeAnimation(keyPath: "transform.translation.x")
            flow.values = (0...72).map { PlaybackWave.offset(at: CGFloat($0) / 72, band: band) }
            flow.calculationMode = .linear
            flow.duration = PlaybackWave.period
            flow.repeatCount = .infinity
            flow.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            stroke.add(flow, forKey: Self.animationKey)
        }
    }

    func stop() {
        for stroke in strokes { stroke.removeAnimation(forKey: Self.animationKey) }
    }

    #if DEBUG
    /// Step the actual player layer by a fraction of a cycle for offline documentation.
    func drawSnapshotPhase(_ phase: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (stroke, band) in zip(strokes, PlaybackWave.bands) {
            let x = PlaybackWave.offset(at: phase, band: band)
            stroke.setAffineTransform(CGAffineTransform(translationX: x, y: 0))
        }
        CATransaction.commit()
    }
    #endif
}
