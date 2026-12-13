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
    let evaluation: Evaluation?
    var onMove: ((Move) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let side = max(0, min(geometry.size.width - EvaluationBar.width, geometry.size.height))
            HStack(spacing: 0) {
                EvaluationBar(evaluation: evaluation, whiteAtBottom: bottom == .white)
                    .frame(width: EvaluationBar.width, height: max(0, side - 2 * BoardView.gutter))
                BoardView(position: position, lastMove: lastMove, arrow: arrow, bottom: bottom, onMove: onMove)
                    .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// What the evaluation bar shows: the engine's score, or the result once the game is over.
enum Evaluation: Equatable {
    case score(UCIWhiteScore)
    case result(GameOutcome)
}

/// A slim bar with White's share in the light part and Black's in the dark part,
/// on the same sides as on the board, and the score from White's side underneath
/// (such as +0.5, −5.2, M3 for White's mate in three, or 0-1 once Black has won).
/// Without an evaluation it is an empty dashed outline.
struct EvaluationBar: View {
    static let width: CGFloat = 30

    let evaluation: Evaluation?
    let whiteAtBottom: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: whiteAtBottom ? .bottom : .top) {
                    if let evaluation {
                        Rectangle().fill(blackColor)
                        Rectangle()
                            .fill(whiteColor)
                            .frame(height: geometry.size.height * Self.whiteShare(evaluation))
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipShape(Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: evaluation == nil ? [2, 3] : []))
                }
                .animation(.easeInOut(duration: 0.6), value: evaluation.map(Self.whiteShare))
            }
            .frame(width: 8)
            Text(verbatim: evaluation.map(Self.label) ?? " ")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: 12)
        }
        .contentShape(Rectangle())
        .help(Self.description(evaluation) + "\n" + String(localized: "Light is White, dark is Black. The larger part shows who is ahead."))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.description(evaluation))
    }

    /// White's and Black's parts each differ from the window behind them (white in the light appearance,
    /// near-black in the dark one), so a bar that is all one side's still shows as filled.
    private var whiteColor: Color {
        colorScheme == .dark ? Color(red: 0.90, green: 0.91, blue: 0.93) : Color(red: 0.86, green: 0.88, blue: 0.91)
    }

    private var blackColor: Color {
        colorScheme == .dark ? Color(red: 0.30, green: 0.32, blue: 0.36) : Color(red: 0.18, green: 0.20, blue: 0.23)
    }

    /// White's share of the bar: half at equality, following the usual winning-chance curve, all of it for a mate or a win.
    static func whiteShare(_ evaluation: Evaluation) -> Double {
        switch evaluation {
        case .score(.centipawns(let centipawns)):
            let clamped = Double(min(max(centipawns, -1000), 1000))
            return 1 / (1 + exp(-0.00368208 * clamped))
        case .score(.mate(_, let side)), .result(.win(let side)):
            return side == .white ? 1 : 0
        case .result(.draw):
            return 0.5
        }
    }

    /// The number under the bar, from White's side.
    static func label(_ evaluation: Evaluation) -> String {
        switch evaluation {
        case .score(.centipawns(let centipawns)):
            let tenths = (Double(centipawns) / 10).rounded()
            guard tenths != 0 else { return "0.0" }
            return (tenths > 0 ? "+" : "−") + String(format: "%.1f", abs(tenths) / 10)
        case .score(.mate(let moves, let side)):
            return (side == .white ? "" : "−") + "M\(moves)"
        case .result(.win(let side)):
            return side == .white ? "1-0" : "0-1"
        case .result(.draw):
            return "½-½"
        }
    }

    /// The evaluation in plain words, such as "Evaluation: Black is winning (−5.2)" or "Result: Black wins (0-1)".
    static func description(_ evaluation: Evaluation?) -> String {
        guard let evaluation else { return String(localized: "Evaluation: not available yet") }
        let number = label(evaluation)
        switch evaluation {
        case .score(let score):
            return String(localized: "Evaluation: \(ChessWords.verdict(score, for: nil)) (\(number))")
        case .result(.win(let side)):
            return String(localized: "Result: \(String(localized: "\(ChessWords.side(side)) wins")) (\(number))")
        case .result(.draw):
            return String(localized: "Result: \(String(localized: "Draw")) (\(number))")
        }
    }
}
