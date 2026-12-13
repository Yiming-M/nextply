import ChessCore
import ChessUCI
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
        let session = LiveSession(engine: engine, searchLimit: .moveTime(.seconds(1)), lineCount: 3)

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

        // A board that starts changing keeps the suggestion briefly (the confirmed position is the same),
        // so it does not flicker; a board that then stays unexplained hides it.
        session.receive(try await page.image(at: page.plies[2].start + 100), region: Self.region)
        _ = try await Self.wait { session.tracker?.status == .waitingForStableFrame }
        #expect(session.displayedStatus == .synchronised)
        #expect(session.suggestedMove == afterD5.legalMoves.first)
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
        let session = LiveSession(engine: engine, searchLimit: .moveTime(.seconds(1)), lineCount: 1)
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
}

extension ArasanEngineTests {
    /// Acceptance check 3: the first suggestion appears within 1 second of the
    /// position being confirmed, with the real engine (already started).
    @Test @MainActor func liveSuggestionWithinOneSecondOfConfirmation() async throws {
        _ = try await Self.search(try Self.position(Position.standardStartingFEN), .depth(1))
        let page = try await TestBoardPage(flipped: false)
        let session = LiveSession(engine: Self.engine, searchLimit: .moveTime(.seconds(1)), lineCount: 3)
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
/// position's first legal move, and records requests and cancellations.
final class ScriptedEngine: ChessEngine {
    private let delay: Duration
    private let state = Mutex<(requests: [EnginePosition], cancelled: [EnginePosition])>(([], []))

    init(delay: Duration = .milliseconds(20)) {
        self.delay = delay
    }

    var requests: [EnginePosition] { state.withLock { $0.requests } }
    var cancelled: [EnginePosition] { state.withLock { $0.cancelled } }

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
            let line = AnalysisLine(rank: 1, depth: 1, score: .centipawns(0), moves: [move])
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
