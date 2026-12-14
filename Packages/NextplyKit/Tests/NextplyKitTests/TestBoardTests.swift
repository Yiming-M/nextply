import AppKit
import ChessCore
import NextplyKit
import Testing
import WebKit

/// End to end on the bundled test page, `Fixtures/TestBoard/board.html`: WebKit
/// renders it offscreen (no window, nothing on screen), and its board region is
/// fed through calibration, recognition and the tracker frame by frame, as the
/// app does with captured frames. The page replays a game with en passant, a
/// promotion with an on-screen picker, castling on both sides, a check, slide
/// animations, last-move highlights and capture rings.
@MainActor
struct TestBoardTests {
    @Test func tracksTheWholeGameAtTenFramesPerSecond() async throws {
        let page = try await TestBoardPage(flipped: false)
        var replay = Replay()
        let times = Array(stride(from: 0, through: page.duration - 100, by: 100))
        for (index, time) in times.enumerated() {
            try replay.feed(try await page.image(at: time), number: index + 1, milliseconds: time, nextMilliseconds: time + 100)
        }
        print(replay.summary)
        #expect(replay.calibratedAtFrame == 1)
        #expect(replay.orientation == .whiteAtBottom)
        #expect(replay.tracker?.moves.map(\.description) == page.game)
        // Never lost, not even while the promotion picker covers the board.
        #expect(!replay.events.contains { $0.hasSuffix("status lost") })
        #expect(replay.tracker?.status == .synchronised)
        #expect(replay.squaresWrong == 0)
        // Each ply is confirmed within a second of its animation (and the promotion picker) ending.
        for (index, ply) in page.plies.enumerated() {
            let commit = replay.commitTimes.first { $0.moves.count > index }
            #expect(commit.map { $0.milliseconds - ply.end } ?? .max < 1000, "ply \(index + 1) \(ply.uci)")
        }
    }

    @Test func tracksTheWholeGameWithBlackAtTheBottom() async throws {
        let page = try await TestBoardPage(flipped: true)
        var replay = Replay()
        let times = Array(stride(from: 0, through: page.duration - 100, by: 100))
        for (index, time) in times.enumerated() {
            try replay.feed(try await page.image(at: time), number: index + 1, milliseconds: time, nextMilliseconds: time + 100)
        }
        #expect(replay.orientation == .blackAtBottom)
        #expect(replay.tracker?.moves.map(\.description) == page.game)
        // Never lost, not even while the promotion picker covers the board.
        #expect(!replay.events.contains { $0.hasSuffix("status lost") })
        #expect(replay.squaresWrong == 0)
    }

    /// The same game in a dark theme like Duolingo's: dark squares, light-outlined
    /// black pieces, a brown last-move highlight, and the king drawn cracked in check.
    @Test func tracksTheWholeGameInTheDarkTheme() async throws {
        let page = try await TestBoardPage(flipped: false, dark: true)
        var replay = Replay()
        let times = Array(stride(from: 0, through: page.duration - 100, by: 100))
        for (index, time) in times.enumerated() {
            try replay.feed(try await page.image(at: time), number: index + 1, milliseconds: time, nextMilliseconds: time + 100)
        }
        print(replay.summary)
        #expect(replay.calibratedAtFrame == 1)
        #expect(replay.orientation == .whiteAtBottom)
        #expect(replay.tracker?.moves.map(\.description) == page.game)
        // Never lost, not even while the promotion picker covers the board.
        #expect(!replay.events.contains { $0.hasSuffix("status lost") })
        #expect(replay.tracker?.status == .synchronised)
        #expect(replay.squaresWrong == 0)
    }

    /// Frames only after every second ply (as if Oscar answered before the board
    /// was seen still): every pair must be recovered by the two-ply search.
    @Test func recoversPairsOfPliesBetweenFrames() async throws {
        let page = try await TestBoardPage(flipped: false)
        var replay = Replay()
        var times = [0]
        for (index, ply) in page.plies.enumerated() where index % 2 == 1 {
            times.append(ply.end + 600)
        }
        for (index, time) in times.enumerated() {
            let next = index + 1 < times.count ? times[index + 1] : nil
            try replay.feed(try await page.image(at: time), number: index + 1, milliseconds: time, nextMilliseconds: next)
        }
        print(replay.summary)
        #expect(replay.tracker?.moves.map(\.description) == page.game)
        #expect(replay.commitTimes.count == page.plies.count / 2)
    }

    /// Yiming's game of 2026-12-13, which Nextply 1.0.1 lost after 13... Qxe2, then two moves more.
    static let yimingsGame = [
        "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "f1e1", "e4f6", "f3e5", "c6e5", "e1e5+",
        "f8e7", "d2d4", "e8g8", "d1e1", "e7d6", "e5e2", "f8e8", "b1c3", "e8e2", "e1e2", "d8e8", "c3d5", "e8e2",
        "d5f6+", "g7f6", "b5e2", "b7b6", "c1f4", "c8b7",
    ]

