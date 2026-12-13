import ChessCore
import SwiftUI

/// The chessboard as Nextply draws it: muted squares that follow the light or
/// dark appearance, small coordinates inside the edge squares, a soft tint on the
/// last move and on a king in check, and the suggested move as an arrow.
///
/// With `onMove`, the side to move can play by clicking or dragging; only legal
/// moves are reported, and a promotion asks for the piece first.
struct BoardView: View {
    let position: Position
    var lastMove: Move?
    /// The move to show as an arrow.
    var arrow: Move?
    /// The colour at the bottom of the board.
    var bottom: PieceColor = .white
    /// Called with a legal move the user played on the board; nil makes the board read-only.
    var onMove: ((Move) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var selected: Square?
    @State private var dragged: (from: Square, location: CGPoint)?
    @State private var promotion: (from: Square, to: Square)?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let size = side / 8
            let palette = BoardPalette(colorScheme)
            let targets = selected.map { from in legalMoves.filter { $0.from == from }.map(\.to) } ?? []
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    drawSquares(in: &context, size: size, palette: palette, targets: targets)
                }
                ForEach(pieces) { placed in
                    PieceImage(piece: placed.piece)
                        .frame(width: size * 1.08, height: size * 1.08)
                        .position(center(of: placed.id, size: size))
                        .opacity(dragged?.from == placed.id ? 0 : 1)
                }
                Canvas { context, _ in
                    drawCoordinates(in: &context, size: size, palette: palette)
                }
                .allowsHitTesting(false)
                if let arrow {
                    MoveArrow(points: arrowPoints(arrow, size: size), width: size * 0.17)
                        .fill(palette.arrow.opacity(0.8))
                        .allowsHitTesting(false)
                }
                if let dragged, let piece = position.board[dragged.from] {
                    PieceImage(piece: piece)
                        .frame(width: size * 1.2, height: size * 1.2)
                        .position(dragged.location)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(moveGesture(size: size), including: onMove == nil || promotion != nil ? .none : .all)
            .overlay {
                if let promotion {
                    PromotionPicker(color: position.state.turn, size: size) { kind in
                        self.promotion = nil
                        selected = nil
                        if let kind { onMove?(Move(from: promotion.from, to: promotion.to, promotion: kind)) }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: side * 0.016, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: side * 0.016, style: .continuous)
                    .strokeBorder(palette.edge, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .onChange(of: position) {
            selected = nil
            dragged = nil
            promotion = nil
        }
    }

    // MARK: Drawing

    private struct Placed: Identifiable {
        let id: Square
        let piece: Piece
    }

    private var pieces: [Placed] {
        position.board.enumeratedPieces().map { Placed(id: $0.0, piece: $0.1) }
    }

    private var legalMoves: [Move] {
        Game(position: position).legalMoves
    }

    /// The king of the side to move, when it is in check.
    private var checkedKing: Square? {
        guard Game(position: position).isCheck else { return nil }
        let king = Piece(kind: .king, color: position.state.turn)
        return pieces.first { $0.piece == king }?.id
    }

    private func drawSquares(in context: inout GraphicsContext, size: CGFloat, palette: BoardPalette, targets: [Square]) {
        for row in 0..<8 {
            for column in 0..<8 {
                let isLight = (row + column).isMultiple(of: 2)
                context.fill(Path(squareRect(row: row, column: column, size: size)), with: .color(isLight ? palette.light : palette.dark))
            }
        }
        if let lastMove {
            for square in [lastMove.from, lastMove.to] {
                context.fill(Path(rect(of: square, size: size)), with: .color(palette.lastMove))
            }
        }
        if let selected {
            context.fill(Path(rect(of: selected, size: size)), with: .color(palette.arrow.opacity(0.32)))
        }
        if let king = checkedKing {
            let center = center(of: king, size: size)
            context.fill(Path(rect(of: king, size: size)), with: .radialGradient(
                Gradient(colors: [palette.check, palette.check.opacity(0.55), palette.check.opacity(0)]),
                center: center, startRadius: 0, endRadius: size * 0.72
            ))
        }
        for square in targets {
            let center = center(of: square, size: size)
            if position.board[square] == nil {
                let radius = size * 0.15
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)), with: .color(palette.target))
            } else {
                let inset = size * 0.06
                context.stroke(Path(ellipseIn: rect(of: square, size: size).insetBy(dx: inset, dy: inset)), with: .color(palette.target), lineWidth: size * 0.08)
            }
        }
    }

