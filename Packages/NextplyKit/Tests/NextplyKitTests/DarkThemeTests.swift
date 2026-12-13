import ChessCore
import CoreGraphics
import Foundation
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

    /// A capture of the whole Safari window (local only, not in git): Duolingo's dark
    /// theme with Yiming playing Black, after 1. e4 (seen from Black's side, the moved
    /// pawn stands in the king's file). The board's frame is about as
    /// light as the light squares, the page about as dark as the dark ones, and
    /// Oscar's avatar overlaps the top edge.
    static let window: URL? = {
        guard let session = ReplayTests.sessions.first?.deletingLastPathComponent() else { return nil }
        let url = session.appending(path: "window-2026-12-13T16-42-dark/window.png")
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }()

    @Test(.enabled(if: window != nil, "needs Fixtures/Recorded/window-2026-12-13T16-42-dark/window.png"))
    func blackAtTheBottomWithALooseBox() throws {
        let window = try Replay.image(Self.window!)
        // The squares in that capture, measured by hand: 127-pixel squares from x = 435, y = 709.
        let squares = CGRect(x: 435, y: 709, width: 1016, height: 1016)
        let boxes = [
            CGRect(x: 412, y: 693, width: 1051, height: 1072),  // Yiming's box in the Live tab
            CGRect(x: 435, y: 709, width: 1016, height: 1016),  // exactly the squares
            CGRect(x: 335, y: 609, width: 1216, height: 1216),  // a tenth of the board on every side
            CGRect(x: 420, y: 600, width: 1050, height: 1160),  // more of the avatar above
            CGRect(x: 440, y: 712, width: 1006, height: 1008),  // cutting slightly into the board
        ]
        for box in boxes {
            let image = window.cropping(to: box)!
            let calibration = try BoardCalibration(startingPosition: image)
            #expect(calibration.orientation == .blackAtBottom, "box \(box)")
            let found = CGRect(
                x: box.minX + calibration.squares.minX * box.width, y: box.minY + calibration.squares.minY * box.height,
                width: calibration.squares.width * box.width, height: calibration.squares.height * box.height
            )
            let errors = [found.minX - squares.minX, found.minY - squares.minY, found.maxX - squares.maxX, found.maxY - squares.maxY]
                .map { abs($0) / 127 }
            #expect(errors.allSatisfy { $0 <= 0.015 }, "box \(box): edges off by \(errors) of a square")

            // The board is the starting position after 1. e4.
            var tracker = MoveTracker(orientation: calibration.orientation)
            let observation = try calibration.observe(image)
            tracker.observe(observation, at: .seconds(0))
            #expect(tracker.observe(observation, at: .seconds(0.5)) == .committed([try Move(string: "e2e4")]), "box \(box)")
        }
    }
}
