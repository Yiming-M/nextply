import ChessCore
import ChessUI
import NextplyKit
import Observation

/// The manual analysis path: a position set up from FEN or by playing moves on
/// the board, analysed by the engine whenever it changes.
@MainActor
@Observable
final class AnalysisModel {
    static let searchLimit = SearchLimit.moveTime(.seconds(1))
    static let lineCount = 3

    let board = ChessBoardModel(fen: Position.standardStartingFEN, boardTheme: .classicGreen, interactionMode: .legalMovesOnly)
    var fenText = Position.standardStartingFEN
    private(set) var fenError: String?

    /// Where the current game started (the standard position or a loaded FEN) and the moves played since.
    private(set) var start = Position.standard
    private(set) var moves: [Move] = []
    private(set) var game = Game()

    /// The latest analysis of the current position; nil until the first line arrives.
    private(set) var analysis: AnalysisUpdate?
    private(set) var isSearching = false
    private(set) var engineError: String?

    private let engine: any ChessEngine
    private var search: Task<Void, Never>?
    /// Increments on every position change; analysis for an older revision is discarded.
    private var revision = 0

    init(engine: any ChessEngine) {
        self.engine = engine
        positionChanged()
    }

    var position: Position { game.position }

    /// The move to show: the engine's final choice, or its current first line while searching.
    var suggestedMove: Move? {
        analysis?.bestMove ?? analysis?.lines.first?.moves.first
    }

    var fen: String {
        FENSerializer().fen(from: game.position)
    }

    var pgn: String {
        ChessWords.pgn(start: start, moves: moves, status: game.status)
    }

    var bestLine: String? {
        guard let line = analysis?.lines.first else { return nil }
        return AnalysisText.line(line.moves, from: position)
    }

    func loadFEN() {
        let text = fenText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch FENSerializer().validationResult(for: text) {
        case .valid(let position):
            fenError = nil
            start = position
            moves = []
            positionChanged()
        case .invalidSyntax(let error):
            fenError = error.localizedDescription
        case .invalidPosition(let result):
            fenError = result.issues.map(\.description).joined(separator: "; ")
        }
    }

    func play(_ attempt: ChessBoardMoveAttempt) {
        guard attempt.isLegal else { return }
        moves.append(attempt.move)
        positionChanged()
    }

    func undo() {
        guard !moves.isEmpty else { return }
        moves.removeLast()
        positionChanged()
    }

    func reset() {
        start = .standard
        moves = []
        positionChanged()
    }

    func flipBoard() {
        board.perspective = board.perspective.opposite
    }

    private func positionChanged() {
        revision += 1
        search?.cancel()
        search = nil
        analysis = nil
        engineError = nil
        board.arrows = []

        let enginePosition: EnginePosition
        do {
            // Positions come from validated FEN and legal board moves, so this only fails on a bug.
            enginePosition = try EnginePosition(start: start, moves: moves)
            game = try Game.replay(initialPosition: start, moves: moves)
        } catch {
            engineError = "Position rejected: \(error)"
            isSearching = false
            return
        }
        board.setGame(game)
        fenText = FENSerializer().fen(from: game.position)

        guard !game.legalMoves.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        let revision = revision
        let stream = engine.analyse(enginePosition, limit: Self.searchLimit, lineCount: Self.lineCount)
        search = Task {
            do {
                for try await update in stream {
                    guard revision == self.revision else { return }
                    show(update)
                }
            } catch {
                guard revision == self.revision else { return }
                engineError = "Engine error: \(error)"
            }
            if revision == self.revision {
                isSearching = false
            }
        }
    }

    private func show(_ update: AnalysisUpdate) {
        analysis = update
        if let move = suggestedMove,
           let arrow = ChessBoardArrow(from: move.from.coordinate, to: move.to.coordinate, style: .primarySuggestion) {
            board.arrows = [arrow]
        }
    }
}
