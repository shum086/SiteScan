import ARKit
import SceneKit
import simd

/// A triangle mesh in world space, metres, Y up. Flat arrays (3 values per vertex).
struct MeshData {
    var positions: [Float] = []
    var normals: [Float] = []
    var colors: [UInt8] = []        // empty if not coloured
    var indices: [UInt32] = []

    var vertexCount: Int { positions.count / 3 }
    var triangleCount: Int { indices.count / 3 }

    /// (min, max) corners.
    var bounds: (SIMD3<Float>, SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var i = 0
        while i + 2 < positions.count {
            let p = SIMD3(positions[i], positions[i + 1], positions[i + 2])
            lo = simd_min(lo, p); hi = simd_max(hi, p)
            i += 3
        }
        if vertexCount == 0 { return (.zero, .zero) }
        return (lo, hi)
    }
}

enum MeshBuilder {
    /// Joins the LiDAR mesh patches and colours every vertex from the best camera keyframe.
    static func build(_ capture: Capture, progress: @escaping (Double) -> Void) -> MeshData {
        var mesh = MeshData()
        for anchor in capture.anchors {
            let g = anchor.geometry
            let base = UInt32(mesh.vertexCount)
            let m = anchor.transform
            let rot = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                    SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                    SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
            let vb = g.vertices.buffer.contents()
            let nb = g.normals.buffer.contents()
            for i in 0..<g.vertices.count {
                let p = vb.advanced(by: g.vertices.offset + g.vertices.stride * i)
                    .assumingMemoryBound(to: (Float, Float, Float).self).pointee
                let w = m * SIMD4<Float>(p.0, p.1, p.2, 1)
                mesh.positions += [w.x, w.y, w.z]
                let n = nb.advanced(by: g.normals.offset + g.normals.stride * i)
                    .assumingMemoryBound(to: (Float, Float, Float).self).pointee
                var wn = rot * SIMD3<Float>(n.0, n.1, n.2)
                let len = simd_length(wn)
                wn = len > 0 ? wn / len : SIMD3(0, 1, 0)
                mesh.normals += [wn.x, wn.y, wn.z]
            }
            let f = g.faces
            let fb = f.buffer.contents()
            let per = f.indexCountPerPrimitive
            for face in 0..<f.count {
                for k in 0..<per {
                    let at = fb.advanced(by: (face * per + k) * f.bytesPerIndex)
                    let idx: UInt32 = f.bytesPerIndex == 2
                        ? UInt32(at.assumingMemoryBound(to: UInt16.self).pointee)
                        : at.assumingMemoryBound(to: UInt32.self).pointee
                    mesh.indices.append(base + idx)
                }
            }
        }
        progress(0.15)
        if !capture.keyframes.isEmpty {
            mesh.colors = colorize(mesh, capture.keyframes) { progress(0.15 + 0.8 * $0) }
        }
        progress(1)
        return mesh
    }

    private struct Cam {
        let worldToCam: simd_float4x4
        let pos: SIMD3<Float>
        let fx: Float, fy: Float, cx: Float, cy: Float
        let W: Float, H: Float
    }

