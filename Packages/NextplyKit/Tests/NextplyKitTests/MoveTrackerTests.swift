import ChessCore
import NextplyKit
import Testing

/// The tracker on synthetic observations: each square's true label costs 0 and
/// every other label costs 2 (twice the separation between the two most similar
/// pieces), unless a test says otherwise.
struct MoveTrackerTests {
    // MARK: Helpers

    private func position(_ fen: String) throws -> Position {
        try FENSerializer().validatedPosition(from: fen)
    }

    private func board(_ position: Position, after moves: [String]) throws -> Board {
        let game = Game(position: position)
        for move in moves {
            try game.applyLegal(move: move)
        }
        return game.position.board
    }

    /// An observation of `board`; `unclear` squares cost `cost` for every label listed and 2 for the rest.
    private func observation(
        _ board: Board,
        orientation: BoardOrientation = .whiteAtBottom,
        unclear: [String: (labels: [Piece?], cost: Float)] = [:],
        noise: Float = 0
    ) -> BoardObservation {
        var generator = SplitMix(seed: 7)
        var costs = [Float](repeating: 2, count: 64 * SquareLabel.count)
        for row in 0..<8 {
            for column in 0..<8 {
                let cell = row * 8 + column
                let square = orientation.square(row: row, column: column)
                for label in 0..<SquareLabel.count {
                    costs[cell * SquareLabel.count + label] += noise * generator.nextSigned()
                }
                if let unclear = unclear[square.coordinate] {
                    for label in 0..<SquareLabel.count {
                        costs[cell * SquareLabel.count + label] = 2
                    }
                    for piece in unclear.labels {
                        costs[cell * SquareLabel.count + SquareLabel.index(of: piece)] = unclear.cost
                    }
                } else {
                    costs[cell * SquareLabel.count + SquareLabel.index(of: board[square])] = noise * abs(generator.nextSigned())
                }
            }
        }
        return BoardObservation(costs: costs)
    }

    /// Shows the board after `moves` from the tracker's position, once and again after it has settled.
    @discardableResult
    private func play(_ moves: [String], on tracker: inout MoveTracker, at time: inout Double) throws -> MoveTracker.Change {
        let shown = observation(try board(tracker.position, after: moves), orientation: tracker.orientation)
        tracker.observe(shown, at: .seconds(time))
        time += 0.5
        defer { time += 0.5 }
        return tracker.observe(shown, at: .seconds(time))
    }

    private func moves(_ coordinates: [String]) throws -> [Move] {
        try coordinates.map { try Move(string: $0) }
    }

    private func san(_ tracker: MoveTracker) -> String {
        AnalysisText.line(tracker.moves, from: tracker.start)
    }

    // MARK: Committing moves

