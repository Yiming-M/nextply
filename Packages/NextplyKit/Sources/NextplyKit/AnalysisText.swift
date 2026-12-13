import ChessCore
import ChessUCI
import Foundation

/// Human-readable text for moves, lines and scores.
public enum AnalysisText {
    /// Standard algebraic notation of a legal move, such as `Nf3` or `exd8=Q+`.
    public static func san(_ move: Move, in position: Position) -> String {
        SANSerializer().san(for: move, in: Game(position: position))
    }

    /// The move's squares, such as `g1 → f3`, or `e7 → e8 = Q` for a promotion.
    public static func squares(_ move: Move) -> String {
        let text = "\(move.from.coordinate) → \(move.to.coordinate)"
        guard let promotion = move.promotion else { return text }
        return text + " = " + promotion.rawValue.uppercased()
    }

    /// A line of legal moves in SAN with move numbers, such as `12... Nf6 13. Bxe5`.
    public static func line(_ moves: [Move], from position: Position) -> String {
        let game = Game(position: position)
        let serializer = SANSerializer()
        var parts: [String] = []
        for (index, move) in moves.enumerated() {
            let turn = game.position.state.turn
            let number = game.position.counter.fullMoves
            if turn == .white {
                parts.append("\(number).")
            } else if index == 0 {
                parts.append("\(number)...")
            }
            parts.append(serializer.san(for: move, in: game))
            game.apply(move: move)
        }
        return parts.joined(separator: " ")
    }

    /// A score from White's point of view in pawns, such as `+0.35`, `-1.20` or
    /// `0.00`, or a mate such as `White mates in 3`.
    public static func score(_ score: UCIWhiteScore) -> String {
        switch score {
        case .centipawns(let centipawns):
            let pawns = String(format: "%.2f", Double(abs(centipawns)) / 100)
            return centipawns > 0 ? "+" + pawns : centipawns < 0 ? "-" + pawns : pawns
        case .mate(let moves, let side):
            return "\(side == .white ? "White" : "Black") mates in \(moves)"
        }
    }
}
