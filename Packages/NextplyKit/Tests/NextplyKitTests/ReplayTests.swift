import ChessCore
import CoreGraphics
import Foundation
import ImageIO
@testable import NextplyKit
import Testing

/// Replays the Debug recorder's sessions in `Fixtures/Recorded/` (gitignored,
/// so these tests skip on a machine without recordings) through calibration,
/// recognition and the tracker, as the app would see them.
struct ReplayTests {
    static let sessions: [URL] = {
        // This file is Packages/NextplyKit/Tests/NextplyKitTests/ReplayTests.swift: the repository root is five levels up.
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let recorded = root.appending(path: "Fixtures/Recorded", directoryHint: .isDirectory)
        let entries = (try? FileManager.default.contentsOfDirectory(at: recorded, includingPropertiesForKeys: nil)) ?? []
        return entries
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: "session.json").path(percentEncoded: false)) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }()

    /// Incident folders saved by the app (`IncidentRecorder`) and copied into `Fixtures/Recorded/`.
    static let incidents: [URL] = {
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let recorded = root.appending(path: "Fixtures/Recorded", directoryHint: .isDirectory)
        let entries = (try? FileManager.default.contentsOfDirectory(at: recorded, includingPropertiesForKeys: nil)) ?? []
        return entries
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: "incident.json").path(percentEncoded: false)) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }()

    /// A saved incident ends with the board confirmed (continued from, if moves were missed), the game over,
    /// or a promotion being chosen: 1.0.2 saved an incident whenever a promotion picker was on screen, and
    /// the last frame then still shows it (the replay interprets the last frame once it has settled, so it
    /// waits only for a picker).
    @Test(.enabled(if: !incidents.isEmpty, "no incidents in Fixtures/Recorded"), arguments: incidents)
    func replayIncident(incident: URL) throws {
        let report = try Replay.run(incident: incident)
        print(report.summary)
        switch report.finalStatus {
        case .synchronised, .ended, .waitingForStableFrame: break
        default: Issue.record("final status \(report.finalStatus.map { "\($0)" } ?? "none")")
        }
    }

    @Test(.enabled(if: !sessions.isEmpty, "no recordings in Fixtures/Recorded"), arguments: sessions)
    func replay(session: URL) throws {
        let report = try Replay.run(session)
        print(report.summary)
        // Every committed move is legal by construction. A recording must calibrate,
        // and end with the board confirmed or the game over.
        #expect(report.calibratedAtFrame != nil)
        switch report.finalStatus {
        case .synchronised, .ended: break
        default: Issue.record("final status \(report.finalStatus.map { "\($0)" } ?? "none")")
        }
    }

    /// Yiming's second game, frames 140 to 157: after 3... Bb4+ Yiming has the knight on b1 selected
    /// (drawn enlarged, read as an empty square) for 1.4 s, plays 4. Nbd2, and Oscar castles. The tracker
    /// starts two plies earlier, after 2... e6, as if 3. c4 Bb4+ had not been confirmed before Yiming picked
    /// up the knight. That is how Nextply 1.0.1 lost the game of 2026-12-13 after 13... Qxe2, four plies behind.
    static let secondGame = sessions.first { $0.lastPathComponent == "2026-12-13T15-44-22" }

    @Test(.enabled(if: secondGame != nil, "needs the recording 2026-12-13T15-44-22"))
    func aSelectionBeforeTheLastTwoPliesAreConfirmed() throws {
        let start = try FENSerializer().validatedPosition(from: "rnbqkb1r/pppp1ppp/4pn2/8/3P4/5N2/PPP1PPPP/RNBQKB1R w KQkq - 0 3")
        let report = try Replay.run(Self.secondGame!, frames: 140...157, from: start)
        print(report.summary)
        #expect(report.moves == ["3. c4 Bb4+", "4. Nbd2", "4... O-O"])
        #expect(report.finalStatus == .synchronised)
    }

    /// Real Duolingo boards, with the tracker three or more plies behind: it continues from the board,
    /// with the side to move read from Duolingo's highlight. Dark theme: the third game, frames 100 to
    /// 110 (4... Bb4+ at rest), from 2. Nf3, five plies behind. Light theme: the second game, frames 139
    /// to 157, from 2. Nf3: 3... Bb4+ at rest for only 0.1 s, then the knight on b1 selected for 1.4 s
    /// (read as an empty square, so the board would lose the knight; it stands out, so the tracker
    /// waits), then 4. Nbd2, which is continued from, and 4... O-O.
    static let behind: [(session: String, frames: ClosedRange<Int>, start: String, continued: String, moves: [String])] = [
        ("2026-12-13T15-44-22", 139...157, "rnbqkb1r/pppppppp/5n2/8/3P4/5N2/PPP1PPPP/RNBQKB1R b KQkq - 2 2",
         "rnbqk2r/pppp1ppp/4pn2/8/1bPP4/5N2/PP1NPPPP/R1BQKB1R b KQkq - 0 4", ["4... O-O"]),
        ("2026-12-13T16-21-59", 100...110, "rnbqkbnr/ppp1pppp/8/3p4/3P4/5N2/PPP1PPPP/RNBQKB1R b KQkq - 1 2",
         "rnbqk1nr/ppp2ppp/4p3/8/1bpP4/4PN2/PP3PPP/RNBQKB1R w KQkq - 0 5", []),
    ]

    @Test(.enabled(if: !sessions.isEmpty, "no recordings in Fixtures/Recorded"), arguments: behind.indices)
    func continuesFromARealBoard(index: Int) throws {
        let (name, frames, start, continued, moves) = Self.behind[index]
        let session = try #require(Self.sessions.first { $0.lastPathComponent == name }, "needs the recording \(name)")
        let report = try Replay.run(session, frames: frames, from: try FENSerializer().validatedPosition(from: start))
        print(report.summary)
        #expect(report.recoveries.map(\.fen) == [continued])
        #expect(report.moves == ["…"] + moves)
        #expect(report.finalStatus == .synchronised)
    }
}

