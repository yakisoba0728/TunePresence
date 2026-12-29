import AppKit
import QuartzCore
import XCTest
@testable import TunePresence

@MainActor
final class PlaybackWaveTests: XCTestCase {
    func testOnlyVisibleUnrestrictedPlaybackFlows() async {
        func motion(playing: Bool = true, live: Bool = true, editing: Bool = false,
                    reduced: Bool = false, lowPower: Bool = false) -> PlaybackWave {
            PlaybackWave(playing: playing, live: live, editing: editing, reduceMotion: reduced, lowPower: lowPower)
        }
        XCTAssertEqual(motion(), .flowing)
        XCTAssertEqual(motion(live: false), .still)
        XCTAssertEqual(motion(reduced: true), .still)
        XCTAssertEqual(motion(lowPower: true), .still)
        XCTAssertEqual(motion(editing: true), .flat)
        XCTAssertEqual(motion(playing: false), .flat)
        XCTAssertEqual(motion(playing: false, live: false, reduced: true), .flat)
    }

    func testWaveCoversEntireTranslationAndFitsTheTrack() async {
        let width: CGFloat = 316
        let bounds = PlaybackWave.path(width: width).boundingBoxOfPath
        XCTAssertGreaterThanOrEqual(bounds.width, width + PlaybackWave.wavelength * 2)
        XCTAssertEqual(bounds.minY, -PlaybackWave.amplitude, accuracy: 0.01)
        XCTAssertEqual(bounds.maxY, PlaybackWave.amplitude, accuracy: 0.01)
        XCTAssertLessThan(bounds.height + PlaybackWave.thickness, 20)
    }

    func testNativeSeekingAndReadOnlyProgressShareAStaticOffscreenStroke() async throws {
        let view = WaveTrackView(frame: NSRect(x: 0, y: 0, width: 316, height: 20))
        func display(_ position: Double, seek: ((Double) -> Void)? = nil) {
            let timeline = WaveProgressTrack(
                position: position, duration: 100, motion: .flowing, tint: .blue, label: "Progress",
                value: "\(Int(position)) / 100", seek: seek, editing: { _ in }
            )
            view.configure(timeline, accent: NSColor.blue.cgColor, rail: NSColor.gray.cgColor)
            view.layoutSubtreeIfNeeded()
        }

        var seeks = [Double]()
        display(42) { seeks.append($0) }
        let slider = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSlider }.first)
        XCTAssertEqual(slider.doubleValue, 42)
        XCTAssertEqual(slider.cell?.accessibilityRole(), .slider)
        XCTAssertEqual(slider.cell?.accessibilityLabel(), "Progress")
        XCTAssertEqual(slider.cell?.accessibilityValueDescription(), "42 / 100")
        slider.doubleValue = 75
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        XCTAssertEqual(seeks, [75])

        let layers = view.layer?.sublayers?.flatMap { $0.sublayers ?? [] }
        let stroke = try XCTUnwrap(layers?.compactMap { $0 as? CAShapeLayer }.first)
        let path = try XCTUnwrap(stroke.path)
        XCTAssertNil(stroke.animationKeys())

        display(76)
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertEqual(view.accessibilityRole(), .progressIndicator)
        XCTAssertEqual(view.accessibilityLabel(), "Progress")
        XCTAssertEqual(view.accessibilityValueDescription(), "76 / 100")
        XCTAssertTrue(stroke.path === path)
        XCTAssertEqual(stroke.superlayer?.bounds.width ?? 0, 316 * 0.76, accuracy: 0.01)
        XCTAssertNil(stroke.animationKeys())
        XCTAssertEqual(seeks, [75])
    }
}
