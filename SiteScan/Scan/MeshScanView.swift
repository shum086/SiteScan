import SwiftUI
import ARKit
import RealityKit
import ModelIO

/// Free-form LiDAR mesh scan (objects, details, any space).
/// Shows the live mesh; "Save" exports OBJ / PLY / STL / USDZ.
struct MeshScanView: View {
    /// Gets the exported mesh files (temporary; the caller moves them).
    var onSave: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var scanner = MeshScanner()
    @State private var saving = false
    @State private var errorText: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            MeshARViewRepresentable(view: scanner.arView).ignoresSafeArea()

            VStack(spacing: 10) {
                Text(errorText ?? "Move slowly around the object or area. The mesh fills in as you go. \(scanner.anchorCount) patches")
                    .font(.footnote)
                    .padding(8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                    Spacer()
                    if saving {
                        ProgressView("Saving…")
                    } else {
                        Button("Save mesh") {
                            saving = true
                            do {
                                let urls = try scanner.export()
                                onSave(urls)
                                dismiss()
                            } catch {
                                errorText = "Could not save: \(error.localizedDescription)"
                                saving = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(scanner.anchorCount == 0)
                    }
                }
            }
            .padding()
            .padding(.bottom, 20)
        }
        .onAppear { scanner.start() }
        .onDisappear { scanner.stop() }
    }
}

final class MeshScanner: NSObject, ObservableObject, ARSessionDelegate {
    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    @Published var anchorCount = 0

    enum ExportError: LocalizedError {
        case empty
        var errorDescription: String? { "No mesh captured yet." }
    }

    func start() {
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else { return }
        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .mesh
        config.environmentTexturing = .none
        arView.debugOptions.insert(.showSceneUnderstanding)
        arView.session.delegate = self
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() { arView.session.pause() }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { refreshCount(session) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {}
    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) { refreshCount(session) }

    private func refreshCount(_ session: ARSession) {
        let n = session.currentFrame?.anchors.filter { $0 is ARMeshAnchor }.count ?? 0
        DispatchQueue.main.async { self.anchorCount = n }
    }

    /// Joins all mesh patches in world space (metres, Y up) and writes every format ModelIO supports here.
    func export() throws -> [URL] {
        let anchors = arView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        guard !anchors.isEmpty else { throw ExportError.empty }

        var positions: [Float] = []
        var indices: [UInt32] = []
        for anchor in anchors {
            let g = anchor.geometry
            let base = UInt32(positions.count / 3)
            let vBuffer = g.vertices.buffer.contents()
            for i in 0..<g.vertices.count {
                let p = vBuffer.advanced(by: g.vertices.offset + g.vertices.stride * i)
                    .assumingMemoryBound(to: (Float, Float, Float).self).pointee
                let world = anchor.transform * SIMD4<Float>(p.0, p.1, p.2, 1)
                positions.append(contentsOf: [world.x, world.y, world.z])
            }
            let faces = g.faces
            let fBuffer = faces.buffer.contents()
            let perFace = faces.indexCountPerPrimitive
            for f in 0..<faces.count {
                for k in 0..<perFace {
                    let at = fBuffer.advanced(by: (f * perFace + k) * faces.bytesPerIndex)
                    let idx: UInt32 = faces.bytesPerIndex == 2
                        ? UInt32(at.assumingMemoryBound(to: UInt16.self).pointee)
                        : at.assumingMemoryBound(to: UInt32.self).pointee
                    indices.append(base + idx)
                }
            }
        }

        let allocator = MDLMeshBufferDataAllocator()
        let vData = positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let iData = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let vBuf = allocator.newBuffer(with: vData, type: .vertex)
        let iBuf = allocator.newBuffer(with: iData, type: .index)
        let submesh = MDLSubmesh(indexBuffer: iBuf, indexCount: indices.count, indexType: .uInt32,
                                 geometryType: .triangles, material: nil)
        let descriptor = MDLVertexDescriptor()
        descriptor.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
        descriptor.layouts[0] = MDLVertexBufferLayout(stride: MemoryLayout<Float>.size * 3)
        let mesh = MDLMesh(vertexBuffers: [vBuf], vertexCount: positions.count / 3, descriptor: descriptor, submeshes: [submesh])
        mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.5)

        let asset = MDLAsset()
        asset.add(mesh)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mesh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        for ext in ["obj", "ply", "stl", "usdz", "usdc"] where MDLAsset.canExportFileExtension(ext) {
            if ext == "usdc" && urls.contains(where: { $0.pathExtension == "usdz" }) { continue }
            let url = folder.appendingPathComponent("mesh.\(ext)")
            if (try? asset.export(to: url)) != nil { urls.append(url) }
        }
        guard !urls.isEmpty else { throw ExportError.empty }
        return urls
    }
}

struct MeshARViewRepresentable: UIViewRepresentable {
    let view: ARView
    func makeUIView(context: Context) -> ARView { view }
    func updateUIView(_ uiView: ARView, context: Context) {}
}
