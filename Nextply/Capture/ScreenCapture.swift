import CoreImage
import Observation
import os
import ScreenCaptureKit
import Synchronization

/// Captures one window (or display) chosen in the system content-sharing
/// picker. Video only, about 10 frames per second, newest frame wins.
@MainActor
@Observable
final class ScreenCapture {
    enum State: Equatable {
        case idle
        case choosing
        case capturing
        case failed(String)
    }

    private(set) var state = State.idle
    /// The newest complete frame. Held in memory only.
    private(set) var frame: CGImage?
    private(set) var framesReceived = 0
    private(set) var framesPerSecond = 0.0
    /// Frames that arrived after Stop was pressed; Stop works if this stays 0.
    private(set) var framesAfterStop = 0
    /// The board region, as a fraction of the frame (origin at the top left).
    var boardRegion: CGRect?
    /// Called with the board region of every new frame.
    var onBoard: ((CGImage) -> Void)?
    /// Called when the capture stops, whether by Stop or by the system.
    var onStop: (() -> Void)?

#if DEBUG
    /// Debug-only frame recorder for replay fixtures; see `FrameRecorder`.
    private(set) var recorder: FrameRecorder?
    private(set) var recordedFrames = 0
    private(set) var recordingError: String?
#endif

    private var stream: SCStream?
    private var receiver: FrameReceiver?
    private var pickerObserver: PickerObserver?
    private var recentFrameTimes: [ContinuousClock.Instant] = []
    private let log = Logger(subsystem: "io.github.yiming-m.nextply", category: "capture")

    /// The board region cut out of the newest frame.
    var board: CGImage? {
        guard let frame, let boardRegion else { return nil }
        let rect = CGRect(
            x: boardRegion.minX * CGFloat(frame.width),
            y: boardRegion.minY * CGFloat(frame.height),
            width: boardRegion.width * CGFloat(frame.width),
            height: boardRegion.height * CGFloat(frame.height)
        ).integral
        return frame.cropping(to: rect)
    }

    func chooseSource() {
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
        // Never offer Nextply itself: capturing its own board would feed back into analysis.
        if let bundleID = Bundle.main.bundleIdentifier {
            configuration.excludedBundleIDs = [bundleID]
        }
        picker.defaultConfiguration = configuration
        picker.maximumStreamCount = 1
        if pickerObserver == nil {
            let observer = PickerObserver(capture: self)
            picker.add(observer)
            pickerObserver = observer
        }
        picker.isActive = true
        state = .choosing
        if let stream {
            picker.present(for: stream)
        } else {
            picker.present()
        }
    }

    func stop() async {
        onStop?()
#if DEBUG
        stopRecording()
        demo?.cancel()
        demo = nil
#endif
        let stream = self.stream
        self.stream = nil
        releasePicker()
        frame = nil
        framesPerSecond = 0
        recentFrameTimes = []
        state = .idle
        guard let stream else { return }
        do {
            try await stream.stopCapture()
            log.info("Capture stopped after \(self.framesReceived) frames")
        } catch {
            state = .failed(String(localized: "Couldn't stop capture: \(error.localizedDescription)"))
        }
        // From here on the stream must deliver nothing; the receiver counts anything that still arrives.
        receiver?.captureEnded.store(true, ordering: .sequentiallyConsistent)
    }

    // MARK: Picker and stream events

    fileprivate func pickerChose(_ filter: SCContentFilter) async {
        if let stream {
            do {
                try await stream.updateContentFilter(filter)
                state = .capturing
            } catch {
                await fail(String(localized: "Couldn't switch windows: \(error.localizedDescription)"))
            }
            return
        }
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        configuration.queueDepth = 3
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.capturesAudio = false

        let receiver = FrameReceiver(
            deliver: { [weak self] frame in self?.receive(frame) },
            lateFrame: { [weak self] in self?.framesAfterStop += 1 },
            endedBySystem: { [weak self] message in
                guard let self, self.stream != nil else { return }
                Task { await self.fail(String(localized: "Capture ended: \(message)")) }
            }
        )
        let stream = SCStream(filter: filter, configuration: configuration, delegate: receiver)
        do {
            try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.queue)
            self.stream = stream
            self.receiver = receiver
            framesReceived = 0
            framesAfterStop = 0
            try await stream.startCapture()
            state = .capturing
            log.info("Capture started, \(configuration.width)x\(configuration.height) px")
        } catch {
            await fail(String(localized: "Couldn't start capture: \(error.localizedDescription)"))
        }
    }

    fileprivate func pickerCancelled() {
        if state == .choosing {
            state = stream == nil ? .idle : .capturing
        }
        if stream == nil {
            releasePicker()
        }
    }

    fileprivate func fail(_ message: String) async {
        await stop()
        state = .failed(message)
    }

    private func receive(_ frame: CGImage) {
        guard isRunning else { return }
        self.frame = frame
        framesReceived += 1
        let now = ContinuousClock.now
        recentFrameTimes.append(now)
        recentFrameTimes.removeAll { $0 < now - .seconds(1) }
        framesPerSecond = Double(recentFrameTimes.count)
        guard let board else { return }
        onBoard?(board)
#if DEBUG
        if let recorder {
            recorder.record(board) { [weak self] result in
                Task { @MainActor in
                    switch result {
                    case .success(let count): self?.recordedFrames = count
                    case .failure(let error): self?.recordingError = error.localizedDescription
                    }
                }
            }
        }
#endif
    }

