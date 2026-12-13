import ChessCore

/// A position the engine can search: a validated start position and the legal
/// moves played from it. Passing the moves, not only the latest FEN, keeps the
/// game's repetition history available to the engine.
public struct EnginePosition: Sendable, Equatable {
    public let start: Position
    public let moves: [Move]
    /// The position after `moves`: the one the engine searches.
    public let current: Position

    /// - Throws: `PositionValidationError` if `start` is not a playable position,
    ///   or `GameReplayError` if a move is illegal.
    public init(start: Position, moves: [Move] = []) throws {
        try PositionValidator().validate(start)
        let game = try Game.replay(initialPosition: start, moves: moves)
        self.start = start
        self.moves = moves
        self.current = game.position
    }

    public var sideToMove: PieceColor { current.state.turn }

    /// The UCI `position` command for this position.
    var uciCommand: String {
        let fen = FENSerializer().fen(from: start)
        guard !moves.isEmpty else { return "position fen \(fen)" }
        return "position fen \(fen) moves " + moves.map(\.description).joined(separator: " ")
    }
}
