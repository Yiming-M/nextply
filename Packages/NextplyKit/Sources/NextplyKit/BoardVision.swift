import Accelerate
import ChessCore
import CoreGraphics

/// Which side of the board is at the bottom of the screen.
public enum BoardOrientation: Sendable, Equatable {
    case whiteAtBottom
    case blackAtBottom

    public var flipped: BoardOrientation {
        self == .whiteAtBottom ? .blackAtBottom : .whiteAtBottom
    }

    /// The colour whose pieces start at the bottom of the screen.
    public var bottomColor: PieceColor {
        self == .whiteAtBottom ? .white : .black
    }

    /// The square shown in screen cell `row` (0 at the top) and `column` (0 at the left).
    public func square(row: Int, column: Int) -> Square {
        switch self {
        case .whiteAtBottom: Square(file: column, rank: 7 - row)
        case .blackAtBottom: Square(file: 7 - column, rank: row)
        }
    }
}

extension Square {
    /// ChessCore's square index (`Square(index:)`): file × 8 + rank.
    var boardIndex: Int { file * 8 + rank }
}

/// The 13 things a square can show, as indexes: 0 is empty, 1 to 6 are White's
/// king, queen, rook, bishop, knight and pawn, 7 to 12 are Black's.
public enum SquareLabel {
    public static let count = 13
    static let kinds: [PieceKind] = [.king, .queen, .rook, .bishop, .knight, .pawn]

    public static func index(of piece: Piece?) -> Int {
        guard let piece else { return 0 }
        let kind = kinds.firstIndex(of: piece.kind)!
        return 1 + kind + (piece.color == .white ? 0 : 6)
    }

    public static func piece(at index: Int) -> Piece? {
        guard index > 0 else { return nil }
        return Piece(kind: kinds[(index - 1) % 6], color: index <= 6 ? .white : .black)
    }

    /// A short name such as `empty`, `white knight` or `black pawn`.
    public static func name(_ index: Int) -> String {
        guard let piece = piece(at: index) else { return "empty" }
        let kind = switch piece.kind {
        case .king: "king"
        case .queen: "queen"
        case .rook: "rook"
        case .bishop: "bishop"
        case .knight: "knight"
        case .pawn: "pawn"
        }
        return "\(piece.color == .white ? "white" : "black") \(kind)"
    }
}

public enum BoardImageError: Error, Equatable, CustomStringConvertible {
    case imageTooSmall(width: Int, height: Int)
    case notSquare(width: Int, height: Int)
    case drawingFailed
    case squaresNotFound

    public var description: String {
        switch self {
        case .imageTooSmall(let width, let height):
            "The board region is \(width)×\(height) pixels; it needs at least 64×64."
        case .notSquare(let width, let height):
            "The board region is \(width)×\(height) pixels; a chessboard region must be about square."
        case .drawingFailed:
            "The board image could not be converted."
        case .squaresNotFound:
            "Cannot find the edges between the squares. Select the region again, tightly around the 8×8 squares."
        }
    }
}

/// Background-free features of the 64 cells of one board image.
///
/// The squares are scaled to 8×8 cells of 32 pixels. In each cell, the square's
/// own background colour is estimated from a ring inside the cell, and every
/// pixel is weighted by how far its colour is from that background. A cell's
/// feature is, on a 12×12 grid, the pixels' darkness (1 − luminance) times that
/// weight. Plain and highlighted squares therefore both give (close to) zero,
/// and a piece looks about the same on every square colour: its pixels that are
/// as light as a light square count as background on that square, but their
/// darkness is close to zero anyway. (Duolingo's white pieces have pure white
/// parts, which a feature based on the weight alone would see only on the grey
/// and the highlighted squares.)
struct BoardFeatures: Sendable {
    static let cellPixels = 32
    /// Pixels left out at each edge of a cell, which removes coordinate labels
    /// and highlight borders drawn along the square's edge.
    static let inset = 4
    /// Feature grid per cell; each feature covers 2×2 pixels.
    static let grid = 12
    static let cellLength = grid * grid
    /// Colour distance (0 to 255 scale) below which a pixel counts as background, and above which it is fully foreground.
    static let backgroundDistance: Float = 12
    static let foregroundDistance: Float = 40

