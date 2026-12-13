import ChessCore
import Testing

/// Checks the SwiftChessTools rules Nextply relies on (acceptance check 2).
struct ChessRulesTests {
    private func game(_ fen: String) throws -> Game {
        Game(position: try FENSerializer().validatedPosition(from: fen))
    }

    private func san(_ coordinate: String, in game: Game) throws -> String {
        SANSerializer().san(for: try Move(string: coordinate), in: game)
    }

    @Test func whiteCastlesKingside() throws {
        let game = try game("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        #expect(try san("e1g1", in: game) == "O-O")
        try game.applyLegal(move: "e1g1")
        #expect(game.position.board["g1"] == Piece(kind: .king, color: .white))
        #expect(game.position.board["f1"] == Piece(kind: .rook, color: .white))
        #expect(game.position.board["h1"] == nil)
        #expect(!game.position.state.castlingRights.contains(Piece(kind: .queen, color: .white)))
    }

    @Test func blackCastlesQueenside() throws {
        let game = try game("r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1")
        #expect(try san("e8c8", in: game) == "O-O-O")
        try game.applyLegal(move: "e8c8")
        #expect(game.position.board["c8"] == Piece(kind: .king, color: .black))
        #expect(game.position.board["d8"] == Piece(kind: .rook, color: .black))
        #expect(game.position.board["a8"] == nil)
    }

    @Test func castlingThroughAnAttackedSquareIsIllegal() throws {
        // The black rook on f8 attacks f1, which the king would cross when castling kingside.
        let game = try game("4kr2/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        #expect(!game.legalMoves.contains(try Move(string: "e1g1")))
        #expect(game.legalMoves.contains(try Move(string: "e1c1")))
    }

    @Test func castlingOutOfCheckIsIllegal() throws {
        let game = try game("4k3/8/8/8/8/8/4r3/R3K2R w KQ - 0 1")
        #expect(game.isCheck)
        #expect(!game.legalMoves.contains(try Move(string: "e1g1")))
        #expect(!game.legalMoves.contains(try Move(string: "e1c1")))
    }

    @Test func castlingRightsAreLostAfterTheKingMoves() throws {
        let game = try game("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        for move in ["e1f1", "e8f8", "f1e1", "f8e8"] {
            try game.applyLegal(move: move)
        }
        #expect(!game.legalMoves.contains(try Move(string: "e1g1")))
        #expect(!game.legalMoves.contains(try Move(string: "e1c1")))
    }

    @Test func enPassantCapture() throws {
        let game = try game("4k3/3p4/8/4P3/8/8/8/4K3 b - - 0 1")
        try game.applyLegal(move: "d7d5")
        #expect(try san("e5d6", in: game) == "exd6")
        try game.applyLegal(move: "e5d6")
        #expect(game.position.board["d6"] == Piece(kind: .pawn, color: .white))
        #expect(game.position.board["d5"] == nil)
    }

    @Test func enPassantExpiresAfterOneMove() throws {
        let game = try game("4k3/3p4/8/4P3/8/8/8/4K3 b - - 0 1")
        try game.applyLegal(move: "d7d5")
        try game.applyLegal(move: "e1f1")
        try game.applyLegal(move: "e8f8")
        #expect(!game.legalMoves.contains(try Move(string: "e5d6")))
    }

    @Test func promotionOffersAllFourPieces() throws {
        let game = try game("7k/P7/8/8/8/8/8/K7 w - - 0 1")
        let promotions = game.legalMoves.filter { $0.from == Square(coordinate: "a7") }.compactMap(\.promotion)
        #expect(Set(promotions) == [.queen, .rook, .bishop, .knight])
    }

    @Test func whiteUnderpromotesToKnightWithCheck() throws {
        // A knight on a8 attacks c7, where the black king stands.
        let game = try game("8/P1k5/8/8/8/8/8/K7 w - - 0 1")
        #expect(try san("a7a8n", in: game) == "a8=N+")
        try game.applyLegal(move: "a7a8n")
        #expect(game.position.board["a8"] == Piece(kind: .knight, color: .white))
        #expect(game.isCheck)
    }

    @Test func blackUnderpromotesToRookByCapture() throws {
        let game = try game("4k3/8/8/8/8/8/p7/1N5K b - - 0 1")
        #expect(try san("a2b1r", in: game) == "axb1=R+")
        try game.applyLegal(move: "a2b1r")
        #expect(game.position.board["b1"] == Piece(kind: .rook, color: .black))
    }

    @Test func checkLimitsMovesToEvasions() throws {
        let game = try game("4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
        #expect(try san("a1a8", in: game) == "Ra8+")
        try game.applyLegal(move: "a1a8")
        #expect(game.isCheck)
        #expect(!game.isCheckmate)
        // Every legal reply must leave the eighth rank or block; e8 has no blockers, so only king moves remain.
        #expect(game.legalMoves.allSatisfy { $0.from == Square(coordinate: "e8") })
        #expect(game.legalMoves.allSatisfy { $0.to.rank != 7 })
    }

    @Test func foolsMateIsCheckmate() throws {
        let game = Game()
        for move in ["f2f3", "e7e5", "g2g4"] {
            try game.applyLegal(move: move)
        }
        #expect(try san("d8h4", in: game) == "Qh4#")
        try game.applyLegal(move: "d8h4")
        #expect(game.isCheckmate)
        #expect(game.legalMoves.isEmpty)
        #expect(game.status == .checkmate(winner: .black))
    }

    @Test func stalemateIsADraw() throws {
        let game = try game("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
        #expect(!game.isCheck)
        #expect(game.isStalemate)
        #expect(game.legalMoves.isEmpty)
        #expect(game.status == .draw(.stalemate))
    }
}
