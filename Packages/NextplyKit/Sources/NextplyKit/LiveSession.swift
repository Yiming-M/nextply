import ChessCore
import CoreGraphics
import Observation

/// Live tracking of one game from board images: calibration from the starting
/// position, recognition and the move tracker, and engine analysis of the
/// tracked game on the user's turn while the tracker is synchronised.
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
    public private(set) var imageError: String?
    /// Set when the tracker restarted on seeing a new game's starting position.
    public private(set) var newGameNotice: String?

    /// The orientation used for calibration: detected from the starting position, or set by the user.
    public var orientationChoice = OrientationChoice.automatic {
        didSet { if orientationChoice != oldValue { recalibrate(reusingImage: true) } }
    }
    /// The colour the user plays; nil means the colour at the bottom of the board.
    public var playerColorChoice: PieceColor? {
        didSet { updateAnalysis() }
    }

    /// The latest analysis, for the tracker revision `analysedRevision`.
    public private(set) var analysis: AnalysisUpdate?
    public private(set) var isSearching = false
    public private(set) var engineError: String?
    /// Called after every change of the tracked game, its status or the analysis.
    public var onChange: (() -> Void)?

    private let engine: any ChessEngine
    private let searchLimit: SearchLimit
    private let lineCount: Int
    private var search: Task<Void, Never>?
    /// When the tracker was last synchronised, and at which revision; for `displayedStatus`.
    private var synchronisedAt: (revision: Int, instant: ContinuousClock.Instant)?
    private var holdExpiry: Task<Void, Never>?
    /// The tracker revision the current search and `analysis` belong to.
    private var searchRevision: Int?

    private enum Work: Sendable {
        case image(CGImage, Duration, CGRect?)
        case settle(Duration)
    }

    private var pending: Work?
    private var working = false
    private var latestObservation: BoardObservation?
    private var settle: Task<Void, Never>?
    /// The board region the calibration was learned in; a different region needs a new calibration.
    private var calibratedRegion: CGRect?
    /// The image the calibration was learned from, kept in memory only, to learn again with another orientation.
    private var calibrationImage: CGImage?
    /// Increases on every correction and stop, so results of work started before it are dropped.
    private var generation = 0
    private let origin = ContinuousClock.now

    public init(engine: any ChessEngine, searchLimit: SearchLimit, lineCount: Int) {
        self.engine = engine
        self.searchLimit = searchLimit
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

    /// Whether a suggestion belongs on screen: synchronised, and the user's turn.
    public var isSuggesting: Bool {
        guard let tracker, displayedStatus == .synchronised, let playerColor else { return false }
        return tracker.position.state.turn == playerColor
    }

    /// How long a board that starts changing right after it was synchronised still shows as synchronised.
    public static let statusHold: Duration = .seconds(1)

    /// The tracker's status as shown. When the board starts changing (a piece
    /// picked up, a hover, an animation) right after it was synchronised, it
    /// still shows as synchronised for up to `statusHold`, so the status and the
    /// suggestion do not flicker. The confirmed position is the same during the
    /// hold; a committed move, or any other status, shows at once.
    public private(set) var displayedStatus: MoveTracker.Status?

    /// The analysis to show: only for the tracked position, and only while `isSuggesting`.
    public var shownAnalysis: AnalysisUpdate? {
        guard isSuggesting, let tracker, searchRevision == tracker.revision else { return nil }
        return analysis
    }

    /// The suggested move: the engine's final choice, or its current first line while it searches.
    public var suggestedMove: Move? {
        shownAnalysis?.bestMove ?? shownAnalysis?.lines.first?.moves.first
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
        stopSearch()
        onChange?()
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
        let tracker = self.tracker
        let latest = latestObservation
        let generation = self.generation
        let forced: BoardOrientation? = if case .fixed(let orientation) = orientationChoice { orientation } else { nil }
        Task {
            // Recognition and the move search take milliseconds to tens of milliseconds: keep them off the main actor.
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.process(work, calibration: calibration, tracker: tracker, latest: latest, forced: forced)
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
        case observed(BoardObservation, MoveTracker, MoveTracker.Change)
        case unreadable(String)
        case nothing
    }

    private nonisolated static func process(
        _ work: Work,
        calibration: BoardCalibration?,
        tracker: MoveTracker?,
        latest: BoardObservation?,
        forced: BoardOrientation?
    ) -> Outcome {
        let observation: BoardObservation
        let time: Duration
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
                return .unreadable("\(error)")
            }
            time = at
        case .settle(let at):
            guard calibration != nil, let latest else { return .nothing }
            observation = latest
            time = at
        }
        guard var tracker else { return .nothing }
        let change = tracker.observe(observation, at: time)
        return .observed(observation, tracker, change)
    }

    private func apply(_ outcome: Outcome) {
        switch outcome {
        case .calibrated(let found, let image, let region):
            calibration = found
            calibrationImage = image
            calibratedRegion = region
            calibrationFailure = nil
            imageError = nil
            newGameNotice = nil
            tracker = MoveTracker(orientation: found.orientation)
            updateAnalysis()
            // Interpret the calibration image itself: it may already show White's first move.
            enqueue(.image(image, ContinuousClock.now - origin, region))
        case .notCalibrated(let problem, let message):
            calibrationFailure = (problem, message)
            onChange?()
        case .observed(let observation, let updated, let change):
            imageError = nil
            latestObservation = observation
            tracker = updated
            if change == .newGame {
                newGameNotice = "New game seen: tracking restarted from the starting position."
            } else if case .committed = change {
                newGameNotice = nil
            }
            updateAnalysis()
            scheduleSettle()
        case .unreadable(let message):
            imageError = message
            onChange?()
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
        newGameNotice = nil
        calibrationFailure = nil
        imageError = nil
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
        newGameNotice = nil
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
        holdExpiry?.cancel()
        holdExpiry = nil
        guard let tracker else {
            displayedStatus = nil
            synchronisedAt = nil
            return
        }
        let now = ContinuousClock.now
        if tracker.status == .synchronised {
            synchronisedAt = (tracker.revision, now)
        }
        if tracker.status == .waitingForStableFrame, let synchronisedAt, synchronisedAt.revision == tracker.revision,
           now - synchronisedAt.instant < Self.statusHold {
            displayedStatus = .synchronised
            let remaining = Self.statusHold - (now - synchronisedAt.instant)
            holdExpiry = Task {
                do {
                    try await Task.sleep(for: remaining)
                } catch {
                    return
                }
                updateAnalysis()
            }
        } else {
            displayedStatus = tracker.status
        }
    }

    private func updateAnalysis() {
        updateDisplayedStatus()
        if let searchRevision, searchRevision != tracker?.revision {
            stopSearch()
        }
        if isSuggesting, searchRevision == nil, let tracker {
            startSearch(for: tracker)
        }
        onChange?()
    }

    private func startSearch(for tracker: MoveTracker) {
        let revision = tracker.revision
        searchRevision = revision
        let position: EnginePosition
        do {
            position = try EnginePosition(start: tracker.start, moves: tracker.moves)
        } catch {
            engineError = "Position rejected: \(error)"
            return
        }
        isSearching = true
        let stream = engine.analyse(position, limit: searchLimit, lineCount: lineCount)
        search = Task {
            do {
                for try await update in stream {
                    // Results for an earlier position are dropped.
                    guard revision == self.searchRevision else { return }
                    analysis = update
                    onChange?()
                }
            } catch {
                guard revision == self.searchRevision else { return }
                engineError = "Engine error: \(error)"
            }
            if revision == self.searchRevision {
                isSearching = false
                onChange?()
            }
        }
    }

    private func stopSearch() {
        search?.cancel()
        search = nil
        searchRevision = nil
        analysis = nil
        engineError = nil
        isSearching = false
    }
}