    /// That game in the dark theme, one still frame after each ply, but none while the plies after 13... Qxe2
    /// are played (three: 14. Nxf6+ gxf6 15. Bxe2; or four: then 15... b6). The tracker continues from the
    /// board: the side to move from the highlighted square (with three plies, Black: the user's colour
    /// would be wrong), no castling rights (both sides castled), the fewest plies for the move number.
    @Test(arguments: [
        (3, "r1b3k1/pppp1p1p/3b1p2/8/3P4/8/PPP1BPPP/R1B3K1 b - - 0 15"),
        (4, "r1b3k1/p1pp1p1p/1p1b1p2/8/3P4/8/PPP1BPPP/R1B3K1 w - - 0 16"),
    ])
    func continuesFromTheBoardAfterMissedPlies(missed: Int, fen: String) async throws {
        let page = try await TestBoardPage(flipped: false, dark: true, moves: Self.yimingsGame)
        var replay = Replay()
        var times = [0]
        for (index, ply) in page.plies.enumerated() where !(26..<(26 + missed - 1)).contains(index) {
            times.append(ply.end + 600)
        }
        for (index, time) in times.enumerated() {
            let next = index + 1 < times.count ? times[index + 1] : nil
            try replay.feed(try await page.image(at: time), number: index + 1, milliseconds: time, nextMilliseconds: next)
        }
        print(replay.summary)
        #expect(replay.recoveries.map(\.fen) == [fen])
        #expect(replay.tracker?.earlier.map(\.moves.count) == [26])
        #expect(replay.tracker?.moves.map(\.description) == Array(page.game.dropFirst(26 + missed)))
        #expect(replay.tracker?.status == .synchronised)
        #expect(replay.squaresWrong == 0)
    }
}

/// The test page loaded in an offscreen web view, drawn at chosen times.
@MainActor
final class TestBoardPage: NSObject, WKNavigationDelegate {
    struct Ply: Decodable {
        let uci: String
        let start: Int
        let end: Int
    }

    private(set) var game: [String] = []
    private(set) var plies: [Ply] = []
    private(set) var duration = 0
    private let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
    private var loaded: CheckedContinuation<Void, any Error>?
    /// The board's squares in view points, taken a few points too large on two sides,
    /// as a hand-drawn region would be.
    private var region = CGRect.zero
    /// The board's squares in view points.
    private(set) var squaresInPoints = CGRect.zero

    /// - Parameter moves: another game to play, as UCI moves from the start (a `+` at the end of a move that gives check).
    init(flipped: Bool, dark: Bool = false, moves: [String]? = nil) async throws {
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let file = root.appending(path: "Fixtures/TestBoard/board.html")
        var components = URLComponents(url: file, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "still", value: "1")]
            + (flipped ? [URLQueryItem(name: "flip", value: "1")] : [])
            + (dark ? [URLQueryItem(name: "theme", value: "dark")] : [])
        if let moves {
            // A query's "+" reads as a space.
            components.percentEncodedQueryItems!.append(
                URLQueryItem(name: "moves", value: moves.joined(separator: ",").replacingOccurrences(of: "+", with: "%2B")))
        }
        super.init()
        view.navigationDelegate = self
        try await withCheckedThrowingContinuation { continuation in
            loaded = continuation
            view.loadFileURL(components.url!, allowingReadAccessTo: file.deletingLastPathComponent())
        }
        let info = try await view.evaluateJavaScript("""
            (() => {
              const b = document.getElementById("board");
              const r = b.getBoundingClientRect();
              return JSON.stringify({ game: nextply.game, plies: nextply.plies, duration: nextply.duration,
                                      x: r.left + b.clientLeft, y: r.top + b.clientTop, size: b.clientWidth });
            })()
            """) as! String
        struct Info: Decodable {
            let game: [String]
            let plies: [Ply]
            let duration: Int
            let x: Double
            let y: Double
            let size: Double
        }
        let decoded = try JSONDecoder().decode(Info.self, from: Data(info.utf8))
        game = decoded.game
        plies = decoded.plies
        duration = decoded.duration
        squaresInPoints = CGRect(x: decoded.x, y: decoded.y, width: decoded.size, height: decoded.size)
        region = CGRect(x: decoded.x - 3, y: decoded.y - 2, width: decoded.size + 4, height: decoded.size + 3)
    }

    /// The board region of the page as drawn `milliseconds` into the replay.
    func image(at milliseconds: Int) async throws -> CGImage {
        _ = try await view.evaluateJavaScript("nextply.render(\(milliseconds)); 0")
        let configuration = WKSnapshotConfiguration()
        configuration.rect = region
        let snapshot = try await view.takeSnapshot(configuration: configuration)
        guard let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw TestBoardError.snapshotFailed
        }
        return image
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            loaded?.resume()
            loaded = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        MainActor.assumeIsolated {
            loaded?.resume(throwing: error)
            loaded = nil
        }
    }

    enum TestBoardError: Error {
        case snapshotFailed
    }
}
