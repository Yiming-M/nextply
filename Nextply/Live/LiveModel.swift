import ChessCore
import ChessUI
import NextplyKit
import Observation

/// Connects the capture to a `LiveSession`, mirrors the tracked game on a
/// read-only board, and says where the user is: setting up or playing.
@MainActor
@Observable
final class LiveModel {
    /// Where the user is, for the guided setup and the status line.
    enum Phase: Equatable {
        /// Step 1: no window chosen (or the picker is open).
        case chooseWindow
        /// Step 2: frames arrive; no box drawn around the board yet.
        case frameBoard
        /// Step 3: waiting to learn the pieces from the starting position (with the last problem, if any).
        case findBoard(LiveSession.CalibrationProblem?)
        /// Calibrated: the tracker follows the game.
        case tracking
    }

    let capture: ScreenCapture
    let session: LiveSession
    /// The tracked position, with the suggestion as an arrow.
    let board = ChessBoardModel(fen: Position.standardStartingFEN, interactionMode: .readOnly)
    var fenText = ""
    private(set) var fenError: String?

    init(capture: ScreenCapture, engine: any ChessEngine) {
        self.capture = capture
        session = LiveSession(engine: engine, searchLimit: AnalysisModel.searchLimit, lineCount: AnalysisModel.lineCount)
        capture.onBoard = { [weak self] image in
            guard let self else { return }
            session.receive(image, region: capture.boardRegion)
        }
        capture.onStop = { [weak self] in self?.session.captureStopped() }
        session.onChange = { [weak self] in self?.updateBoard() }
        board.boardTheme = .classicGreen
    }

    var phase: Phase {
        guard capture.state == .capturing, capture.frame != nil else { return .chooseWindow }
        guard capture.boardRegion != nil else { return .frameBoard }
        guard session.tracker != nil else { return .findBoard(session.calibrationFailure?.problem) }
        return .tracking
    }

    /// The colour the user plays, once known.
    var player: PieceColor? { session.playerColor }

    /// The user's move to make now, if there is one.
    var suggestion: (move: Move, position: Position)? {
        guard let move = session.suggestedMove, let position = session.tracker?.position else { return nil }
        return (move, position)
    }

    /// The last move seen, with the position it was played from.
    var lastMove: (move: Move, position: Position)? {
        guard let tracker = session.tracker, let move = tracker.moves.last else { return nil }
        // The tracked moves are legal from the tracked start.
        let before = try! Game.replay(initialPosition: tracker.start, moves: Array(tracker.moves.dropLast()))
        return (move, before.position)
    }

    // MARK: Copying

    var fen: String? {
        session.tracker.map { FENSerializer().fen(from: $0.position) }
    }

    var pgn: String? {
        guard let tracker = session.tracker, let game = session.game else { return nil }
        return ChessWords.pgn(start: tracker.start, moves: tracker.moves, status: game.status)
    }

    var bestLine: String? {
        guard let line = session.shownAnalysis?.lines.first, let position = session.tracker?.position else { return nil }
        return AnalysisText.line(line.moves, from: position)
    }

    // MARK: Corrections

    func fillFENFromBoard() {
        guard let fen = session.recognisedFEN else { return }
        fenText = fen
        fenError = nil
    }

    func setPositionFromFEN() {
        fenError = session.setPosition(fen: fenText)
    }

    private func updateBoard() {
        if let tracker = session.tracker {
            if board.game.position != tracker.position || board.game.moveHistory != tracker.moves, let game = session.game {
                board.setGame(game)
            }
            board.perspective = tracker.orientation.bottomColor
        } else if board.game.position != .standard {
            board.setGame(Game())
        }
        let arrow = session.suggestedMove.flatMap {
            ChessBoardArrow(from: $0.from.coordinate, to: $0.to.coordinate, style: .primarySuggestion)
        }
        board.arrows = arrow.map { [$0] } ?? []
    }
}
