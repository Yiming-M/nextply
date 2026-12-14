import ChessCore

/// Follows a game from board observations. It keeps a confirmed position and
/// interprets each still observation only as the confirmed position itself or
/// as the board after one or two legal moves from it. It commits moves only
/// when exactly one of those explanations fits the board clearly, and never
/// guesses: anything else leaves the confirmed position unchanged and is
/// reported in `status`.
public struct MoveTracker: Sendable {
    /// Tolerances, in the units of `BoardObservation` costs.
    public struct Settings: Sendable {
        /// How long the board must stay the same before it is interpreted.
        public var settleTime: Duration = .milliseconds(400)
        /// The largest cost change between observations that still counts as the same board.
        public var stillness: Float = 0.25
        /// A square fits a label when the label's cost is at most this much above the
        /// square's best label…
        public var relativeTolerance: Float = 0.35
        /// …and at most this much in absolute terms.
        public var absoluteTolerance: Float = 1.0
        /// The explanation that fits must beat every other one by at least this much total cost.
        public var margin: Float = 0.5

        public init() {}
    }

    public enum Status: Sendable, Equatable {
        /// The board shows the confirmed position (possibly with one of the side to move's pieces selected).
        case synchronised
        /// The board is changing, or has not been still long enough to interpret.
        case waitingForStableFrame
        /// The still board fits two explanations about equally well (each a sequence of moves
        /// from the confirmed position, possibly empty); nothing was committed.
        case ambiguous([Move], [Move])
        /// The still board fits neither the confirmed position nor any legal continuation of one or two plies.
        case lost
        /// The confirmed position ends the game by the rules.
        case ended(GameStatus)
    }

    /// What one observation changed.
    public enum Change: Sendable, Equatable {
        case none
        /// These moves were appended to `moves`, in order.
        case committed([Move])
        /// The board showed a new game's starting position, so tracking restarted
        /// from it (with any of its first moves committed as usual).
        case newGame
    }

    public let settings: Settings
    /// Where the tracked history begins: the standard position, or a position the user set.
    public private(set) var start: Position
    /// Moves observed since `start`.
    public private(set) var moves: [Move] = []
    public private(set) var orientation: BoardOrientation
    public private(set) var status = Status.waitingForStableFrame
    /// Increases whenever the confirmed position changes.
    public private(set) var revision = 0
    /// The confirmed position: `start` with `moves` played.
    public private(set) var position: Position
    /// Whether the last observation had been still for the settle time, so it was interpreted.
    public private(set) var isSettled = false

    /// `.ended` when the confirmed position ends the game, nil while it goes on.
    private var gameEnd: Status?
    private var window: (first: BoardObservation, since: Duration, id: Int)?
    private var windowCount = 0
    private var evaluated: (window: Int, revision: Int)?

    public init(start: Position = .standard, orientation: BoardOrientation, settings: Settings = Settings()) {
        self.start = start
        self.position = start
        self.orientation = orientation
        self.settings = settings
        gameEnd = Self.endStatus(of: Game(position: start))
        status = gameEnd ?? .waitingForStableFrame
    }

    /// Sets a new confirmed position, an explicit resync point: the history starts
    /// again from here, and the board must settle again before it is interpreted.
    public mutating func reset(to position: Position, orientation: BoardOrientation? = nil) {
        restart(from: position, orientation: orientation ?? self.orientation)
        window = nil
        evaluated = nil
        status = gameEnd ?? .waitingForStableFrame
    }

    /// Takes one observation, made at `time` (any fixed origin). Call again with the
    /// same observation once `settings.settleTime` has passed without a new frame,
    /// so a board that stopped changing gets interpreted.
    @discardableResult
    public mutating func observe(_ observation: BoardObservation, at time: Duration) -> Change {
        if let window, observation.largestChange(from: window.first) <= settings.stillness {
            // The same board as the window's first frame: the window continues.
        } else {
            windowCount += 1
            window = (observation, time, windowCount)
        }
        let window = self.window!
        let evidence = SquareEvidence(observation, orientation: orientation)
        isSettled = time - window.since >= settings.settleTime
        guard isSettled else {
            if let gameEnd {
                status = gameEnd
            } else if evidence.shows(position.board, settings, mover: position.state.turn) {
                status = .synchronised
            } else {
                // A board that is still changing does not undo a finding about the last still board:
                // lost and ambiguous stay until a still board says otherwise, so the status does not flicker.
                switch status {
                case .lost, .ambiguous: break
                default: status = .waitingForStableFrame
                }
            }
            return .none
        }
        if let evaluated, evaluated == (window.id, revision) {
            return .none
        }
        let change = interpret(observation, evidence: evidence)
        evaluated = (window.id, revision)
        return change
    }

