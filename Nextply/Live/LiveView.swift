import ChessCore
import ChessUCI
import ChessUI
import NextplyKit
import SwiftUI

/// Live play: choose the browser window, mark the board, and Nextply follows
/// both sides' moves and suggests the user's next move.
struct LiveView: View {
    @Bindable var model: LiveModel
    @State private var showsSource = true

    private var capture: ScreenCapture { model.capture }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                controls
                Picker("Show", selection: $showsSource) {
                    Text("Tracked board").tag(false)
                    Text("Capture").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if showsSource {
                    source
                } else {
                    trackedBoard
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            ScrollView {
                LivePanel(model: model)
            }
            .frame(width: 340)
        }
        .padding()
        .onChange(of: model.session.calibration == nil) { _, uncalibrated in
            if uncalibrated { showsSource = true }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button(capture.state == .capturing ? "Change Window…" : "Choose Window…", systemImage: "macwindow") {
                capture.chooseSource()
            }
            Button("Stop", systemImage: "stop.fill") {
                Task { await capture.stop() }
            }
            .disabled(capture.state != .capturing)
            Spacer()
            Text(captureStatus).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }

    private var captureStatus: String {
        var parts: [String]
        switch capture.state {
        case .idle: parts = ["Not capturing"]
        case .choosing: parts = ["Choosing a window…"]
        case .capturing: parts = ["Capturing"]
        case .failed(let message): parts = [message]
        }
        if capture.frame != nil {
            parts.append("\(Int(capture.framesPerSecond)) frames/s")
        }
        if capture.framesAfterStop > 0 {
            parts.append("\(capture.framesAfterStop) frames after Stop")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var source: some View {
        if let frame = capture.frame {
            Text("Drag a box around the whole board on the preview; a margin around it is fine. Once Nextply has found the squares, a green grid lies on them.")
                .font(.callout)
                .foregroundStyle(.secondary)
            FramePreview(frame: frame, region: Bindable(capture).boardRegion, squares: model.session.calibration?.squares, isLocked: isRecording)
        } else {
            ContentUnavailableView(
                "No capture",
                systemImage: "rectangle.dashed",
                description: Text("Choose the browser window that shows the Duolingo board. Nextply receives video only, about 10 frames a second, and keeps frames in memory only. \(Self.recordingNote)")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var trackedBoard: some View {
        // The evaluation bar's place is kept when there is no evaluation, so the board never changes size.
        HStack(spacing: 8) {
            Group {
                if let score = model.session.shownAnalysis?.lines.first?.score {
                    ChessEvaluationBar(evaluation: score.evaluation, whiteSide: model.board.perspective == .white ? .bottom : .top, showsLabel: false)
                } else {
                    Color.clear
                }
            }
            .frame(width: 16)
            ChessBoardView(model: model.board)
                .aspectRatio(1, contentMode: .fit)
        }
    }

#if DEBUG
    private static let recordingNote = "This Debug build can also save board frames when you press Record."
    private var isRecording: Bool { capture.recorder != nil }
#else
    private static let recordingNote = ""
    private var isRecording: Bool { false }
#endif
}

private struct LivePanel: View {
    @Bindable var model: LiveModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TrackingStatus(model: model)
            // The suggestion and the lines keep their size whether or not there is a suggestion,
            // so nothing below them moves when the status changes.
            if model.session.tracker != nil {
                GroupBox("Suggestion") {
                    suggestion.frame(maxWidth: .infinity, minHeight: 128, maxHeight: 128, alignment: .topLeading)
                }
                GroupBox("Top lines (scores from White's side)") {
                    lines.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Moves seen") {
                    history.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            GroupBox("Setup") {
                setup.frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.session.tracker != nil {
                GroupBox("Set the position (FEN)") {
                    fenEntry.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
#if DEBUG
            GroupBox("Frame recorder (Debug builds only)") {
                RecorderControls(capture: model.capture).frame(maxWidth: .infinity, alignment: .leading)
            }
#endif
        }
    }

    private var lines: some View {
        let shown = model.session.shownAnalysis?.lines ?? []
        let position = model.session.tracker?.position
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if index < shown.count, let position {
                        Text(AnalysisText.score(shown[index].score))
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 96, alignment: .leading)
                        Text(AnalysisText.line(Array(shown[index].moves.prefix(8)), from: position))
                            .font(.callout)
                            .lineLimit(2, reservesSpace: true)
                    } else {
                        Text("–")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .frame(width: 96, alignment: .leading)
                        Text(" ").font(.callout).lineLimit(2, reservesSpace: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private var suggestion: some View {
        if let move = model.session.suggestedMove, let position = model.session.tracker?.position {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your best move\(model.session.shownAnalysis?.bestMove == nil ? " (so far)" : "")")
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(AnalysisText.san(move, in: position))
                        .font(.system(size: 32, weight: .semibold))
                    Text(AnalysisText.squares(move))
                        .font(.system(.title3, design: .monospaced))
                }
                if let line = model.session.shownAnalysis?.lines.first {
                    Text("Evaluation \(AnalysisText.score(line.score)) at depth \(line.depth); + means White is better")
                        .font(.callout)
                }
                if !model.session.isSearching, let elapsed = model.session.shownAnalysis?.elapsed {
                    Text("Search finished in \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if model.session.isSuggesting {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Analysing…").foregroundStyle(.secondary)
            }
        } else {
            Text(noSuggestionReason).foregroundStyle(.secondary)
        }
        if let error = model.session.engineError {
            Text(error).foregroundStyle(.red).font(.caption)
        }
    }

    private var noSuggestionReason: String {
        guard let status = model.session.displayedStatus else { return "" }
        switch status {
        case .synchronised:
            return "Oscar to move. No suggestion until it is your turn."
        case .ended:
            return "The game is over."
        default:
            return "No suggestion while the board is not confirmed."
        }
    }

    @ViewBuilder private var history: some View {
        if let tracker = model.session.tracker {
            VStack(alignment: .leading, spacing: 4) {
                if tracker.start != .standard {
                    Text("From a position you set; earlier moves are unknown.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if tracker.moves.isEmpty {
                    Text("None yet.").foregroundStyle(.secondary)
                } else {
                    Text(AnalysisText.line(tracker.moves, from: tracker.start))
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder private var setup: some View {
        @Bindable var session = model.session
        VStack(alignment: .leading, spacing: 8) {
            Picker("You play", selection: $session.playerColorChoice) {
                Text(model.session.tracker.map { "Side at the bottom (\(sideName($0.orientation.bottomColor)))" } ?? "Side at the bottom").tag(PieceColor?.none)
                Text("White").tag(PieceColor?.some(.white))
                Text("Black").tag(PieceColor?.some(.black))
            }
            Picker("Board", selection: $session.orientationChoice) {
                Text("Detect from the pieces").tag(LiveSession.OrientationChoice.automatic)
                Text("White at the bottom").tag(LiveSession.OrientationChoice.fixed(.whiteAtBottom))
                Text("Black at the bottom").tag(LiveSession.OrientationChoice.fixed(.blackAtBottom))
            }
            HStack {
                Button("Recalibrate") { model.session.recalibrate() }
                    .help("Learn the pieces again from the starting position")
                Button("Restart from the start") { model.session.restartFromStartingPosition() }
                    .disabled(model.session.tracker == nil)
                    .help("Forget the moves seen and track again from the starting position")
            }
            if let calibration = model.session.calibration {
                Text("Calibrated: \(calibration.orientation == .whiteAtBottom ? "White" : "Black") at the bottom. The green grid on the capture preview shows the squares found. Most similar pieces: \(SquareLabel.name(calibration.closestLabels.0)) and \(SquareLabel.name(calibration.closestLabels.1)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var fenEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("FEN", text: $model.fenText, axis: .vertical)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(2...3)
            HStack {
                Button("Fill from the board") { model.fillFENFromBoard() }
                Button("Set position") { model.setPositionFromFEN() }
                    .disabled(model.fenText.isEmpty)
            }
            Text("Starts a new history from this position. When filled from the board, check the side to move and castling rights: the board does not show them.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error = model.fenError {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
    }
}

/// The tracking state, in words and colour.
private struct TrackingStatus: View {
    let model: LiveModel

    var body: some View {
        let (title, detail, color) = text
        // Fixed size: four lines of detail and two of notice are always reserved.
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: "circle.fill")
                .labelStyle(StatusLabelStyle(color: color))
                .font(.headline)
            Text(detail ?? " ")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(4, reservesSpace: true)
                .help(help ?? detail ?? "")
            Text(notice ?? " ")
                .font(.callout)
                .foregroundStyle(.orange)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A new game, or a region that cuts off part of the board.
    private var notice: String? {
        if let notice = model.session.newGameNotice {
            return notice
        }
        if let squares = model.session.calibration?.squares {
            // More than a twentieth of a square outside the box on any side.
            let tolerance = 0.05 / 8
            if squares.minX < -tolerance || squares.minY < -tolerance || squares.maxX > 1 + tolerance || squares.maxY > 1 + tolerance {
                return "The box cuts off part of the board. If pieces at its edge are misread, drag the box again around the whole board."
            }
        }
        return nil
    }

    /// The full details behind a shortened status.
    private var help: String? {
        model.session.tracker == nil ? model.session.calibrationFailure?.message : nil
    }

    private var text: (String, String?, Color) {
        let capture = model.capture
        guard capture.state == .capturing else {
            return ("Paused", "Not capturing. Choose the browser window to start.", .gray)
        }
        guard capture.boardRegion != nil else {
            return ("Paused", "Mark the board region on the capture preview.", .gray)
        }
        if let error = model.session.imageError {
            return ("Board not readable", error, .orange)
        }
        guard let tracker = model.session.tracker else {
            guard let failure = model.session.calibrationFailure else {
                return ("Looking for the board", "Nextply learns the pieces from the starting position.", .gray)
            }
            let advice = switch failure.problem {
            case .squaresNotFound:
                "Cannot find the 8×8 squares. They are found at the starting position (or after White's first move): if the board shows it, drag the box again around the whole board; otherwise start a new game."
            case .notStartingPosition:
                "The board is not at the starting position. Nextply learns the pieces at the start of a game (or after White's first move): start a new game against Oscar."
            case .notABoard:
                "The box does not look like the chessboard. Drag it again around the whole board; a margin around it is fine."
            }
            return ("Not calibrated", advice, .orange)
        }
        switch model.session.displayedStatus ?? tracker.status {
        case .synchronised:
            let side = tracker.position.state.turn == model.session.playerColor ? "your move" : "Oscar's move"
            return ("Synchronised", "Board matches the tracked game: \(side).", .green)
        case .waitingForStableFrame:
            return ("Waiting for a still board", "The board is changing.", .gray)
        case .ambiguous(let message):
            return ("Ambiguous", message + " Restart or set the position if this persists.", .orange)
        case .lost(let message):
            return ("Lost", message, .red)
        case .ended(let status):
            return ("Game over", endText(status), .blue)
        }
    }

    private func endText(_ status: GameStatus) -> String {
        switch status {
        case .checkmate(let winner): "Checkmate: \(sideName(winner)) wins."
        case .draw(let reason): "Draw: \(reason)."
        case .ongoing: ""
        }
    }
}

private struct StatusLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(color).imageScale(.small)
            configuration.title
        }
    }
}

#if DEBUG
private struct RecorderControls: View {
    let capture: ScreenCapture

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let recorder = capture.recorder {
                Button("Stop Recording", systemImage: "stop.circle") { capture.stopRecording() }
                Text("\(capture.recordedFrames) distinct frames saved to \(recorder.directory.path(percentEncoded: false))")
                    .font(.caption)
                    .textSelection(.enabled)
            } else {
                Button("Record Board Frames", systemImage: "record.circle") { capture.startRecording() }
                    .disabled(capture.board == nil)
                Text("Saves the board region as PNG files into Fixtures/Recorded (ignored by git).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = capture.recordingError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
#endif

/// The live frame, with a drag gesture to mark the board region, and the 8×8
/// grid of the squares Nextply found in it.
private struct FramePreview: View {
    let frame: CGImage
    @Binding var region: CGRect?
    /// The squares found in the region, as fractions of the region.
    let squares: CGRect?
    let isLocked: Bool

    var body: some View {
        Image(decorative: frame, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 3).onChanged { drag in
                                    guard !isLocked else { return }
                                    region = Self.region(from: drag.startLocation, to: drag.location, in: geometry.size)
                                }
                            )
                        if let region {
                            Rectangle()
                                .stroke(.blue, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                                .frame(width: region.width * geometry.size.width, height: region.height * geometry.size.height)
                                .offset(x: region.minX * geometry.size.width, y: region.minY * geometry.size.height)
                                .allowsHitTesting(false)
                            if let squares {
                                let grid = CGRect(
                                    x: region.minX + squares.minX * region.width, y: region.minY + squares.minY * region.height,
                                    width: squares.width * region.width, height: squares.height * region.height
                                )
                                SquareGrid()
                                    .stroke(.green, lineWidth: 1.5)
                                    .frame(width: grid.width * geometry.size.width, height: grid.height * geometry.size.height)
                                    .offset(x: grid.minX * geometry.size.width, y: grid.minY * geometry.size.height)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            .border(.separator)
    }

    private static func region(from start: CGPoint, to end: CGPoint, in size: CGSize) -> CGRect {
        func clamp(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }
        let x0 = clamp(start.x / size.width), x1 = clamp(end.x / size.width)
        let y0 = clamp(start.y / size.height), y1 = clamp(end.y / size.height)
        return CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
    }
}

/// An 8×8 grid, to check the squares Nextply found line up with the board.
private struct SquareGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 0...8 {
            let x = rect.minX + rect.width * CGFloat(index) / 8
            let y = rect.minY + rect.height * CGFloat(index) / 8
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

private func sideName(_ color: PieceColor) -> String {
    color == .white ? "White" : "Black"
}
