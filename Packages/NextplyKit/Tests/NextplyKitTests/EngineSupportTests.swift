import ChessCore
import ChessUCI
import Testing

@testable import NextplyKit

struct EnginePositionTests {
    @Test func positionCommandCarriesStartAndMoves() throws {
        let moves = try ["e2e4", "e7e5", "g1f3"].map { try Move(string: $0) }
        let position = try EnginePosition(start: .standard, moves: moves)
        #expect(position.uciCommand == "position fen \(Position.standardStartingFEN) moves e2e4 e7e5 g1f3")
        #expect(position.sideToMove == .black)
    }

    @Test func illegalMoveIsRejected() throws {
        #expect(throws: GameReplayError.self) {
            try EnginePosition(start: .standard, moves: [try Move(string: "e2e5")])
        }
    }

    @Test func unplayablePositionIsRejected() throws {
        // No black king.
        let position = try FENSerializer().position(from: "8/8/8/8/8/8/8/4K3 w - - 0 1")
        #expect(throws: PositionValidationError.self) {
            try EnginePosition(start: position)
        }
    }
}

struct AnalysisTextTests {
    @Test func moveAsSANAndSquares() throws {
        let move = try Move(string: "g1f3")
        #expect(AnalysisText.san(move, in: .standard) == "Nf3")
        #expect(AnalysisText.squares(move) == "g1 → f3")
        #expect(AnalysisText.squares(try Move(string: "e7e8n")) == "e7 → e8 = N")
    }

    @Test func lineNumbersMovesFromTheSideToMove() throws {
        let moves = try ["e2e4", "e7e5", "g1f3"].map { try Move(string: $0) }
        #expect(AnalysisText.line(moves, from: .standard) == "1. e4 e5 2. Nf3")

        let afterE4 = try FENSerializer().position(
            from: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
        )
        let reply = try ["e7e5", "g1f3"].map { try Move(string: $0) }
        #expect(AnalysisText.line(reply, from: afterE4) == "1... e5 2. Nf3")
    }

    @Test func scoresAreFromWhitesPointOfView() {
        #expect(AnalysisText.score(.centipawns(35)) == "+0.35")
        #expect(AnalysisText.score(.centipawns(-120)) == "-1.20")
        #expect(AnalysisText.score(.centipawns(0)) == "0.00")
        #expect(AnalysisText.score(.mate(moves: 3, side: .black)) == "Black mates in 3")
    }
}
