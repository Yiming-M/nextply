import ArasanEmbedded
import ChessCore
import ChessUCI
import Foundation
import Testing

import NextplyKit

/// Tests against the real embedded Arasan engine. Arasan allows one engine per
/// process, so every test that touches it lives in this serialized suite and
/// shares one instance.
@Suite(.serialized)
struct ArasanEngineTests {
    static let engine = ArasanUCIEngine()

    static func position(_ fen: String, moves: [String] = []) throws -> EnginePosition {
        try EnginePosition(
            start: FENSerializer().validatedPosition(from: fen),
            moves: moves.map { try Move(string: $0) }
        )
    }

    /// Runs one search to the end and returns every update.
    static func search(
        _ position: EnginePosition,
        _ limit: SearchLimit,
        lines: Int = 1
    ) async throws -> [AnalysisUpdate] {
        var updates: [AnalysisUpdate] = []
        for try await update in engine.analyse(position, limit: limit, lineCount: lines) {
            updates.append(update)
        }
        return updates
    }

    static func isLegalLine(_ moves: [Move], from position: Position) -> Bool {
        let game = Game(position: position)
        for move in moves {
            guard game.legalMoves.contains(move) else { return false }
            game.apply(move: move)
        }
        return true
    }

    @Test func startPositionGivesALegalBestMoveAndLegalPrincipalVariation() async throws {
        let position = try Self.position(Position.standardStartingFEN)
        let updates = try await Self.search(position, .depth(10))
        let final = try #require(updates.last)
        let best = try #require(final.bestMove)
        #expect(Game(position: position.current).legalMoves.contains(best))
        #expect(updates.dropLast().allSatisfy { $0.bestMove == nil })
        let line = try #require(final.lines.first)
        #expect(line.depth >= 10)
        #expect(line.moves.count > 1)
        #expect(Self.isLegalLine(line.moves, from: position.current))
    }

    @Test func historyIsSentWithThePosition() async throws {
        // After 1. e4 e5 2. Nf3 it is Black's move; the reply must be a legal Black move.
        let position = try Self.position(Position.standardStartingFEN, moves: ["e2e4", "e7e5", "g1f3"])
        let final = try #require(try await Self.search(position, .depth(8)).last)
        let best = try #require(final.bestMove)
        #expect(Game(position: position.current).legalMoves.contains(best))
    }

    @Test func threeLinesWithDistinctLegalFirstMoves() async throws {
        let position = try Self.position("r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3")
        let final = try #require(try await Self.search(position, .depth(8), lines: 3).last)
        #expect(final.lines.map(\.rank) == [1, 2, 3])
        #expect(Set(final.lines.compactMap(\.moves.first)).count == 3)
        for line in final.lines {
            #expect(Self.isLegalLine(line.moves, from: position.current))
        }
    }

    @Test func freeQueenIsTaken() async throws {
        // Black's queen on d4 is attacked by the knight on f3; taking it wins the queen for a knight.
        let position = try Self.position("rnb1kbnr/pppp1ppp/8/4p3/3qP3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 4")
        let final = try #require(try await Self.search(position, .depth(8)).last)
        #expect(final.bestMove == (try Move(string: "f3d4")))
    }

    @Test func whiteMateInOneIsScoredForWhite() async throws {
        let position = try Self.position("6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1")
        let final = try #require(try await Self.search(position, .depth(6)).last)
        #expect(final.bestMove == (try Move(string: "d1d8")))
        #expect(final.lines.first?.score == .mate(moves: 1, side: .white))
    }

    @Test func blackMateInOneIsScoredForBlack() async throws {
        // Same pattern with colours reversed: the White-relative score must name Black.
        let position = try Self.position("3r2k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1")
        let final = try #require(try await Self.search(position, .depth(6)).last)
        #expect(final.bestMove == (try Move(string: "d8d1")))
        #expect(final.lines.first?.score == .mate(moves: 1, side: .black))
    }

    @Test func sideAboutToBeMatedSeesTheOpponentsMate() async throws {
        // Black is in check and can only play Kg8; then Qg7 is mate.
        let position = try Self.position("7k/8/6KQ/8/8/8/8/8 b - - 0 1")
        let final = try #require(try await Self.search(position, .depth(6)).last)
        #expect(final.lines.first?.score == .mate(moves: 1, side: .white))
    }

    @Test func positionWithoutLegalMovesIsNotSearched() async throws {
        let stalemate = try Self.position("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
        await #expect(throws: EngineError.noLegalMoves) {
            _ = try await Self.search(stalemate, .depth(4))
        }
    }