/// One replay of a recorded session, with what happened along the way.
struct Replay {
    struct Frame {
        let url: URL
        let milliseconds: Int
    }

    var calibratedAtFrame: Int?
    var orientation: BoardOrientation?
    var moves: [String] = []
    var events: [String] = []
    /// Stable frames (interpreted while synchronised): squares compared and squares whose best label differs from the tracked board.
    var stableFrames = 0
    var squaresCompared = 0
    var squaresWrong = 0
    var wrongExamples: [String] = []
    /// On stable frames: the cost of each square's true label, and the margin from it to the best other label.
    var trueCosts: [Float] = []
    /// Time to recognise each frame and update the tracker.
    var processingTimes: [Duration] = []
    var margins: [Float] = []
    /// For each commit: the highest cost of any square of the committed board, and how much more the next-best candidate cost.
    var commitFits: [Float] = []
    var commitMargins: [Float] = []
    var finalStatus: MoveTracker.Status?
    var finalFEN: String?

    var summary: String {
        var lines = ["Session: \(name)"]
        lines.append("Calibrated at frame \(calibratedAtFrame.map(String.init) ?? "never"), orientation \(orientation.map { "\($0)" } ?? "-")")
        lines.append("Moves (\(tracker?.moves.count ?? 0) plies, \(moves.count) commits): \(moves.joined(separator: " "))")
        let accuracy = squaresCompared == 0 ? 0 : 100 * Double(squaresCompared - squaresWrong) / Double(squaresCompared)
        lines.append("Stable frames: \(stableFrames); squares compared: \(squaresCompared); wrong: \(squaresWrong) (\(String(format: "%.3f", accuracy))% right)")
        lines.append(contentsOf: wrongExamples.prefix(ProcessInfo.processInfo.environment["NEXTPLY_ALL_WRONG"] != nil ? 10000 : 20).map { "  wrong: \($0)" })
        func percentiles(_ values: [Float]) -> String {
            guard !values.isEmpty else { return "-" }
            let sorted = values.sorted()
            return [0, 0.001, 0.01, 0.5, 0.99, 0.999, 1].map { q in
                String(format: "%.2f", sorted[min(sorted.count - 1, Int(q * Double(sorted.count - 1)))])
            }.joined(separator: " / ")
        }
        lines.append("True-label cost (min / 0.1% / 1% / median / 99% / 99.9% / max): \(percentiles(trueCosts))")
        lines.append("Margin to the best other label (same percentiles): \(percentiles(margins))")
        lines.append("Commits: worst square cost (same percentiles): \(percentiles(commitFits))")
        lines.append("Commits: next-best candidate's extra cost (same percentiles): \(percentiles(commitMargins))")
        if !processingTimes.isEmpty {
            let milliseconds = processingTimes.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }
            lines.append(String(format: "Recognition and tracking per frame: mean %.1f ms, max %.1f ms", milliseconds.reduce(0, +) / Double(milliseconds.count), milliseconds.max()!))
        }
        lines.append("Final status: \(finalStatus.map { "\($0)" } ?? "-")")
        lines.append("Final position: \(finalFEN ?? "-")")
        lines.append("Events:")
        lines.append(contentsOf: events.map { "  \($0)" })
        return lines.joined(separator: "\n")
    }

    var name = ""

    static func frames(in session: URL) throws -> [Frame] {
        try FileManager.default.contentsOfDirectory(at: session, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" && $0.lastPathComponent.hasPrefix("frame-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                // frame-000123-000004567ms.png
                let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
                guard parts.count == 3, let milliseconds = Int(parts[2].dropLast(2)) else {
                    throw ReplayError.badFrameName(url.lastPathComponent)
                }
                return Frame(url: url, milliseconds: milliseconds)
            }
    }

    static func image(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ReplayError.unreadableImage(url.lastPathComponent) }
        return image
    }

    /// Feeds the frames as the app does: each frame when it arrived, and the same
    /// frame again once the settle time has passed without a newer one (the
    /// recorder saved only frames that differ, so a gap means a still board).
    static func run(_ session: URL, settings: MoveTracker.Settings = MoveTracker.Settings()) throws -> Replay {
        var replay = Replay(settings: settings)
        replay.name = session.lastPathComponent
        let frames = try frames(in: session)
        for (index, frame) in frames.enumerated() {
            let next = index + 1 < frames.count ? frames[index + 1].milliseconds : nil
            try replay.feed(image(frame.url), number: index + 1, milliseconds: frame.milliseconds, nextMilliseconds: next)
        }
        return replay
    }

    /// Replays an incident folder saved by `IncidentRecorder`: calibrated on its `calibration.png`, with
    /// the tracker at the position confirmed just before the incident.
    static func run(incident: URL) throws -> Replay {
        let saved = try Self.incident(incident)
        let orientation: BoardOrientation = saved.orientation == "blackAtBottom" ? .blackAtBottom : .whiteAtBottom
        var replay = Replay()
        replay.name = incident.lastPathComponent
        let found = try BoardCalibration(startingPosition: image(incident.appending(path: "calibration.png")), orientation: orientation)
        replay.calibration = found
        var tracker = MoveTracker(start: try FENSerializer().validatedPosition(from: saved.position), orientation: orientation)
        tracker.userColor = saved.userColor.map { $0 == "white" ? .white : .black }
        replay.tracker = tracker
        replay.calibratedAtFrame = 0
        replay.orientation = orientation
        let frames = try frames(in: incident)
        for (index, frame) in frames.enumerated() {
            let next = index + 1 < frames.count ? frames[index + 1].milliseconds : nil
            try replay.feed(image(frame.url), number: index + 1, milliseconds: frame.milliseconds, nextMilliseconds: next)
        }
        return replay
    }

    /// The `incident.json` of an incident folder.
    static func incident(_ folder: URL) throws -> IncidentRecorder.Incident {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(IncidentRecorder.Incident.self, from: Data(contentsOf: folder.appending(path: "incident.json")))
    }

    /// Like `run`, but feeds only the frames numbered `numbers` (from 1), to a tracker that starts
    /// from `start`, with the calibration learned from the session's first frame.
    static func run(_ session: URL, frames numbers: ClosedRange<Int>, from start: Position) throws -> Replay {
        var replay = Replay()
        replay.name = session.lastPathComponent
        let frames = try frames(in: session)
        let found = try BoardCalibration(startingPosition: image(frames[0].url))
        replay.calibration = found
        replay.tracker = MoveTracker(start: start, orientation: found.orientation, settings: replay.settings)
        replay.calibratedAtFrame = 1
        replay.orientation = found.orientation
        for number in numbers {
            let frame = frames[number - 1]
            let next = number < numbers.upperBound ? frames[number].milliseconds : nil
            try replay.feed(image(frame.url), number: number, milliseconds: frame.milliseconds, nextMilliseconds: next)
        }
        return replay
    }

    let settings: MoveTracker.Settings
    private(set) var calibration: BoardCalibration?
    private(set) var tracker: MoveTracker?
    /// The tracker's moves (UCI) after each commit, with the time of the frame that committed them.
    private(set) var commitTimes: [(moves: [Move], milliseconds: Int)] = []
    /// The positions the tracker continued from after missing moves, with the time of the frame.
    private(set) var recoveries: [(fen: String, milliseconds: Int)] = []
    private var lastStatus: MoveTracker.Status?

    init(settings: MoveTracker.Settings = MoveTracker.Settings()) {
        self.settings = settings
    }

    /// Takes one frame: calibrates from it if not calibrated yet, otherwise
    /// observes it, and once more after the settle time if the next frame comes later.
    mutating func feed(_ frameImage: CGImage, number: Int, milliseconds: Int, nextMilliseconds: Int?) throws {
        if calibration == nil {
            do {
                let found = try BoardCalibration(startingPosition: frameImage)
                calibration = found
                tracker = MoveTracker(orientation: found.orientation, settings: settings)
                calibratedAtFrame = number
                orientation = found.orientation
                events.append("frame \(number): calibrated, squares \(found.squares), reference luminance \(found.reference), separation \(found.separation), closest \(SquareLabel.name(found.closestLabels.0)) / \(SquareLabel.name(found.closestLabels.1))")
            } catch {
                if events.count < 5 { events.append("frame \(number): not calibrated: \(error)") }
                return
            }
        }
        let started = ContinuousClock.now
        let observation = try calibration!.observe(frameImage)
        let settleTick = settings.settleTime + .milliseconds(50)
        var times: [Duration] = [.milliseconds(milliseconds)]
        let next = nextMilliseconds.map { Duration.milliseconds($0) } ?? times[0] + .seconds(5)
        if next - times[0] > settleTick {
            times.append(times[0] + settleTick)
        }
        for time in times {
            let before = tracker!.revision
            let previous = tracker!.position
            let change = tracker!.observe(observation, at: time)
            if time == times[0] {
                processingTimes.append(started.duration(to: .now))
            }
            switch change {
            case .none:
                break
            case .committed(let moves):
                let game = try Game.replay(initialPosition: tracker!.start, moves: Array(tracker!.moves.dropLast(moves.count)))
                let text = AnalysisText.line(moves, from: game.position)
                self.moves.append(text)
                commitTimes.append((tracker!.moves, milliseconds))
                let ranked = MoveTracker.rank(SquareEvidence(observation, orientation: tracker!.orientation), from: previous, settings: settings)
                let fit = ranked[0].score, runnerUp = ranked[1]
                commitFits.append(fit.worst)
                commitMargins.append(runnerUp.score.cost - fit.cost)
                events.append("frame \(number) (\(milliseconds) ms): committed \(text); worst square cost \(fit.worst), next best (\(runnerUp.sequence.map(\.description).joined(separator: " "))) costs \(runnerUp.score.cost - fit.cost) more")
            case .newGame:
                self.moves.append("| new game |")
                events.append("frame \(number) (\(milliseconds) ms): new game, \(tracker!.orientation)")
            case .recovered:
                let fen = FENSerializer().fen(from: tracker!.position)
                self.moves.append("…")
                recoveries.append((fen, milliseconds))
                events.append("frame \(number) (\(milliseconds) ms): continued from the board, \(fen)")
            }
            let status = tracker!.status
            if status != lastStatus {
                events.append("frame \(number) (\(milliseconds) ms): status \(status)")
                lastStatus = status
            }
            // A stable frame: interpreted (settled) and showing the confirmed position.
            if tracker!.isSettled, tracker!.revision == before, status == .synchronised {
                stableFrames += 1
                for cell in 0..<64 {
                    let square = tracker!.orientation.square(row: cell / 8, column: cell % 8)
                    let truth = SquareLabel.index(of: tracker!.position.board[square])
                    let best = observation.best(cell: cell)
                    let trueCost = observation.cost(cell: cell, label: truth)
                    let otherBest = (0..<SquareLabel.count).filter { $0 != truth }.map { observation.cost(cell: cell, label: $0) }.min()!
                    trueCosts.append(trueCost)
                    margins.append(otherBest - trueCost)
                    squaresCompared += 1
                    if best.label != truth {
                        squaresWrong += 1
                        wrongExamples.append("frame \(number) \(square.coordinate): saw \(SquareLabel.name(best.label)) (cost \(best.cost)), board has \(SquareLabel.name(truth)) (cost \(trueCost))")
                    }
                }
            }
        }
        finalStatus = tracker!.status
        finalFEN = FENSerializer().fen(from: tracker!.position)
    }

    enum ReplayError: Error {
        case badFrameName(String)
        case unreadableImage(String)
    }
}