    /// Per cell (index `row * 8 + column`, row 0 at the top): the feature grid.
    let cells: [[Float]]
    /// Per cell: the mean foreground weight, about 0 for an empty square.
    let coverage: [Float]
    /// Per cell: mean luminance (0 to 1) of the foreground, weighted by the foreground weight.
    let foregroundLuminance: [Float]

    /// - Parameter squares: where the 8×8 squares are, as fractions of the image (origin at the top left).
    init(image: CGImage, squares: CGRect) throws {
        let side = 8 * Self.cellPixels
        let pixels = try Self.render(image, squares: squares, width: side, height: side)
        var cells: [[Float]] = []
        var coverage: [Float] = []
        var luminance: [Float] = []
        cells.reserveCapacity(64)
        for row in 0..<8 {
            for column in 0..<8 {
                let cell = Self.cellFeatures(pixels, side: side, x0: column * Self.cellPixels, y0: row * Self.cellPixels)
                cells.append(cell.features)
                coverage.append(cell.coverage)
                luminance.append(cell.luminance)
            }
        }
        self.cells = cells
        self.coverage = coverage
        self.foregroundLuminance = luminance
    }

    /// The `squares` part of the image scaled to `width`×`height` RGBX pixels, row 0 at the top.
    static func render(_ image: CGImage, squares: CGRect, width: Int, height: Int) throws -> [UInt8] {
        guard image.width >= 64, image.height >= 64 else {
            throw BoardImageError.imageTooSmall(width: image.width, height: image.height)
        }
        // A loose region can be up to a fifth wider than tall (or the reverse); much more is not a board.
        let aspect = Double(image.width) / Double(image.height)
        guard (0.8...1.25).contains(aspect) else { throw BoardImageError.notSquare(width: image.width, height: image.height) }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            // Core Graphics puts the origin at the bottom left; `squares` has it at the top left.
            let drawnWidth = CGFloat(width) / squares.width, drawnHeight = CGFloat(height) / squares.height
            context.draw(image, in: CGRect(
                x: -squares.minX * drawnWidth,
                y: CGFloat(height) - (1 - squares.minY) * drawnHeight,
                width: drawnWidth,
                height: drawnHeight
            ))
            return true
        }
        guard drawn else { throw BoardImageError.drawingFailed }
        return pixels
    }

    /// Finds the 8×8 squares inside a board region that may be a little too large
    /// or too small: the board's border, the page around it (up to about a tenth
    /// of the board on any side) and things overlapping its edge are allowed.
    /// Needs the four middle rows empty, as in the starting position.
    ///
    /// The columns come from the edges between squares in a band across the
    /// middle of the region, which lies in the empty middle rows however the
    /// region is placed. That fixes the square size and the columns' phase but
    /// not which eight columns are the board. For each choice, the rows are found
    /// from the light–dark alternation along each row (identical pieces, such as
    /// a row of pawns, cancel out in it); the choice whose weakest row alternates
    /// most clearly wins, since a column or row off the board does not alternate.
    ///
    /// - Returns: the squares' rectangle as fractions of the image, origin at the top left.
    static func findSquares(in image: CGImage) throws -> CGRect {
        let scale = 512 / Double(max(image.width, image.height))
        let width = Int((Double(image.width) * scale).rounded()), height = Int((Double(image.height) * scale).rounded())
        let pixels = try render(image, squares: CGRect(x: 0, y: 0, width: 1, height: 1), width: width, height: height)
        var luminance = [Float](repeating: 0, count: width * height)
        for index in luminance.indices {
            let offset = index * 4
            luminance[index] = 0.299 * Float(pixels[offset]) + 0.587 * Float(pixels[offset + 1]) + 0.114 * Float(pixels[offset + 2])
        }
        let image = LuminanceImage(width: width, height: height, values: luminance)
        let shorter = Float(min(width, height))
        // From a tight region (squares an eighth of it) to one with a tenth of the board's size added on each side.
        let sizes = stride(from: shorter / 8 / 1.25, through: shorter / 8 * 1.04, by: 0.25)

        // Columns: square size and phase.
        let band = Int(0.4 * Float(height))..<Int(0.6 * Float(height))
        let columnEdges = blurred(image.horizontalEdges(rows: band))
        var bestColumns = (size: Float(0), phase: Float(0), score: -Float.infinity)
        for size in sizes {
            for phase in stride(from: Float(0), to: size, by: 0.25) {
                var score: Float = 0
                var line = phase
                while line < Float(width) {
                    score += sample(columnEdges, at: line - 1)
                    line += size
                }
                if score > bestColumns.score {
                    bestColumns = (size, phase, score)
                }
            }
        }
        let size = bestColumns.size
        let slack = 0.5 * size
        let sharpColumnEdges = image.horizontalEdges(rows: band)

        // Which eight columns, and then the rows.
        var best: (x: Float, y: Float, rowSize: Float, weakest: Float)?
        var origin = bestColumns.phase
        while origin - size >= -slack { origin -= size }
        while origin + 8 * size <= Float(width) + slack {
            if let rows = image.fitRows(columnsFrom: origin, size: size), rows.weakest > (best?.weakest ?? 0) {
                best = (origin, rows.origin, rows.size, rows.weakest)
            }
            origin += size
        }
        guard let best else { throw BoardImageError.squaresNotFound }
        // A real board's rows alternate clearly; light and dark squares on Duolingo differ by about 14 in luminance.
        guard best.weakest >= 2 else { throw BoardImageError.squaresNotFound }
        // All seven inner column edges cross the empty middle rows.
        let columns = refineLattice(sharpColumnEdges, origin: best.x, size: size, lines: 1...7)
        return CGRect(
            x: CGFloat(columns.origin / Float(width)), y: CGFloat(best.y / Float(height)),
            width: CGFloat(8 * columns.size / Float(width)), height: CGFloat(8 * best.rowSize / Float(height))
        )
    }

    /// Moves each line `origin + k × size` (k in `lines`) onto the centre of the
    /// strongest edge within a quarter of a square, and fits the lattice to those
    /// centres by least squares, for sub-pixel precision.
    ///
    /// - Parameter edges: an edge profile; index i is the edge at coordinate i + 1.
    static func refineLattice(_ edges: [Float], origin: Float, size: Float, lines: ClosedRange<Int>) -> (origin: Float, size: Float) {
        var points: [(k: Float, position: Float)] = []
        for line in lines {
            let predicted = origin + Float(line) * size - 1
            let lower = max(0, Int((predicted - 0.25 * size).rounded())), upper = min(edges.count - 1, Int((predicted + 0.25 * size).rounded()))
            guard upper > lower else { continue }
            let peak = (lower...upper).max { edges[$0] < edges[$1] }!
            var weight: Float = 0, sum: Float = 0
            for index in max(0, peak - 2)...min(edges.count - 1, peak + 2) {
                weight += edges[index]
                sum += edges[index] * Float(index)
            }
            guard weight > 0 else { continue }
            points.append((Float(line), sum / weight + 1))
        }
        guard points.count >= 3 else { return (origin, size) }
        let n = Float(points.count)
        let meanK = points.map(\.k).reduce(0, +) / n, meanP = points.map(\.position).reduce(0, +) / n
        var covariance: Float = 0, variance: Float = 0
        for point in points {
            covariance += (point.k - meanK) * (point.position - meanP)
            variance += (point.k - meanK) * (point.k - meanK)
        }
        let fitted = covariance / variance
        return (meanP - fitted * meanK, fitted)
    }

    /// A profile smoothed with a 1-2-1 kernel, so an edge spread over two pixels is still found.
    private static func blurred(_ values: [Float]) -> [Float] {
        values.indices.map { index in
            let left = index > 0 ? values[index - 1] : 0
            let right = index + 1 < values.count ? values[index + 1] : 0
            return (left + 2 * values[index] + right) / 4
        }
    }

    /// A profile's value at a fractional index, linearly interpolated; 0 outside.
    static func sample(_ values: [Float], at position: Float) -> Float {
        guard position >= 0, position <= Float(values.count - 1) else { return 0 }
        let lower = Int(position), fraction = position - Float(lower)
        let upper = min(lower + 1, values.count - 1)
        return values[lower] * (1 - fraction) + values[upper] * fraction
    }

    private static func cellFeatures(
        _ pixels: [UInt8], side: Int, x0: Int, y0: Int
    ) -> (features: [Float], coverage: Float, luminance: Float) {
        let lo = x0 + inset, hi = x0 + cellPixels - inset - 1
        let top = y0 + inset, bottom = y0 + cellPixels - inset - 1
        func pixel(_ x: Int, _ y: Int) -> (Float, Float, Float) {
            let offset = (y * side + x) * 4
            return (Float(pixels[offset]), Float(pixels[offset + 1]), Float(pixels[offset + 2]))
        }
        // Background: per-channel median of the ring along the window's border.
        var reds: [Float] = [], greens: [Float] = [], blues: [Float] = []
        for y in top...bottom {
            for x in lo...hi where y == top || y == bottom || x == lo || x == hi {
                let (r, g, b) = pixel(x, y)
                reds.append(r); greens.append(g); blues.append(b)
            }
        }
        func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
        let background = (median(reds), median(greens), median(blues))

        var features = [Float](repeating: 0, count: cellLength)
        var weightSum: Float = 0, luminanceSum: Float = 0
        let range = foregroundDistance - backgroundDistance
        for y in top...bottom {
            for x in lo...hi {
                let (r, g, b) = pixel(x, y)
                let dr = r - background.0, dg = g - background.1, db = b - background.2
                let distance = (dr * dr + dg * dg + db * db).squareRoot()
                let weight = min(max((distance - backgroundDistance) / range, 0), 1)
                guard weight > 0 else { continue }
                let luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255
                features[((y - top) / 2) * grid + (x - lo) / 2] += weight * (1 - luminance) / 4
                weightSum += weight
                luminanceSum += weight * luminance
            }
        }
        let windowPixels = Float((cellPixels - 2 * inset) * (cellPixels - 2 * inset))
        return (features, weightSum / windowPixels, weightSum > 0 ? luminanceSum / weightSum : 0)
    }
}

