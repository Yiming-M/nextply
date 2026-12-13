import SwiftUI

/// Capture probe: choose a window, mark the board on the live preview, and see
/// the cropped board update live. Piece recognition is not part of this stage.
struct CaptureView: View {
    @Bindable var capture: ScreenCapture

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controls
            if let frame = capture.frame {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Drag on the preview around the board's 8×8 squares (not the coordinates).")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        FramePreview(frame: frame, region: $capture.boardRegion, isLocked: isRecording)
                    }
                    .frame(maxWidth: .infinity)
                    boardColumn
                        .frame(width: 320)
                }
            } else {
                ContentUnavailableView(
                    "No capture",
                    systemImage: "rectangle.dashed",
                    description: Text("Choose the browser window that shows the chessboard. Nextply receives video only, about 10 frames a second, and keeps frames in memory only. \(Self.recordingNote)")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button(capture.state == .capturing ? "Change Window…" : "Choose Window…", systemImage: "macwindow") {
                capture.chooseSource()
            }
            Button("Stop", systemImage: "stop.fill") {
                Task { await capture.stop() }
            }
            .disabled(capture.state != .capturing)
            Spacer()
            Text(status).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var status: String {
        var parts: [String]
        switch capture.state {
        case .idle: parts = ["Not capturing"]
        case .choosing: parts = ["Choosing a window…"]
        case .capturing: parts = ["Capturing"]
        case .failed(let message): parts = [message]
        }
        if let frame = capture.frame {
            parts.append("\(frame.width)×\(frame.height) px")
            parts.append("\(Int(capture.framesPerSecond)) frames/s")
        }
        parts.append("\(capture.framesReceived) frames")
        parts.append("\(capture.framesAfterStop) after Stop")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var boardColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Board region (live)").font(.headline)
            if let board = capture.board {
                Image(decorative: board, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay { SquareGrid().stroke(.green.opacity(0.8), lineWidth: 1) }
                Text("\(board.width)×\(board.height) px; the grid should match the squares.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No region selected.").foregroundStyle(.secondary)
            }
#if DEBUG
            recorderControls
#endif
        }
    }

#if DEBUG
    private static let recordingNote = "This Debug build can also save board frames when you press Record."
    private var isRecording: Bool { capture.recorder != nil }

    @ViewBuilder private var recorderControls: some View {
        Divider()
        Text("Frame recorder (Debug builds only)").font(.headline)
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
#else
    private static let recordingNote = ""
    private var isRecording: Bool { false }
#endif
}

/// The live frame, with a drag gesture to mark the board region.
private struct FramePreview: View {
    let frame: CGImage
    @Binding var region: CGRect?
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
                                .stroke(.green, lineWidth: 2)
                                .frame(width: region.width * geometry.size.width, height: region.height * geometry.size.height)
                                .offset(x: region.minX * geometry.size.width, y: region.minY * geometry.size.height)
                                .allowsHitTesting(false)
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

/// An 8×8 grid drawn over the cropped board to check the region lines up with the squares.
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
