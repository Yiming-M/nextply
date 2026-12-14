import AppKit
import ChessCore
import ChessUCI
import NextplyKit

/// Localised words for chess things shown in the app. Standard notation (SAN,
/// FEN, square names) stays as it is; these add plain words around it.
enum ChessWords {
    static func side(_ color: PieceColor) -> String {
        color == .white ? String(localized: "White") : String(localized: "Black")
    }

    static func piece(_ kind: PieceKind) -> String {
        switch kind {
        case .king: String(localized: "King")
        case .queen: String(localized: "Queen")
        case .rook: String(localized: "Rook")
        case .bishop: String(localized: "Bishop")
        case .knight: String(localized: "Knight")
        case .pawn: String(localized: "Pawn")
        }
    }

    /// The move as it is made on the board, such as "Knight g1 → f3".
    static func action(_ move: Move, in position: Position) -> String {
        // A legal move always starts on a piece of the side to move.
        let kind = position.board[move.from]!.kind
        let squares = "\(move.from.coordinate) → \(move.to.coordinate)"
        if let promotion = move.promotion {
            return String(localized: "\(piece(kind)) \(squares), promotes to \(piece(promotion))")
        }
        if kind == .king, abs(move.to.file - move.from.file) == 2 {
            return String(localized: "\(piece(kind)) \(squares) (castles)")
        }
        return "\(piece(kind)) \(squares)"
    }

    /// The score as a number from White's side, such as "+0.57", or a mate in words.
    static func score(_ score: UCIWhiteScore) -> String {
        switch score {
        case .centipawns:
            AnalysisText.score(score)
        case .mate(let moves, let side):
            String(localized: "\(self.side(side)) mates in \(moves)")
        }
    }

    /// The evaluation in plain words: from `player`'s side when known, otherwise in
    /// terms of White and Black.
    static func verdict(_ score: UCIWhiteScore, for player: PieceColor?) -> String {
        switch score {
        case .mate(let moves, let side):
            guard let player else { return String(localized: "\(self.side(side)) can mate in \(moves)") }
            return side == player ? String(localized: "You can mate in \(moves)") : String(localized: "Oscar can mate in \(moves)")
        case .centipawns(let centipawns):
            let size = abs(centipawns)
            guard size >= 30 else { return String(localized: "About equal") }
            guard let player else {
                let leader = self.side(centipawns > 0 ? .white : .black)
                return size < 100 ? String(localized: "\(leader) is slightly better")
                    : size < 300 ? String(localized: "\(leader) is better")
                    : String(localized: "\(leader) is winning")
            }
            let ahead = (centipawns > 0) == (player == .white)
            return switch (size < 100, size < 300, ahead) {
            case (true, _, true): String(localized: "You're slightly better")
            case (true, _, false): String(localized: "You're slightly worse")
            case (false, true, true): String(localized: "You're better")
            case (false, true, false): String(localized: "You're worse")
            case (false, false, true): String(localized: "You're winning")
            case (false, false, false): String(localized: "You're losing")
            }
        }
    }

    static func result(_ status: GameStatus) -> String {
        switch status {
        case .checkmate(let winner): String(localized: "Checkmate: \(side(winner)) wins")
        case .draw: String(localized: "Draw")
        case .ongoing: String(localized: "Game in progress")
        }
    }

    /// Why the engine gave no analysis.
    static func engineProblem(_ problem: EngineProblem) -> String {
        switch problem {
        case .positionRejected(let reason):
            String(localized: "The engine can't analyse this position: \(reason)")
        case .engine(.noLegalMoves):
            String(localized: "There are no legal moves to analyse.")
        case .engine(.startupTimedOut):
            String(localized: "The engine didn't start in time.")
        case .engine(.searchTimedOut):
            String(localized: "The engine took too long and was stopped. It will restart on the next search.")
        case .engine(.unsupportedOption(let option)):
            String(localized: "The engine doesn't support the \(option) option.")
        case .engine(.engineReported(let text)):
            String(localized: "The engine reported an error: \(text)")
        case .engine(.shutDown):
            String(localized: "The engine was shut down.")
        case .other(let text):
            String(localized: "Engine error: \(text)")
        }
    }

    /// The moves of a tracked game in SAN with move numbers, with "…" where moves were not seen.
    static func line(_ segments: [MoveTracker.Segment]) -> String {
        segments.map { AnalysisText.line($0.moves, from: $0.start) }.joined(separator: " … ").trimmingCharacters(in: .whitespaces)
    }

    /// A PGN of a tracked game: the moves since the last gap (from its position, in a FEN tag), with the
    /// moves before it, if any, in a comment, since one PGN game cannot have a gap.
    static func pgn(_ segments: [MoveTracker.Segment], status: GameStatus) -> String {
        let date = Date.now.formatted(.iso8601.year().month().day()).replacingOccurrences(of: "-", with: ".")
        let last = segments.last!
        // The moves are legal from a validated start, so the export cannot fail.
        let pgn = try! PGNSerializer().pgn(
            initialPosition: last.start,
            moves: last.moves,
            tags: [PGNTagPair(name: "Event", value: "Duolingo Chess"), PGNTagPair(name: "Date", value: date)],
            result: PGNResult(terminalStatus: status) ?? .unfinished
        )
        guard segments.count > 1, let movetext = pgn.range(of: "\n\n") else { return pgn }
        let earlier = line(Array(segments.dropLast())) + " …"
        return pgn[..<movetext.upperBound] + "{ \(earlier) } " + pgn[movetext.upperBound...]
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
