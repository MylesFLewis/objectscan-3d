import SwiftUI
import RealityKit

struct ContentView: View {
    @State private var showScanner = false
    @State private var models: [URL] = []
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showScanner = true } label: {
                        Label("New Scan", systemImage: "camera.viewfinder")
                    }.disabled(!ObjectCaptureSession.isSupported || !PhotogrammetrySession.isSupported)
                    Label(ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported ? "Scanning available" : "Scanning unavailable", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Saved scans") {
                    if models.isEmpty { Text("No scans yet").foregroundStyle(.secondary) }
                    ForEach(models, id: \.self) { url in
                        NavigationLink {
                            ScanDetail(url: url, onChange: reload)
                        } label: {
                            HStack {
                                Image(systemName: "cube").frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ScanInfo.name(url)).lineLimit(1)
                                    Text(ScanInfo.summary(url)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section { Text("Diagnostic B").font(.caption).foregroundStyle(.secondary) }
            }
            .navigationTitle("ObjectScan 3D")
            .onAppear(perform: reload)
            .fullScreenCover(isPresented: $showScanner, onDismiss: reload) { ScannerView() }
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
