import ImageIO
import NextplyKit
import SwiftUI

@main
struct NextplyApp: App {
    enum Section: Hashable {
        case live
        case analysis
    }

    @State private var live: LiveModel
    @State private var analysis: AnalysisModel
    @State private var section = Section.live

    init() {
        // Arasan allows one engine per process, so both tabs share it.
        let engine = ArasanUCIEngine()
        _live = State(initialValue: LiveModel(capture: ScreenCapture(), engine: engine))
        _analysis = State(initialValue: AnalysisModel(engine: engine))
#if DEBUG
        _section = State(initialValue: Self.demoSection)
#endif
    }

    var body: some Scene {
        Window("Nextply", id: "main") {
            TabView(selection: $section) {
                Tab("Live", systemImage: "macwindow.badge.plus", value: Section.live) {
                    LiveView(model: live)
                }
                Tab("Analysis", systemImage: "checkerboard.rectangle", value: Section.analysis) {
                    AnalysisView(model: analysis)
                }
            }
            .frame(minWidth: 700, minHeight: 560)
#if DEBUG
            .task { startDemo() }
            .preferredColorScheme(Self.demoColorScheme)
#endif
        }
        .defaultSize(width: 960, height: 900)
        .commands {
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Position (FEN)") { copy(live.fen, analysis.fen) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy Game (PGN)") { copy(live.pgn, analysis.pgn) }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                Button("Copy Best Line") { copy(live.bestLine, analysis.bestLine) }
                    .keyboardShortcut("c", modifiers: [.command, .control])
            }
        }
    }

    /// Copies the Live tab's or the Analysis tab's text, whichever tab is shown.
    private func copy(_ liveText: String?, _ analysisText: String?) {
        guard let text = section == .live ? liveText : analysisText else { return }
        ChessWords.copy(text)
    }

#if DEBUG
    /// Debug builds only: `-NextplyDemoAppearance light|dark` overrides the system appearance.
    private static var demoColorScheme: ColorScheme? {
        switch UserDefaults.standard.string(forKey: "NextplyDemoAppearance") {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    /// Debug builds only: `-NextplyDemoTab analysis` opens the Analysis tab.
    private static var demoSection: Section {
        UserDefaults.standard.string(forKey: "NextplyDemoTab") == "analysis" ? .analysis : .live
    }

    /// Debug builds only, for checking the Live tab without the system picker:
    /// `-NextplyDemoFrames a.png,b.png` plays those window images as a capture (each
    /// for `-NextplyDemoInterval` seconds, default 3), `-NextplyDemoRegion x,y,w,h`
    /// marks the board (fractions of the image), and `-NextplyDemoPlayer white|black`
    /// sets the user's side.
    private func startDemo() {
        let defaults = UserDefaults.standard
        guard let paths = defaults.string(forKey: "NextplyDemoFrames") else { return }
        let frames = paths.split(separator: ",").map { path -> CGImage in
            let source = CGImageSourceCreateWithURL(URL(filePath: String(path)) as CFURL, nil)!
            return CGImageSourceCreateImageAtIndex(source, 0, nil)!
        }
        let region = defaults.string(forKey: "NextplyDemoRegion").map { text in
            let values = text.split(separator: ",").map { CGFloat(Double($0)!) }
            return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        }
        switch defaults.string(forKey: "NextplyDemoPlayer") {
        case "white": live.session.playerColorChoice = .white
        case "black": live.session.playerColorChoice = .black
        default: break
        }
        let interval = defaults.double(forKey: "NextplyDemoInterval")
        live.capture.startDemo(frames: frames, interval: .seconds(interval > 0 ? interval : 3), region: region)
    }
#endif
}
