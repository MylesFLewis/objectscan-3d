import SwiftUI
import RealityKit
import AVFoundation

enum ReconstructionProfile: String, CaseIterable, Identifiable {
    case standard = "Standard"
    case enhanced = "Enhanced"
    var id: String { rawValue }
    var explanation: String {
        self == .standard ? "Default feature detection." : "More sensitive feature detection for challenging surfaces; may take longer."
    }
}

enum ScanMode: String, Identifiable {
    case guided, freeform
    var id: String { rawValue }
    var title: String { self == .guided ? "Guided object scan" : "Freeform area scan" }
}

@MainActor
final class ScanController: ObservableObject {
    @Published var capture: ObjectCaptureSession?
    @Published var phase = "Preparing camera…"
    @Published var progress: Double = 0
    @Published var model: URL?
    @Published var error: String?
    @Published var reconstructing = false
    let profile: ReconstructionProfile
    @Published var photoCount = 0
    @Published var passComplete = false
    @Published var pass = 1
    @Published var canCapturePhoto = false
    let mode: ScanMode

    init(mode: ScanMode = .guided, profile: ReconstructionProfile = .standard) { self.mode = mode; self.profile = profile }
    private var folder: URL?
    private var images: URL?
    private var photogrammetry: PhotogrammetrySession?
    private var cancelled = false

    func prepare() async {
        guard capture == nil, !cancelled else { return }
        if mode == .freeform {
            guard #available(iOS 18.0, *) else {
                error = "Freeform scanning requires iOS 18 or later."
                return
            }
        }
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
            phase = mode == .guided ? "Position the object inside the guide." : "Aim at the surface you want to scan."
        } catch { self.error = error.localizedDescription }
    }

    func observe(_ session: ObjectCaptureSession) async {
        for await state in session.stateUpdates {
            guard !Task.isCancelled, !cancelled else { return }
            switch state {
            case .ready: phase = mode == .guided ? "Position the object and tap Detect." : "Aim at the surface and tap Start scanning."
            case .detecting: phase = "Adjust the bounding box, then tap Start."
            case .capturing: phase = mode == .guided ? "Move slowly around the object. Capture all sides." : "Move slowly across the accessible surfaces with overlapping views."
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
        let started = Date()
        reconstructing = true
        phase = "Reconstructing model on iPhone…"
        defer { reconstructing = false }
        let destination = folder.appendingPathComponent("model.usdz")
        do {
            var configuration = PhotogrammetrySession.Configuration()
            if profile == .enhanced { configuration.featureSensitivity = .high }
            let session = try PhotogrammetrySession(input: images, configuration: configuration)
            photogrammetry = session
            try session.process(requests: [.modelFile(url: destination, detail: .reduced)])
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
                    let metadata: [String: String] = ["Photos": String(photoCount), "Profile": profile.rawValue, "Processing seconds": String(Int(Date().timeIntervalSince(started)))]
                    if let data = try? JSONEncoder().encode(metadata) { try? data.write(to: folder.appendingPathComponent("scan-metadata.json"), options: .atomic) }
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
        canCapturePhoto = capture.canRequestImageCapture
    }

    func nextPass() {
        guard mode == .guided, let capture, case .capturing = capture.state, capture.userCompletedScanPass else { return }
        capture.beginNewScanPass()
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
    @StateObject private var controller: ScanController
    private let mode: ScanMode
    @State private var confirmEarlyFinish = false

    init(mode: ScanMode = .guided, profile: ReconstructionProfile = .standard) {
        self.mode = mode
        _controller = StateObject(wrappedValue: ScanController(mode: mode, profile: profile))
    }
    @State private var showDetails = false
    @State private var returnToLibrary = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button(controller.model == nil ? "Cancel" : "Done") {
                    controller.cancel()
                    dismiss()
                }
                Spacer()
                Text(mode.title).font(.headline)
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
                    .sheet(isPresented: $showDetails, onDismiss: {
                        if returnToLibrary { dismiss() }
                    }) {
                        NavigationStack {
                            ScanDetail(url: model, allowDelete: false)
                                .toolbar {
                                    ToolbarItem(placement: .topBarLeading) {
                                        Button { showDetails = false } label: {
                                            Label("Back", systemImage: "chevron.left")
                                        }
                                    }
                                    ToolbarItem(placement: .topBarTrailing) {
                                        Button("Done") {
                                            returnToLibrary = true
                                            showDetails = false
                                        }
                                    }
                                }
                        }
                    }
                Spacer()
            } else if controller.reconstructing {
                Spacer()
                ProgressView(value: controller.progress)
                Text("\(Int(controller.progress * 100))%")
                Text(controller.phase).multilineTextAlignment(.center)
                Text(controller.profile.rawValue + " reconstruction").font(.caption).foregroundStyle(.secondary)
                Text("Keep the app open until processing finishes.").font(.footnote)
                Spacer()
            } else if let session = controller.capture {
                capturePreview(session)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(controller.phase).font(.subheadline).multilineTextAlignment(.center)
                if case .capturing = session.state {
                    if mode == .guided {
                        Text("Pass \(controller.pass) · \(controller.photoCount) photos").font(.caption)
                        if controller.passComplete { Text("Pass complete — change elevation for the next pass.").font(.caption).foregroundStyle(.green) }
                    } else {
                        Text("\(controller.photoCount) photos · No full orbit required").font(.caption)
                        if controller.photoCount < 20 {
                            Text("Keep capturing overlapping views. More photos may improve reconstruction.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                    }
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
        .confirmationDialog("Finish with limited photos?", isPresented: $confirmEarlyFinish, titleVisibility: .visible) {
            Button("Finish anyway") { if let session = controller.capture, case .capturing = session.state { session.finish() } }
            Button("Keep scanning", role: .cancel) { }
        } message: {
            Text("Fewer than 20 photos may not provide enough overlapping views. Reconstruction may fail or leave missing surfaces.")
        }
    }

    @ViewBuilder
    private func capturePreview(_ session: ObjectCaptureSession) -> some View {
        if #available(iOS 18.0, *), mode == .freeform {
            ObjectCaptureView(session: session).hideObjectReticle()
        } else {
            ObjectCaptureView(session: session)
        }
    }

    @ViewBuilder
    private func controls(_ session: ObjectCaptureSession) -> some View {
        switch session.state {
        case .ready:
            if mode == .freeform {
                if #available(iOS 18.0, *) {
                    Button("Start scanning") { session.startCapturing() }.buttonStyle(.borderedProminent)
                }
            } else {
                Button("Detect object") { _ = session.startDetecting() }.buttonStyle(.borderedProminent)
            }
        case .detecting:
            Button("Start scanning") { session.startCapturing() }
                .buttonStyle(.borderedProminent)
        case .capturing:
            HStack {
                if mode == .guided {
                    Button("Next pass") { controller.nextPass() }.buttonStyle(.bordered).disabled(!controller.passComplete)
                } else {
                    Button { session.requestImageCapture() } label: {
                        Label("Photo", systemImage: "camera")
                    }.buttonStyle(.bordered).disabled(!controller.canCapturePhoto)
                }
                Button("Finish scan") {
                    if mode == .freeform && session.numberOfShotsTaken < 20 { confirmEarlyFinish = true }
                    else { session.finish() }
                }.buttonStyle(.borderedProminent).disabled(mode == .freeform && controller.photoCount == 0)
            }
        default:
            ProgressView()
        }
    }
}
