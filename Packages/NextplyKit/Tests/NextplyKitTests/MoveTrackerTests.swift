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
    /// `highlighted` squares stand out by their colour (Duolingo's last-move square, or a selected piece).
    private func observation(
        _ board: Board,
        orientation: BoardOrientation = .whiteAtBottom,
        unclear: [String: (labels: [Piece?], cost: Float)] = [:],
        highlighted: [String] = [],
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
        let cells = highlighted.map { coordinate in
            (0..<64).first { orientation.square(row: $0 / 8, column: $0 % 8).coordinate == coordinate }!
        }
        return BoardObservation(costs: costs, highlightedCells: cells)
    }

    /// Shows `observation` and again once it has settled; returns what the second look changed.
    @discardableResult
    private func show(_ observation: BoardObservation, to tracker: inout MoveTracker, at time: inout Double) -> MoveTracker.Change {
        tracker.observe(observation, at: .seconds(time))
        time += 0.5
        defer { time += 0.5 }
        return tracker.observe(observation, at: .seconds(time))
    }

    /// The tracked game as the Live tab lists it: the earlier segments, then the current one, with "…" at each gap.
    private func history(_ tracker: MoveTracker) -> String {
        tracker.segments.map { AnalysisText.line($0.moves, from: $0.start) }.joined(separator: " … ")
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
            // Waiting for the choice, not lost: the app would show "Lost track" and save an incident.
            #expect(tracker.status == .waitingForStableFrame)
        }
        #expect(tracker.moves.isEmpty)
        var time = 5.0
        try play(["a7a8n"], on: &tracker, at: &time)
        #expect(san(tracker) == "1. a8=N")
        #expect(tracker.status == .synchronised)
    }

    @Test func promotedPieceThatReadsPoorlyIsNotTakenForAPicker() throws {
        var tracker = MoveTracker(start: try position("4k3/P6p/8/8/8/8/7P/4K3 w - - 0 1"), orientation: .whiteAtBottom)
        tracker.observe(observation(tracker.position.board), at: .seconds(0))
        let promoted = observation(try board(tracker.position, after: ["a7a8q"]), unclear: [
            "a8": ([Piece(kind: .queen, color: .white)], 1.2),
        ])
        tracker.observe(promoted, at: .seconds(1))
        tracker.observe(promoted, at: .seconds(2))
        #expect(tracker.status == .lost)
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
        // Only one square, and only a piece of the side to move. (Read this poorly, the board is not
        // continued from either; see `continuesFromTheBoardAfterMissedMoves`.)
        let twoSquares = observation(Position.standard.board, unclear: ["d1": (queenAsKing, 1.2), "e1": ([nil], 1.2)])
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
        // The board after 1. e4 e5, but e4 reads poorly as empty. White is to move, yet the pawn on e4 is not
        // excused as a selected piece: the moves put it there, so it must be seen (excused, 1. e3 e5 would fit too).
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.observe(observation(Position.standard.board), at: .seconds(0))
        let shown = observation(try board(.standard, after: ["e2e4", "e7e5"]), unclear: ["e4": ([nil], 1.2)])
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

    @Test func threePliesAtOnceContinueFromTheBoard() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        try play(["e2e4"], on: &tracker, at: &time)
        // 1... e5 2. Nf3 Nc6 between two still boards: no move or pair of moves explains the board, so
        // the tracker continues from the board itself. Duolingo highlights c6, so Black moved last.
        let shown = observation(try board(tracker.position, after: ["e7e5", "g1f3", "b8c6"]), highlighted: ["c6"])
        #expect(show(shown, to: &tracker, at: &time) == .recovered)
        #expect(tracker.status == .synchronised)
        #expect(tracker.earlier == [MoveTracker.Segment(start: .standard, moves: try moves(["e2e4"]))])
        // Castling rights stay (kings and rooks at home), no en passant, and the fewest plies give move 3.
        #expect(FENSerializer().fen(from: tracker.start) == "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 3")
        #expect(tracker.moves.isEmpty)
        try play(["f1b5"], on: &tracker, at: &time)
        #expect(history(tracker) == "1. e4 … 3. Bb5")
        // Setting a position starts the history again.
        let fen = "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        tracker.reset(to: try position(fen))
        #expect(tracker.earlier.isEmpty)
        #expect(tracker.status == .waitingForStableFrame)
        try play([], on: &tracker, at: &time)
        #expect(tracker.status == .synchronised)
        try play(["a7a6"], on: &tracker, at: &time)
        #expect(history(tracker) == "3... a6")
    }

    @Test func continuesFromTheBoardInYimingsGameAfter13Qxe2() throws {
        // Nextply 1.0.1 lost this game after 13... Qxe2 and stayed lost: 14. Nxf6+ gxf6 15. Bxe2 b6 came
        // between two still boards. Duolingo highlights b6, Oscar's last move.
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        for move in [
            "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "f1e1", "e4f6", "f3e5", "c6e5", "e1e5",
            "f8e7", "d2d4", "e8g8", "d1e1", "e7d6", "e5e2", "f8e8", "b1c3", "e8e2", "e1e2", "d8e8", "c3d5", "e8e2",
        ] {
            try play([move], on: &tracker, at: &time)
        }
        #expect(tracker.moves.count == 26)
        let afterB6 = observation(try board(tracker.position, after: ["d5f6", "g7f6", "b5e2", "b7b6"]), highlighted: ["b6"])
        #expect(show(afterB6, to: &tracker, at: &time) == .recovered)
        #expect(tracker.status == .synchronised)
        // White to move at move 16, as on Duolingo; both sides have castled, so no castling rights.
        #expect(FENSerializer().fen(from: tracker.start) == "r1b3k1/p1pp1p1p/1p1b1p2/8/3P4/8/PPP1BPPP/R1B3K1 w - - 0 16")
        #expect(tracker.earlier.count == 1 && tracker.earlier[0].moves.count == 26)
        try play(["c1f4"], on: &tracker, at: &time)
        try play(["c8b7"], on: &tracker, at: &time)
        #expect(history(tracker).hasSuffix("13. Nd5 Qxe2 … 16. Bf4 Bb7"))
        #expect(tracker.status == .synchronised)
    }

    @Test func theSideToMoveComesFromTheHighlightOrTheUsersColour() throws {
        let start = try position("4k3/8/8/8/8/8/8/R3K3 w Q - 0 1")
        // The rook went to a5, the black king to d7 and the white king to f2: at least three plies, so the
        // tracker continues from the board.
        var target = start.board
        target["a1"] = nil
        target["a5"] = Piece(kind: .rook, color: .white)
        target["e8"] = nil
        target["d7"] = Piece(kind: .king, color: .black)
        target["e1"] = nil
        target["f2"] = Piece(kind: .king, color: .white)
        func continued(highlighted: [String], userColor: PieceColor? = nil) -> Position? {
            var tracker = MoveTracker(start: start, orientation: .whiteAtBottom)
            tracker.userColor = userColor
            var time = 0.0
            guard show(observation(target, highlighted: highlighted), to: &tracker, at: &time) == .recovered else { return nil }
            return tracker.start
        }
        // The highlighted square holds a white piece, so White moved last.
        #expect(continued(highlighted: ["f2"])?.state.turn == .black)
        #expect(continued(highlighted: ["d7"])?.state.turn == .white)
        // No single highlight (or an empty one): the user's turn, by default the colour at the bottom.
        #expect(continued(highlighted: [])?.state.turn == .white)
        #expect(continued(highlighted: ["h8"])?.state.turn == .white)
        #expect(continued(highlighted: [], userColor: .black)?.state.turn == .black)
        // Two squares stand out (the last move and a selected piece): not continued from.
        #expect(continued(highlighted: ["d7", "a5"]) == nil)
        // The rook on a8 checks the king on d8: Black must be to move, whatever the user's colour, and a
        // highlight saying Black moved last makes the board impossible.
        target["a5"] = nil
        target["a8"] = Piece(kind: .rook, color: .white)
        target["d7"] = nil
        target["d8"] = Piece(kind: .king, color: .black)
        #expect(continued(highlighted: [])?.state.turn == .black)
        #expect(continued(highlighted: ["d8"]) == nil)
    }

    @Test func castlingRightsOnlyWithKingAndRookAtHome() throws {
        let start = try position("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w Kq - 0 1")
        var target = start.board
        // White's king's rook went to g1, White's queen's rook and Black's rooks stayed, and pawns moved.
        target["h1"] = nil
        target["g1"] = Piece(kind: .rook, color: .white)
        target["a2"] = nil
        target["a4"] = Piece(kind: .pawn, color: .white)
        target["h7"] = nil
        target["h5"] = Piece(kind: .pawn, color: .black)
        var tracker = MoveTracker(start: start, orientation: .whiteAtBottom)
        var time = 0.0
        #expect(show(observation(target, highlighted: ["a4"]), to: &tracker, at: &time) == .recovered)
        // K is gone (the rook left h1); Q and k were already gone and do not come back; q stays.
        #expect(FENSerializer().fen(from: tracker.start) == "r3k2r/ppppppp1/8/7p/P7/8/1PPPPPPP/R3K1R1 b q - 0 2")
    }

    @Test func anImpossibleOrUnclearBoardStaysLost() throws {
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        var time = 0.0
        try play(["e2e4"], on: &tracker, at: &time)
        // Two white kings.
        var twoKings = try board(tracker.position, after: ["e7e5", "g1f3", "b8c6"])
        twoKings["d1"] = Piece(kind: .king, color: .white)
        show(observation(twoKings), to: &tracker, at: &time)
        #expect(tracker.status == .lost)
        // A pawn on the last rank, and nine pawns.
        var pawns = try board(tracker.position, after: ["e7e5", "g1f3", "b8c6"])
        pawns["g8"] = Piece(kind: .pawn, color: .black)
        show(observation(pawns), to: &tracker, at: &time)
        #expect(tracker.status == .lost)
        pawns["g8"] = nil
        pawns["e4"] = nil
        pawns["e3"] = Piece(kind: .pawn, color: .white)
        pawns["d3"] = Piece(kind: .pawn, color: .white)
        pawns["h3"] = Piece(kind: .pawn, color: .white)
        show(observation(pawns), to: &tracker, at: &time)
        #expect(tracker.status == .lost)
        // A changed square read poorly, and an unchanged square read poorly.
        let changed = observation(try board(tracker.position, after: ["e7e5", "g1f3", "b8c6"]), unclear: ["c6": ([Piece(kind: .knight, color: .black)], 1.2)])
        show(changed, to: &tracker, at: &time)
        #expect(tracker.status == .lost)
        let unchanged = observation(try board(tracker.position, after: ["e7e5", "g1f3", "b8c6"]), unclear: ["a1": ([Piece(kind: .rook, color: .white)], 1.2)])
        show(unchanged, to: &tracker, at: &time)
        #expect(tracker.status == .lost)
        #expect(history(tracker) == "1. e4")
        // The next clear, legal board is continued from.
        let legal = observation(try board(tracker.position, after: ["e7e5", "g1f3", "b8c6", "f1c4"]), highlighted: ["c4"])
        #expect(show(legal, to: &tracker, at: &time) == .recovered)
        #expect(FENSerializer().fen(from: tracker.start) == "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 0 3")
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