    /// Ranks in the top-left corner of the left-hand squares, files in the bottom-right corner of the bottom ones.
    private func drawCoordinates(in context: inout GraphicsContext, size: CGFloat, palette: BoardPalette) {
        let font = Font.system(size: max(8, size * 0.15), weight: .semibold, design: .rounded)
        let inset = size * 0.07
        for row in 0..<8 {
            let rank = bottom == .white ? 8 - row : row + 1
            let color = (row % 2 == 0) ? palette.labelOnLight : palette.labelOnDark
            context.draw(Text(verbatim: "\(rank)").font(font).foregroundStyle(color),
                         at: CGPoint(x: inset, y: CGFloat(row) * size + inset * 0.6), anchor: .topLeading)
        }
        for column in 0..<8 {
            let file = bottom == .white ? column : 7 - column
            let color = (column % 2 == 1) ? palette.labelOnLight : palette.labelOnDark
            context.draw(Text(verbatim: String(Array("abcdefgh")[file])).font(font).foregroundStyle(color),
                         at: CGPoint(x: CGFloat(column + 1) * size - inset, y: 8 * size - inset * 0.5), anchor: .bottomTrailing)
        }
    }

    /// The arrow's path: straight, or an L for a knight's move (the longer leg first).
    /// It starts at the middle of the source square and ends a little past the middle of the target.
    private func arrowPoints(_ move: Move, size: CGFloat) -> [CGPoint] {
        let start = center(of: move.from, size: size), end = center(of: move.to, size: size)
        let dx = end.x - start.x, dy = end.y - start.y
        let isKnight = position.board[move.from]?.kind == .knight && Set([abs(move.to.file - move.from.file), abs(move.to.rank - move.from.rank)]) == [1, 2]
        let corner: CGPoint? = isKnight ? (abs(dx) > abs(dy) ? CGPoint(x: end.x, y: start.y) : CGPoint(x: start.x, y: end.y)) : nil
        let from = corner ?? start
        let length = hypot(end.x - from.x, end.y - from.y)
        let tip = CGPoint(x: end.x + (end.x - from.x) / length * size * 0.18, y: end.y + (end.y - from.y) / length * size * 0.18)
        return [start] + (corner.map { [$0] } ?? []) + [tip]
    }

    // MARK: Geometry

    private func display(_ square: Square) -> (row: Int, column: Int) {
        bottom == .white ? (7 - square.rank, square.file) : (square.rank, 7 - square.file)
    }

    private func square(at point: CGPoint, size: CGFloat) -> Square? {
        let row = Int((point.y / size).rounded(.down)), column = Int((point.x / size).rounded(.down))
        guard (0..<8).contains(row), (0..<8).contains(column) else { return nil }
        return bottom == .white ? Square(file: column, rank: 7 - row) : Square(file: 7 - column, rank: row)
    }

    private func squareRect(row: Int, column: Int, size: CGFloat) -> CGRect {
        CGRect(x: CGFloat(column) * size, y: CGFloat(row) * size, width: size, height: size)
    }

    private func rect(of square: Square, size: CGFloat) -> CGRect {
        let (row, column) = display(square)
        return squareRect(row: row, column: column, size: size)
    }

    private func center(of square: Square, size: CGFloat) -> CGPoint {
        let rect = rect(of: square, size: size)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    // MARK: Moving

    /// Click a piece and then its target, or drag the piece there.
    private func moveGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragged != nil {
                    dragged?.location = value.location
                    return
                }
                guard hypot(value.translation.width, value.translation.height) > 3,
                      let from = square(at: value.startLocation, size: size),
                      position.board[from]?.color == position.state.turn
                else { return }
                selected = from
                dragged = (from, value.location)
            }
            .onEnded { value in
                let target = square(at: value.location, size: size)
                if let from = dragged?.from {
                    dragged = nil
                    if let target, target != from { play(from: from, to: target) }
                    return
                }
                guard let target else {
                    selected = nil
                    return
                }
                if let from = selected, from != target, legalMoves.contains(where: { $0.from == from && $0.to == target }) {
                    play(from: from, to: target)
                } else if position.board[target]?.color == position.state.turn, target != selected {
                    selected = target
                } else {
                    selected = nil
                }
            }
    }

    private func play(from: Square, to: Square) {
        let moves = legalMoves.filter { $0.from == from && $0.to == to }
        if moves.count > 1 {
            promotion = (from, to)
        } else if let move = moves.first {
            selected = nil
            onMove?(move)
        }
    }
}

/// One piece from the asset catalogue (vector artwork).
private struct PieceImage: View {
    let piece: Piece

