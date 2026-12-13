import CoreGraphics
import Foundation
import NextplyKit
import Testing

/// Calibration with a board region that is not exact: page and board border
/// around the squares (up to a tenth of the board on any side), a region that
/// cuts a little into the board, and an avatar overlapping the top edge.
@MainActor
struct LooseRegionTests {
    /// Margins as fractions of the board's size: left, top, right, bottom. Negative cuts into the board.
    static let margins: [(Double, Double, Double, Double)] = [
        (0, 0, 0, 0),
        (0.1, 0.1, 0.1, 0.1),
        (0.1, 0, 0, 0),
        (0, 0.1, 0, 0.1),
        (0.05, 0.08, 0.1, 0.02),
        (0.02, 0.1, 0.06, 0.1),
        (-0.01, 0.03, -0.01, 0.06),
    ]

    /// The first frame of each recorded Duolingo game, padded with a white page, the board's grey
    /// rounded border and a pink disc overlapping its top edge.
    @Test(.enabled(if: ReplayTests.sessions.contains { $0.lastPathComponent == "2026-12-13T13-06-07" }, "needs the recording 2026-12-13T13-06-07"))
    func recordedFrameWithPageAround() throws {
        let session = ReplayTests.sessions.first { $0.lastPathComponent == "2026-12-13T13-06-07" }!
        let frame = try Replay.image(Replay.frames(in: session)[0].url)
        // Where the squares are in that frame (1014 × 1032 pixels), measured by hand from the
        // colour changes between squares: 127-pixel squares from x = −4 and y = 6.
        let board = CGRect(x: -4, y: 6, width: 1016, height: 1016)
        for margin in Self.margins {
            let (image, expected) = Self.pad(frame, board: board, margin: margin, page: (1, 1, 1), border: (0.91, 0.91, 0.91))
            let calibration = try BoardCalibration(startingPosition: image)
            try Self.expect(calibration.squares, matches: expected, in: image, margin: margin)
            #expect(calibration.orientation == .blackAtBottom)
        }
    }

    /// Yiming's own loose selection in the second recorded game: the board's grey border on three
    /// sides and Oscar's avatar over the top edge.
    @Test(.enabled(if: ReplayTests.sessions.contains { $0.lastPathComponent == "2026-12-13T15-44-22" }, "needs the recording 2026-12-13T15-44-22"))
    func yimingsLooseSelection() throws {
        let session = ReplayTests.sessions.first { $0.lastPathComponent == "2026-12-13T15-44-22" }!
        let frame = try Replay.image(Replay.frames(in: session)[0].url)
        // Measured by hand in that frame (1026 × 1043 pixels): 127-pixel squares from x = 5 and y = 10.
        let expected = CGRect(x: 5.0 / 1026, y: 10.0 / 1043, width: 1016.0 / 1026, height: 1016.0 / 1043)
        let calibration = try BoardCalibration(startingPosition: frame)
        try Self.expect(calibration.squares, matches: expected, in: frame, margin: (0, 0, 0, 0))
        #expect(calibration.orientation == .whiteAtBottom)
    }

    /// The test page, rendered by WebKit, cut with margins of its own beige page and brown border.
    @Test func testPageWithPageAround() async throws {
        let page = try await TestBoardPage(flipped: false)
        let tight = try await page.image(at: 0)
        // TestBoardPage cuts 3 points left, 2 above, 1 right and 1 below the squares, at 2 pixels per point.
        let scale = CGFloat(tight.width) / (page.squaresInPoints.width + 4)
        let board = CGRect(x: 3 * scale, y: 2 * scale, width: page.squaresInPoints.width * scale, height: page.squaresInPoints.height * scale)
        for margin in Self.margins {
            let (image, expected) = Self.pad(tight, board: board, margin: margin, page: (0.949, 0.937, 0.910), border: (0.357, 0.275, 0.212))
            let calibration = try BoardCalibration(startingPosition: image)
            try Self.expect(calibration.squares, matches: expected, in: image, margin: margin)
            #expect(calibration.orientation == .whiteAtBottom)
        }
    }

    /// Fails unless every edge of the found squares is within 1.5 % of a square of the true one.
    static func expect(_ found: CGRect, matches expected: CGRect, in image: CGImage, margin: (Double, Double, Double, Double)) throws {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let square = expected.width * width / 8
        let errors = [
            (found.minX - expected.minX) * width, (found.minY - expected.minY) * height,
            (found.maxX - expected.maxX) * width, (found.maxY - expected.maxY) * height,
        ].map { abs($0) / square }
        print("Loose region \(margin): edges off by \(errors.map { String(format: "%.3f", $0) }) of a square")
        #expect(errors.allSatisfy { $0 <= 0.015 }, "margins \(margin): edges off by \(errors.map { String(format: "%.3f", $0) }) of a square")
    }

    /// The part of `source` given by `board` (the squares) widened by `margin`, drawn on a page
    /// colour, with a border line around the board and a disc over its top edge, like Oscar's avatar.
    ///
    /// - Returns: the new image and where the squares are in it, as fractions.
    static func pad(
        _ source: CGImage, board: CGRect, margin: (Double, Double, Double, Double),
        page: (CGFloat, CGFloat, CGFloat), border: (CGFloat, CGFloat, CGFloat)
    ) -> (CGImage, CGRect) {
        let size = board.width
        let left = CGFloat(margin.0) * size, top = CGFloat(margin.1) * size
        let right = CGFloat(margin.2) * size, bottom = CGFloat(margin.3) * size
        let width = Int((board.width + left + right).rounded()), height = Int((board.height + top + bottom).rounded())
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        // Work in top-left coordinates.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(red: page.0, green: page.1, blue: page.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let squares = CGRect(x: left, y: top, width: board.width, height: board.height)
        context.setStrokeColor(red: border.0, green: border.1, blue: border.2, alpha: 1)
        context.setLineWidth(0.012 * size)
        context.addPath(CGPath(roundedRect: squares.insetBy(dx: -0.008 * size, dy: -0.008 * size), cornerWidth: 0.02 * size, cornerHeight: 0.02 * size, transform: nil))
        context.strokePath()
        // The source, placed so its squares land on `squares` (drawn upright in the flipped context).
        context.saveGState()
        context.clip(to: squares)
        let origin = CGPoint(x: left - board.minX, y: top - board.minY)
        context.translateBy(x: origin.x, y: origin.y + CGFloat(source.height))
        context.scaleBy(x: 1, y: -1)
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        context.restoreGState()
        // The avatar: a pink disc over the top edge, a third of the way across.
        context.setFillColor(red: 1, green: 0.6, blue: 0.85, alpha: 1)
        context.fillEllipse(in: CGRect(x: left + 0.1 * size, y: top - 0.05 * size, width: 0.12 * size, height: 0.08 * size))
        let image = context.makeImage()!
        let expected = CGRect(
            x: squares.minX / CGFloat(width), y: squares.minY / CGFloat(height),
            width: squares.width / CGFloat(width), height: squares.height / CGFloat(height)
        )
        return (image, expected)
    }
}