/// Per-square evidence from one board image: for every screen cell and each of
/// the 13 labels, a cost that is lower the better the cell matches that label.
///
/// Costs are distances to the calibrated templates divided by the calibration's
/// `separation` (the distance between the two most similar templates with
/// different labels), so a cost of 1 means "as different as two different
/// pieces can be". They are not probabilities.
public struct BoardObservation: Sendable, Equatable {
    /// `costs[cell * 13 + label]`, with cell `row * 8 + column` and row 0 at the top of the screen.
    public let costs: [Float]

    public init(costs: [Float]) {
        precondition(costs.count == 64 * SquareLabel.count, "an observation needs 64 × 13 costs")
        self.costs = costs
    }

    public func cost(cell: Int, label: Int) -> Float {
        costs[cell * SquareLabel.count + label]
    }

    /// The best label for a cell, its cost and the margin to the next-best label.
    public func best(cell: Int) -> (label: Int, cost: Float, margin: Float) {
        var best = 0, bestCost = Float.infinity, second = Float.infinity
        for label in 0..<SquareLabel.count {
            let cost = cost(cell: cell, label: label)
            if cost < bestCost {
                second = bestCost
                best = label
                bestCost = cost
            } else if cost < second {
                second = cost
            }
        }
        return (best, bestCost, second - bestCost)
    }

