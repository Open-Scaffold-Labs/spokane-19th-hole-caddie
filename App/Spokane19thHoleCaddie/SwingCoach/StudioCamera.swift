@preconcurrency import AVFoundation
import AVKit
import SwiftUI
import SpokaneGolfCore

/// Configuration, recording and teardown are serialized. The only input is the rear video camera.
private final class StudioCapture: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "golf.studio.capture", qos: .userInitiated)
    private var closed = false
    private var completion: (@MainActor @Sendable (URL?) -> Void)?

    func prepare(_ finished: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard !closed else { return }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { Task { @MainActor in finished(false) }; return }
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            session.addInput(input)
            guard session.canAddOutput(movie) else {
                session.commitConfiguration()
                Task { @MainActor in finished(false) }
                return
            }
            session.addOutput(movie)
            movie.maxRecordedDuration = CMTime(seconds: 15, preferredTimescale: 600)
            session.commitConfiguration()
            session.startRunning()
            let running = session.isRunning
            Task { @MainActor in finished(running) }
        }
    }

    func begin(angle: CGFloat, completion: @escaping @MainActor @Sendable (URL?) -> Void) {
        queue.async { [self] in
            guard !closed, session.isRunning, !movie.isRecording, let connection = movie.connection(with: .video)
            else { Task { @MainActor in completion(nil) }; return }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            self.completion = completion
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("swing-\(UUID().uuidString).mov")
            movie.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stop(close: Bool = false) {
        queue.async { [self] in
            if close { closed = true; completion = nil }
            if movie.isRecording { movie.stopRecording() }
            if close && session.isRunning { session.stopRunning() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        let completed = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        let success = error == nil || completed == true
        queue.async { [self] in
            let action = completion
            completion = nil
            if !success || closed || action == nil { try? FileManager.default.removeItem(at: url) }
            if !closed, let action { Task { @MainActor in action(success ? url : nil) } }
        }
    }
}

private struct StudioPreview: UIViewRepresentable {
    let camera: StudioCapture
    let ready: Bool
    @Binding var angle: CGFloat

    final class Monitor: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var rotation: AVCaptureDevice.RotationCoordinator?
        var previewObservation: NSKeyValueObservation?
        var captureObservation: NSKeyValueObservation?
    }

    func makeUIView(context: Context) -> Monitor {
        let view = Monitor()
        view.preview.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: Monitor, context: Context) {
        guard ready, view.rotation == nil, let device = (camera.session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        view.preview.session = camera.session
        let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: view.preview)
        view.rotation = rotation
        view.previewObservation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak view] coordinator, _ in
            let value = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor in
                if let connection = view?.preview.connection, connection.isVideoRotationAngleSupported(value) {
                    connection.videoRotationAngle = value
                }
            }
        }
        let updateAngle: @MainActor @Sendable (CGFloat) -> Void = { angle = $0 }
        view.captureObservation = rotation.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { coordinator, _ in
            let value = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor in updateAngle(value) }
        }
    }
}

/// The capture session stays alive when the viewfinder moves between layouts.
struct StudioCamera: View {
    let coach: SwingCoachModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera = StudioCapture()
    @State private var ready = false
    @State private var message: String?
    @State private var counting = 0
    @State private var recording = false
    @State private var stopping = false
    @State private var angle: CGFloat = 90
    @State private var countdown: Task<Void, Never>?
    @State private var accessoryAvailable = false
    @State private var accessory = true

    private var status: String {
        if stopping { return "Saving" }
        if recording { return "Recording" }
        if counting > 0 { return String(counting) }
        return ready ? "Ready" : "Camera"
    }

