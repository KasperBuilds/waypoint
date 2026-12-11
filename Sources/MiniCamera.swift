import AVFoundation
import SwiftUI

@MainActor
final class MiniCamera: ObservableObject {
    enum State {
        case idle, starting, live, denied, unavailable
    }

    let session = AVCaptureSession()
    @Published private(set) var state = State.idle
    private let queue = DispatchQueue(label: "com.kasperhong.waypoint.camera")
    private var request = UUID()
    private var pendingStart: DispatchWorkItem?

    func start() {
        guard state != .starting, state != .live else { return }
        let id = UUID()
        request = id
        state = .starting
        Task {
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard request == id else { return }
            guard allowed else { state = .denied; return }
            let session = session
            let work = DispatchWorkItem { [weak self] in
                if session.inputs.isEmpty,
                   let camera = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: camera),
                   session.canAddInput(input) {
                    session.addInput(input)
                }
                if !session.inputs.isEmpty, !session.isRunning { session.startRunning() }
                let active = session.isRunning
                Task { @MainActor [weak self] in
                    guard let self, self.request == id else { return }
                    self.state = active ? .live : .unavailable
                }
            }
            pendingStart = work
            queue.async(execute: work)
        }
    }

    func stop() {
        request = UUID()
        pendingStart?.cancel()
        pendingStart = nil
        guard state != .idle else { return }
        state = .idle
        let session = session
        queue.async(execute: DispatchWorkItem {
            if session.isRunning { session.stopRunning() }
            for input in session.inputs { session.removeInput(input) }
        })
    }
}

struct MiniCameraView: View {
    @ObservedObject var camera: MiniCamera

    var body: some View {
        Group {
            switch camera.state {
            case .live:
                CameraPreview(session: camera.session)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityLabel("Live camera preview")
            case .starting:
                ProgressView("Starting camera…").controlSize(.small)
            case .denied:
                VStack(spacing: 10) {
                    Text("Camera access is off").font(.headline)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        Link("Open Camera Settings", destination: url)
                    }
                    Button("Try Again") { camera.start() }
                }
            case .unavailable:
                VStack(spacing: 10) {
                    Text("No camera available").font(.headline)
                    Button("Try Again") { camera.start() }
                }
            case .idle:
                VStack(spacing: 11) {
                    Image(systemName: "video").font(.system(size: 26)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Button("Start Camera") { camera.start() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.wantsLayer = true
        view.layer = preview
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
