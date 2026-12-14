import ChessCore
import CoreGraphics
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

/// Keeps the board images of the last few seconds, as the tracker saw them, and
/// saves them when tracking goes wrong: when the tracker is lost, or continues
/// from the board after missing moves. Each incident is a folder on this Mac
/// (nothing leaves it) with the image the pieces were learned from
/// (`calibration.png`), the frames (`frame-<number>-<milliseconds>ms.png`) and
/// `incident.json` with the tracker's state; `ReplayTests` replays a copy in
/// `Fixtures/Recorded/`. Only the last `keptIncidents` incidents are kept, within
/// `maximumBytes` in all.
@MainActor
public final class IncidentRecorder {
    /// How far back the kept frames reach.
    public nonisolated static let window: Duration = .seconds(10)
    /// Images are scaled down to at most this many pixels on their longer side: still
    /// more than recognition uses (8 × 32 pixels across the squares).
    public nonisolated static let maximumSide = 512
    public nonisolated static let keptIncidents = 5
    public nonisolated static let maximumBytes = 50_000_000
    /// After an incident is saved, others are not saved for this long (a lost board that is then continued from is one incident).
    public nonisolated static let quietTime: Duration = .seconds(15)

    public let directory: URL
    private var frames: [(png: Data, at: Duration)] = []
    private var calibration: Data?
    private var lastSaved: Duration?
    private let log = Logger(subsystem: "io.github.yiming-m.nextply", category: "incidents")

    public init(directory: URL) {
        self.directory = directory
    }

    /// A board image scaled down and encoded for keeping; nil if it cannot be encoded.
    public nonisolated static func encode(_ image: CGImage) -> Data? {
        let scale = min(1, Double(maximumSide) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, scaled, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// The image the pieces were learned from, encoded (nil when they are to be learned again); the frames start again.
    func calibrated(_ png: Data?) {
        calibration = png
        frames = []
    }

    /// Keeps a frame interpreted at `time`, unless it is the same image as the previous one.
    func add(_ png: Data, at time: Duration) {
        if frames.last?.png != png {
            frames.append((png, time))
        }
        frames.removeAll { $0.at < time - Self.window }
    }

    /// Forgets the frames (the capture stopped).
    func clearFrames() {
        frames = []
    }

    struct Incident: Codable {
        struct Segment: Codable {
            /// FEN of where the segment starts.
            let start: String
            /// The moves from there, in UCI notation (`e2e4`, `e7e8q`).
            let moves: [String]
        }

        /// `lost`, or `continuedFromBoard` when the tracker continued from the board after missing moves.
        let event: String
        let savedAt: Date
        let app: String
        /// `whiteAtBottom` or `blackAtBottom`.
        let orientation: String
        /// The user's colour set in Settings (`white` or `black`), or nil for the colour at the bottom.
        let userColor: String?
        /// The game as tracked just before the incident: its segments, and the confirmed position (FEN).
        let segments: [Segment]
        let position: String
        /// After `continuedFromBoard`, the position continued from (FEN).
        let continuedFrom: String?
    }

    /// Saves the kept frames and the tracker's state before the incident (`before`) and after it (`after`),
    /// unless the last incident was saved less than `quietTime` ago. Files are written off the main actor.
    func save(event: String, before: MoveTracker, after: MoveTracker, at time: Duration) {
        if let lastSaved, time - lastSaved < Self.quietTime { return }
        guard let calibration, !frames.isEmpty else { return }
        lastSaved = time
        let fen = FENSerializer()
        let incident = Incident(
            event: event,
            savedAt: .now,
            app: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))",
            orientation: before.orientation == .whiteAtBottom ? "whiteAtBottom" : "blackAtBottom",
            userColor: before.userColor.map { $0 == .white ? "white" : "black" },
            segments: before.segments.map { Incident.Segment(start: fen.fen(from: $0.start), moves: $0.moves.map(\.description)) },
            position: fen.fen(from: before.position),
            continuedFrom: event == "continuedFromBoard" ? fen.fen(from: after.start) : nil
        )
        let frames = self.frames
        let directory = self.directory
        let log = self.log
        Task.detached(priority: .utility) {
            do {
                let folder = try Self.write(incident, calibration: calibration, frames: frames, into: directory)
                log.notice("Saved \(incident.event, privacy: .public) with \(frames.count) frames in \(folder.path(percentEncoded: false), privacy: .public)")
            } catch {
                log.error("Could not save an incident: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Writes one incident folder, then removes the oldest folders beyond `keptIncidents` or `maximumBytes`.
    nonisolated static func write(_ incident: Incident, calibration: Data, frames: [(png: Data, at: Duration)], into directory: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        var folder = directory.appending(path: formatter.string(from: incident.savedAt), directoryHint: .isDirectory)
        var suffix = 1
        while FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            suffix += 1
            folder = directory.appending(path: "\(formatter.string(from: incident.savedAt))-\(suffix)", directoryHint: .isDirectory)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try calibration.write(to: folder.appending(path: "calibration.png"))
        let first = frames[0].at
        for (index, frame) in frames.enumerated() {
            let elapsed = frame.at - first
            let milliseconds = elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000
            try frame.png.write(to: folder.appending(path: String(format: "frame-%06d-%09lldms.png", index + 1, milliseconds)))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(incident).write(to: folder.appending(path: "incident.json"))
        try prune(directory)
        return folder
    }

    /// Removes the oldest incident folders until at most `keptIncidents` remain, within `maximumBytes`.
    nonisolated static func prune(_ directory: URL) throws {
        let manager = FileManager.default
        var folders = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { manager.fileExists(atPath: $0.appending(path: "incident.json").path(percentEncoded: false)) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        func size(_ folder: URL) throws -> Int {
            try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
                .reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        }
        var sizes = try folders.map(size)
        while folders.count > keptIncidents || (folders.count > 1 && sizes.reduce(0, +) > maximumBytes) {
            try manager.removeItem(at: folders.removeFirst())
            sizes.removeFirst()
        }
    }
}
