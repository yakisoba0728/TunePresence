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

    func testMultipleCurvesFitAndMeetAcrossTheLoop() async {
        let width: CGFloat = 316
        XCTAssertEqual(PlaybackWave.bands.count, 5)
        for band in PlaybackWave.bands {
            let bounds = PlaybackWave.path(width: width, band: band).boundingBoxOfPath
            XCTAssertGreaterThanOrEqual(bounds.width, width + PlaybackWave.span)
            XCTAssertLessThan(max(abs(bounds.minY), abs(bounds.maxY)) + 0.65, 10)
            for x in stride(from: CGFloat(0), through: width, by: 1) {
                let initial = PlaybackWave.height(at: x, band: band)
                let final = PlaybackWave.height(at: x + PlaybackWave.span, band: band)
                XCTAssertEqual(initial, final, accuracy: 0.00001)
            }
            let positions = (0...72).map { PlaybackWave.offset(at: CGFloat($0) / 72, band: band) }
            XCTAssertEqual(positions[0], 0)
            XCTAssertEqual(positions[72], PlaybackWave.span, accuracy: 0.0001)
            XCTAssertTrue(zip(positions, positions.dropFirst()).allSatisfy { $0 < $1 })
        }
    }

    func testWavesSpreadAndConvergeAtDifferentSpeeds() async {
        let gaps = (0...304).map { x in
            abs(PlaybackWave.height(at: CGFloat(x), band: -1) - PlaybackWave.height(at: CGFloat(x), band: 1))
        }
        XCTAssertLessThan(gaps.min() ?? 10, 0.1)
        XCTAssertGreaterThan(gaps.max() ?? 0, 6)
        let offsets = PlaybackWave.bands.map { PlaybackWave.offset(at: 0.25, band: $0) }
        XCTAssertEqual(Set(offsets).count, PlaybackWave.bands.count)
    }

    func testNativeSeekingAndReadOnlyProgressReuseAllOffscreenCurves() async throws {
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
        let strokes = try XCTUnwrap(layers?.compactMap { $0 as? CAShapeLayer })
        XCTAssertEqual(strokes.count, PlaybackWave.bands.count)
        let paths = try strokes.map { try XCTUnwrap($0.path) }
        XCTAssertTrue(strokes.allSatisfy { $0.animationKeys() == nil })

        display(76)
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertEqual(view.accessibilityRole(), .progressIndicator)
        XCTAssertEqual(view.accessibilityLabel(), "Progress")
        XCTAssertEqual(view.accessibilityValueDescription(), "76 / 100")
        for (stroke, path) in zip(strokes, paths) {
            XCTAssertTrue(stroke.path === path)
            XCTAssertEqual(stroke.superlayer?.bounds.width ?? 0, 316 * 0.76, accuracy: 0.01)
            XCTAssertNil(stroke.animationKeys())
        }
        XCTAssertEqual(seeks, [75])
    }
}