    private mutating func interpret(_ observation: BoardObservation, evidence: SquareEvidence) -> Change {
        if evidence.shows(position.board, settings, mover: position.state.turn) {
            status = gameEnd ?? .synchronised
            return .none
        }
        switch Self.explain(evidence, from: position, settings: settings) {
        case .fits(let sequence):
            commit(sequence)
            return .committed(sequence)
        case .ambiguous(let first, let second):
            status = .ambiguous(first, second)
            return .none
        case .noFit:
            break
        }
        // A new game: the starting position, possibly a move or two in, in either orientation.
        for candidate in [orientation, orientation.flipped] {
            let fresh = SquareEvidence(observation, orientation: candidate)
            if case .fits(let sequence) = Self.explain(fresh, from: .standard, settings: settings) {
                restart(from: .standard, orientation: candidate)
                commit(sequence)
                return .newGame
            }
        }
        // After the end of the game the board may be replaced by result screens; the game stays ended.
        status = gameEnd ?? .lost
        return .none
    }

    private mutating func restart(from position: Position, orientation: BoardOrientation) {
        start = position
        self.position = position
        moves = []
        self.orientation = orientation
        revision += 1
        gameEnd = Self.endStatus(of: Game(position: position))
        status = gameEnd ?? .synchronised
    }

    private mutating func commit(_ sequence: [Move]) {
        guard !sequence.isEmpty else { return }
        let game = Game(position: position)
        for move in sequence {
            game.apply(move: move)
        }
        moves += sequence
        position = game.position
        revision += 1
        // Draws by repetition need the whole history. Every committed move was legal, so replay cannot fail.
        gameEnd = Self.endStatus(of: try! Game.replay(initialPosition: start, moves: moves))
        status = gameEnd ?? .synchronised
    }


    /// The score of the board after a candidate sequence of moves from the board `confirmed`.
    ///
    /// While the game goes on, one square that the moves leave as it was, holding a
    /// piece of the side to move, may read as anything: the piece the player has
    /// selected (see `SquareEvidence.shows`). The player can pick it up before the
    /// board after the opponent's move has been still for the settle time; without
    /// this, nothing could be confirmed until the player's move, and the board would
    /// then be three or more plies ahead. Every square the moves change must still fit.
    private static func score(_ game: Game, from confirmed: Board, _ evidence: SquareEvidence, _ settings: Settings) -> SquareEvidence.Score {
        let score = score(game, evidence, settings)
        guard score.misfits.count == 1, let square = score.misfits.first else { return score }
        let piece = game.position.board[square]
        guard piece?.color == game.position.state.turn, piece == confirmed[square], game.status.outcome == nil else { return score }
        return SquareEvidence.Score(cost: score.cost, misfits: [], worst: score.worst)
    }

    /// The score of the board after a candidate move. When the move ends the
    /// game, Duolingo covers the bottom row of the board with its result banner
    /// and, on checkmate, draws the mated king shattered. For such a move, the
    /// squares of the bottom row that read as empty (covered) and the mated king's
    /// square are left out, if they are the only ones that do not fit.
    private static func score(_ game: Game, _ evidence: SquareEvidence, _ settings: Settings) -> SquareEvidence.Score {
        let board = game.position.board
        let score = evidence.score(board, settings)
        guard !score.fits else { return score }
        let king = board.enumeratedPieces().first { $0.1 == Piece(kind: .king, color: game.position.state.turn) }!.0.boardIndex
        let covered = evidence.bottomRow.filter { evidence.bestLabel($0) == 0 }
        guard score.misfits.allSatisfy({ covered.contains($0) || $0 == king }) else { return score }
        let status = game.status
        guard status.outcome != nil else { return score }
        var ignored = covered
        if case .checkmate = status {
            ignored.insert(king)
        }
        return evidence.score(board, settings, ignoring: ignored)
    }

    private static func endStatus(of game: Game) -> Status? {
        let status = game.status
        return status.outcome == nil ? nil : .ended(status)
    }

    // MARK: Explaining a board

    enum Explanation: Equatable {
        case fits([Move])
        case ambiguous([Move], [Move])
        case noFit
    }

    /// Scores the confirmed position and every legal one-ply continuation, then,
    /// if none of them fits, every two-ply continuation as well.
    static func explain(_ evidence: SquareEvidence, from position: Position, settings: Settings) -> Explanation {
        let candidates = rank(evidence, from: position, settings: settings)
        guard let best = candidates.first, best.score.fits else { return .noFit }
        if candidates.count > 1 {
            let runnerUp = candidates[1]
            if runnerUp.score.fits || runnerUp.score.cost - best.score.cost < settings.margin {
                return .ambiguous(best.sequence, runnerUp.sequence)
            }
        }
        return .fits(best.sequence)
    }