    @Test func commitsAMoveOnlyOnceTheBoardHasBeenStill() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.observe(observation(Position.standard.board), at: .seconds(0))
        #expect(tracker.status == .synchronised)
        let afterE4 = observation(try board(.standard, after: ["e2e4"]))
        #expect(tracker.observe(afterE4, at: .seconds(1)) == .none)
        #expect(tracker.status == .waitingForStableFrame)
        #expect(tracker.observe(afterE4, at: .seconds(1.3)) == .none)
        #expect(tracker.moves.isEmpty)
        #expect(tracker.observe(afterE4, at: .seconds(1.45)) == .committed(try moves(["e2e4"])))
        #expect(tracker.status == .synchronised)
        #expect(tracker.revision == 1)
        // The same still board again changes nothing.
        #expect(tracker.observe(afterE4, at: .seconds(2)) == .none)
        #expect(tracker.moves.count == 1)
    }

    @Test func toleratesNoiseBelowTheTolerances() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        let shown = observation(try board(.standard, after: ["g1f3"]), noise: 0.15)
        tracker.observe(shown, at: .seconds(0))
        #expect(tracker.observe(shown, at: .seconds(0.5)) == .committed(try moves(["g1f3"])))
    }

    @Test func tracksWithBlackAtTheBottom() throws {
        var tracker = MoveTracker(orientation: .blackAtBottom)
        var time = 0.0
        try play(["e2e4"], on: &tracker, at: &time)
        try play(["c7c5"], on: &tracker, at: &time)
        #expect(san(tracker) == "1. e4 c5")
        #expect(tracker.status == .synchronised)
    }

    @Test func castlesBothWaysForBothColours() throws {
        var tracker = MoveTracker(start: try position("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1"), orientation: .whiteAtBottom)
        var time = 0.0
        #expect(try play(["e1g1"], on: &tracker, at: &time) == .committed(try moves(["e1g1"])))
        #expect(try play(["e8c8"], on: &tracker, at: &time) == .committed(try moves(["e8c8"])))
        #expect(san(tracker) == "1. O-O O-O-O")
        #expect(tracker.position.board["d8"] == Piece(kind: .rook, color: .black))

        tracker.reset(to: try position("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1"))
        try play(["e1c1"], on: &tracker, at: &time)
        try play(["e8g8"], on: &tracker, at: &time)
        #expect(san(tracker) == "1. O-O-O O-O")
    }

    @Test func enPassant() throws {
        var tracker = MoveTracker(start: try position("4k3/3p4/8/4P3/8/8/8/4K3 b - - 0 1"), orientation: .whiteAtBottom)
        var time = 0.0
        try play(["d7d5"], on: &tracker, at: &time)
        #expect(try play(["e5d6"], on: &tracker, at: &time) == .committed(try moves(["e5d6"])))
        #expect(san(tracker) == "1... d5 2. exd6")
        #expect(tracker.position.board["d5"] == nil)
    }

    @Test func promotionsIncludingUnderpromotion() throws {
        let start = try position("4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        for piece in ["q", "r", "b", "n"] {
            var tracker = MoveTracker(start: start, orientation: .whiteAtBottom)
            var time = 0.0
            #expect(try play(["a7a8" + piece], on: &tracker, at: &time) == .committed(try moves(["a7a8" + piece])))
        }
        var tracker = MoveTracker(start: try position("4k3/8/8/8/8/8/p7/1R2K3 b - - 0 1"), orientation: .whiteAtBottom)
        var time = 0.0
        try play(["a2b1r"], on: &tracker, at: &time)
        #expect(san(tracker) == "1... axb1=R+")
    }

    @Test func promotionPickerOnScreenCommitsNothing() throws {
        // Pawns on h7 and h2 keep enough material on the board for the game to go on after a8=N.
        var tracker = MoveTracker(start: try position("4k3/P6p/8/8/8/8/7P/4K3 w - - 0 1"), orientation: .whiteAtBottom)
        tracker.observe(observation(tracker.position.board), at: .seconds(0))
        // The pawn has reached a8 and the picker covers a7 to a5 with piece icons that match nothing well.
        var withPicker = tracker.position.board
        withPicker["a8"] = Piece(kind: .pawn, color: .white)
        withPicker["a7"] = nil
        let picker = observation(withPicker, unclear: [
            "a7": ([Piece(kind: .queen, color: .white)], 1.2),
            "a6": ([Piece(kind: .rook, color: .white)], 1.2),
            "a5": ([Piece(kind: .knight, color: .white)], 1.2),
        ])
        for time in stride(from: 1.0, through: 4.0, by: 0.1) {
            #expect(tracker.observe(picker, at: .seconds(time)) == .none)
        }
        guard case .lost = tracker.status else {
            Issue.record("expected lost while the picker is up, got \(tracker.status)")
            return
        }
        #expect(tracker.moves.isEmpty)
        var time = 5.0
        try play(["a7a8n"], on: &tracker, at: &time)
        #expect(san(tracker) == "1. a8=N")
        #expect(tracker.status == .synchronised)
    }

    @Test func checkMateAndStalemate() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        for move in ["f2f3", "e7e5", "g2g4"] {
            try play([move], on: &tracker, at: &time)
        }
        try play(["d8h4"], on: &tracker, at: &time)
        #expect(san(tracker) == "1. f3 e5 2. g4 Qh4#")
        #expect(tracker.status == .ended(.checkmate(winner: .black)))
        // The final board stays on screen: still ended.
        try play([], on: &tracker, at: &time)
        #expect(tracker.status == .ended(.checkmate(winner: .black)))

        var check = MoveTracker(start: try position("4k3/8/8/8/8/8/8/R3K3 w - - 0 1"), orientation: .whiteAtBottom)
        try play(["a1a8"], on: &check, at: &time)
        #expect(san(check) == "1. Ra8+")
        #expect(check.status == .synchronised)

        var stalemate = MoveTracker(start: try position("7k/8/6K1/8/8/8/8/5Q2 w - - 0 1"), orientation: .whiteAtBottom)
        try play(["f1f7"], on: &stalemate, at: &time)
        #expect(stalemate.status == .ended(.draw(.stalemate)))
    }

    // MARK: Missed frames, animations and transients

    @Test func twoPliesBetweenStillFramesAreRecovered() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        #expect(try play(["e2e4", "e7e5"], on: &tracker, at: &time) == .committed(try moves(["e2e4", "e7e5"])))
        try play(["g1f3", "b8c6"], on: &tracker, at: &time)
        #expect(san(tracker) == "1. e4 e5 2. Nf3 Nc6")
    }

    @Test func aSlideAnimationCommitsOnlyItsEnd() throws {
        // The rook slides a1 → d1; the frames in between show legal boards (Rb1, Rc1) but only briefly.
        var tracker = MoveTracker(start: try position("4k3/8/8/8/8/8/8/R3K3 w - - 0 1"), orientation: .whiteAtBottom)
        tracker.observe(observation(tracker.position.board), at: .seconds(0))
        let path = ["a1b1", "a1c1", "a1d1"]
        for (index, move) in path.enumerated() {
            let frame = observation(try board(tracker.position, after: [move]))
            #expect(tracker.observe(frame, at: .seconds(1 + 0.1 * Double(index))) == .none)
        }
        #expect(tracker.status == .waitingForStableFrame)
        let end = observation(try board(tracker.position, after: ["a1d1"]))
        #expect(tracker.observe(end, at: .seconds(1.65)) == .committed(try moves(["a1d1"])))
    }

    @Test func aTransientEmptySquareCommitsNothing() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.observe(observation(Position.standard.board), at: .seconds(0))
        // For 300 ms Black's knight is missing from g8 and not yet on f6 (mid-animation), then it is back.
        // (A piece of the side to move missing could be the selected piece; see `aSelectedPieceIsTheSamePosition`.)
        var missing = Position.standard.board
        missing["g8"] = nil
        tracker.observe(observation(missing), at: .seconds(1))
        tracker.observe(observation(missing), at: .seconds(1.3))
        #expect(tracker.status == .waitingForStableFrame)
        tracker.observe(observation(Position.standard.board), at: .seconds(1.35))
        tracker.observe(observation(Position.standard.board), at: .seconds(2))
        #expect(tracker.moves.isEmpty)
        #expect(tracker.status == .synchronised)
        #expect(tracker.revision == 0)
    }

    @Test func aSelectedPieceIsTheSamePosition() throws {
        // Duolingo draws the selected piece enlarged, so its square may read as anything: here White's queen as a king.
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.observe(observation(Position.standard.board), at: .seconds(0))
        let queenAsKing = [Piece(kind: .king, color: .white)]
        let selected = observation(Position.standard.board, unclear: ["d1": (queenAsKing, 0.3)])
        tracker.observe(selected, at: .seconds(1))
        #expect(tracker.status == .synchronised)
        #expect(tracker.observe(selected, at: .seconds(1.5)) == .none)
        #expect(tracker.status == .synchronised)
        // Only one square, and only a piece of the side to move.
        let twoSquares = observation(Position.standard.board, unclear: ["d1": (queenAsKing, 0.3), "e1": ([nil], 0.3)])
        tracker.observe(twoSquares, at: .seconds(2))
        tracker.observe(twoSquares, at: .seconds(2.5))
        #expect(tracker.status == .lost)
        let blackPiece = observation(Position.standard.board, unclear: ["d8": ([Piece(kind: .king, color: .black)], 0.3)])
        tracker.observe(blackPiece, at: .seconds(3))
        tracker.observe(blackPiece, at: .seconds(3.5))
        #expect(tracker.status == .lost)
        #expect(tracker.moves.isEmpty)
        #expect(tracker.revision == 0)
    }

    @Test func aPieceSelectedBeforeTheLastMovesAreConfirmed() throws {
        // Yiming's game of 2026-12-13 with Nextply 1.0.1, which lost track after 13... Qxe2 (not recorded; this
        // is the likeliest way): Oscar answers the capture 14. Nxf6+ before the board is still, and Yiming picks
        // up the bishop on b5 to take back on e2 before the board after 14... gxf6 has been still for the settle time.
        let game = Game()
        for move in [
            "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "f1e1", "e4f6", "f3e5", "c6e5", "e1e5",
            "f8e7", "d2d4", "e8g8", "d1e1", "e7d6", "e5e2", "f8e8", "b1c3", "e8e2", "e1e2", "d8e8", "c3d5", "e8e2",
        ] {
            try game.applyLegal(move: move)
        }
        var tracker = MoveTracker(start: game.position, orientation: .whiteAtBottom)
        tracker.observe(observation(game.position.board), at: .seconds(0))
        tracker.observe(observation(game.position.board), at: .seconds(0.5))
        #expect(tracker.status == .synchronised)
        let bishopSelected = observation(try board(game.position, after: ["d5f6", "g7f6"]), unclear: ["b5": ([nil], 0.3)])
        tracker.observe(bishopSelected, at: .seconds(1))
        #expect(tracker.observe(bishopSelected, at: .seconds(1.5)) == .committed(try moves(["d5f6", "g7f6"])))
        #expect(tracker.status == .synchronised)
        // 15. Bxe2, and Oscar answers before that board is still.
        let afterB6 = observation(try board(game.position, after: ["d5f6", "g7f6", "b5e2", "b7b6"]))
        tracker.observe(afterB6, at: .seconds(2))
        tracker.observe(afterB6, at: .seconds(2.5))
        #expect(san(tracker) == "14. Nxf6+ gxf6 15. Bxe2 b6")
        #expect(tracker.status == .synchronised)
    }

    @Test func aSquareTheMovesChangeIsNeverTheSelectedPiece() throws {
        // The board after 1. e4 e5, but e4 reads as empty. White is to move, yet the pawn on e4 is not excused
        // as a selected piece: the moves put it there, so it must be seen (excused, 1. e3 e5 would fit too).
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.observe(observation(Position.standard.board), at: .seconds(0))
        let shown = observation(try board(.standard, after: ["e2e4", "e7e5"]), unclear: ["e4": ([nil], 0.3)])
        tracker.observe(shown, at: .seconds(1))
        #expect(tracker.observe(shown, at: .seconds(1.5)) == .none)
        #expect(tracker.status == .lost)
        #expect(tracker.moves.isEmpty)
    }

    // MARK: Ambiguity, loss and resynchronisation

    @Test func twoEquallyGoodExplanationsAreFlaggedNotGuessed() throws {
        // Both knights can reach d2. The board shows a knight on d2, but b1 and f3 are unclear.
        var tracker = MoveTracker(start: try position("4k3/8/8/8/8/5N2/8/1N2K3 w - - 0 1"), orientation: .whiteAtBottom)
        let shown = observation(try board(tracker.position, after: ["b1d2"]), unclear: [
            "b1": ([nil, Piece(kind: .knight, color: .white)], 0.2),
            "f3": ([nil, Piece(kind: .knight, color: .white)], 0.2),
        ])
        tracker.observe(shown, at: .seconds(0))
        #expect(tracker.observe(shown, at: .seconds(0.5)) == .none)
        guard case .ambiguous(let first, let second) = tracker.status else {
            Issue.record("expected ambiguous, got \(tracker.status)")
            return
        }
        #expect(Set([first, second]) == Set([[try Move(string: "b1d2")], [try Move(string: "f3d2")]]))
        #expect(tracker.moves.isEmpty)
    }

    @Test func threePliesAtOnceAreLostNotGuessed() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        try play(["e2e4"], on: &tracker, at: &time)
        try play(["e7e5", "g1f3", "b8c6"], on: &tracker, at: &time)
        guard case .lost = tracker.status else {
            Issue.record("expected lost, got \(tracker.status)")
            return
        }
        #expect(san(tracker) == "1. e4")
        // The user sets the position; tracking continues from there as a new start.
        let fen = "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
        tracker.reset(to: try position(fen))
        #expect(tracker.status == .waitingForStableFrame)
        try play([], on: &tracker, at: &time)
        #expect(tracker.status == .synchronised)
        try play(["f1b5"], on: &tracker, at: &time)
        #expect(san(tracker) == "3. Bb5")
    }

    @Test func lostRecoversByItselfAndDoesNotFlickerMeanwhile() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.observe(observation(Position.standard.board), at: .seconds(0))
        // Something covers d2 and e2 (both unclear) and stays: lost.
        let covered = observation(Position.standard.board, unclear: [
            "d2": ([nil], 1.5), "e2": ([nil], 1.5),
        ])
        tracker.observe(covered, at: .seconds(1))
        tracker.observe(covered, at: .seconds(1.5))
        guard case .lost = tracker.status else {
            Issue.record("expected lost, got \(tracker.status)")
            return
        }
        // While the board changes, the status stays lost rather than alternating with waiting.
        var changing = Position.standard.board
        changing["g8"] = nil
        tracker.observe(observation(changing), at: .seconds(2))
        guard case .lost = tracker.status else {
            Issue.record("expected lost while changing, got \(tracker.status)")
            return
        }
        // A later still board that is a legal continuation is committed.
        let afterE4 = observation(try board(.standard, after: ["e2e4"]))
        tracker.observe(afterE4, at: .seconds(3))
        #expect(tracker.observe(afterE4, at: .seconds(3.5)) == .committed(try moves(["e2e4"])))
        #expect(tracker.status == .synchronised)
    }

    @Test func aNewGameRestartsTracking() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        for move in ["e2e4", "e7e5", "g1f3", "b8c6"] {
            try play([move], on: &tracker, at: &time)
        }
        // A new game where Nextply's user has Black: the board is flipped and Oscar has already played d4.
        let newGame = observation(try board(.standard, after: ["d2d4"]), orientation: .blackAtBottom)
        tracker.observe(newGame, at: .seconds(time))
        #expect(tracker.observe(newGame, at: .seconds(time + 0.5)) == .newGame)
        #expect(tracker.orientation == .blackAtBottom)
        #expect(tracker.start == .standard)
        #expect(san(tracker) == "1. d4")
        #expect(tracker.status == .synchronised)
    }
}

/// A small deterministic random number generator for the noise tests.
private struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    /// A value in -1...1.
    mutating func nextSigned() -> Float {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24) * 2 - 1
    }
}
