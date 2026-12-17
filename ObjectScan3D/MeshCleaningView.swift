import SwiftUI
import SceneKit
import simd

// Smooth only triangle meshes with supported Float32 positions.
// Keep boundary and sharp-feature vertices fixed in preserve-edges mode.
enum MeshCleaner {
    static func smooth(_ geometry: SCNGeometry, strength: Float, preserveEdges: Bool) -> SCNGeometry? {
        guard let source = geometry.sources(for: .vertex).first,
              source.usesFloatComponents, source.bytesPerComponent == 4,
              source.componentsPerVector == 3, source.vectorCount > 0,
              geometry.elements.allSatisfy({ $0.primitiveType == .triangles }) else { return nil }
        let count = source.vectorCount
        var points = [SIMD3<Float>]()
        points.reserveCapacity(count)
        for i in 0..<count {
            let offset = source.dataOffset + i * source.dataStride
            guard offset >= 0, offset + 12 <= source.data.count else { return nil }
            let p = source.data.withUnsafeBytes { b in
                SIMD3<Float>(b.loadUnaligned(fromByteOffset: offset, as: Float.self),
                             b.loadUnaligned(fromByteOffset: offset + 4, as: Float.self),
                             b.loadUnaligned(fromByteOffset: offset + 8, as: Float.self))
            }
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return nil }
            points.append(p)
        }
        struct Edge: Hashable {
            let a: Int
            let b: Int
            init(_ x: Int, _ y: Int) { a = min(x,y); b = max(x,y) }
        }
        var neighbors = Array(repeating: Set<Int>(), count: count)
        var edges = [Edge: [SIMD3<Float>]]()
        var triangles = [SIMD3<Int>]()
        for element in geometry.elements {
            let size = element.bytesPerIndex
            guard [1,2,4].contains(size), element.data.count >= element.primitiveCount * 3 * size else { return nil }
            let indices: [Int] = element.data.withUnsafeBytes { b in
                (0..<(element.primitiveCount * 3)).map { i in
                    switch size {
                    case 1: return Int(b.loadUnaligned(fromByteOffset: i, as: UInt8.self))
                    case 2: return Int(b.loadUnaligned(fromByteOffset: i*2, as: UInt16.self))
                    default: return Int(b.loadUnaligned(fromByteOffset: i*4, as: UInt32.self))
                    }
                }
            }
            for i in stride(from: 0, to: indices.count, by: 3) {
                let a = indices[i], b = indices[i+1], c = indices[i+2]
                guard a < count, b < count, c < count else { return nil }
                guard a != b, b != c, a != c else { continue }
                let cross = simd_cross(points[b]-points[a], points[c]-points[a])
                let length = simd_length(cross)
                guard length > 0 else { continue }
                triangles.append(SIMD3<Int>(a,b,c))
                let normal = cross / length
                for (x,y) in [(a,b),(b,c),(c,a)] {
                    neighbors[x].insert(y); neighbors[y].insert(x)
                    edges[Edge(x,y), default: []].append(normal)
                }
            }
        }
        guard !triangles.isEmpty else { return nil }
        var fixed = Set<Int>()
        for (edge,normals) in edges {
            if normals.count != 2 || (preserveEdges && simd_dot(normals[0], normals[1]) < 0.7071) {
                fixed.insert(edge.a); fixed.insert(edge.b)
            }
        }
        let amount = min(max(strength,0),1)
        // Alternating positive and negative passes reduce shrinkage.
        for _ in 0..<8 {
            for factor in [Float(0.5)*amount, Float(-0.53)*amount] {
                var next = points
                for i in points.indices where !fixed.contains(i) && !neighbors[i].isEmpty {
                    let mean = neighbors[i].reduce(SIMD3<Float>.zero) { $0 + points[$1] } / Float(neighbors[i].count)
                    next[i] = points[i] + factor * (mean - points[i])
                }
                points = next
            }
        }
        var normals = Array(repeating: SIMD3<Float>.zero, count: count)
        for t in triangles {
            let n = simd_cross(points[t.y]-points[t.x], points[t.z]-points[t.x])
            normals[t.x] += n; normals[t.y] += n; normals[t.z] += n
        }
        let vertices = points.map { SCNVector3($0.x,$0.y,$0.z) }
        let normalVectors = normals.map { n -> SCNVector3 in
            let v = simd_length(n) > 0 ? simd_normalize(n) : SIMD3<Float>(0,1,0)
            return SCNVector3(v.x,v.y,v.z)
        }
        let sources = geometry.sources.filter { $0.semantic != .vertex && $0.semantic != .normal && $0.semantic != .tangent }
        let result = SCNGeometry(sources: sources + [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normalVectors)], elements: geometry.elements)
        result.materials = geometry.materials
        return result
    }
}