    private static func colorize(_ mesh: MeshData, _ kfs: [Keyframe], progress: @escaping (Double) -> Void) -> [UInt8] {
        let cams = kfs.map { k in
            Cam(worldToCam: k.cameraToWorld.inverse,
                pos: SIMD3(k.cameraToWorld.columns.3.x, k.cameraToWorld.columns.3.y, k.cameraToWorld.columns.3.z),
                fx: k.intrinsics.columns.0.x, fy: k.intrinsics.columns.1.y,
                cx: k.intrinsics.columns.2.x, cy: k.intrinsics.columns.2.y,
                W: k.imageW, H: k.imageH)
        }
        let n = mesh.vertexCount
        var colors = [UInt8](repeating: 150, count: n * 3)
        let chunks = 64
        let chunkSize = (n + chunks - 1) / max(chunks, 1)
        let lock = NSLock()
        var done = 0
        let positions = mesh.positions, normals = mesh.normals

        colors.withUnsafeMutableBufferPointer { out in
            let outPtr = out   // shared across threads; each chunk writes its own range
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let start = c * chunkSize
                let end = min(n, start + chunkSize)
                if start < end {
                    for v in start..<end {
                        let p = SIMD3(positions[v * 3], positions[v * 3 + 1], positions[v * 3 + 2])
                        let nrm = SIMD3(normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2])
                        var best = Float.greatestFiniteMagnitude
                        var bestK = -1, bestX = 0, bestY = 0
                        for (ki, cam) in cams.enumerated() {
                            let pc = cam.worldToCam * SIMD4<Float>(p.x, p.y, p.z, 1)
                            let d = -pc.z
                            if d < 0.15 || d > 6 { continue }
                            let u = cam.fx * pc.x / d + cam.cx
                            let vv = cam.fy * (-pc.y) / d + cam.cy
                            if u < 1 || vv < 1 || u >= cam.W - 1 || vv >= cam.H - 1 { continue }
                            let toCam = simd_normalize(cam.pos - p)
                            let facing = abs(simd_dot(nrm, toCam))
                            if facing < 0.2 { continue }
                            let kf = kfs[ki]
                            if !kf.depth.isEmpty {
                                let dx = min(kf.dw - 1, Int(u / cam.W * Float(kf.dw)))
                                let dy = min(kf.dh - 1, Int(vv / cam.H * Float(kf.dh)))
                                let z = kf.depth[dy * kf.dw + dx]
                                if z > 0 && abs(z - d) > 0.05 + 0.02 * d { continue }   // hidden behind something
                            }
                            let score = d / facing
                            if score < best {
                                best = score; bestK = ki
                                bestX = min(kf.w - 1, Int(u / cam.W * Float(kf.w)))
                                bestY = min(kf.h - 1, Int(vv / cam.H * Float(kf.h)))
                            }
                        }
                        if bestK >= 0 {
                            let kf = kfs[bestK]
                            let o = (bestY * kf.w + bestX) * 3
                            outPtr[v * 3] = kf.rgb[o]
                            outPtr[v * 3 + 1] = kf.rgb[o + 1]
                            outPtr[v * 3 + 2] = kf.rgb[o + 2]
                        }
                    }
                }
                lock.lock(); done += 1; let fraction = Double(done) / Double(chunks); lock.unlock()
                progress(fraction)
            }
        }
        return colors
    }
}

/// Reading / writing mesh files, and SceneKit helpers.
enum MeshIO {
    // MARK: Write

