import ChessCore
import CoreGraphics
import Foundation
@testable import NextplyKit
import Testing

/// The incident recorder's frames, quiet time and clean-up, in a temporary folder.
@MainActor
struct IncidentRecorderTests {
    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "NextplyIncidents-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func image(gray: CGFloat) -> CGImage {
        let context = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return context.makeImage()!
    }

    @Test func keepsTheLastSecondsOfDistinctFramesAndOneIncidentAtATime() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = IncidentRecorder(directory: folder)
        recorder.calibrated(IncidentRecorder.encode(image(gray: 1)))
        let dark = try #require(IncidentRecorder.encode(image(gray: 0.2)))
        let light = try #require(IncidentRecorder.encode(image(gray: 0.8)))
        // Frames at 0 to 14 s; the one at 3 s is the same as the one before it.
        for (second, png) in [(0, dark), (2, light), (3, light), (4, dark), (12, light), (14, dark)] {
            recorder.add(png, at: .seconds(second))
        }
        var tracker = MoveTracker(orientation: .whiteAtBottom)
        tracker.userColor = .black
        recorder.save(event: "lost", before: tracker, after: tracker, at: .seconds(14))
        // A second incident within the quiet time is not saved.
        recorder.save(event: "lost", before: tracker, after: tracker, at: .seconds(20))
        let incident = try await LiveSessionTests.savedIncident(in: folder)
        // Only the frames of the last 10 s are kept: 4 s, 12 s and 14 s.
        let names = try FileManager.default.contentsOfDirectory(atPath: incident.path(percentEncoded: false)).sorted()
        #expect(names == ["calibration.png", "frame-000001-000000000ms.png", "frame-000002-000008000ms.png", "frame-000003-000010000ms.png", "incident.json"])
        let saved = try Replay.incident(incident)
        #expect(saved.event == "lost")
        #expect(saved.userColor == "black")
        #expect(saved.position == Position.standardStartingFEN)
        #expect(saved.segments.count == 1 && saved.segments[0].moves.isEmpty)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 1)
    }

    @Test func keepsTheLastFiveIncidentsWithinTheSizeLimit() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = FileManager.default
        func make(_ name: String, bytes: Int) throws {
            let incident = folder.appending(path: name, directoryHint: .isDirectory)
            try manager.createDirectory(at: incident, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: incident.appending(path: "incident.json"))
            try Data(count: bytes).write(to: incident.appending(path: "frame-000001-000000000ms.png"))
        }
        for day in 1...7 {
            try make("2026-12-0\(day)T10-00-00", bytes: 1000)
        }
        // A folder without incident.json is not an incident and is left alone.
        try manager.createDirectory(at: folder.appending(path: "other"), withIntermediateDirectories: true)
        try IncidentRecorder.prune(folder)
        #expect(try manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
            == ["2026-12-03T10-00-00", "2026-12-04T10-00-00", "2026-12-05T10-00-00", "2026-12-06T10-00-00", "2026-12-07T10-00-00", "other"])
        // Two large incidents exceed 50 MB in all: the oldest go until the rest fit.
        try make("2026-12-08T10-00-00", bytes: 30_000_000)
        try make("2026-12-09T10-00-00", bytes: 30_000_000)
        try IncidentRecorder.prune(folder)
        #expect(try manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted() == ["2026-12-09T10-00-00", "other"])
    }
}