    /// The largest change of any cost between two observations.
    public func largestChange(from other: BoardObservation) -> Float {
        var largest: Float = 0
        for index in costs.indices {
            largest = max(largest, abs(costs[index] - other.costs[index]))
        }
        return largest
    }

    /// The piece placement of the best label in every cell, as the first field of a FEN.
    public func placementFEN(orientation: BoardOrientation) -> String {
        var labels = [Int](repeating: 0, count: 64)
        for cell in 0..<64 {
            labels[orientation.square(row: cell / 8, column: cell % 8).boardIndex] = best(cell: cell).label
        }
        var ranks: [String] = []
        for rank in (0..<8).reversed() {
            var text = "", empty = 0
            for file in 0..<8 {
                guard let piece = SquareLabel.piece(at: labels[Square(file: file, rank: rank).boardIndex]) else {
                    empty += 1
                    continue
                }
                if empty > 0 { text += "\(empty)" }
                empty = 0
                text += piece.color == .white ? piece.kind.rawValue.uppercased() : piece.kind.rawValue
            }
            if empty > 0 { text += "\(empty)" }
            ranks.append(text)
        }
        return ranks.joined(separator: "/")
    }
}

/// Templates for the 13 labels, learned from one image of the starting
/// position, and the board's orientation found at the same time.
public struct BoardCalibration: Sendable {
    /// Where the 8×8 squares are in the board image, as fractions of its size (origin at the top left).
    public let squares: CGRect
    public let orientation: BoardOrientation
    /// Distance between the two most similar templates with different labels; observation costs are in this unit.
    public let separation: Float
    /// The two labels whose templates are most similar.
    public let closestLabels: (Int, Int)
    let examples: [Example]

