import ChessUCI
import ChessUI
import SwiftUI

/// A board with the evaluation bar beside it, both the board's height. The bar's
/// place is kept when there is no evaluation, so the board never changes size.
struct BoardWithEvaluation: View {
    let board: ChessBoardModel
    let score: UCIWhiteScore?
    var onMove: ChessBoardMoveHandler = { _ in }

    var body: some View {
        GeometryReader { geometry in
            let side = max(0, min(geometry.size.width - 22, geometry.size.height))
            HStack(spacing: 8) {
                Group {
                    if let score {
                        ChessEvaluationBar(evaluation: score.evaluation, whiteSide: board.perspective == .white ? .bottom : .top, showsLabel: false)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 14, height: side)
                ChessBoardView(model: board)
                    .onMove(onMove)
                    .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
