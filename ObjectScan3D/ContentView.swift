import SwiftUI
import RealityKit
import QuickLookThumbnailing

struct ContentView: View {
    @State private var scanMode: ScanMode?
    @State private var profile: ReconstructionProfile = .standard
    @State private var models: [URL] = []
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { scanMode = .guided } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Guided object scan", systemImage: "camera.viewfinder")
                            Text("Freestanding objects · full coverage").font(.caption).foregroundStyle(.secondary)
                        }
                    }.disabled(!ObjectCaptureSession.isSupported || !PhotogrammetrySession.isSupported)
                    if #available(iOS 18.0, *) {
                        Button { scanMode = .freeform } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Freeform area scan", systemImage: "viewfinder")
                                Text("Mounted parts and surfaces · no full orbit").font(.caption).foregroundStyle(.secondary)
                            }
                        }.disabled(!ObjectCaptureSession.isSupported || !PhotogrammetrySession.isSupported)
                    } else {
                        Label("Freeform requires iOS 18 or later", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    }
                    Label(ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported ? "Scanning available" : "Scanning unavailable", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Reconstruction") {
                    Picker("Processing", selection: $profile) {
                        ForEach(ReconstructionProfile.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    Text(profile.explanation).font(.caption).foregroundStyle(.secondary)
                    Text("Both options use the same native iPhone mesh detail.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Saved scans") {
                    if models.isEmpty { Text("No scans yet").foregroundStyle(.secondary) }
                    ForEach(models, id: \.self) { url in
                        NavigationLink {
                            ScanDetail(url: url, onChange: reload)
                        } label: {
                            HStack {
                                ScanThumbnail(url: url)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ScanInfo.name(url)).lineLimit(1)
                                    Text(ScanInfo.summary(url)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section { Text("Version 0.4.0").font(.caption).foregroundStyle(.secondary) }
            }
            .navigationTitle("ObjectScan 3D")
            .onAppear(perform: reload)
            .fullScreenCover(item: $scanMode, onDismiss: reload) { mode in ScannerView(mode: mode, profile: profile) }
        }
    }
    private func reload() {
        let root = URL.documentsDirectory.appendingPathComponent("Scans", isDirectory: true)
        models = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appendingPathComponent("model.usdz") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { ScanInfo.date($0) > ScanInfo.date($1) }
    }
}

struct ScanThumbnail: View {
    let url: URL
    @State private var thumbnail: UIImage?
    var body: some View {
        Group {
            if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFit() }
            else { Image(systemName: "cube").foregroundStyle(.secondary) }
        }.frame(width: 56, height: 56)
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 112, height: 112), scale: 2, representationTypes: .all)
            if let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                thumbnail = result.uiImage
            }
        }
    }
}
