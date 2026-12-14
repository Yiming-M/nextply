import ChessCore
import ChessUCI
import CoreGraphics
import Foundation
import Observation
import os

/// Live tracking of one game from board images: calibration from the starting
/// position, recognition and the move tracker, and engine analysis of the
/// tracked game while the tracker is synchronised: on both sides' turns for the
/// evaluation, and on the user's turn also for the suggestion. The analysis is
/// decided once per position (see `thinkingTime`) and does not change.
///
/// Images are processed one at a time off the main actor, newest first. When no
/// new image arrives, the latest observation is interpreted again once the
/// settle time has passed, so a still board gets confirmed.
@MainActor
@Observable
public final class LiveSession {
    public enum OrientationChoice: Hashable, Sendable {
        case automatic
        case fixed(BoardOrientation)
    }

    /// Why calibration failed on a board image.
    public enum CalibrationProblem: Sendable, Equatable {
        /// The 8×8 squares were not found in the region (or the board is not at the start, which the search needs).
        case squaresNotFound
        /// The squares were found, but the board is not at the starting position.
        case notStartingPosition
        /// The region does not look like a chessboard.
        case notABoard
    }

    public private(set) var calibration: BoardCalibration?
    /// Why the latest calibration attempt failed, while waiting for the starting position, and the details.
    public private(set) var calibrationFailure: (problem: CalibrationProblem, message: String)?
    public private(set) var tracker: MoveTracker?
    /// Why the latest board image could not be read.
    public private(set) var imageError: BoardImageError?
    /// Why tracking restarted, until the next move is confirmed.
    public enum TrackingNotice: Sendable, Equatable {
        /// A new game's starting position was seen, so tracking restarted from it.
        case newGame
        /// Some moves were missed, so tracking continued from the board as seen.
        case continuedFromBoard
    }

    public private(set) var notice: TrackingNotice?
    /// Saves the last frames when tracking is lost or continues from the board; nil saves nothing.
    public var incidents: IncidentRecorder?

    /// The orientation used for calibration: detected from the starting position, or set by the user.
    public var orientationChoice = OrientationChoice.automatic {
        didSet { if orientationChoice != oldValue { recalibrate(reusingImage: true) } }
    }
    /// The colour the user plays; nil means the colour at the bottom of the board.
    public var playerColorChoice: PieceColor? {
        didSet { updateAnalysis() }
    }

    /// The decided analysis, for the tracker revision `searchRevision`: set once, `thinkingTime` after
    /// the search started (or when the engine finished, if sooner), and always with a `bestMove`.
    public private(set) var analysis: AnalysisUpdate?
    /// The score of the latest decided analysis of this game; kept while the next position is searched.
    private var decidedScore: UCIWhiteScore?
    /// Whether the engine is thinking and the analysis is not decided yet.
    public private(set) var isSearching = false
    public private(set) var engineError: EngineProblem?

    private let engine: any ChessEngine
    private let lineCount: Int
    private var search: Task<Void, Never>?
    /// Decides the suggestion at the end of `thinkingTime`.
    private var decision: Task<Void, Never>?
    /// The engine's latest update while it thinks; not shown.
    private var pendingAnalysis: AnalysisUpdate?
    /// The tracker revision the current search and `analysis` belong to.
    private var searchRevision: Int?
    /// The latest tracker revision whose position the board has shown; for `displayedStatus`.
    private var confirmedRevision: Int?

    private enum Work: Sendable {
        case image(CGImage, Duration, CGRect?)
        case settle(Duration)
    }

    private var pending: Work?
    private var working = false
    private let log = Logger(subsystem: "io.github.yiming-m.nextply", category: "tracking")
    private var latestObservation: BoardObservation?
    private var settle: Task<Void, Never>?
    /// The board region the calibration was learned in; a different region needs a new calibration.
    private var calibratedRegion: CGRect?
    /// The image the calibration was learned from, kept in memory only, to learn again with another orientation.
    private var calibrationImage: CGImage?
    /// Increases on every correction and stop, so results of work started before it are dropped.
    private var generation = 0
    private let origin = ContinuousClock.now

    public init(engine: any ChessEngine, lineCount: Int) {
        self.engine = engine
        self.lineCount = lineCount
    }

    // MARK: State

    /// The colour the user plays, once known.
    public var playerColor: PieceColor? {
        playerColorChoice ?? tracker?.orientation.bottomColor
    }