    /// Writes PLY (coloured), OBJ (with vertex colours), STL and USDZ into `folder`. Returns the files written.
    static func writeAll(_ mesh: MeshData, folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        let ply = folder.appendingPathComponent("scan.ply")
        try writePLY(mesh, to: ply); urls.append(ply)
        let obj = folder.appendingPathComponent("scan.obj")
        try writeOBJ(mesh, to: obj); urls.append(obj)
        let stl = folder.appendingPathComponent("scan.stl")
        try writeSTL(mesh, to: stl); urls.append(stl)
        let usdz = folder.appendingPathComponent("scan.usdz")
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: geometry(mesh)))
        if scene.write(to: usdz, options: nil, delegate: nil, progressHandler: nil) { urls.append(usdz) }
        return urls
    }

    static func writePLY(_ m: MeshData, to url: URL) throws {
        let colored = m.colors.count == m.positions.count
        var header = "ply\nformat binary_little_endian 1.0\ncomment SiteScan LiDAR mesh, metres, Y up\n"
        header += "element vertex \(m.vertexCount)\nproperty float x\nproperty float y\nproperty float z\n"
        header += "property float nx\nproperty float ny\nproperty float nz\n"
        if colored { header += "property uchar red\nproperty uchar green\nproperty uchar blue\n" }
        header += "element face \(m.triangleCount)\nproperty list uchar int vertex_indices\nend_header\n"
        var data = Data(header.utf8)
        data.reserveCapacity(data.count + m.vertexCount * 27 + m.triangleCount * 13)
        for v in 0..<m.vertexCount {
            for k in 0..<3 { appendLE(&data, m.positions[v * 3 + k].bitPattern) }
            for k in 0..<3 { appendLE(&data, m.normals[v * 3 + k].bitPattern) }
            if colored { data.append(contentsOf: [m.colors[v * 3], m.colors[v * 3 + 1], m.colors[v * 3 + 2]]) }
        }
        for t in 0..<m.triangleCount {
            data.append(3)
            for k in 0..<3 { appendLE(&data, m.indices[t * 3 + k]) }
        }
        try data.write(to: url, options: .atomic)
    }

    static func writeOBJ(_ m: MeshData, to url: URL) throws {
        let colored = m.colors.count == m.positions.count
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var buf = "# SiteScan LiDAR mesh, metres, Y up\n"
        func flush(_ force: Bool = false) {
            if force || buf.utf8.count > 1_000_000 { handle.write(Data(buf.utf8)); buf = "" }
        }
        for v in 0..<m.vertexCount {
            let x = m.positions[v * 3], y = m.positions[v * 3 + 1], z = m.positions[v * 3 + 2]
            if colored {
                buf += String(format: "v %.4f %.4f %.4f %.3f %.3f %.3f\n", x, y, z,
                              Float(m.colors[v * 3]) / 255, Float(m.colors[v * 3 + 1]) / 255, Float(m.colors[v * 3 + 2]) / 255)
            } else {
                buf += String(format: "v %.4f %.4f %.4f\n", x, y, z)
            }
            flush()
        }
        for t in 0..<m.triangleCount {
            buf += "f \(m.indices[t * 3] + 1) \(m.indices[t * 3 + 1] + 1) \(m.indices[t * 3 + 2] + 1)\n"
            flush()
        }
        flush(true)
    }

    static func writeSTL(_ m: MeshData, to url: URL) throws {
        var data = Data(count: 80)
        appendLE(&data, UInt32(m.triangleCount))
        data.reserveCapacity(84 + m.triangleCount * 50)
        func p(_ i: UInt32) -> SIMD3<Float> {
            let j = Int(i) * 3
            return SIMD3(m.positions[j], m.positions[j + 1], m.positions[j + 2])
        }
        for t in 0..<m.triangleCount {
            let a = p(m.indices[t * 3]), b = p(m.indices[t * 3 + 1]), c = p(m.indices[t * 3 + 2])
            var n = simd_cross(b - a, c - a)
            let len = simd_length(n); n = len > 0 ? n / len : .zero
            for v in [n, a, b, c] { for k in 0..<3 { appendLE(&data, v[k].bitPattern) } }
            data.append(contentsOf: [0, 0])
        }
        try data.write(to: url, options: .atomic)
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    // MARK: Read (our own PLY layout)

    static func readPLY(_ url: URL) -> MeshData? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let endRange = data.range(of: Data("end_header\n".utf8)) else { return nil }
        guard let header = String(data: data[data.startIndex..<endRange.lowerBound], encoding: .utf8) else { return nil }
        var vcount = 0, fcount = 0
        for line in header.split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 3 && parts[0] == "element" {
                if parts[1] == "vertex" { vcount = Int(parts[2]) ?? 0 }
                if parts[1] == "face" { fcount = Int(parts[2]) ?? 0 }
            }
        }
        let colored = header.contains("property uchar red")
        let vstride = 24 + (colored ? 3 : 0)
        var m = MeshData()
        m.positions.reserveCapacity(vcount * 3)
        m.normals.reserveCapacity(vcount * 3)
        if colored { m.colors.reserveCapacity(vcount * 3) }
        m.indices.reserveCapacity(fcount * 3)
        let start = endRange.upperBound - data.startIndex
        let needed = start + vcount * vstride + fcount * 13
        guard data.count >= needed else { return nil }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var o = start
            for _ in 0..<vcount {
                for k in 0..<3 { m.positions.append(raw.loadUnaligned(fromByteOffset: o + k * 4, as: Float.self)) }
                for k in 0..<3 { m.normals.append(raw.loadUnaligned(fromByteOffset: o + 12 + k * 4, as: Float.self)) }
                if colored { m.colors += [raw[o + 24], raw[o + 25], raw[o + 26]] }
                o += vstride
            }
            for _ in 0..<fcount {
                for k in 0..<3 { m.indices.append(raw.loadUnaligned(fromByteOffset: o + 1 + k * 4, as: UInt32.self)) }
                o += 13
            }
        }
        return m
    }

    // MARK: SceneKit

    static func geometry(_ m: MeshData) -> SCNGeometry {
        let vData = m.positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let nData = m.normals.withUnsafeBufferPointer { Data(buffer: $0) }
        var sources = [
            SCNGeometrySource(data: vData, semantic: .vertex, vectorCount: m.vertexCount, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: nData, semantic: .normal, vectorCount: m.vertexCount, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
        ]
        let colored = m.colors.count == m.positions.count
        if colored {
            let floats = m.colors.map { Float($0) / 255 }
            let cData = floats.withUnsafeBufferPointer { Data(buffer: $0) }
            sources.append(SCNGeometrySource(data: cData, semantic: .color, vectorCount: m.vertexCount, usesFloatComponents: true,
                                             componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12))
        }
        let iData = m.indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let element = SCNGeometryElement(data: iData, primitiveType: .triangles, primitiveCount: m.triangleCount, bytesPerIndex: 4)
        let geo = SCNGeometry(sources: sources, elements: [element])
        let mat = SCNMaterial()
        mat.isDoubleSided = true
        if colored {
            mat.lightingModel = .constant          // colours already come from real light
            mat.diffuse.contents = UIColor.white
        } else {
            mat.lightingModel = .lambert
            mat.diffuse.contents = UIColor(white: 0.85, alpha: 1)
        }
        geo.materials = [mat]
        return geo
    }

    static func scene(_ m: MeshData) -> SCNScene {
        let scene = SCNScene()
        let node = SCNNode(geometry: geometry(m))
        node.name = "scan"
        scene.rootNode.addChildNode(node)
        return scene
    }

    /// Perspective view and a top-down plan view (with 1 m scale bar and overall size) for the PDF.
    static func reportImages(_ m: MeshData, size: CGFloat = 1400) -> (view: UIImage, plan: UIImage)? {
        guard m.vertexCount > 0, let device = MTLCreateSystemDefaultDevice() else { return nil }
        let (lo, hi) = m.bounds
        let ext = hi - lo
        let c = (lo + hi) / 2
        let scene = self.scene(m)
        scene.background.contents = UIColor.white
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.autoenablesDefaultLighting = true

        // Top-down plan: cut off the top 35 cm (ceiling) so the room reads like a plan.
        let top = SCNNode()
        top.camera = SCNCamera()
        top.camera?.usesOrthographicProjection = true
        let half = Double(max(ext.x, ext.z)) / 2 * 1.1
        top.camera?.orthographicScale = half
        top.camera?.zNear = 0.35
        top.camera?.zFar = Double(ext.y) + 2
        top.position = SCNVector3(c.x, hi.y + 0.01, c.z)
        top.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        scene.rootNode.addChildNode(top)
        renderer.pointOfView = top
        let rawPlan = renderer.snapshot(atTime: 0, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X)
        let pxPerM = size / CGFloat(2 * half)
        let plan = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            rawPlan.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            UIColor.black.setFill()
            UIRectFill(CGRect(x: 40, y: size - 50, width: pxPerM, height: 6))
            let attr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 28, weight: .semibold), .foregroundColor: UIColor.black]
            NSString(string: "1000 mm").draw(at: CGPoint(x: 40, y: size - 90), withAttributes: attr)
            NSString(string: "Overall approx. \(Format.mm(ext.x)) x \(Format.mm(ext.z)) mm · height \(Format.mm(ext.y)) mm")
                .draw(at: CGPoint(x: 40, y: 24), withAttributes: attr)
        }

        // Perspective
        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.zFar = Double(simd_length(ext)) * 10 + 10
        cam.camera?.zNear = 0.05
        let r = max(simd_length(ext), 1)
        cam.position = SCNVector3(c.x + r * 0.7, c.y + r * 0.8, c.z + r * 0.8)
        cam.look(at: SCNVector3(c.x, c.y, c.z))
        scene.rootNode.addChildNode(cam)
        renderer.pointOfView = cam
        let view = renderer.snapshot(atTime: 0, with: CGSize(width: size, height: size * 0.66), antialiasingMode: .multisampling4X)
        return (view, plan)
    }
}
