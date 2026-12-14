import ChessCore
import ChessUCI
import NextplyKit
import SwiftUI

/// Live play: choose the browser window, frame the board, and Nextply follows
/// both sides' moves and suggests the user's move on their turn.
struct LiveView: View {
    @Bindable var model: LiveModel
    @State private var showsCapture = true
    /// Set when the user picks the board or the capture view, so it is not switched for them.
    @State private var pickedByUser = false
#if DEBUG
    @State private var showsRecorder = false
#endif

    private var capture: ScreenCapture { model.capture }

    var body: some View {
        HStack(spacing: 0) {
            BoardPane(model: model, showsCapture: $showsCapture, pickedByUser: $pickedByUser)
                .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            SidePanel(model: model)
                .frame(width: 330)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .toolbar { toolbar }
        .task(id: model.session.calibration == nil) {
            // Once the board is found, show the tracked board after a moment to see the grid.
            if model.session.calibration == nil {
                showsCapture = true
                pickedByUser = false
                return
            }
            do {
                try await Task.sleep(for: .seconds(1.5))
            } catch {
                return
            }
            if !pickedByUser { showsCapture = false }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                capture.chooseSource()
            } label: {
                Label(capture.state == .capturing ? "Change Window…" : "Choose Window…", systemImage: "macwindow")
                    .labelStyle(.titleAndIcon)
            }
            .keyboardShortcut("o", modifiers: .command)
            .help("Choose the browser window that shows Duolingo (⌘O)")
            Button {
                Task { await capture.stop() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(capture.state != .capturing)
            .help("Stop watching the window (⌘.)")
#if DEBUG
            Button {
                showsRecorder.toggle()
            } label: {
                Label("Recorder", systemImage: capture.recorder == nil ? "record.circle" : "record.circle.fill")
            }
            .help("Debug builds: record board frames for replay tests")
            .popover(isPresented: $showsRecorder, arrowEdge: .bottom) {
                RecorderControls(capture: capture).padding().frame(width: 300)
            }
#endif
        }
    }
}

// MARK: - Board pane

private struct BoardPane: View {
    let model: LiveModel
    @Binding var showsCapture: Bool
    @Binding var pickedByUser: Bool

    private var capture: ScreenCapture { model.capture }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("View", selection: Binding(get: { showsCapture }, set: { showsCapture = $0; pickedByUser = true })) {
                    Text("Board").tag(false)
                    Text("Capture").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if capture.state == .capturing {
                    Text("\(Int(capture.framesPerSecond)) frames/s")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Group {
                if showsCapture {
                    capturePreview
                } else {
                    trackedBoard
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding()
    }

    @ViewBuilder private var capturePreview: some View {
        if let frame = capture.frame {
            FramePreview(
                frame: frame,
                region: Bindable(capture).boardRegion,
                squares: model.session.calibration?.squares,
                isLocked: isRecording
            )
        } else {
            ContentUnavailableView {
                Label("No Window Yet", systemImage: "macwindow")
            } description: {
                Text("Choose the browser window that shows Duolingo. Nextply only sees that window, as video, and saves nothing.")
            } actions: {
                Button("Choose Window…") { capture.chooseSource() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var trackedBoard: some View {
        let tracker = model.session.tracker
        return BoardWithEvaluation(
            position: tracker?.position ?? .standard,
            lastMove: tracker?.moves.last,
            arrow: model.session.suggestedMove,
            bottom: tracker?.orientation.bottomColor ?? .white,
            evaluation: evaluation
        )
    }

    /// The result once the game is over, otherwise the engine's evaluation on either side's turn.
    private var evaluation: Evaluation? {
        if case .ended(let status) = model.session.displayedStatus, let outcome = status.outcome {
            return .result(outcome)
        }
        return model.session.evaluation.map(Evaluation.score)
    }

#if DEBUG
    private var isRecording: Bool { capture.recorder != nil }
#else
    private var isRecording: Bool { false }
#endif
}

// MARK: - Side panel

private struct SidePanel: View {
    @Bindable var model: LiveModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatusLine(model: model)
            Group {
                if model.phase == .tracking {
                    SuggestionCard(model: model)
                } else {
                    SetupCard(model: model)
                }
            }
            .frame(height: 210, alignment: .top)
            if model.phase == .tracking {
                LinesCard(model: model)
                MovesCard(model: model)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                Spacer()
            }
            SettingsSection(model: model)
        }
        .padding()
        .textSelection(.enabled)
    }
}

/// One short line with a coloured dot; the details are in a popover.
private struct StatusLine: View {
    let model: LiveModel
    @State private var showsDetail = false

    var body: some View {
        let status = self.status
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(status.color).frame(width: 9, height: 9)
                Text(status.title).font(.headline).lineLimit(1)
                Spacer()
                if let detail = status.detail {
                    Button {
                        showsDetail.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .help(detail)
                    .popover(isPresented: $showsDetail, arrowEdge: .bottom) {
                        Text(detail).textSelection(.enabled).padding().frame(width: 300).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(height: 22)
            // One line kept for a notice, so the panel does not move when one appears.
            Text(notice ?? " ")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .help(notice ?? "")
        }
    }

    private var notice: String? {
        switch model.session.notice {
        case .newGame:
            return String(localized: "New game: tracking restarted.")
        case .continuedFromBoard:
            return String(localized: "Missed some moves: resumed from the board.")
        case nil:
            break
        }
        if let squares = model.session.calibration?.squares {
            // More than a twentieth of a square outside the box on any side.
            let tolerance = 0.05 / 8
            if squares.minX < -tolerance || squares.minY < -tolerance || squares.maxX > 1 + tolerance || squares.maxY > 1 + tolerance {
                return String(localized: "The box cuts off part of the board.")
            }
        }
        if let error = model.session.engineError {
            return ChessWords.engineProblem(error)
        }
        return nil
    }

    private static func reason(_ error: BoardImageError) -> String {
        switch error {
        case .imageTooSmall(let width, let height):
            String(localized: "The box is \(width)×\(height) pixels; it must be at least 64×64. Redraw it around the whole board.")
        case .notSquare(let width, let height):
            String(localized: "The box is \(width)×\(height) pixels, too far from square for a chessboard. Redraw it around the whole board.")
        case .drawingFailed:
            String(localized: "The picture of the board couldn't be read.")
        case .squaresNotFound:
            String(localized: "Can't find the 8×8 squares. Redraw the box around the whole board.")
        }
    }

    private var status: (title: String, detail: String?, color: Color) {
        let capture = model.capture
        if case .failed(let message) = capture.state {
            return (String(localized: "Capture stopped"), message, .red)
        }
        switch model.phase {
        case .chooseWindow:
            return capture.state == .choosing
                ? (String(localized: "Choosing a window…"), nil, .secondary)
                : (String(localized: "Not watching"), nil, .secondary)
        case .frameBoard:
            return (String(localized: "Draw a box around the board"), nil, .orange)
        case .findBoard(let problem):
            guard let problem else { return (String(localized: "Looking for the board…"), nil, .secondary) }
            return (String(localized: "Board not found"), SetupCard.advice(problem), .orange)
        case .tracking:
            break
        }
        if let error = model.session.imageError {
            return (String(localized: "Can't read the board"), Self.reason(error), .orange)
        }
        switch model.session.displayedStatus {
        case .synchronised, nil:
            let yours = model.session.tracker?.position.state.turn == model.player
            return yours ? (String(localized: "Your move"), nil, .green) : (String(localized: "Oscar's move"), nil, .green)
        case .waitingForStableFrame:
            return (String(localized: "Board is moving…"), nil, .secondary)
        case .ambiguous(let first, let second):
            let position = model.session.tracker?.position ?? .standard
            let a = first.isEmpty ? String(localized: "no move") : AnalysisText.line(first, from: position)
            let b = second.isEmpty ? String(localized: "no move") : AnalysisText.line(second, from: position)
            return (String(localized: "Not sure which move"),
                    String(localized: "Both \(a) and \(b) fit the board, so nothing was recorded. If it stays like this, restart or set the position in Settings."),
                    .orange)
        case .lost:
            return (String(localized: "Lost track"),
                    String(localized: "The board doesn't match the last position or any legal move from it. Nextply keeps watching and resumes automatically from the board once it's still and makes sense. Otherwise, restart or set the position in Settings."),
                    .red)
        case .ended(let status):
            return (ChessWords.result(status), nil, .blue)
        }
    }
}

// MARK: Setup

/// The guided setup: choose the window, frame the board, wait for the start.
private struct SetupCard: View {
    let model: LiveModel

    static func advice(_ problem: LiveSession.CalibrationProblem) -> String {
        switch problem {
        case .squaresNotFound:
            String(localized: "Can't find the 8×8 squares. Nextply finds them at the start of a game (or right after White's first move). If the board is at the start, draw the box again around the whole board; otherwise start a new game.")
        case .notStartingPosition:
            String(localized: "The board isn't at the start. Nextply learns the pieces at the start of a game (or right after White's first move): start a new game.")
        case .notABoard:
            String(localized: "The box doesn't look like a chessboard. Draw it again around the whole board.")
        }
    }

    var body: some View {
        let step = currentStep
        VStack(alignment: .leading, spacing: 12) {
            Text("Get Ready").font(.title3.weight(.semibold))
            SetupStep(number: 1, current: step, title: "Choose the Duolingo window", detail: nil) {}
            SetupStep(number: 2, current: step, title: "Draw a box around the whole board", detail: step == 2 ? String(localized: "Drag on the picture on the left. A margin around the board is fine.") : nil) {}
            SetupStep(number: 3, current: step, title: "Start a game", detail: step == 3 ? findBoardDetail : nil) {}
            SetupStep(number: 4, current: step, title: "Play: hints show on your turn", detail: nil) {}
        }
    }

    private var currentStep: Int {
        switch model.phase {
        case .chooseWindow: 1
        case .frameBoard: 2
        case .findBoard: 3
        case .tracking: 4
        }
    }

    private var findBoardDetail: String {
        if case .findBoard(let problem?) = model.phase {
            return Self.advice(problem)
        }
        return String(localized: "Nextply learns the pieces from the starting position, then a green grid lies on the squares.")
    }
}

private struct SetupStep<Accessory: View>: View {
    let number: Int
    let current: Int
    let title: LocalizedStringKey
    let detail: String?
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if number < current {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Image(systemName: "\(number).circle\(number == current ? ".fill" : "")")
                        .foregroundStyle(number == current ? Color.accentColor : .secondary)
                }
            }
            .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(number == current ? .headline : .body)
                    .foregroundStyle(number > current ? .secondary : .primary)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                accessory()
            }
        }
    }
}

// MARK: Suggestion

private struct SuggestionCard: View {
    let model: LiveModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let suggestion = model.suggestion {
                best(suggestion.move, in: suggestion.position)
            } else if model.session.isSuggesting {
                Spacer()
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Thinking…").foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                waiting
            }
            Spacer(minLength: 0)
            if let last = model.lastMove {
                let san = AnalysisText.san(last.move, in: last.position), action = ChessWords.action(last.move, in: last.position)
                Group {
                    if last.position.state.turn == model.player {
                        Text("You played \(san) · \(action)")
                    } else {
                        Text("Oscar played \(san) · \(action)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func best(_ move: Move, in position: Position) -> some View {
        let analysis = model.session.shownAnalysis
        HStack {
            Text("Best move")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            CopyButton(help: "Copy the best line") { model.bestLine }
        }
        Text(verbatim: AnalysisText.san(move, in: position))
            .font(.system(size: 46, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        Text(verbatim: ChessWords.action(move, in: position))
            .font(.title3)
        if let line = analysis?.lines.first {
            Text(verbatim: ChessWords.verdict(line.score, for: model.player))
                .font(.headline)
                .foregroundStyle(verdictColor(line.score))
            Text("\(ChessWords.score(line.score)) for White · depth \(line.depth)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var waiting: some View {
        let (symbol, text) = waitingText
        Spacer()
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(.secondary)
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        Spacer()
    }

    private var waitingText: (String, String) {
        switch model.session.displayedStatus {
        case .ended(let status):
            ("flag.checkered", ChessWords.result(status))
        case .synchronised:
            ("hourglass", String(localized: "Waiting for Oscar"))
        default:
            ("eye", String(localized: "A hint shows once the board is confirmed"))
        }
    }

    private func verdictColor(_ score: UCIWhiteScore) -> Color {
        guard let player = model.player else { return .primary }
        let forPlayer: Int = switch score {
        case .centipawns(let centipawns): player == .white ? centipawns : -centipawns
        case .mate(_, let side): side == player ? 10_000 : -10_000
        }
        // Colour only a clear difference (a pawn or more); an opening edge is not news.
        return forPlayer >= 100 ? .green : forPlayer <= -100 ? .red : .primary
    }
}

private struct LinesCard: View {
    let model: LiveModel

    var body: some View {
        let lines = model.session.shownAnalysis?.lines ?? []
        let position = model.session.tracker?.position
        VStack(alignment: .leading, spacing: 6) {
            Text("Top Lines").font(.headline)
            ForEach(0..<3, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if index < lines.count, let position {
                        Text(verbatim: ChessWords.score(lines[index].score))
                            .font(.system(.callout, design: .monospaced))
                            .frame(width: 64, alignment: .leading)
                        Text(verbatim: AnalysisText.line(Array(lines[index].moves.prefix(8)), from: position))
                            .font(.callout)
                            .lineLimit(2, reservesSpace: true)
                    } else {
                        Text(verbatim: "–").font(.callout).foregroundStyle(.tertiary).frame(width: 64, alignment: .leading)
                        Text(verbatim: " ").font(.callout).lineLimit(2, reservesSpace: true)
                    }
                }
            }
        }
    }
}

private struct MovesCard: View {
    let model: LiveModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Moves").font(.headline)
                Spacer()
                CopyButton(help: "Copy the game as PGN") { model.pgn }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if let tracker = model.session.tracker {
                            if tracker.segments[0].start != .standard {
                                Text("Started from a position you set.").font(.caption).foregroundStyle(.secondary)
                            }
                            if !tracker.earlier.isEmpty {
                                Text("“…” marks moves Nextply didn't see.").font(.caption).foregroundStyle(.secondary)
                            }
                            if tracker.earlier.isEmpty && tracker.moves.isEmpty {
                                Text("No moves yet.").foregroundStyle(.secondary)
                            } else {
                                Text(verbatim: ChessWords.line(tracker.segments))
                                    .font(.callout)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            Text("No moves yet.").foregroundStyle(.secondary)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                }
                .onChange(of: model.session.tracker?.moves.count) {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
        }
    }
}

private struct SettingsSection: View {
    @Bindable var model: LiveModel
    @State private var isExpanded = false

    var body: some View {
        @Bindable var session = model.session
        DisclosureGroup("Settings", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("I play", selection: $session.playerColorChoice) {
                    Text("Automatic").tag(PieceColor?.none)
                    Text("White").tag(PieceColor?.some(.white))
                    Text("Black").tag(PieceColor?.some(.black))
                }
                .help("Automatic: the side whose pieces start at the bottom of the board")
                Picker("Board", selection: $session.orientationChoice) {
                    Text("Automatic").tag(LiveSession.OrientationChoice.automatic)
                    Text("White at the bottom").tag(LiveSession.OrientationChoice.fixed(.whiteAtBottom))
                    Text("Black at the bottom").tag(LiveSession.OrientationChoice.fixed(.blackAtBottom))
                }
                HStack {
                    Button("Learn Pieces Again") { model.session.recalibrate() }
                        .help("Forget the pieces and learn them again from the next starting position")
                    Button("Restart Game") { model.session.restartFromStartingPosition() }
                        .disabled(model.session.tracker == nil)
                        .help("Forget the moves and track again from the starting position")
                }
                Divider()
                Text("Set the position").font(.subheadline.weight(.medium))
                TextField("FEN", text: $model.fenText, axis: .vertical)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(2...3)
                HStack {
                    Button("Use the Board") { model.fillFENFromBoard() }
                        .disabled(model.session.tracker == nil)
                    Button("Set Position") { model.setPositionFromFEN() }
                        .disabled(model.fenText.isEmpty || model.session.tracker == nil)
                    Spacer()
                    CopyButton(help: "Copy the current position as FEN") { model.fen }
                }
                Text("Starts a new record from this position. Check whose move it is and the castling rights: the board doesn't show them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let error = model.fenError {
                    Text(verbatim: error).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(.top, 6)
        }
    }
}

/// A small copy button that shows a tick for a moment after copying.
struct CopyButton: View {
    let help: LocalizedStringKey
    let text: () -> String?
    @State private var copied = false

    var body: some View {
        Button {
            guard let value = text() else { return }
            ChessWords.copy(value)
            copied = true
            Task {
                do {
                    try await Task.sleep(for: .seconds(1.2))
                } catch {
                    return
                }
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .frame(width: 16)
        }
        .buttonStyle(.borderless)
        .help(help)
        .disabled(text() == nil)
    }
}

// MARK: - Capture preview

/// The live frame, with a drag gesture to mark the board region (dashed) and
/// the 8×8 grid of the squares Nextply found in it (green).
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
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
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
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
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

#if DEBUG
private struct RecorderControls: View {
    let capture: ScreenCapture

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Frame Recorder").font(.headline)
            if let recorder = capture.recorder {
                Button("Stop Recording", systemImage: "stop.circle") { capture.stopRecording() }
                Text("\(capture.recordedFrames) frames saved to \(recorder.directory.path(percentEncoded: false))")
                    .font(.caption)
                    .textSelection(.enabled)
            } else {
                Button("Record Board Frames", systemImage: "record.circle") { capture.startRecording() }
                    .disabled(capture.board == nil)
                Text("Debug builds only. Saves the board as PNG files in Fixtures/Recorded, which git ignores.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = capture.recordingError {
                Text(verbatim: error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
#endif
