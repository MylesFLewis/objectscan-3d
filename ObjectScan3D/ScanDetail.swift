import SwiftUI
import SceneKit
import UniformTypeIdentifiers

enum ScanInfo {
    static func date(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }
    static func name(_ url: URL) -> String {
        let metadata = url.deletingLastPathComponent().appendingPathComponent("name.txt")
        return (try? String(contentsOf: metadata, encoding: .utf8)) ?? "Scan " + date(url).formatted(date: .abbreviated, time: .shortened)
    }
    static func summary(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return date(url).formatted(date: .abbreviated, time: .shortened) + " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    static func rename(_ url: URL, to name: String) throws {
        try name.write(to: url.deletingLastPathComponent().appendingPathComponent("name.txt"), atomically: true, encoding: .utf8)
    }
}

struct ScanDetail: View {
    let url: URL
    var onChange: () -> Void = {}
    var allowDelete = true
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var draft = ""
    @State private var rename = false
    @State private var delete = false
    @State private var error: String?
    @State private var scene: SCNScene?
    @State private var mode = "Textured"
    @State private var cleaning = false
    var body: some View {
        VStack(spacing: 12) {
            if let scene {
                SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Picker("Display", selection: $mode) {
                    Text("Textured").tag("Textured")
                    Text("Solid").tag("Solid")
                    Text("Wireframe").tag("Wireframe")
                }.pickerStyle(.segmented)
            } else {
                ContentUnavailableView("Model preview unavailable", systemImage: "cube")
            }
            Text(name).font(.headline).lineLimit(2)
            Text(ScanInfo.summary(url)).font(.caption).foregroundStyle(.secondary)
            if let data = try? Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent("scan-metadata.json")), let metadata = try? JSONDecoder().decode([String: String].self, from: data) {
                Text(metadata.keys.sorted().map { "\($0): \(metadata[$0] ?? "")" }.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
            }
            Button { cleaning = true } label: { Label("Clean mesh", systemImage: "wand.and.stars") }.buttonStyle(.bordered)
            HStack {
                Button { draft = name; rename = true } label: { Label("Rename", systemImage: "pencil") }
                Spacer()
                ShareLink(item: url) { Label("Export", systemImage: "square.and.arrow.up") }
                if allowDelete {
                    Spacer()
                    Button(role: .destructive) { delete = true } label: { Image(systemName: "trash") }.accessibilityLabel("Delete scan")
                }
            }.buttonStyle(.bordered).controlSize(.regular)
        }
        .padding()
        .navigationTitle("Scan details").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $cleaning) { NavigationStack { MeshCleaningView(url: url) } }
        .onAppear { name = ScanInfo.name(url); loadScene() }
        .onChange(of: mode) { _, _ in loadScene() }
        .alert("Rename scan", isPresented: $rename) {
            TextField("Name", text: $draft)
            Button("Save") {
                let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { return }
                do { try ScanInfo.rename(url, to: value); name = value; onChange() }
                catch { self.error = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this scan and its original photographs?", isPresented: $delete, titleVisibility: .visible) {
            Button("Delete scan", role: .destructive) {
                do { try FileManager.default.removeItem(at: url.deletingLastPathComponent()); onChange(); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
        .alert("Scan error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
    private func loadScene() {
        do {
            let loaded = try SCNScene(url: url, options: nil)
            if mode != "Textured" {
                loaded.rootNode.enumerateChildNodes { node, _ in
                    guard let geometry = node.geometry else { return }
                    let material = SCNMaterial()
                    material.diffuse.contents = UIColor.lightGray
                    material.fillMode = mode == "Wireframe" ? .lines : .fill
                    geometry.materials = Array(repeating: material, count: max(1, geometry.materials.count))
                }
            }
            scene = loaded
        } catch { scene = nil }
    }
}
