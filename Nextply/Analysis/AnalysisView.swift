import ChessCore
import ChessUCI
import ChessUI
import NextplyKit
import SwiftUI

struct AnalysisView: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    if let score = model.analysis?.lines.first?.score {
                        ChessEvaluationBar(evaluation: score.evaluation, whiteSide: whiteSide, showsLabel: false)
                            .frame(width: 16)
                    }
                    ChessBoardView(model: model.board)
                        .onMove { model.play($0) }
                        .aspectRatio(1, contentMode: .fit)
                }
                HStack {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: model.undo)
                        .disabled(model.moves.isEmpty)
                    Button("Flip board", systemImage: "arrow.up.arrow.down", action: model.flipBoard)
                    Button("New game", systemImage: "arrow.counterclockwise", action: model.reset)
                }
            }
            .frame(minWidth: 360, maxWidth: .infinity)

            AnalysisPanel(model: model)
                .frame(width: 340)
        }
        .padding()
    }

    private var whiteSide: ChessEvaluationBarWhiteSide {
        model.board.perspective == .white ? .bottom : .top
    }
}

private struct AnalysisPanel: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Position (FEN)") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("FEN", text: $model.fenText, axis: .vertical)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(2...3)
                        .onSubmit(model.loadFEN)
                    HStack {
                        Button("Load FEN", action: model.loadFEN)
                        Spacer()
                        Text("\(sideName(model.position.state.turn)) to move")
                            .foregroundStyle(.secondary)
                    }
                    if let error = model.fenError {
                        Text(error).foregroundStyle(.red).font(.caption)
                    }
                }
            }

            GroupBox("Suggestion") {
                VStack(alignment: .leading, spacing: 8) {
                    suggestion
                    if let error = model.engineError {
                        Text(error).foregroundStyle(.red).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let lines = model.analysis?.lines, !lines.isEmpty {
                GroupBox("Top lines (scores from White's side)") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(lines, id: \.rank) { line in
                            LineRow(line: line, position: model.position)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder private var suggestion: some View {
        if model.game.status.outcome != nil {
            Text(statusText(model.game.status)).font(.title3)
        }
        if let move = model.suggestedMove {
            let side = sideName(model.position.state.turn)
            VStack(alignment: .leading, spacing: 4) {
                Text("Best move for \(side)\(model.analysis?.bestMove == nil ? " (so far)" : "")")
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(AnalysisText.san(move, in: model.position))
                        .font(.system(size: 32, weight: .semibold))
                    Text(AnalysisText.squares(move))
                        .font(.system(.title3, design: .monospaced))
                }
            }
            if let line = model.analysis?.lines.first {
                Text("Evaluation \(AnalysisText.score(line.score)) at depth \(line.depth); + means White is better")
                    .font(.callout)
            }
        }
        if model.isSearching {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Analysing…").foregroundStyle(.secondary)
            }
        } else if let elapsed = model.analysis?.elapsed {
            Text("Search finished in \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func statusText(_ status: GameStatus) -> String {
        switch status {
        case .checkmate(let winner): "Checkmate: \(sideName(winner)) wins"
        case .draw(let reason): "Draw: \(reason)"
        case .ongoing: "Game in progress"
        }
    }
}

private struct LineRow: View {
    let line: AnalysisLine
    let position: Position

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(AnalysisText.score(line.score))
                .font(.system(.body, design: .monospaced))
                .frame(width: 96, alignment: .leading)
            Text(AnalysisText.line(Array(line.moves.prefix(8)), from: position))
                .font(.callout)
                .lineLimit(2)
        }
    }
}

private func sideName(_ color: PieceColor) -> String {
    color == .white ? "White" : "Black"
}

extension UCIWhiteScore {
    var evaluation: ChessEvaluation {
        switch self {
        case .centipawns(let centipawns): .centipawns(centipawns)
        case .mate(let moves, let side): .mate(moves: moves, side: side)
        }
    }
}