    struct Example: Sendable {
        let label: Int
        /// The template's 10×10 inner window at each of 9 shifts of up to one feature cell.
        let windows: [[Float]]
    }

    public enum CalibrationError: Error, Equatable, CustomStringConvertible {
        case noPieces
        case notStartingPosition(occupiedMiddleSquares: Int, emptyOuterSquares: Int)
        case colorsUnclear
        case templatesTooSimilar(String, String)

        public var description: String {
            switch self {
            case .noPieces:
                "No pieces found on the board's outer rows. Is the region on the board?"
            case .notStartingPosition(let occupied, let empty):
                "This does not look like the starting position (\(occupied) squares in the middle four rows look occupied, \(empty) squares in the outer rows look empty)."
            case .colorsUnclear:
                "Cannot tell White's pieces from Black's: the top and bottom pieces look equally bright."
            case .templatesTooSimilar(let first, let second):
                "The \(first) and the \(second) look the same. Check that the region covers exactly the 8×8 squares."
            }
        }
    }

    /// Learns the templates from an image of the starting position. One move by
    /// White may already have been played (when Oscar moves first): that
    /// move's empty origin and occupied destination are left out.
    ///
    /// - Parameter orientation: the orientation to use; nil to detect it from
    ///   which side's pieces are brighter.
    public init(startingPosition image: CGImage, orientation: BoardOrientation? = nil) throws {
        let squares = try BoardFeatures.findSquares(in: image)
        let features = try BoardFeatures(image: image, squares: squares)
        let outerRows = [0, 1, 6, 7]
        let outer = outerRows.flatMap { row in (0..<8).map { row * 8 + $0 } }
        let middle = (2...5).flatMap { row in (0..<8).map { row * 8 + $0 } }

        let emptyLevel = middle.map { features.coverage[$0] }.sorted()[middle.count / 2]
        // The lower quartile of the outer squares is a pawn, the smallest piece.
        let pawnLevel = outer.map { features.coverage[$0] }.sorted()[outer.count / 4]
        guard pawnLevel - emptyLevel >= 0.03 else { throw CalibrationError.noPieces }
        let threshold = (emptyLevel + pawnLevel) / 2
        let occupiedMiddle = middle.filter { features.coverage[$0] > threshold }
        let emptyOuter = outer.filter { features.coverage[$0] <= threshold }
        guard occupiedMiddle.count <= 1, emptyOuter.count <= 1 else {
            throw CalibrationError.notStartingPosition(
                occupiedMiddleSquares: occupiedMiddle.count, emptyOuterSquares: emptyOuter.count)
        }

        func brightness(_ rows: [Int]) -> Float {
            var sum: Float = 0, weight: Float = 0
            for row in rows {
                for column in 0..<8 {
                    let cell = row * 8 + column
                    sum += features.foregroundLuminance[cell] * features.coverage[cell]
                    weight += features.coverage[cell]
                }
            }
            return sum / weight
        }
        let top = brightness([0, 1]), bottom = brightness([6, 7])
        let resolved: BoardOrientation
        if let orientation {
            resolved = orientation
        } else {
            guard abs(top - bottom) >= 0.1 else { throw CalibrationError.colorsUnclear }
            resolved = bottom > top ? .whiteAtBottom : .blackAtBottom
        }

        // Group the cells by label (and, for empties and pawns, by square colour, averaged).
        var groups: [String: (label: Int, cells: [Int], average: Bool)] = [:]
        for cell in outer where !emptyOuter.contains(cell) {
            let (row, column) = (cell / 8, cell % 8)
            let label = SquareLabel.index(of: Position.standard.board[resolved.square(row: row, column: column)])
            let isPawn = SquareLabel.piece(at: label)?.kind == .pawn
            let key = isPawn ? "\(label)-\((row + column) % 2)" : "\(label)-\(cell)"
            groups[key, default: (label, [], isPawn)].cells.append(cell)
        }
        for cell in middle where !occupiedMiddle.contains(cell) {
            let (row, column) = (cell / 8, cell % 8)
            groups["0-\((row + column) % 2)", default: (0, [], true)].cells.append(cell)
        }
        var examples: [Example] = []
        for key in groups.keys.sorted() {
            let group = groups[key]!
            var grid = [Float](repeating: 0, count: BoardFeatures.cellLength)
            for cell in group.cells {
                vDSP.add(grid, features.cells[cell], result: &grid)
            }
            vDSP.multiply(1 / Float(group.cells.count), grid, result: &grid)
            examples.append(Example(label: group.label, windows: Self.shiftedWindows(grid)))
        }
        let labels = Set(examples.map(\.label))
        guard labels.count == SquareLabel.count else {
            // Every label appears at least twice in the starting position except the kings and queens,
            // which cannot have moved, so this only fails on a broken image.
            throw CalibrationError.notStartingPosition(
                occupiedMiddleSquares: occupiedMiddle.count, emptyOuterSquares: emptyOuter.count)
        }

        var separation = Float.infinity
        var closest = (0, 0)
        for first in examples {
            for second in examples where second.label != first.label {
                let distance = Self.distance(first.windows[Self.centre], second)
                if distance < separation {
                    separation = distance
                    closest = (min(first.label, second.label), max(first.label, second.label))
                }
            }
        }
        guard separation >= 0.002 else {
            throw CalibrationError.templatesTooSimilar(SquareLabel.name(closest.0), SquareLabel.name(closest.1))
        }
        self.squares = squares
        self.orientation = resolved
        self.separation = separation
        self.closestLabels = closest
        self.examples = examples
    }

