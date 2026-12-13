import NextplyKit
import SwiftUI

@main
struct NextplyApp: App {
    // Arasan allows one engine per process, so the app has exactly one.
    @State private var analysis = AnalysisModel(engine: ArasanUCIEngine())
    @State private var capture = ScreenCapture()

    var body: some Scene {
        Window("Nextply", id: "main") {
            TabView {
                Tab("Analysis", systemImage: "checkerboard.rectangle") {
                    AnalysisView(model: analysis)
                }
                Tab("Capture", systemImage: "macwindow.badge.plus") {
                    CaptureView(capture: capture)
                }
            }
            .frame(minWidth: 860, minHeight: 620)
        }
    }
}
