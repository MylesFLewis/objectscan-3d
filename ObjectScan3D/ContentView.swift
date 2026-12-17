import SwiftUI
import RealityKit

struct ContentView: View {
    @State private var showScanner = false
    @State private var models: [URL] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 64)).foregroundStyle(.blue)
                    Text("ObjectScan 3D").font(.largeTitle.bold())
                    Label(ObjectCaptureSession.isSupported ? "Object Capture is available" : "Object Capture is unavailable",
                          systemImage: ObjectCaptureSession.isSupported ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .foregroundStyle(ObjectCaptureSession.isSupported ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { showScanner = true } label: {
                        Label("New Scan", systemImage: "camera.viewfinder").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ObjectCaptureSession.isSupported || !PhotogrammetrySession.isSupported)
                    if !PhotogrammetrySession.isSupported {
                        Text("On-device reconstruction is unavailable.").foregroundStyle(.secondary)
                    }
                    Divider()
                    Text("Saved scans").font(.headline)
                    if models.isEmpty { Text("No scans yet").foregroundStyle(.secondary) }
                    ForEach(models, id: \.self) { url in
                        ShareLink(item: url) {
                            Label(url.deletingLastPathComponent().lastPathComponent, systemImage: "square.and.arrow.up")
                        }
                    }
                    Text("Version 0.1.0").font(.footnote).foregroundStyle(.secondary)
                }.padding(24)
            }
            .navigationTitle("Scanner")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: reload)
            .fullScreenCover(isPresented: $showScanner, onDismiss: reload) {
                ScannerView()
            }
        }
    }

    private func reload() {
        let root = URL.documentsDirectory.appendingPathComponent("Scans", isDirectory: true)
        models = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appendingPathComponent("model.usdz") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path > $1.path }
    }
}