    /// Costs for every cell and label of a board image.
    public func observe(_ image: CGImage) throws -> BoardObservation {
        let features = try BoardFeatures(image: image, squares: squares)
        var costs = [Float](repeating: .infinity, count: 64 * SquareLabel.count)
        for cell in 0..<64 {
            let window = Self.window(features.cells[cell], dx: 0, dy: 0)
            for example in examples {
                let index = cell * SquareLabel.count + example.label
                costs[index] = min(costs[index], Self.distance(window, example) / separation)
            }
        }
        return BoardObservation(costs: costs)
    }

    // MARK: Matching

    static let windowSide = BoardFeatures.grid - 2
    static let centre = 4

    /// Mean absolute difference between a window and the closest of an example's shifted windows.
    static func distance(_ window: [Float], _ example: Example) -> Float {
        var best = Float.infinity
        var difference = [Float](repeating: 0, count: window.count)
        for shifted in example.windows {
            vDSP.subtract(window, shifted, result: &difference)
            best = min(best, vDSP.sumOfMagnitudes(difference))
        }
        return best / Float(window.count)
    }

    /// The inner window of a feature grid at each shift, centre (no shift) at index 4.
    static func shiftedWindows(_ grid: [Float]) -> [[Float]] {
        (-1...1).flatMap { dy in (-1...1).map { dx in window(grid, dx: dx, dy: dy) } }
    }

    static func window(_ grid: [Float], dx: Int, dy: Int) -> [Float] {
        let side = BoardFeatures.grid
        var window: [Float] = []
        window.reserveCapacity(windowSide * windowSide)
        for y in 0..<windowSide {
            let start = (y + 1 + dy) * side + 1 + dx
            window.append(contentsOf: grid[start..<(start + windowSide)])
        }
        return window
    }
}

