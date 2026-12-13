#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Debug builds only (Release builds compile this out and never save frames).
///
/// Saves the board region of captured frames as PNG files for replay tests,
/// into `Fixtures/Recorded/<session>/` in this repository, which git ignores.
/// A frame identical to the previously saved one is skipped, so a still board
/// costs nothing. Frame file names carry the milliseconds since recording began.
final class FrameRecorder: @unchecked Sendable {
    // Unchecked: `previous` and `saved` are only touched on `queue`.
    let directory: URL
    private let queue = DispatchQueue(label: "io.github.yiming-m.nextply.recorder")
    private let started = ContinuousClock.now
    private var previous: Data?
    private var saved = 0

    struct Session: Encodable {
        let startedAt: Date
        let sourceWidth: Int
        let sourceHeight: Int
        /// The board region as fractions of the source frame, origin at the top left.
        let boardRegion: [Double]
        let maximumFramesPerSecond: Int
    }

    enum RecorderError: Error {
        case pngEncodingFailed
    }

    init(sourceWidth: Int, sourceHeight: Int, boardRegion: CGRect) throws {
        // This file is Nextply/Capture/FrameRecorder.swift, so the repository root is three levels up.
        let root = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let now = Date.now
        directory = root.appending(path: "Fixtures/Recorded/\(formatter.string(from: now))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let session = Session(
            startedAt: now,
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            boardRegion: [boardRegion.minX, boardRegion.minY, boardRegion.width, boardRegion.height].map(Double.init),
            maximumFramesPerSecond: 10
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: directory.appending(path: "session.json"))
    }

    /// Queues one board image; `completion` gets the number of frames saved so far.
    func record(_ board: CGImage, completion: @escaping @Sendable (Result<Int, any Error>) -> Void) {
        let elapsed = started.duration(to: .now)
        queue.async { [self] in
            do {
                let png = try Self.png(board)
                guard png != previous else { return }
                previous = png
                saved += 1
                let milliseconds = elapsed.components.seconds * 1000
                    + elapsed.components.attoseconds / 1_000_000_000_000_000
                let name = String(format: "frame-%06d-%09lldms.png", saved, milliseconds)
                try png.write(to: directory.appending(path: name))
                completion(.success(saved))
            } catch {
                completion(.failure(error))
            }
        }
    }

    private static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw RecorderError.pngEncodingFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RecorderError.pngEncodingFailed }
        return data as Data
    }
}
#endif