struct MeshCleaningView: View {
    let url: URL
    @State private var strength = 0.5
    @State private var preserveEdges = true
    @State private var original = true
    @State private var scene: SCNScene?
    @State private var error: String?
    @State private var busy = false
    @State private var previewReady = false
    @Environment(\.dismiss) private var dismiss
    private var editedURL: URL { url.deletingLastPathComponent().appendingPathComponent("cleaned.usdz") }

    var body: some View {
        VStack {
            if let scene {
                SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                    .id(original ? "original" : "cleaned")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { Spacer(); Text("Model preview unavailable"); Spacer() }
            Picker("Model", selection: $original) {
                Text("Original").tag(true)
                Text("Cleaned").tag(false)
            }.pickerStyle(.segmented).disabled(busy || !previewReady)
            Text("Strength: \(Int(strength * 100))%")
            Slider(value: $strength, in: 0...1).disabled(busy)
            Toggle("Preserve sharp edges", isOn: $preserveEdges).disabled(busy)
            if busy { ProgressView("Processing mesh…") }
            Button("Update preview") { preview() }.buttonStyle(.borderedProminent).disabled(busy)
            Button("Save cleaned copy") { save() }.buttonStyle(.bordered).disabled(busy || !previewReady || original)
            if FileManager.default.fileExists(atPath: editedURL.path) {
                ShareLink(item: editedURL) { Label("Export cleaned USDZ", systemImage: "square.and.arrow.up") }
            }
            Text("Original scan is retained. Preview uses solid shading. Saving replaces only the previous cleaned copy.").font(.caption).foregroundStyle(.secondary)
        }.padding()
        .navigationTitle("Mesh cleaning").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.disabled(busy) } }
        .onAppear { loadOriginal() }
        .onChange(of: original) { _, value in if value { loadOriginal() } else { preview() } }
        .onChange(of: strength) { _, _ in previewReady = false }
        .onChange(of: preserveEdges) { _, _ in previewReady = false }
        .alert("Mesh cleaning", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") { error = nil } } message: { Text(error ?? "") }
    }
    private func loadOriginal() {
        do { scene = try SCNScene(url: url, options: nil); if let scene { shade(scene) } }
        catch { self.error = error.localizedDescription }
    }
    private func shade(_ scene: SCNScene) {
        scene.rootNode.enumerateChildNodes { node, _ in
            guard let g = node.geometry else { return }
            let m = SCNMaterial(); m.diffuse.contents = UIColor.lightGray
            g.materials = Array(repeating: m, count: max(1,g.materials.count))
        }
    }
    private func build() throws -> SCNScene {
        let result = try SCNScene(url: url, options: nil)
        var changed = 0
        var unsupported = false
        result.rootNode.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            if let cleaned = MeshCleaner.smooth(geometry, strength: Float(strength), preserveEdges: preserveEdges) {
                node.geometry = cleaned; changed += 1
            } else { unsupported = true }
        }
        guard changed > 0, !unsupported else {
            throw NSError(domain: "MeshCleaner", code: 1, userInfo: [NSLocalizedDescriptionKey: "This model contains an unsupported mesh format. The original has not been changed."])
        }
        return result
    }
    private func preview() {
        busy = true
        // Yield to render the progress indicator before processing.
        Task { @MainActor in
            await Task.yield()
            defer { busy = false }
            do {
                let result = try build()
                shade(result)
                scene = result
                previewReady = true
                original = false
            } catch { previewReady = false; self.error = error.localizedDescription }
        }
    }
    private func save() {
        busy = true
        Task { @MainActor in
            await Task.yield()
            defer { busy = false }
            let temp = url.deletingLastPathComponent().appendingPathComponent("cleaned-" + UUID().uuidString + ".usdz")
            defer { try? FileManager.default.removeItem(at: temp) }
            do {
                let result = try build()
                guard result.write(to: temp, options: nil, delegate: nil, progressHandler: nil) else {
                    throw NSError(domain: "MeshCleaner", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not export cleaned USDZ."])
                }
                _ = try SCNScene(url: temp, options: nil)
                if FileManager.default.fileExists(atPath: editedURL.path) {
                    _ = try FileManager.default.replaceItemAt(editedURL, withItemAt: temp)
                } else { try FileManager.default.moveItem(at: temp, to: editedURL) }
                error = "Cleaned copy saved. Original scan retained."
            } catch { self.error = error.localizedDescription }
        }
    }
}