    /// The candidates, best (lowest cost) first.
    static func rank(_ evidence: SquareEvidence, from position: Position, settings: Settings) -> [(sequence: [Move], score: SquareEvidence.Score)] {
        let game = Game(position: position)
        var candidates: [(sequence: [Move], score: SquareEvidence.Score)] = [([], evidence.score(position.board, settings))]
        var children: [(Move, Game)] = []
        for move in game.legalMoves {
            let child = game.copy()
            child.apply(move: move)
            children.append((move, child))
            candidates.append(([move], score(child, from: position.board, evidence, settings)))
        }
        if !candidates.contains(where: { $0.score.fits }) {
            for (first, child) in children {
                for second in child.legalMoves {
                    let grandchild = child.copy()
                    grandchild.apply(move: second)
                    candidates.append(([first, second], score(grandchild, from: position.board, evidence, settings)))
                }
            }
        }
        candidates.sort { $0.score.cost < $1.score.cost }
        return candidates
    }
}

/// An observation's costs per square (rather than per screen cell), relative to each square's best label.
struct SquareEvidence {
    struct Score {
        /// Sum over the squares of how much worse the board's label is than the square's best label.
        let cost: Float
        /// Squares (ChessCore indexes) whose label is outside the tolerances.
        let misfits: [Int]
        /// The highest cost of any square's label.
        let worst: Float

        var fits: Bool { misfits.isEmpty }
    }

    /// `costs[squareIndex * 13 + label]`, with ChessCore's square index.
    private let costs: [Float]
    private let best: [Float]
    /// The squares in the bottom row of the screen (ChessCore indexes).
    let bottomRow: Set<Int>

    init(_ observation: BoardObservation, orientation: BoardOrientation) {
        var costs = [Float](repeating: 0, count: 64 * SquareLabel.count)
        var best = [Float](repeating: 0, count: 64)
        for cell in 0..<64 {
            let square = orientation.square(row: cell / 8, column: cell % 8).boardIndex
            var lowest = Float.infinity
            for label in 0..<SquareLabel.count {
                let cost = observation.cost(cell: cell, label: label)
                costs[square * SquareLabel.count + label] = cost
                lowest = min(lowest, cost)
            }
            best[square] = lowest
        }
        self.costs = costs
        self.best = best
        bottomRow = Set((0..<8).map { orientation.square(row: 7, column: $0).boardIndex })
    }

    func score(_ board: Board, _ settings: MoveTracker.Settings, ignoring ignored: Set<Int> = []) -> Score {
        var total: Float = 0, worst: Float = 0
        var misfits: [Int] = []
        for square in 0..<64 where !ignored.contains(square) {
            let cost = costs[square * SquareLabel.count + SquareLabel.index(of: board[square])]
            let relative = cost - best[square]
            total += relative
            worst = max(worst, cost)
            if relative > settings.relativeTolerance || cost > settings.absoluteTolerance {
                misfits.append(square)
            }
        }
        return Score(cost: total, misfits: misfits, worst: worst)
    }

    /// The label with the lowest cost on a square.
    func bestLabel(_ square: Int) -> Int {
        (0..<SquareLabel.count).min { costs[square * SquareLabel.count + $0] < costs[square * SquareLabel.count + $1] }!
    }

    /// Whether every square's best label is the board's label, or close to it,
    /// except at most one square holding a piece of `mover`, which may read as anything.
    ///
    /// This is the test for "nothing has changed". It ignores how well the best
    /// labels match in absolute terms, so legal-move dots or a hover effect do not
    /// count as a change; committing a move needs `score(_:_:).fits`, with the same
    /// excuse (see `MoveTracker.score(_:from:_:_:)`). The excused
    /// square is the piece the player has selected: Duolingo draws it enlarged and
    /// lifted, and in Yiming's recordings a selected queen read as a king, a king as
    /// a queen and a knight on the back row as an empty square. A move always changes
    /// a square that held no piece of the mover (its destination), so it is never excused.
    func shows(_ board: Board, _ settings: MoveTracker.Settings, mover: PieceColor) -> Bool {
        var excused = false
        for square in 0..<64 {
            let piece = board[square]
            let cost = costs[square * SquareLabel.count + SquareLabel.index(of: piece)]
            if cost - best[square] > settings.relativeTolerance {
                guard !excused, piece?.color == mover else { return false }
                excused = true
            }
        }
        return true
    }
}