    private var heading: some View {
        HStack {
            Button("Cancel") { coach.showCamera = false }
                .frame(minWidth: 44, minHeight: 44)
            Spacer()
            if recording {
                Circle().fill(Color.red).frame(width: 10, height: 10)
            }
            Text(status).font(.headline)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18).padding(.vertical, 6)
        .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var viewfinder: some View {
        ZStack {
            StudioPreview(camera: camera, ready: ready, angle: $angle)
            if counting > 0 { Text(status).font(.system(size: 88, weight: .bold)).shadow(radius: 8) }
            if let message { Text(message).multilineTextAlignment(.center).padding() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .clipped()
    }

    private var recordingControls: some View {
        VStack(spacing: 12) {
            if accessoryAvailable {
                Toggle("Show countdown on outer display", isOn: $accessory)
            }
            Text("Keep the whole club in frame  ·  15 s  ·  Silent")
                .font(.footnote).multilineTextAlignment(.center)
            Button {
                if recording {
                    stopping = true
                    camera.stop()
                } else if counting > 0 {
                    countdown?.cancel()
                    counting = 0
                } else {
                    startCountdown()
                }
            } label: {
                Label(recording ? "Stop and analyze" : counting > 0 ? "Cancel countdown" : "Record after 3 seconds",
                      systemImage: recording ? "stop.circle.fill" : "record.circle")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(recording ? Color.white : Color.filmBlack)
                    .background(recording ? YardageBook.now : Color.filmGreen, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!ready || stopping)
            .opacity(ready ? 1 : 0.5)
            .accessibilityIdentifier("studio.capture")
        }
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    var body: some View {
        GeometryReader { g in
            let mode = DuoLayoutRules.layoutMode(
                forWindowWidth: Double(g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing),
                trailingSafeInset: Double(g.safeAreaInsets.trailing), leadingSafeInset: Double(g.safeAreaInsets.leading))
            if case let .twoPane(left,_,right) = mode, g.size.height >= 540 {
                HStack(spacing: 0) {
                    viewfinder.frame(width: CGFloat(left.width))
                    Color.clear.frame(width: CGFloat(right.minX-left.maxX))
                    VStack {
                        heading
                        Spacer(minLength: 8)
                        Text("Leave room for the club").font(.title2.bold()).padding(.horizontal,18)
                        Text("Check your feet and the top of the swing. Step back into position during the countdown.")
                            .foregroundStyle(Color.filmGrey).padding(.horizontal,18)
                        Spacer(minLength: 8)
                        recordingControls
                    }
                    .frame(width: CGFloat(right.width))
                    .background(Color.filmBlack)
                }
            } else {
                ZStack {
                    viewfinder
                    VStack(spacing: 0) {
                        heading
                        Spacer(minLength: 0)
                        recordingControls
                            .padding(.top,12)
                            .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .tint(.filmGreen)
        .background(Color.black.ignoresSafeArea())
        .sceneAccessory {
            CameraCaptureAccessory(isEnabled: $accessory) {
                VStack {
                    Text(status).font(.system(size: 66, weight: .bold)).minimumScaleFactor(0.4)
                    Text(recording ? "Swing when ready" : "Keep your whole swing in frame")
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(recording ? YardageBook.now : YardageBook.arrived).foregroundStyle(.white)
            }
            .onAvailabilityChange { accessoryAvailable = $0 }
        }
        .task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                message = "Camera access is off. Enable it in Settings or cancel to import a video."
                return
            }
            guard !Task.isCancelled else { return }
            camera.prepare { success in
                ready = success
                if !success { message = "No camera available. Cancel to import a video." }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { coach.showCamera = false }
        }
        .onDisappear { countdown?.cancel(); camera.stop(close: true) }
    }

    private func startCountdown() {
        countdown = Task { @MainActor in
            for n in (1...3).reversed() {
                counting = n
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard coach.showCamera, !Task.isCancelled else { return }
            counting = 0
            recording = true
            camera.begin(angle: angle) { url in
                guard coach.showCamera else {
                    if let url { try? FileManager.default.removeItem(at: url) }
                    return
                }
                recording = false
                stopping = false
                if let url { coach.recorded(url) }
                else { message = "Recording failed. Check storage and try again." }
            }
        }
    }
}
