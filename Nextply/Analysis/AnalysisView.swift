import ChessCore
import ChessUCI
import ChessUI
import NextplyKit
import SwiftUI

/// Manual analysis: play moves for both sides or load a FEN; the engine suggests a move.
struct AnalysisView: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                BoardWithEvaluation(board: model.board, score: model.analysis?.lines.first?.score) { model.play($0) }
                HStack {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: model.undo)
                        .keyboardShortcut("z", modifiers: .command)
                        .disabled(model.moves.isEmpty)
                    Button("Flip Board", systemImage: "arrow.up.arrow.down", action: model.flipBoard)
                        .keyboardShortcut("f", modifiers: [.command, .shift])
                    Button("New Game", systemImage: "arrow.counterclockwise", action: model.reset)
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                }
            }
            .padding()
            .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            AnalysisPanel(model: model)
                .frame(width: 330)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct AnalysisPanel: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Position").font(.headline)
                    Spacer()
                    Text("\(ChessWords.side(model.position.state.turn)) to move").foregroundStyle(.secondary)
                }
                TextField("FEN", text: $model.fenText, axis: .vertical)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(2...3)
                    .onSubmit(model.loadFEN)
                HStack {
                    Button("Load FEN", action: model.loadFEN)
                    Spacer()
                    CopyButton(help: "Copy the position as FEN") { model.fen }
                }
                if let error = model.fenError {
                    Text(verbatim: error).foregroundStyle(.red).font(.caption)
                }
            }

            suggestion
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190, alignment: .topLeading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 6) {
                Text("Top Lines (White's View)").font(.headline)
                let lines = model.analysis?.lines ?? []
                ForEach(0..<3, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if index < lines.count {
                            Text(verbatim: ChessWords.score(lines[index].score))
                                .font(.system(.callout, design: .monospaced))
                                .frame(width: 64, alignment: .leading)
                            Text(verbatim: AnalysisText.line(Array(lines[index].moves.prefix(8)), from: model.position))
                                .font(.callout)
                                .lineLimit(2, reservesSpace: true)
                        } else {
                            Text(verbatim: "–").font(.callout).foregroundStyle(.tertiary).frame(width: 64, alignment: .leading)
                            Text(verbatim: " ").font(.callout).lineLimit(2, reservesSpace: true)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Moves").font(.headline)
                    Spacer()
                    CopyButton(help: "Copy the game as PGN") { model.pgn }
                }
                ScrollView {
                    Group {
                        if model.moves.isEmpty {
                            Text("No moves yet.").foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: AnalysisText.line(model.moves, from: model.start)).font(.callout)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding()
        .textSelection(.enabled)
    }

    @ViewBuilder private var suggestion: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.game.status.outcome != nil {
                Spacer()
                Text(verbatim: ChessWords.result(model.game.status)).font(.title2.weight(.semibold))
                Spacer()
            } else if let move = model.suggestedMove {
                HStack {
                    Text("Best move for \(ChessWords.side(model.position.state.turn))\(model.analysis?.bestMove == nil ? String(localized: " · thinking") : "")")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    CopyButton(help: "Copy the best line") { model.bestLine }
                }
                Text(verbatim: AnalysisText.san(move, in: model.position))
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(verbatim: ChessWords.action(move, in: model.position)).font(.title3)
                if let line = model.analysis?.lines.first {
                    Text(verbatim: ChessWords.verdict(line.score, for: nil)).font(.headline)
                    Text("\(ChessWords.score(line.score)) for White · depth \(line.depth)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !model.isSearching, let elapsed = model.analysis?.elapsed {
                    Text("Searched for \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if model.isSearching {
                Spacer()
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Thinking…").foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let error = model.engineError {
                Text(verbatim: error).foregroundStyle(.red).font(.caption)
            }
        }
    }
}

extension UCIWhiteScore {
    var evaluation: ChessEvaluation {
        switch self {
        case .centipawns(let centipawns): .centipawns(centipawns)
        case .mate(let moves, let side): .mate(moves: moves, side: side)
        }
    }
}
