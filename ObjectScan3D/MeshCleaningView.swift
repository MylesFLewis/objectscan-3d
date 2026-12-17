import SwiftUI
import SceneKit
import simd

// Smooth only triangle meshes with supported Float32 positions.
// Keep boundary and sharp-feature vertices fixed in preserve-edges mode.
enum MeshCleaner {
    static func smooth(_ geometry: SCNGeometry, strength: Float, preserveEdges: Bool) -> (SCNGeometry, Int, Int, Int, Float)? {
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
        let originalPoints = points
        var unique = [SIMD3<Float>]()
        var lookup = [SIMD3<Float>: Int]()
        var remap = [Int]()
        for p in points {
            if let index = lookup[p] { remap.append(index) }
            else { let index = unique.count; lookup[p] = index; unique.append(p); remap.append(index) }
        }
        points = unique
        let weldedCount = points.count
        struct Edge: Hashable {
            let a: Int
            let b: Int
            init(_ x: Int, _ y: Int) { a = min(x,y); b = max(x,y) }
        }
        var neighbors = Array(repeating: Set<Int>(), count: weldedCount)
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
                guard indices[i] < count, indices[i+1] < count, indices[i+2] < count else { return nil }
                let a = remap[indices[i]], b = remap[indices[i+1]], c = remap[indices[i+2]]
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
        for _ in 0..<Int(ceil(32 * amount)) {
            for factor in [Float(0.55), Float(-0.40)] {
                var next = points
                for i in points.indices where !fixed.contains(i) && !neighbors[i].isEmpty {
                    let mean = neighbors[i].reduce(SIMD3<Float>.zero) { $0 + points[$1] } / Float(neighbors[i].count)
                    next[i] = points[i] + factor * (mean - points[i])
                }
                points = next
            }
        }
        var normals = Array(repeating: SIMD3<Float>.zero, count: weldedCount)
        for t in triangles {
            let n = simd_cross(points[t.y]-points[t.x], points[t.z]-points[t.x])
            normals[t.x] += n; normals[t.y] += n; normals[t.z] += n
        }
        let vertices = remap.map { let p = points[$0]; return SCNVector3(p.x,p.y,p.z) }
        let normalVectors = remap.map { index -> SCNVector3 in
            let n = normals[index]
            let v = simd_length(n) > 0 ? simd_normalize(n) : SIMD3<Float>(0,1,0)
            return SCNVector3(v.x,v.y,v.z)
        }
        let sources: [SCNGeometrySource] = []
        let result = SCNGeometry(sources: sources + [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normalVectors)], elements: geometry.elements)
        let material = SCNMaterial()
        material.diffuse.contents = UIColor.lightGray
        material.isDoubleSided = true
        result.materials = Array(repeating: material, count: max(1, geometry.materials.count))
        let distances = remap.enumerated().map { simd_length(points[$0.element] - originalPoints[$0.offset]) }
        return (result, weldedCount, fixed.count, distances.filter { $0 > 0.000001 }.count, distances.max() ?? 0)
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
    @State private var cleanedScene: SCNScene?
    @State private var diagnostics = ""
    @State private var saved = false
    @Environment(\.dismiss) private var dismiss
    private var editedURL: URL { url.deletingLastPathComponent().appendingPathComponent("cleaned.obj") }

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
            Text(diagnostics).font(.caption2).foregroundStyle(.secondary)
            Button("Update preview") { preview() }.buttonStyle(.borderedProminent).disabled(busy)
            Button("Save cleaned copy") { save() }.buttonStyle(.bordered).disabled(busy || !previewReady || original)
            if saved || FileManager.default.fileExists(atPath: editedURL.path) {
                ShareLink(item: editedURL) { Label("Export cleaned OBJ", systemImage: "square.and.arrow.up") }
            }
            Text("Original scan is retained. Preview uses solid shading. Saving replaces only the previous cleaned copy.").font(.caption).foregroundStyle(.secondary)
        }.padding()
        .navigationTitle("Mesh cleaning").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.disabled(busy) } }
        .onAppear { loadOriginal() }
        .onChange(of: original) { _, value in if value { loadOriginal() } else { scene = cleanedScene } }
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
        var vertices = 0, fixed = 0, moved = 0
        var maximum: Float = 0
        result.rootNode.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            if let cleaned = MeshCleaner.smooth(geometry, strength: Float(strength), preserveEdges: preserveEdges) {
                node.geometry = cleaned.0; changed += 1
                vertices += cleaned.1; fixed += cleaned.2; moved += cleaned.3; maximum = max(maximum, cleaned.4)
            } else { unsupported = true }
        }
        guard changed > 0, !unsupported else {
            throw NSError(domain: "MeshCleaner", code: 1, userInfo: [NSLocalizedDescriptionKey: "This model contains an unsupported mesh format. The original has not been changed."])
        }
        diagnostics = "Unique vertices: \(vertices) · Protected: \(fixed) · Moved: \(moved) · Max local displacement: \(String(format: \"%.6f\", maximum))"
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
                cleanedScene = result
                scene = result
                previewReady = true
                original = false
            } catch { previewReady = false; self.error = error.localizedDescription }
        }
    }
    private func save() {
        guard let cleanedScene, previewReady else { return }
        busy = true
        Task { @MainActor in
            await Task.yield()
            defer { busy = false }
            do {
                // Write plain geometry directly, avoiding SceneKit USDZ serialization.
                var output = "# ObjectScan 3D cleaned geometry\n"
                var base = 1
                var failure = false
                cleanedScene.rootNode.enumerateChildNodes { node, _ in
                    guard let g = node.geometry, let v = g.sources(for: .vertex).first else { return }
                    guard v.usesFloatComponents, v.bytesPerComponent == 4, v.componentsPerVector == 3 else { failure = true; return }
                    for i in 0..<v.vectorCount {
                        let offset = v.dataOffset + i*v.dataStride
                        guard offset >= 0, offset+12 <= v.data.count else { failure = true; return }
                        let p = v.data.withUnsafeBytes { b in
                            SCNVector3(b.loadUnaligned(fromByteOffset: offset, as: Float.self), b.loadUnaligned(fromByteOffset: offset+4, as: Float.self), b.loadUnaligned(fromByteOffset: offset+8, as: Float.self))
                        }
                        let w = node.convertPosition(p, to: nil)
                        output += "v \(w.x) \(w.y) \(w.z)\n"
                    }
                    for e in g.elements {
                        let size = e.bytesPerIndex
                        guard e.primitiveType == .triangles, [1,2,4].contains(size), e.data.count >= e.primitiveCount*3*size else { failure = true; return }
                        for i in 0..<e.primitiveCount {
                            let indices = e.data.withUnsafeBytes { b in
                                (0..<3).map { j -> Int in
                                    let offset = (i*3+j)*size
                                    switch size {
                                    case 1: return Int(b.loadUnaligned(fromByteOffset: offset, as: UInt8.self))
                                    case 2: return Int(b.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                                    default: return Int(b.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                                    }
                                }
                            }
                            guard indices.allSatisfy({ $0 < v.vectorCount }) else { failure = true; return }
                            output += "f \(base+indices[0]) \(base+indices[1]) \(base+indices[2])\n"
                        }
                    }
                    base += v.vectorCount
                }
                guard !failure, base > 1 else { throw NSError(domain: "MeshCleaner", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported export geometry."]) }
                try output.write(to: editedURL, atomically: true, encoding: .utf8)
                saved = true
                error = "Cleaned OBJ saved. Original USDZ retained."
            } catch { self.error = error.localizedDescription }
        }
    }
}