/// Luminance (0 to 255) of a rendered board region, for finding the squares.
struct LuminanceImage {
    let width: Int
    let height: Int
    /// Row-major, row 0 at the top.
    let values: [Float]

    /// `|L(x + 1) − L(x)|` summed over `rows`, at index x (the edge at coordinate x + 1).
    func horizontalEdges(rows: Range<Int>) -> [Float] {
        var edges = [Float](repeating: 0, count: width - 1)
        for y in rows {
            for x in 0..<(width - 1) {
                edges[x] += abs(values[y * width + x + 1] - values[y * width + x])
            }
        }
        return edges
    }

    /// Fits the rows, given eight columns starting at `columnsFrom`, `size` wide.
    ///
    /// Along each pixel row the columns' centres (the middle 60 %) alternate
    /// light and dark on the board, so their alternating sum `alternation(y)` is
    /// large with a sign that flips from one row of squares to the next, and
    /// about 0 off the board. The rows are placed where the weakest of the eight
    /// rows of squares has the largest consistent alternation, then moved onto
    /// the sign changes of `alternation`, the edges between rows.
    ///
    /// - Returns: nil when a column lies outside the image.
    func fitRows(columnsFrom left: Float, size: Float) -> (origin: Float, size: Float, weakest: Float)? {
        var ranges: [Range<Int>] = []
        for column in 0..<8 {
            let centre = left + (Float(column) + 0.5) * size
            let lower = max(0, Int((centre - 0.3 * size).rounded())), upper = min(width, Int((centre + 0.3 * size).rounded()))
            guard upper - lower >= 2 else { return nil }
            ranges.append(lower..<upper)
        }
        var alternation = [Float](repeating: 0, count: height)
        for y in 0..<height {
            var sum: Float = 0
            for (column, range) in ranges.enumerated() {
                var mean: Float = 0
                for x in range { mean += values[y * width + x] }
                mean /= Float(range.count)
                sum += column % 2 == 0 ? mean : -mean
            }
            alternation[y] = sum
        }
        var prefix = [Float](repeating: 0, count: height + 1)
        for y in 0..<height { prefix[y + 1] = prefix[y] + alternation[y] }
        func mean(_ from: Float, _ to: Float) -> Float? {
            let lower = Int(from.rounded()), upper = Int(to.rounded())
            guard lower >= 0, upper <= height, upper > lower else { return nil }
            return (prefix[upper] - prefix[lower]) / Float(upper - lower)
        }

        // Which eight rows: the weakest row's alternation, with one sign for the whole board.
        var coarse = (origin: Float(0), size: size, weakest: -Float.infinity)
        for rowSize in stride(from: size * 0.97, through: size * 1.03, by: 0.25) {
            let slack = 0.5 * rowSize
            for origin in stride(from: -slack, through: Float(height) - 8 * rowSize + slack, by: 1) {
                var low = Float.infinity, high = -Float.infinity
                var complete = true
                for row in 0..<8 {
                    let top = origin + Float(row) * rowSize
                    guard let value = mean(top + 0.2 * rowSize, top + 0.8 * rowSize) else {
                        complete = false
                        break
                    }
                    let signed = row % 2 == 0 ? value : -value
                    low = min(low, signed)
                    high = max(high, signed)
                }
                guard complete else { continue }
                let weakest = max(low, -high)
                if weakest > coarse.weakest {
                    coarse = (origin, rowSize, weakest)
                }
            }
        }
        guard coarse.weakest > -Float.infinity else { return nil }

        // Then onto the edges between the rows next to the empty middle rows (the back ranks' pieces do
        // not cancel out in `alternation`, so the first and last inner edges are left out).
        var edges = [Float](repeating: 0, count: height - 1)
        for y in 0..<(height - 1) { edges[y] = abs(alternation[y + 1] - alternation[y]) }
        let fine = BoardFeatures.refineLattice(edges, origin: coarse.origin, size: coarse.size, lines: 2...6)
        return (fine.origin, fine.size, coarse.weakest)
    }
}
