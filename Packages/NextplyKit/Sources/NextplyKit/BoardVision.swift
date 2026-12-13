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
        let pixels = try Self.render(image, squares: squares, side: side)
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

    /// The `squares` part of the image scaled to `side`×`side` RGBX pixels, row 0 at the top.
    static func render(_ image: CGImage, squares: CGRect, side: Int) throws -> [UInt8] {
        let width = image.width, height = image.height
        guard width >= 64, height >= 64 else { throw BoardImageError.imageTooSmall(width: width, height: height) }
        let aspect = Double(width) / Double(height)
        guard (0.9...1.1).contains(aspect) else { throw BoardImageError.notSquare(width: width, height: height) }

        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            // Core Graphics puts the origin at the bottom left; `squares` has it at the top left.
            let drawnWidth = CGFloat(side) / squares.width, drawnHeight = CGFloat(side) / squares.height
            context.draw(image, in: CGRect(
                x: -squares.minX * drawnWidth,
                y: CGFloat(side) - (1 - squares.minY) * drawnHeight,
                width: drawnWidth,
                height: drawnHeight
            ))
            return true
        }
        guard drawn else { throw BoardImageError.drawingFailed }
        return pixels
    }

    /// Finds where the 8×8 squares are inside a board image whose edges may be a
    /// few pixels off, from the edges between the alternating squares of the four
    /// middle rows, which are empty in the starting position.
    ///
    /// - Returns: the squares' rectangle as fractions of the image, origin at the top left.
    static func findSquares(in image: CGImage) throws -> CGRect {
        let side = 512
        let pixels = try render(image, squares: CGRect(x: 0, y: 0, width: 1, height: 1), side: side)
        var luminance = [Float](repeating: 0, count: side * side)
        for index in luminance.indices {
            let offset = index * 4
            luminance[index] = 0.299 * Float(pixels[offset]) + 0.587 * Float(pixels[offset + 1]) + 0.114 * Float(pixels[offset + 2])
        }
        let cell = Float(side) / 8
        // Edge strength between pixel i and i + 1 (at coordinate i + 1), across the middle rows for the
        // columns' edges, and across the whole width for the rows' edges.
        var columnEdges = [Float](repeating: 0, count: side - 1)
        for y in Int(2.2 * cell)..<Int(5.8 * cell) {
            for x in 0..<(side - 1) {
                columnEdges[x] += abs(luminance[y * side + x + 1] - luminance[y * side + x])
            }
        }
        var rowEdges = [Float](repeating: 0, count: side - 1)
        for y in 0..<(side - 1) {
            for x in 0..<side {
                rowEdges[y] += abs(luminance[(y + 1) * side + x] - luminance[y * side + x])
            }
        }
        // All seven inner column edges; the row edges between the empty middle rows and next to them.
        let columns = fitLattice(columnEdges, lines: 1...7, cell: cell)
        let rows = fitLattice(rowEdges, lines: 2...6, cell: cell)
        guard columns.strength >= 4, rows.strength >= 4 else { throw BoardImageError.squaresNotFound }
        let size = Float(side)
        return CGRect(
            x: CGFloat(columns.origin / size), y: CGFloat(rows.origin / size),
            width: CGFloat(8 * columns.size / size), height: CGFloat(8 * rows.size / size)
        )
    }

    /// The lattice `origin + k × size` whose lines `lines` fall on the strongest edges, and how much
    /// stronger those edges are than the average.
    private static func fitLattice(_ edges: [Float], lines: ClosedRange<Int>, cell: Float) -> (origin: Float, size: Float, strength: Float) {
        func edge(at coordinate: Float) -> Float {
            let position = coordinate - 1
            guard position >= 0, position <= Float(edges.count - 1) else { return 0 }
            let lower = Int(position), fraction = position - Float(lower)
            return edges[lower] * (1 - fraction) + (lower + 1 < edges.count ? edges[lower + 1] * fraction : 0)
        }
        var best = (origin: Float(0), size: cell, score: -Float.infinity)
        for size in stride(from: cell * 0.92, through: cell * 1.08, by: 0.25) {
            for origin in stride(from: -cell * 0.15, through: cell * 0.15, by: 0.25) {
                var score: Float = 0
                for line in lines {
                    score += edge(at: origin + Float(line) * size)
                }
                if score > best.score {
                    best = (origin, size, score)
                }
            }
        }
        let average = edges.reduce(0, +) / Float(edges.count)
        return (best.origin, best.size, best.score / Float(lines.count) / max(average, 1e-6))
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
