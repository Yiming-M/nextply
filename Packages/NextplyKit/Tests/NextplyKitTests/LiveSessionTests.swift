import ChessCore
import ChessUCI
import CoreGraphics
import Foundation
import NextplyKit
import Synchronization
import Testing

/// The live pipeline (calibration, settle timer, tracker, engine requests) on
/// test-board images rendered offscreen by WebKit, in real time.
@MainActor
struct LiveSessionTests {
    /// Waits until `condition` holds, checking every 10 ms, for at most `limit`.
    static func wait(upTo limit: Duration = .seconds(5), for condition: () -> Bool) async throws -> Duration {
        let start = ContinuousClock.now
        while !condition() {
            guard start.duration(to: .now) < limit else { throw WaitError.timedOut }
            try await Task.sleep(for: .milliseconds(10))
        }
        return start.duration(to: .now)
    }

    enum WaitError: Error {
        case timedOut
    }

    static let region = CGRect(x: 0, y: 0, width: 1, height: 1)

    @Test func suggestsOnlyOnTheUsersTurnAndOnlyForTheCurrentPosition() async throws {
        let page = try await TestBoardPage(flipped: false)
        let engine = ScriptedEngine()
        let session = LiveSession(engine: engine, lineCount: 3)

        // The starting position: calibration, then the board is confirmed after the settle time. White (bottom) to move: the user's turn.
        session.receive(try await page.image(at: 0), region: Self.region)
        _ = try await Self.wait { session.suggestedMove != nil }
        #expect(session.tracker?.status == .synchronised)
        #expect(session.playerColor == .white)
        #expect(engine.requests.map(\.current) == [Position.standard])
        #expect(session.suggestedMove == Game().legalMoves.first)

        // 1. e4 (the user's move): Oscar's turn, so no suggestion, and the search is stopped.
        session.receive(try await page.image(at: page.plies[0].end + 100), region: Self.region)
        _ = try await Self.wait { session.tracker?.moves.count == 1 }
        #expect(session.shownAnalysis == nil)
        #expect(session.suggestedMove == nil)

        // 1... d5 (Oscar): the user's turn again; the suggestion is for the position after 1. e4 d5.
        session.receive(try await page.image(at: page.plies[1].end + 100), region: Self.region)
        _ = try await Self.wait { session.suggestedMove != nil }
        let afterD5 = try Game.replay(initialPosition: .standard, moves: [Move(string: "e2e4"), Move(string: "d7d5")])
        #expect(engine.requests.last?.current == afterD5.position)
        #expect(engine.requests.last?.moves.map(\.description) == ["e2e4", "d7d5"])
        #expect(session.suggestedMove == afterD5.legalMoves.first)

        // While the board keeps changing (two frames of 2. e5 played and 2... f5 sliding, alternating for 1.5 s),
        // the confirmed position is the same, so the status and the suggestion stay. Once a board has been
        // still and stays unexplained, the suggestion goes.
        let sliding = [try await page.image(at: page.plies[3].start + 50), try await page.image(at: page.plies[3].start + 150)]
        var hidden = 0
        for index in 0..<15 {
            session.receive(sliding[index % 2], region: Self.region)
            try await Task.sleep(for: .milliseconds(100))
            if session.displayedStatus != .synchronised || session.suggestedMove != afterD5.legalMoves.first {
                hidden += 1
            }
        }
        #expect(session.tracker?.status == .waitingForStableFrame)
        #expect(hidden == 0)
        _ = try await Self.wait(upTo: .seconds(2)) { session.suggestedMove == nil }
        #expect(session.displayedStatus != .synchronised)

        // Playing Black instead: the suggestion follows the setting.
        session.receive(try await page.image(at: page.plies[1].end + 100), region: Self.region)
        _ = try await Self.wait { session.suggestedMove != nil }
        session.playerColorChoice = .black
        #expect(session.suggestedMove == nil)
        session.captureStopped()
    }

