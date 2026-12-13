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
            .filter { $0.pathExtension == "png" }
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

    let settings: MoveTracker.Settings
    private(set) var calibration: BoardCalibration?
    private(set) var tracker: MoveTracker?
    /// The tracker's moves (UCI) after each commit, with the time of the frame that committed them.
    private(set) var commitTimes: [(moves: [Move], milliseconds: Int)] = []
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