    /// The tracked game, replayed from its start.
    public var game: Game? {
        guard let tracker else { return nil }
        // The tracker holds only legal moves from a validated start position.
        return try! Game.replay(initialPosition: tracker.start, moves: tracker.moves)
    }

    /// Whether a suggestion belongs on screen: synchronised (as displayed), and the user's turn.
    public var isSuggesting: Bool {
        guard let tracker, displayedStatus == .synchronised, let playerColor else { return false }
        return tracker.position.state.turn == playerColor
    }

    /// How long the engine thinks on a position before its analysis is decided: the engine's best line
    /// at that moment, or its final choice if it finishes sooner, becomes the analysis of the position
    /// (on the user's turn the suggestion, on Oscar's only the evaluation), and the search stops. Until
    /// then the suggestion is nil ("thinking"); afterwards it stays until the position changes. If the
    /// engine has no line yet (it is still starting), its first line decides.
    ///
    /// Why 0.8 s: on the positions of Yiming's two recorded games, Arasan's first move kept changing
    /// between nearly equal moves until it finished, which with a 1 s budget took 1.0 to 3.3 s, so a
    /// streamed suggestion changed under the user's hand. Waiting longer than 0.3 s barely raised the
    /// depth (Debug build: 9 at 0.3 s, 10 at 0.8 s; Release: 13 and 15, medians), but in the Debug build
    /// a move decided at 0.5 s was outside the engine's final top three lines in 4 of 59 positions and
    /// at 0.8 s in none. 0.8 s also keeps the suggestion within 1 s of the confirmed position.
    public static let thinkingTime: Duration = .milliseconds(800)

    /// The tracker's status as shown. While the board is changing (a piece picked
    /// up, an animation, a move being played) the confirmed position is the same,
    /// so a position the board has already shown still shows as synchronised,
    /// with its suggestion, until a still board says otherwise: a committed move,
    /// or lost or ambiguous, which show at once.
    public private(set) var displayedStatus: MoveTracker.Status?

    /// The analysis to show: only for the tracked position, and only while `isSuggesting`.
    public var shownAnalysis: AnalysisUpdate? {
        guard isSuggesting, let tracker, searchRevision == tracker.revision else { return nil }
        return analysis
    }

    /// The suggested move, once decided.
    public var suggestedMove: Move? {
        shownAnalysis?.bestMove
    }

    /// The evaluation of the game for the evaluation bar, from White's side, on both sides' turns:
    /// the decided score of the confirmed position, or, while that is being searched, of the position
    /// before it. Nil while the board is not confirmed and once the game has ended.
    public var evaluation: UCIWhiteScore? {
        displayedStatus == .synchronised ? decidedScore : nil
    }

    /// The board as currently recognised, as a FEN for the user to check and
    /// correct: side to move from the tracked game, no castling or en passant
    /// rights (the board does not show them).
    public var recognisedFEN: String? {
        guard let latestObservation, let tracker else { return nil }
        let side = tracker.position.state.turn == .white ? "w" : "b"
        return "\(latestObservation.placementFEN(orientation: tracker.orientation)) \(side) - - 0 1"
    }

    // MARK: Images

    /// Takes the board region of a new frame. `region` identifies where it was
    /// cut from; when it changes, the pieces are learned again.
    public func receive(_ image: CGImage, region: CGRect?) {
        if calibration != nil, region != calibratedRegion {
            recalibrate(reusingImage: false)
        }
        enqueue(.image(image, ContinuousClock.now - origin, region))
    }

    /// The capture stopped: drop queued work and stop the engine.
    public func captureStopped() {
        generation += 1
        pending = nil
        settle?.cancel()
        settle = nil
        incidents?.clearFrames()
        stopSearch()
    }

    private func enqueue(_ work: Work) {
        // A settle tick never replaces a frame that is waiting.
        if case .settle = work, pending != nil { return }
        pending = work
        guard !working else { return }
        processNext()
    }

