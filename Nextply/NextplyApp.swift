import NextplyKit
import SwiftUI

@main
struct NextplyApp: App {
    @State private var live: LiveModel
    @State private var analysis: AnalysisModel

    init() {
        // Arasan allows one engine per process, so both tabs share it.
        let engine = ArasanUCIEngine()
        _live = State(initialValue: LiveModel(capture: ScreenCapture(), engine: engine))
        _analysis = State(initialValue: AnalysisModel(engine: engine))
    }

    var body: some Scene {
        Window("Nextply", id: "main") {
            TabView {
                Tab("Live", systemImage: "macwindow.badge.plus") {
                    LiveView(model: live)
                }
                Tab("Analysis", systemImage: "checkerboard.rectangle") {
                    AnalysisView(model: analysis)
                }
            }
            .frame(minWidth: 900, minHeight: 640)
        }
    }
}
