import SwiftUI
import RealityKit
import AVFoundation

@MainActor
final class ScanController: ObservableObject {
    @Published var capture: ObjectCaptureSession?
    @Published var phase = "Preparing camera…"
    @Published var progress: Double = 0
    @Published var model: URL?
    @Published var error: String?
    @Published var reconstructing = false
    @Published var quality: PhotogrammetrySession.Request.Detail = .reduced
    @Published var photoCount = 0
    @Published var passComplete = false
    @Published var pass = 1
    private var folder: URL?
    private var images: URL?
    private var photogrammetry: PhotogrammetrySession?
    private var cancelled = false

    func prepare() async {
        guard capture == nil, !cancelled else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            error = "Camera permission is required. Enable it in Settings."
            return
        }
        guard !cancelled else { return }
        do {
            let name = "Scan-" + UUID().uuidString
            let root = URL.documentsDirectory.appendingPathComponent("Scans", isDirectory: true)
            let dir = root.appendingPathComponent(name, isDirectory: true)
            let input = dir.appendingPathComponent("Images", isDirectory: true)
            try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
            folder = dir
            images = input
            let session = ObjectCaptureSession()
            capture = session
            session.start(imagesDirectory: input)
            phase = "Position the object inside the guide."
        } catch { self.error = error.localizedDescription }
    }

    func observe(_ session: ObjectCaptureSession) async {
        for await state in session.stateUpdates {
            guard !Task.isCancelled, !cancelled else { return }
            switch state {
            case .ready: phase = "Position the object and tap Detect."
            case .detecting: phase = "Adjust the bounding box, then tap Start."
            case .capturing: phase = "Move slowly around the object. Capture all sides."
            case .finishing: phase = "Saving photographs…"
            case .completed:
                await reconstruct()
                return
            case .failed(let failure):
                error = failure.localizedDescription
                return
            default: break
            }
        }
    }

    private func reconstruct() async {
        guard !cancelled, !reconstructing, let images, let folder else { return }
        reconstructing = true
        phase = "Reconstructing model on iPhone…"
        defer { reconstructing = false }
        let destination = folder.appendingPathComponent("model.usdz")
        do {
            let session = try PhotogrammetrySession(input: images)
            photogrammetry = session
            try session.process(requests: [.modelFile(url: destination, detail: quality)])
            for try await output in session.outputs {
                guard !cancelled, !Task.isCancelled else { session.cancel(); return }
                switch output {
                case .requestProgress(_, let fraction):
                    progress = fraction
                case .requestError(_, let failure):
                    error = failure.localizedDescription
                    return
                case .processingComplete:
                    guard FileManager.default.fileExists(atPath: destination.path) else {
                        error = "Reconstruction completed without a model."
                        return
                    }
                    model = destination
                    phase = "Scan complete"
                    return
                default: break
                }
            }
            if !cancelled && model == nil { error = "Reconstruction ended before a model was saved." }
        } catch {
            if !cancelled { self.error = error.localizedDescription }
        }
    }

    func updateCaptureStatus() {
        guard let capture else { return }
        photoCount = capture.numberOfShotsTaken
        passComplete = capture.userCompletedScanPass
    }

    func nextPass() {
        capture?.beginNewScanPass()
        pass += 1
        passComplete = false
    }

    func cancel() {
        cancelled = true
        if reconstructing { photogrammetry?.cancel() }
        else if model == nil { capture?.cancel() }
    }
}

struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = ScanController()
    @State private var showDetails = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button(controller.model == nil ? "Cancel" : "Done") {
                    controller.cancel()
                    dismiss()
                }
                Spacer()
                Text("New Scan").font(.headline)
                Spacer()
            }.padding(.horizontal)
            if let error = controller.error {
                ContentUnavailableView("Scan failed", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if let model = controller.model {
                Spacer()
                Image(systemName: "checkmark.circle.fill").font(.system(size: 36)).foregroundStyle(.green)
                Text("Scan saved").font(.headline)
                Text(ScanInfo.summary(model)).font(.caption).foregroundStyle(.secondary)
                Button("View model") { showDetails = true }.buttonStyle(.borderedProminent).controlSize(.regular)
                ShareLink(item: model) { Label("Export USDZ", systemImage: "square.and.arrow.up") }.buttonStyle(.bordered).controlSize(.regular)
                    .sheet(isPresented: $showDetails) { NavigationStack { ScanDetail(url: model, allowDelete: false) } }
                Spacer()
            } else if controller.reconstructing {
                Spacer()
                ProgressView(value: controller.progress)
                Text("\(Int(controller.progress * 100))%")
                Text(controller.phase).multilineTextAlignment(.center)
                Text("Keep the app open until processing finishes.").font(.footnote)
                Spacer()
            } else if let session = controller.capture {
                ObjectCaptureView(session: session)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(controller.phase).font(.subheadline).multilineTextAlignment(.center)
                if case .capturing = session.state {
                    Text("Pass \(controller.pass) · \(controller.photoCount) photos").font(.caption)
                    if controller.passComplete { Text("Pass complete — change elevation for the next pass.").font(.caption).foregroundStyle(.green) }
                }
                controls(session)
            } else {
                Spacer()
                ProgressView(controller.phase)
                Spacer()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await controller.prepare() }
        .task {
            while !Task.isCancelled {
                controller.updateCaptureStatus()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        .task(id: controller.capture != nil) {
            if let session = controller.capture { await controller.observe(session) }
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private func controls(_ session: ObjectCaptureSession) -> some View {
        switch session.state {
        case .ready:
            Button("Detect object") { _ = session.startDetecting() }
                .buttonStyle(.borderedProminent)
        case .detecting:
            Button("Start scanning") { session.startCapturing() }
                .buttonStyle(.borderedProminent)
        case .capturing:
            HStack {
                Button("Next pass") { controller.nextPass() }.buttonStyle(.bordered).disabled(!controller.passComplete)
                Button("Finish scan") { session.finish() }.buttonStyle(.borderedProminent)
            }
        default:
            ProgressView()
        }
    }
}