#if DEBUG
    private var demo: Task<Void, Never>?
    private var isRunning: Bool { stream != nil || demo != nil }

    /// Debug builds only: plays still images as if they were captured from a window,
    /// ten times a second, each for `interval` and the last one until Stop, so the
    /// Live tab can be checked without the system picker.
    func startDemo(frames: [CGImage], interval: Duration, region: CGRect?) {
        boardRegion = region
        state = .capturing
        let started = ContinuousClock.now
        demo = Task { [weak self] in
            while true {
                guard let self else { return }
                let index = min(frames.count - 1, Int(started.duration(to: .now) / interval))
                receive(frames[index])
                do {
                    try await Task.sleep(for: .milliseconds(100))
                } catch {
                    return
                }
            }
        }
    }

    func startRecording() {
        guard let frame, let boardRegion else { return }
        do {
            recorder = try FrameRecorder(sourceWidth: frame.width, sourceHeight: frame.height, boardRegion: boardRegion)
            recordedFrames = 0
            recordingError = nil
        } catch {
            recordingError = error.localizedDescription
        }
    }

    func stopRecording() {
        recorder = nil
    }
#endif

#if !DEBUG
    private var isRunning: Bool { stream != nil }
#endif

    private func releasePicker() {
        let picker = SCContentSharingPicker.shared
        if let pickerObserver {
            picker.remove(pickerObserver)
        }
        pickerObserver = nil
        picker.isActive = false
    }
}

/// Converts sample buffers to images on a background queue and hands only the
/// newest one to the main actor, so frames never pile up.
private final class FrameReceiver: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let queue = DispatchQueue(label: "io.github.yiming-m.nextply.capture")
    /// Set once `stopCapture()` has returned.
    let captureEnded = Atomic<Bool>(false)
    private let deliver: @MainActor (CGImage) -> Void
    private let lateFrame: @MainActor () -> Void
    private let endedBySystem: @MainActor (String) -> Void
    private let newest = Mutex<CGImage?>(nil)
    private let context = CIContext()

    init(
        deliver: @escaping @MainActor (CGImage) -> Void,
        lateFrame: @escaping @MainActor () -> Void,
        endedBySystem: @escaping @MainActor (String) -> Void
    ) {
        self.deliver = deliver
        self.lateFrame = lateFrame
        self.endedBySystem = endedBySystem
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if captureEnded.load(ordering: .sequentiallyConsistent) {
            Task { @MainActor in self.lateFrame() }
            return
        }
        guard type == .screen, sampleBuffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]])?.first,
              let status = (info[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)),
              status == .complete,
              let pixelBuffer = sampleBuffer.imageBuffer
        else { return }
        // Render a copy: the pixel buffer is recycled by the stream.
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let frame = context.createCGImage(image, from: image.extent) else { return }
        let wasEmpty = newest.withLock { slot in
            defer { slot = frame }
            return slot == nil
        }
        guard wasEmpty else { return }
        Task { @MainActor in
            if let frame = self.newest.withLock({ slot in defer { slot = nil }; return slot }) {
                self.deliver(frame)
            }
        }
    }

    /// Called when the system ends the capture, for example from the menu bar or when the window closes.
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.endedBySystem(message) }
    }
}

private final class PickerObserver: NSObject, SCContentSharingPickerObserver, Sendable {
    private weak let capture: ScreenCapture?

    init(capture: ScreenCapture) {
        self.capture = capture
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        // The picker hands over the filter and does not touch it again.
        nonisolated(unsafe) let chosen = filter
        Task { @MainActor in await self.capture?.pickerChose(chosen) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.capture?.pickerCancelled() }
    }

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor in await self.capture?.fail(String(localized: "The window picker failed: \(error.localizedDescription)")) }
    }
}
