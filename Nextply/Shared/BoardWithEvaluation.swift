import ChessCore
import ChessUCI
import SwiftUI

/// A board with the evaluation bar beside it, the bar as tall as the squares (the
/// board's coordinates sit between them). The bar's place is kept when there is
/// no evaluation, so the board never changes size.
struct BoardWithEvaluation: View {
    let position: Position
    var lastMove: Move?
    var arrow: Move?
    var bottom: PieceColor = .white
    let score: UCIWhiteScore?
    var onMove: ((Move) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let side = max(0, min(geometry.size.width - EvaluationBar.width, geometry.size.height))
            HStack(spacing: 0) {
                EvaluationBar(score: score, whiteAtBottom: bottom == .white)
                    .frame(width: EvaluationBar.width, height: max(0, side - 2 * BoardView.gutter))
                BoardView(position: position, lastMove: lastMove, arrow: arrow, bottom: bottom, onMove: onMove)
                    .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A slim bar showing White's share of the evaluation, with the score from
/// White's side underneath (such as +0.5, or #3 for a mate in three).
struct EvaluationBar: View {
    static let width: CGFloat = 30

    let score: UCIWhiteScore?
    let whiteAtBottom: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: whiteAtBottom ? .bottom : .top) {
                    Capsule().fill(score == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(blackColor))
                    if let score {
                        Rectangle()
                            .fill(whiteColor)
                            .frame(height: geometry.size.height * Self.whiteShare(score))
                    }
                }
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.75))
                .animation(.easeInOut(duration: 0.6), value: score.map(Self.whiteShare))
            }
            .frame(width: 8)
            Text(verbatim: score.map(Self.label) ?? " ")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map(ChessWords.score) ?? "")
    }

    private var whiteColor: Color {
        colorScheme == .dark ? Color(white: 0.9) : Color(red: 0.91, green: 0.92, blue: 0.94)
    }

    private var blackColor: Color {
        colorScheme == .dark ? Color(red: 0.10, green: 0.11, blue: 0.13) : Color(red: 0.18, green: 0.20, blue: 0.23)
    }

    /// White's share of the bar: half at equality, following the usual winning-chance curve, all of it for a mate.
    static func whiteShare(_ score: UCIWhiteScore) -> Double {
        switch score {
        case .centipawns(let centipawns):
            let clamped = Double(min(max(centipawns, -1000), 1000))
            return 1 / (1 + exp(-0.00368208 * clamped))
        case .mate(_, let side):
            return side == .white ? 1 : 0
        }
    }

    static func label(_ score: UCIWhiteScore) -> String {
        switch score {
        case .centipawns(let centipawns):
            let tenths = (Double(centipawns) / 10).rounded()
            return tenths == 0 ? "0.0" : String(format: "%+.1f", tenths / 10)
        case .mate(let moves, let side):
            return side == .white ? "#\(moves)" : "#-\(moves)"
        }
    }
}
