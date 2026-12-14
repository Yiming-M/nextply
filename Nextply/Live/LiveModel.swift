import ChessCore
import Foundation
import NextplyKit
import Observation

/// Connects the capture to a `LiveSession` and says where the user is:
/// setting up or playing.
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
    var fenText = ""
    private(set) var fenError: String?

    init(capture: ScreenCapture, engine: any ChessEngine) {
        self.capture = capture
        session = LiveSession(engine: engine, lineCount: AnalysisModel.lineCount)
        // Board images of the last seconds, saved on this Mac when tracking goes wrong (see IncidentRecorder).
        session.incidents = IncidentRecorder(directory: Self.incidentsFolder)
        capture.onBoard = { [weak self] image in
            guard let self else { return }
            session.receive(image, region: capture.boardRegion)
        }
        capture.onStop = { [weak self] in self?.session.captureStopped() }
    }

    var phase: Phase {
        guard capture.state == .capturing, capture.frame != nil else { return .chooseWindow }
        guard capture.boardRegion != nil else { return .frameBoard }
        guard session.tracker != nil else { return .findBoard(session.calibrationFailure?.problem) }
        return .tracking
    }

    /// Where incidents are saved: ~/Library/Application Support/Nextply/Incidents.
    static let incidentsFolder = URL.applicationSupportDirectory.appending(path: "Nextply/Incidents", directoryHint: .isDirectory)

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
        return ChessWords.pgn(tracker.segments, status: game.status)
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
}
