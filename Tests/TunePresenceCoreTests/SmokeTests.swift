import XCTest
@testable import TunePresenceCore

final class SmokeTests: XCTestCase {
    func testNowPlayingInterpolation() {
        let sampled = Date(timeIntervalSince1970: 1_000)
        let np = NowPlaying(title: "Song", artist: "Artist", duration: 200, position: 10, state: .playing, sampledAt: sampled)
        XCTAssertEqual(np.position(at: sampled.addingTimeInterval(30)), 40, accuracy: 0.001)
        XCTAssertEqual(np.position(at: sampled.addingTimeInterval(500)), 200, accuracy: 0.001)
    }
}