    var body: some View {
        let color = piece.color == .white ? "w" : "b"
        let kind = switch piece.kind {
        case .king: "K"
        case .queen: "Q"
        case .rook: "R"
        case .bishop: "B"
        case .knight: "N"
        case .pawn: "P"
        }
        Image("Pieces/\(color)\(kind)")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// The four pieces a pawn can promote to, over the dimmed board; clicking elsewhere cancels.
private struct PromotionPicker: View {
    let color: PieceColor
    let size: CGFloat
    let choose: (PieceKind?) -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .contentShape(Rectangle())
                .onTapGesture { choose(nil) }
            HStack(spacing: size * 0.1) {
                ForEach([PieceKind.queen, .rook, .bishop, .knight], id: \.self) { kind in
                    Button {
                        choose(kind)
                    } label: {
                        PieceImage(piece: Piece(kind: kind, color: color))
                            .frame(width: size, height: size)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(ChessWords.piece(kind))
                }
            }
            .padding(size * 0.12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
        }
    }
}

/// A rounded arrow along `points`: a shaft with round ends and joins, and a head
/// with softened corners at the last point, as one outline so a translucent fill is even.
private struct MoveArrow: Shape {
    let points: [CGPoint]
    /// The shaft's width.
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        let tip = points[points.count - 1], before = points[points.count - 2]
        let length = hypot(tip.x - before.x, tip.y - before.y)
        let direction = CGPoint(x: (tip.x - before.x) / length, y: (tip.y - before.y) / length)
        let normal = CGPoint(x: -direction.y, y: direction.x)
        let rounding = width * 0.4
        // The head, before its corners are rounded by a stroke of `rounding`.
        let headLength = width * 2.3, halfWidth = width * 1.35
        let point = CGPoint(x: tip.x - direction.x * rounding / 2, y: tip.y - direction.y * rounding / 2)
        let base = CGPoint(x: point.x - direction.x * headLength, y: point.y - direction.y * headLength)
        var head = Path()
        head.move(to: point)
        head.addLine(to: CGPoint(x: base.x + normal.x * halfWidth, y: base.y + normal.y * halfWidth))
        head.addLine(to: CGPoint(x: base.x - normal.x * halfWidth, y: base.y - normal.y * halfWidth))
        head.closeSubpath()
        var shaft = Path()
        shaft.move(to: points[0])
        for corner in points.dropFirst().dropLast() {
            shaft.addLine(to: corner)
        }
        shaft.addLine(to: CGPoint(x: base.x + direction.x * width * 0.5, y: base.y + direction.y * width * 0.5))
        return shaft.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            .union(head.strokedPath(StrokeStyle(lineWidth: rounding, lineJoin: .round)))
            .union(head)
    }
}

/// The board's colours: cool, muted greys that follow the system appearance.
private struct BoardPalette {
    let light: Color
    let dark: Color
    let labelOnLight: Color
    let labelOnDark: Color
    let lastMove: Color
    let check: Color
    /// The suggestion arrow, and the selected square.
    let arrow: Color
    /// Legal targets of the selected piece.
    let target: Color
    let edge: Color

    init(_ colorScheme: ColorScheme) {
        if colorScheme == .dark {
            light = Color(red: 0.604, green: 0.643, blue: 0.694)
            dark = Color(red: 0.424, green: 0.471, blue: 0.537)
            labelOnLight = Color(red: 0.333, green: 0.373, blue: 0.431)
            labelOnDark = Color(red: 0.776, green: 0.804, blue: 0.839)
            lastMove = Color(red: 0.55, green: 0.74, blue: 1.0).opacity(0.42)
            check = Color(red: 0.95, green: 0.33, blue: 0.29).opacity(0.85)
            arrow = Color(red: 0.24, green: 0.78, blue: 0.54)
            target = Color.black.opacity(0.24)
            edge = Color.white.opacity(0.08)
        } else {
            light = Color(red: 0.894, green: 0.910, blue: 0.929)
            dark = Color(red: 0.659, green: 0.702, blue: 0.757)
            labelOnLight = Color(red: 0.490, green: 0.533, blue: 0.592)
            labelOnDark = Color(red: 0.937, green: 0.945, blue: 0.957)
            lastMove = Color(red: 0.42, green: 0.64, blue: 0.98).opacity(0.38)
            check = Color(red: 0.91, green: 0.27, blue: 0.24).opacity(0.75)
            arrow = Color(red: 0.12, green: 0.62, blue: 0.42)
            target = Color.black.opacity(0.18)
            edge = Color.black.opacity(0.06)
        }
    }
}
