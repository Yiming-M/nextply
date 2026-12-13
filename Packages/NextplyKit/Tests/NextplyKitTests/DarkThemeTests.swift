import ChessCore
import NextplyKit
import Testing

/// Duolingo's dark theme, from Yiming's recording `2026-12-13T16-21-59` (local
/// only): Black's 4... Bb4+ lands on the brown last-move highlight, and White's
/// king is drawn cracked because it is in check.
struct DarkThemeTests {
    static let session = ReplayTests.sessions.first { $0.lastPathComponent == "2026-12-13T16-21-59" }

    @Test(.enabled(if: session != nil, "needs the recording 2026-12-13T16-21-59"))
    func checkOnTheHighlightIsCommitted() throws {
        let frames = try Replay.frames(in: Self.session!)
        let calibration = try BoardCalibration(startingPosition: Replay.image(frames[0].url))
        #expect(calibration.orientation == .whiteAtBottom)
        // The position after 1. d4 d5 2. Nf3 e6 3. c4 dxc4 4. e3.
        let start = try FENSerializer().validatedPosition(from: "rnbqkbnr/ppp2ppp/4p3/8/2pP4/4PN2/PP3PPP/RNBQKB1R b KQkq - 0 4")
        var tracker = MoveTracker(start: start, orientation: calibration.orientation)

        // Frame 100: the board at rest after 4... Bb4+.
        let afterCheck = try calibration.observe(Replay.image(frames[99].url))
        tracker.observe(afterCheck, at: .seconds(0))
        #expect(tracker.observe(afterCheck, at: .seconds(0.5)) == .committed([try Move(string: "f8b4")]))
        #expect(tracker.status == .synchronised)

        // The recording's last frame, a minute later, shows the same position.
        let last = try calibration.observe(Replay.image(frames[frames.count - 1].url))
        tracker.observe(last, at: .seconds(60))
        tracker.observe(last, at: .seconds(60.5))
        #expect(tracker.status == .synchronised)
        #expect(tracker.moves.count == 1)
    }
}