    @Test func cancelledSearchStopsAndItsOutputIsNotDelivered() async throws {
        // A long search with Black to move...
        let first = try Self.position("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
        let clock = ContinuousClock()
        let started = clock.now
        let cancelled = Task {
            var updates = 0
            for try await _ in Self.engine.analyse(first, limit: .moveTime(.seconds(30)), lineCount: 3) {
                updates += 1
            }
            return updates
        }
        try await Task.sleep(for: .milliseconds(300))
        cancelled.cancel()

        // ...is followed at once by a search with White to move, before the
        // first search's bestmove has necessarily arrived. Any line or best
        // move from the first search would be illegal here (and the engine
        // fails a search whose output is illegal).
        let second = try Self.position("r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3")
        let updates = try await Self.search(second, .depth(6), lines: 3)
        let elapsed = started.duration(to: clock.now)

        _ = try await cancelled.value
        let final = try #require(updates.last)
        let best = try #require(final.bestMove)
        #expect(Game(position: second.current).legalMoves.contains(best))
        for update in updates {
            for line in update.lines {
                #expect(Self.isLegalLine(line.moves, from: second.current))
            }
        }
        // The 30-second search was really stopped.
        #expect(elapsed < .seconds(5))
    }

    @Test func shutdownAndRestart() async throws {
        let position = try Self.position(Position.standardStartingFEN)
        _ = try await Self.search(position, .depth(4))
        await Self.engine.shutdown()
        await Self.engine.shutdown()
        let final = try #require(try await Self.search(position, .depth(4)).last)
        let best = try #require(final.bestMove)
        #expect(Game(position: position.current).legalMoves.contains(best))
    }

    @Test func shutdownDuringASearchEndsIt() async throws {
        let position = try Self.position(Position.standardStartingFEN)
        let running = Task {
            try await Self.search(position, .moveTime(.seconds(30)))
        }
        try await Task.sleep(for: .milliseconds(300))
        await Self.engine.shutdown()
        await #expect(throws: EngineError.shutDown) {
            _ = try await running.value
        }
        // The engine starts again for the next search.
        let final = try #require(try await Self.search(position, .depth(4)).last)
        #expect(final.bestMove != nil)
    }

    /// The app inside a folder such as "My Apps" has its network at a path with a space.
    @Test func networkInAFolderWithASpaceLoads() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "Nextply \(UUID().uuidString)/My Apps", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let network = folder.appending(path: ArasanEngine.defaultNNUEURL.lastPathComponent)
        try FileManager.default.copyItem(at: ArasanEngine.defaultNNUEURL, to: network)

        // Arasan allows one engine per process, so the shared one stops while this one runs.
        await Self.engine.shutdown()
        let engine = ArasanUCIEngine(network: network)
        let position = try Self.position(Position.standardStartingFEN)
        var final: AnalysisUpdate?
        for try await update in engine.analyse(position, limit: .depth(4), lineCount: 1) {
            final = update
        }
        await engine.shutdown()
        let best = try #require(final?.bestMove)
        #expect(Game(position: position.current).legalMoves.contains(best))
    }

    /// Prints timings for Docs/Feasibility.md. Run with
    /// `NEXTPLY_TIMING=1 swift test -c release --filter timing`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEXTPLY_TIMING"] != nil))
    func timing() async throws {
        let positions: [(String, String)] = [
            ("start", Position.standardStartingFEN),
            ("Italian, move 4", "r1bqk1nr/pppp1ppp/2n5/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4"),
            ("Kiwipete", "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"),
            ("middlegame", "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10"),
            ("rook endgame", "8/5pk1/6p1/8/R7/6P1/r4PK1/8 w - - 0 40"),
        ]
        let clock = ContinuousClock()

        func measure(_ fen: String, _ limit: SearchLimit, lines: Int) async throws -> String {
            let position = try Self.position(fen)
            let started = clock.now
            var first: Duration?
            var final: AnalysisUpdate?
            for try await update in Self.engine.analyse(position, limit: limit, lineCount: lines) {
                if first == nil, !update.lines.isEmpty { first = started.duration(to: clock.now) }
                final = update
            }
            let total = started.duration(to: clock.now)
            let depth = final?.lines.first?.depth ?? 0
            let firstText = first.map { "\($0.formatted(.units(allowed: [.milliseconds])))" } ?? "none"
            return "first line \(firstText), done \(total.formatted(.units(allowed: [.milliseconds]))), depth \(depth)"
        }

        await Self.engine.shutdown()
        print("TIMING cold start (engine start + NNUE load + search), start position, 1 s, 3 lines:",
              try await measure(Position.standardStartingFEN, .moveTime(.seconds(1)), lines: 3))
        for (name, fen) in positions {
            print("TIMING \(name), 1 s, 3 lines:", try await measure(fen, .moveTime(.seconds(1)), lines: 3))
            print("TIMING \(name), 250 ms, 1 line:", try await measure(fen, .moveTime(.milliseconds(250)), lines: 1))
        }
    }
}
