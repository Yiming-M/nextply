import ChessCore
import ChessUI
import NextplyKit
import Observation

/// Connects the capture to a `LiveSession` and mirrors the tracked game on a read-only board.
@MainActor
@Observable
final class LiveModel {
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
    }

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