    @Test func dropsAnalysisOfAnEarlierPosition() async throws {
        let page = try await TestBoardPage(flipped: false)
        // The engine answers only after 4 s, by which time the position has changed (even when
        // the machine is busy with other tests).
        let engine = ScriptedEngine(delay: .seconds(4))
        let session = LiveSession(engine: engine, lineCount: 1)
        session.playerColorChoice = .white
        session.receive(try await page.image(at: 0), region: Self.region)
        _ = try await Self.wait { engine.requests.count == 1 }
        // Two plies later it is the user's turn again, with a new search; the first one's answer never shows.
        session.receive(try await page.image(at: page.plies[1].end + 100), region: Self.region)
        _ = try await Self.wait { session.tracker?.moves.count == 2 }
        _ = try await Self.wait(upTo: .seconds(10)) { session.suggestedMove != nil }
        let afterD5 = try Game.replay(initialPosition: .standard, moves: [Move(string: "e2e4"), Move(string: "d7d5")])
        #expect(session.suggestedMove == afterD5.legalMoves.first)
        #expect(engine.requests.count == 2)
        #expect(engine.cancelled.count == 1)
        session.captureStopped()
    }

    /// Moves missed between two still boards: the session continues from the board, says so, suggests a
    /// move for that position, and saves the frames as an incident that replays the same way.
    @Test func continuesFromTheBoardAndSavesTheIncident() async throws {
        let page = try await TestBoardPage(flipped: false, dark: true, moves: TestBoardTests.yimingsGame)
        let engine = ScriptedEngine()
        let session = LiveSession(engine: engine, lineCount: 3)
        let folder = FileManager.default.temporaryDirectory.appending(path: "NextplyIncidents-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        session.incidents = IncidentRecorder(directory: folder)
        session.receive(try await page.image(at: 0), region: Self.region)
        _ = try await Self.wait { session.tracker != nil }
        // The position after 13... Qxe2, set by hand rather than playing 26 plies in real time.
        let moves = try TestBoardTests.yimingsGame.prefix(26).map { try Move(string: $0.replacingOccurrences(of: "+", with: "")) }
        let afterQxe2 = try Game.replay(initialPosition: .standard, moves: moves).position
        #expect(session.setPosition(fen: FENSerializer().fen(from: afterQxe2)) == nil)
        session.receive(try await page.image(at: page.plies[25].end + 600), region: Self.region)
        _ = try await Self.wait { session.suggestedMove != nil }

        // 14. Nxf6+ gxf6 15. Bxe2 b6 are not seen: the next board is four plies on.
        session.receive(try await page.image(at: page.plies[29].end + 600), region: Self.region)
        _ = try await Self.wait { session.notice == .continuedFromBoard }
        let continued = try #require(session.tracker)
        #expect(FENSerializer().fen(from: continued.start) == "r1b3k1/p1pp1p1p/1p1b1p2/8/3P4/8/PPP1BPPP/R1B3K1 w - - 0 16")
        #expect(continued.earlier.count == 1)
        _ = try await Self.wait { session.suggestedMove != nil }
        #expect(session.displayedStatus == .synchronised)
        #expect(engine.requests.last?.current == continued.position)
        #expect(engine.requests.last?.moves == [])

        // The incident, written in the background, replays to the same position.
        let incident = try await Self.savedIncident(in: folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: incident.path(percentEncoded: false)).sorted()
        #expect(names.contains("calibration.png") && names.contains("incident.json"))
        #expect(names.filter { $0.hasPrefix("frame-") }.count == 2)
        let replay = try Replay.run(incident: incident)
        print(replay.summary)
        #expect(replay.recoveries.map(\.fen) == ["r1b3k1/p1pp1p1p/1p1b1p2/8/3P4/8/PPP1BPPP/R1B3K1 w - - 0 16"])
        #expect(replay.finalStatus == .synchronised)

        // The next move is confirmed as usual and the notice goes.
        session.receive(try await page.image(at: page.plies[30].end + 600), region: Self.region)
        _ = try await Self.wait { session.tracker?.moves.count == 1 }
        #expect(session.notice == nil)
        session.captureStopped()
    }

    /// The test page's 5. gxh8=Q in real time, about ten frames a second: while the promotion picker
    /// covers the board (0.9 s), the session waits for the choice. It used to show "Lost track" and save
    /// an incident at every promotion.
    @Test func promotionPickerIsNotLostTrack() async throws {
        let page = try await TestBoardPage(flipped: false)
        let session = LiveSession(engine: ScriptedEngine(), lineCount: 3)
        let folder = FileManager.default.temporaryDirectory.appending(path: "NextplyIncidents-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        session.incidents = IncidentRecorder(directory: folder)
        session.receive(try await page.image(at: 0), region: Self.region)
        _ = try await Self.wait { session.tracker != nil }
        // The position after 4... Be6, set by hand rather than playing eight plies in real time.
        let moves = try page.game.prefix(8).map { try Move(string: $0) }
        let afterBe6 = try Game.replay(initialPosition: .standard, moves: moves).position
        #expect(session.setPosition(fen: FENSerializer().fen(from: afterBe6)) == nil)
        session.receive(try await page.image(at: page.plies[7].end + 600), region: Self.region)
        _ = try await Self.wait { session.displayedStatus == .synchronised }

        let promotion = page.plies[8]
        let started = ContinuousClock.now
        var statuses: [MoveTracker.Status?] = []
        while true {
            let time = promotion.start + Int(started.duration(to: .now) / .milliseconds(1))
            guard time < promotion.end + 1500 else { break }
            session.receive(try await page.image(at: time), region: Self.region)
            try await Task.sleep(for: .milliseconds(100))
            statuses.append(session.displayedStatus)
        }
        #expect(session.tracker?.moves == [try Move(string: "g7h8q")])
        #expect(!statuses.contains(.lost))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).isEmpty)
        session.captureStopped()
    }

    /// The one incident folder in `folder`, once its `incident.json` has been written.
    static func savedIncident(in folder: URL) async throws -> URL {
        var found: URL?
        _ = try await wait {
            let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            found = entries.first { FileManager.default.fileExists(atPath: $0.appending(path: "incident.json").path(percentEncoded: false)) }
            return found != nil
        }
        return found!
    }

    /// Yiming, playing Black, saw an empty evaluation bar: the bar had a score only on the user's turn,
    /// once the suggestion was decided. Now it has one on both sides' turns, and keeps the previous
    /// position's while the next one is searched.
    @Test func evaluatesOnBothTurnsPlayingBlack() async throws {
        let page = try await TestBoardPage(flipped: true)
        let engine = ScriptedEngine()
        let session = LiveSession(engine: engine, lineCount: 1)

        // The start with Black at the bottom: White (Oscar) to move. An evaluation, but no suggestion.
        session.receive(try await page.image(at: 0), region: Self.region)
        _ = try await Self.wait { session.evaluation != nil }
        #expect(session.playerColor == .black)
        #expect(session.suggestedMove == nil)
        #expect(session.evaluation == ScriptedEngine.score(afterPlies: 0))

        // 1. e4: the user's turn. The bar never goes empty on the way to the new evaluation.
        session.receive(try await page.image(at: page.plies[0].end + 100), region: Self.region)
        var empty = 0
        _ = try await Self.wait {
            if session.evaluation == nil { empty += 1 }
            return session.suggestedMove != nil
        }
        #expect(empty == 0)
        #expect(session.evaluation == ScriptedEngine.score(afterPlies: 1))
        session.captureStopped()
    }
}

/// The suggestion on the user's turn holds still: decided once per position, and
/// kept while the user has a piece selected.
@MainActor
struct SteadySuggestionTests {
    @Test func theSuggestionIsDecidedOnceAndDoesNotFlip() async throws {
        let page = try await TestBoardPage(flipped: false)
        let engine = FlippingEngine()
        let session = LiveSession(engine: engine, lineCount: 1)
        session.receive(try await page.image(at: 0), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { engine.requestedAt != nil }
        // Sample the suggestion until well after the engine would have finished (it reports for 2 s).
        var shown: [(at: Duration, analysis: AnalysisUpdate?)] = []
        while engine.requestedAt!.duration(to: .now) < .seconds(2.5) {
            shown.append((engine.requestedAt!.duration(to: .now), session.shownAnalysis))
            try await Task.sleep(for: .milliseconds(10))
        }
        let decided = try #require(shown.first { $0.analysis != nil })
        // "Thinking" until the decision, then the engine's line at that moment (not its final choice), unchanged
        // to the end. How soon after `thinkingTime` it shows depends on the main actor, which other tests keep busy;
        // the real engine's latency is checked by `liveSuggestionWithinOneSecondOfConfirmation`.
        #expect(decided.at >= LiveSession.thinkingTime - .milliseconds(20))
        #expect(shown.drop(while: { $0.analysis == nil }).allSatisfy { $0.analysis == decided.analysis })
        let legal = Game().legalMoves
        #expect([legal[0], legal[1]].contains(decided.analysis!.bestMove!))
        #expect(decided.analysis!.lines.first?.moves.first == decided.analysis!.bestMove)
        // The search was stopped at the decision, so the engine's later final choice never arrives.
        #expect(engine.cancelled == 1)
        session.captureStopped()
    }

    /// Yiming's second game (`2026-12-13T15-44-22`, local only): after 3... Bb4+,
    /// Yiming (White) has the knight on b1 selected for 1.4 s, drawn enlarged and
    /// read as an empty square, then plays 4. Nbd2.
    nonisolated static let session = ReplayTests.sessions.first { $0.lastPathComponent == "2026-12-13T15-44-22" }

    @Test(.enabled(if: session != nil, "needs the recording 2026-12-13T15-44-22"))
    func theSuggestionStaysWhileAPieceIsSelected() async throws {
        let frames = try Replay.frames(in: Self.session!)
        func image(_ number: Int) throws -> CGImage { try Replay.image(frames[number - 1].url) }
        let session = LiveSession(engine: ScriptedEngine(), lineCount: 3)
        session.receive(try image(1), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { session.tracker != nil }
        #expect(session.setPosition(fen: "rnbqk2r/pppp1ppp/4pn2/8/1bPP4/5N2/PP2PPPP/RNBQKB1R w KQkq - 1 4") == nil)
        // Frame 139: the board at rest before the selection.
        session.receive(try image(139), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { session.suggestedMove != nil }
        let suggestion = session.suggestedMove

        // Frames 140 to 153 (the knight selected) as recorded, the last one held for 1 s longer
        // (before the fix, the tracker reported Lost 0.4 s into a still selection).
        var hidden: [Int: String] = [:]
        for number in 140...153 {
            session.receive(try image(number), region: LiveSessionTests.region)
            let hold: Duration = number < 153 ? .milliseconds(frames[number].milliseconds - frames[number - 1].milliseconds) : .seconds(1)
            let start = ContinuousClock.now
            while start.duration(to: .now) < hold {
                if session.suggestedMove != suggestion || session.displayedStatus != .synchronised {
                    hidden[number] = hidden[number] ?? "frame \(number): \(session.displayedStatus.map { "\($0)" } ?? "-"), \(session.suggestedMove.map { "\($0)" } ?? "no suggestion")"
                }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        #expect(hidden.isEmpty, "\(hidden.sorted { $0.key < $1.key }.map(\.value))")
        #expect(session.tracker?.moves.isEmpty == true)

        // The knight goes to d2 (frames 154 and 155, then still): the move is committed and the suggestion goes.
        session.receive(try image(154), region: LiveSessionTests.region)
        try await Task.sleep(for: .milliseconds(100))
        session.receive(try image(155), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { session.tracker?.moves.count == 1 }
        let knightToD2 = try Move(string: "b1d2")
        #expect(session.tracker?.moves == [knightToD2])
        #expect(session.suggestedMove == nil)
        #expect(session.displayedStatus == .synchronised)
        session.captureStopped()
    }
}

extension ArasanEngineTests {
    /// Acceptance check 3: the first suggestion appears within 1 second of the
    /// position being confirmed, with the real engine (already started).
    @Test @MainActor func liveSuggestionWithinOneSecondOfConfirmation() async throws {
        _ = try await Self.search(try Self.position(Position.standardStartingFEN), .depth(1))
        let page = try await TestBoardPage(flipped: false)
        let session = LiveSession(engine: Self.engine, lineCount: 3)
        session.receive(try await page.image(at: 0), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { session.suggestedMove != nil }
        session.receive(try await page.image(at: page.plies[0].end + 100), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { session.tracker?.moves.count == 1 }
        session.receive(try await page.image(at: page.plies[1].end + 100), region: LiveSessionTests.region)
        _ = try await LiveSessionTests.wait { session.tracker?.moves.count == 2 }
        let latency = try await LiveSessionTests.wait(upTo: .seconds(1)) { session.suggestedMove != nil }
        print("TIMING live: confirmed position to first suggestion: \(latency)")
        let game = try Game.replay(initialPosition: .standard, moves: [Move(string: "e2e4"), Move(string: "d7d5")])
        #expect(game.legalMoves.contains(session.suggestedMove!))
        session.captureStopped()
    }
}

/// A stand-in engine for tests: answers every request, after `delay`, with the
/// position's first legal move and a score that depends on the plies played, and
/// records requests and cancellations.
final class ScriptedEngine: ChessEngine {
    private let delay: Duration
    private let state = Mutex<(requests: [EnginePosition], cancelled: [EnginePosition])>(([], []))

    init(delay: Duration = .milliseconds(20)) {
        self.delay = delay
    }

    var requests: [EnginePosition] { state.withLock { $0.requests } }
    var cancelled: [EnginePosition] { state.withLock { $0.cancelled } }

    /// The score it reports, different for each ply so a test can tell which position it is for.
    static func score(afterPlies plies: Int) -> UCIWhiteScore {
        .centipawns(-10 * plies)
    }

    func analyse(_ position: EnginePosition, limit: SearchLimit, lineCount: Int) -> AsyncThrowingStream<AnalysisUpdate, any Error> {
        state.withLock { $0.requests.append(position) }
        let (stream, continuation) = AsyncThrowingStream<AnalysisUpdate, any Error>.makeStream()
        let delay = self.delay
        let task = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            let move = Game(position: position.current).legalMoves.first!
            let line = AnalysisLine(rank: 1, depth: 1, score: Self.score(afterPlies: position.moves.count), moves: [move])
            continuation.yield(AnalysisUpdate(lines: [line], bestMove: move, elapsed: delay))
            continuation.finish()
        }
        continuation.onTermination = { [self] termination in
            guard case .cancelled = termination else { return }
            task.cancel()
            state.withLock { $0.cancelled.append(position) }
        }
        return stream
    }

    func shutdown() async {}
}

/// A stand-in engine whose best move flips at every depth: a line every 50 ms
/// for 2 s, its first move alternating between the position's first two legal
/// moves, then a final choice of its third legal move.
final class FlippingEngine: ChessEngine {
    private let state = Mutex<(requestedAt: ContinuousClock.Instant?, cancelled: Int)>((nil, 0))

    var requestedAt: ContinuousClock.Instant? { state.withLock { $0.requestedAt } }
    var cancelled: Int { state.withLock { $0.cancelled } }

    func analyse(_ position: EnginePosition, limit: SearchLimit, lineCount: Int) -> AsyncThrowingStream<AnalysisUpdate, any Error> {
        state.withLock { $0.requestedAt = .now }
        let (stream, continuation) = AsyncThrowingStream<AnalysisUpdate, any Error>.makeStream()
        let task = Task {
            let legal = Game(position: position.current).legalMoves
            for depth in 1...40 {
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
                let line = AnalysisLine(rank: 1, depth: depth, score: .centipawns(depth % 2 == 0 ? 30 : -30), moves: [legal[depth % 2]])
                continuation.yield(AnalysisUpdate(lines: [line], bestMove: nil, elapsed: .milliseconds(50 * depth)))
            }
            let final = AnalysisLine(rank: 1, depth: 41, score: .centipawns(50), moves: [legal[2]])
            continuation.yield(AnalysisUpdate(lines: [final], bestMove: legal[2], elapsed: .seconds(2)))
            continuation.finish()
        }
        continuation.onTermination = { [self] termination in
            guard case .cancelled = termination else { return }
            task.cancel()
            state.withLock { $0.cancelled += 1 }
        }
        return stream
    }

    func shutdown() async {}
}