    private func processNext() {
        guard let work = pending else {
            working = false
            return
        }
        pending = nil
        working = true
        let calibration = self.calibration
        let userColor = playerColorChoice
        let tracker = self.tracker.map { tracker in
            var tracker = tracker
            tracker.userColor = userColor
            return tracker
        }
        let recording = incidents != nil
        let latest = latestObservation
        let generation = self.generation
        let forced: BoardOrientation? = if case .fixed(let orientation) = orientationChoice { orientation } else { nil }
        Task {
            // Recognition and the move search take milliseconds to tens of milliseconds: keep them off the main actor.
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.process(work, calibration: calibration, tracker: tracker, latest: latest, forced: forced, recording: recording)
            }.value
            if generation == self.generation {
                apply(outcome)
            }
            processNext()
        }
    }

    private enum Outcome: Sendable {
        case calibrated(BoardCalibration, CGImage, CGRect?)
        case notCalibrated(CalibrationProblem, String)
        /// With the frame encoded for `incidents` (when recording and the work was an image), and the time.
        case observed(BoardObservation, MoveTracker, MoveTracker.Change, png: Data?, at: Duration)
        case unreadable(BoardImageError)
        case nothing
    }

    private nonisolated static func process(
        _ work: Work,
        calibration: BoardCalibration?,
        tracker: MoveTracker?,
        latest: BoardObservation?,
        forced: BoardOrientation?,
        recording: Bool
    ) -> Outcome {
        let observation: BoardObservation
        let time: Duration
        var png: Data?
        switch work {
        case .image(let image, let at, let region):
            guard let calibration else {
                do {
                    return .calibrated(try BoardCalibration(startingPosition: image, orientation: forced), image, region)
                } catch BoardImageError.squaresNotFound {
                    return .notCalibrated(.squaresNotFound, "\(BoardImageError.squaresNotFound)")
                } catch let error as BoardCalibration.CalibrationError {
                    if case .notStartingPosition = error {
                        return .notCalibrated(.notStartingPosition, "\(error)")
                    }
                    return .notCalibrated(.notABoard, "\(error)")
                } catch {
                    return .notCalibrated(.notABoard, "\(error)")
                }
            }
            do {
                observation = try calibration.observe(image)
            } catch {
                return .unreadable(error)
            }
            time = at
            if recording {
                png = IncidentRecorder.encode(image)
            }
        case .settle(let at):
            guard calibration != nil, let latest else { return .nothing }
            observation = latest
            time = at
        }
        guard var tracker else { return .nothing }
        let change = tracker.observe(observation, at: time)
        return .observed(observation, tracker, change, png: png, at: time)
    }

    private func apply(_ outcome: Outcome) {
        switch outcome {
        case .calibrated(let found, let image, let region):
            calibration = found
            calibrationImage = image
            calibratedRegion = region
            calibrationFailure = nil
            imageError = nil
            notice = nil
            incidents?.calibrated(IncidentRecorder.encode(image))
            tracker = MoveTracker(orientation: found.orientation)
            updateAnalysis()
            // Interpret the calibration image itself: it may already show White's first move.
            enqueue(.image(image, ContinuousClock.now - origin, region))
        case .notCalibrated(let problem, let message):
            calibrationFailure = (problem, message)
        case .observed(let observation, let updated, let change, let png, let time):
            imageError = nil
            latestObservation = observation
            let before = tracker
            tracker = updated
            if let png {
                incidents?.add(png, at: time)
            }
            switch change {
            case .newGame:
                notice = .newGame
                decidedScore = nil
            case .committed:
                notice = nil
            case .recovered:
                notice = .continuedFromBoard
                decidedScore = nil
                log.notice("Continued from the board: \(FENSerializer().fen(from: updated.start), privacy: .public)")
                if let before {
                    incidents?.save(event: "continuedFromBoard", before: before, after: updated, at: time)
                }
            case .none:
                if updated.status == .lost, let before, before.status != .lost {
                    log.notice("Lost track after \(FENSerializer().fen(from: before.position), privacy: .public)")
                    incidents?.save(event: "lost", before: before, after: updated, at: time)
                }
            }
            updateAnalysis()
            scheduleSettle()
        case .unreadable(let error):
            imageError = error
        case .nothing:
            break
        }
    }

    /// Without a new frame the board is still: interpret it again once the settle time has passed.
    private func scheduleSettle() {
        settle?.cancel()
        let delay = (tracker?.settings.settleTime ?? .milliseconds(400)) + .milliseconds(50)
        settle = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            enqueue(.settle(ContinuousClock.now - origin))
        }
    }

    // MARK: Corrections

    /// Forgets the calibration and waits for the starting position again. With
    /// `reusingImage`, learns again at once from the image of the last calibration
    /// (used when the user sets the orientation).
    public func recalibrate(reusingImage: Bool = false) {
        let region = calibratedRegion
        generation += 1
        pending = nil
        settle?.cancel()
        calibration = nil
        calibratedRegion = nil
        latestObservation = nil
        tracker = nil
        notice = nil
        incidents?.calibrated(nil)
        calibrationFailure = nil
        imageError = nil
        decidedScore = nil
        stopSearch()
        updateAnalysis()
        if reusingImage, let image = calibrationImage {
            enqueue(.image(image, ContinuousClock.now - origin, region))
        }
        calibrationImage = nil
    }

    public func restartFromStartingPosition() {
        resync(to: .standard)
    }

    /// Sets the position from a FEN, as a new start of the tracked history.
    /// - Returns: why the FEN was rejected, or nil.
    public func setPosition(fen: String) -> String? {
        switch FENSerializer().validationResult(for: fen.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case .valid(let position):
            resync(to: position)
            return nil
        case .invalidSyntax(let error):
            return error.localizedDescription
        case .invalidPosition(let result):
            return result.issues.map(\.description).joined(separator: "; ")
        }
    }

    private func resync(to position: Position) {
        guard tracker != nil else { return }
        generation += 1
        pending = nil
        notice = nil
        decidedScore = nil
        // Frames from before a position set by hand would not replay from it.
        incidents?.clearFrames()
        tracker!.reset(to: position)
        if let latestObservation {
            // The board on screen is interpreted against the new position once it has been still.
            tracker!.observe(latestObservation, at: ContinuousClock.now - origin)
            scheduleSettle()
        }
        updateAnalysis()
    }

    // MARK: Analysis

    private func updateDisplayedStatus() {
        guard let tracker else {
            displayedStatus = nil
            confirmedRevision = nil
            return
        }
        if tracker.status == .synchronised {
            confirmedRevision = tracker.revision
        }
        // The tracker waits only after showing the position (or before it was ever shown, after a calibration or a reset).
        if tracker.status == .waitingForStableFrame, confirmedRevision == tracker.revision {
            displayedStatus = .synchronised
        } else {
            displayedStatus = tracker.status
        }
    }

    private func updateAnalysis() {
        updateDisplayedStatus()
        if let searchRevision, searchRevision != tracker?.revision {
            stopSearch()
        }
        // Both sides' turns are searched, for the evaluation; the suggestion shows only on the user's turn.
        if displayedStatus == .synchronised, searchRevision == nil, let tracker {
            startSearch(for: tracker)
        }
    }

    private func startSearch(for tracker: MoveTracker) {
        let revision = tracker.revision
        searchRevision = revision
        let position: EnginePosition
        do {
            position = try EnginePosition(start: tracker.start, moves: tracker.moves)
        } catch {
            engineError = .positionRejected("\(error)")
            return
        }
        isSearching = true
        let stream = engine.analyse(position, limit: .moveTime(Self.thinkingTime), lineCount: lineCount)
        let deadline = ContinuousClock.now + Self.thinkingTime
        search = Task {
            do {
                for try await update in stream {
                    // Results for an earlier position are dropped.
                    guard revision == self.searchRevision, isSearching else { return }
                    pendingAnalysis = update
                    if update.bestMove != nil || (ContinuousClock.now >= deadline && !update.lines.isEmpty) {
                        break
                    }
                }
            } catch {
                guard revision == self.searchRevision, isSearching else { return }
                engineError = EngineProblem(searchError: error)
            }
            guard revision == self.searchRevision else { return }
            decide()
        }
        decision = Task {
            do {
                try await Task.sleep(until: deadline)
            } catch {
                return
            }
            guard revision == self.searchRevision, pendingAnalysis?.lines.isEmpty == false else { return }
            decide()
        }
    }

    /// Fixes the suggestion for the searched position from the engine's latest update, and stops the search.
    private func decide() {
        guard isSearching else { return }
        isSearching = false
        if let update = pendingAnalysis, let first = update.lines.first?.moves.first {
            analysis = AnalysisUpdate(lines: update.lines, bestMove: update.bestMove ?? first, elapsed: update.elapsed)
            decidedScore = update.lines.first?.score
        }
        pendingAnalysis = nil
        search?.cancel()
        decision?.cancel()
    }

    private func stopSearch() {
        search?.cancel()
        search = nil
        decision?.cancel()
        decision = nil
        pendingAnalysis = nil
        searchRevision = nil
        analysis = nil
        engineError = nil
        isSearching = false
    }
}
