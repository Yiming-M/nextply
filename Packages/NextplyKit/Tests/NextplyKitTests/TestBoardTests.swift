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

    init(flipped: Bool, dark: Bool = false) async throws {
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let file = root.appending(path: "Fixtures/TestBoard/board.html")
        var components = URLComponents(url: file, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "still", value: "1")]
            + (flipped ? [URLQueryItem(name: "flip", value: "1")] : [])
            + (dark ? [URLQueryItem(name: "theme", value: "dark")] : [])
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
