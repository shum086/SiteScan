import ARKit
import RealityKit
import simd

/// One camera keyframe kept for colouring the mesh.
struct Keyframe {
    let rgb: [UInt8]            // w * h * 3, row 0 = top of the (landscape) camera image
    let w: Int, h: Int
    let depth: [Float32]        // LiDAR depth in metres, dw * dh (empty if not available)
    let dw: Int, dh: Int
    let cameraToWorld: simd_float4x4
    let intrinsics: simd_float3x3   // for the full-size image
    let imageW: Float, imageH: Float
}

struct Capture {
    let anchors: [ARMeshAnchor]
    let keyframes: [Keyframe]
    let duration: TimeInterval
}

/// Runs the AR session: live mesh overlay, and while recording keeps camera keyframes.
final class LiDARRecorder: NSObject, ObservableObject, ARSessionDelegate {
    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    @Published var isRecording = false
    @Published var meshCount = 0
    @Published var keyframeCount = 0
    @Published var status = "Point at the room to start"

    /// AR frames are handled here, off the main thread, so the camera view stays smooth.
    private let queue = DispatchQueue(label: "sitescan.ar.frames", qos: .userInitiated)
    private var recording = false          // only touched on `queue`
    private var lastMeshCount = 0
    private var lastStatus = ""
    private var keyframes: [Keyframe] = []
    private var lastKeyTransform: simd_float4x4?
    private var lastKeyTime: TimeInterval = 0
    private var startTime = Date()
    private var frameCounter = 0
    private let maxKeyframes = 240          // ~170 MB, safe on iPhone Pro

    static var isSupported: Bool { ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    private func makeConfig() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        c.sceneReconstruction = .mesh
        c.environmentTexturing = .none
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            c.frameSemantics = [.sceneDepth]
        }
        return c
    }

    func startPreview() {
        guard Self.isSupported else { status = "This iPhone has no LiDAR"; return }
        arView.debugOptions.insert(.showSceneUnderstanding)
        arView.renderOptions.insert(.disableMotionBlur)
        arView.session.delegate = self
        arView.session.delegateQueue = queue
        arView.session.run(makeConfig())
    }

    func startRecording() {
        queue.sync {
            keyframes.removeAll()
            lastKeyTransform = nil
            recording = true
        }
        keyframeCount = 0
        startTime = Date()
        arView.session.run(makeConfig(), options: [.resetTracking, .removeExistingAnchors])
        isRecording = true
    }

    func finishCapture() -> Capture {
        isRecording = false
        let anchors = arView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        arView.session.pause()
        let kfs: [Keyframe] = queue.sync {
            recording = false
            let k = keyframes
            keyframes.removeAll()
            return k
        }
        return Capture(anchors: anchors, keyframes: kfs, duration: Date().timeIntervalSince(startTime))
    }

    func stop() { arView.session.pause() }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        frameCounter += 1
        if frameCounter % 15 == 0 {
            let n = frame.anchors.reduce(0) { $0 + ($1 is ARMeshAnchor ? 1 : 0) }
            let text = keyframes.count >= maxKeyframes && recording
                ? "Enough colour captured. Finish the walls you missed, then press Stop"
                : statusText(frame.camera.trackingState)
            if n != lastMeshCount || text != lastStatus {
                lastMeshCount = n
                lastStatus = text
                DispatchQueue.main.async { self.meshCount = n; self.status = text }
            }
        }
        guard recording, keyframes.count < maxKeyframes else { return }
        guard case .normal = frame.camera.trackingState else { return }

        let t = frame.camera.transform
        if let last = lastKeyTransform {
            let moved = simd_distance(SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z),
                                      SIMD3(last.columns.3.x, last.columns.3.y, last.columns.3.z))
            let a = SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
            let b = SIMD3(last.columns.2.x, last.columns.2.y, last.columns.2.z)
            let turned = acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b)))))
            if moved < 0.12 && turned < 0.15 && frame.timestamp - lastKeyTime < 2 { return }
        }
        if let kf = makeKeyframe(frame) {
            keyframes.append(kf)
            lastKeyTransform = t
            lastKeyTime = frame.timestamp
            let count = keyframes.count
            DispatchQueue.main.async { self.keyframeCount = count }
        }
    }

    private func statusText(_ state: ARCamera.TrackingState) -> String {
        switch state {
        case .normal: return recording ? "Recording: walk slowly, cover walls, floor and corners" : "Ready: press the red button"
        case .notAvailable: return "Tracking not available"
        case .limited(.excessiveMotion): return "Slow down"
        case .limited(.insufficientFeatures): return "Too plain or dark: add light or aim at detail"
        case .limited(.initializing): return "Starting… move the phone a little"
        case .limited(.relocalizing): return "Relocating…"
        case .limited: return "Tracking limited"
        }
    }

    /// Copies a small RGB image and the LiDAR depth from the frame (YCbCr full range -> RGB).
    private func makeKeyframe(_ frame: ARFrame) -> Keyframe? {
        let pb = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(pb) >= 2 else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let W = CVPixelBufferGetWidthOfPlane(pb, 0)
        let H = CVPixelBufferGetHeightOfPlane(pb, 0)
        guard let yRaw = CVPixelBufferGetBaseAddressOfPlane(pb, 0),
              let cRaw = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else { return nil }
        let yBase = yRaw.assumingMemoryBound(to: UInt8.self)
        let cBase = cRaw.assumingMemoryBound(to: UInt8.self)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let cStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        let step = max(1, W / 480)
        let w = W / step, h = H / step
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        rgb.withUnsafeMutableBufferPointer { out in
            for j in 0..<h {
                let sy = j * step
                for i in 0..<w {
                    let sx = i * step
                    let yv = Float(yBase[sy * yStride + sx])
                    let ci = (sy / 2) * cStride + (sx / 2) * 2
                    let cb = Float(cBase[ci]) - 128
                    let cr = Float(cBase[ci + 1]) - 128
                    let o = (j * w + i) * 3
                    out[o] = UInt8(max(0, min(255, yv + 1.402 * cr)))
                    out[o + 1] = UInt8(max(0, min(255, yv - 0.344136 * cb - 0.714136 * cr)))
                    out[o + 2] = UInt8(max(0, min(255, yv + 1.772 * cb)))
                }
            }
        }

        var depth: [Float32] = []
        var dw = 0, dh = 0
        if let dm = frame.sceneDepth?.depthMap, CVPixelBufferGetPixelFormatType(dm) == kCVPixelFormatType_DepthFloat32 {
            CVPixelBufferLockBaseAddress(dm, .readOnly)
            dw = CVPixelBufferGetWidth(dm)
            dh = CVPixelBufferGetHeight(dm)
            let stride = CVPixelBufferGetBytesPerRow(dm)
            if let base = CVPixelBufferGetBaseAddress(dm) {
                depth = [Float32](repeating: 0, count: dw * dh)
                depth.withUnsafeMutableBufferPointer { out in
                    for row in 0..<dh {
                        let src = base.advanced(by: row * stride).assumingMemoryBound(to: Float32.self)
                        for col in 0..<dw { out[row * dw + col] = src[col] }
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(dm, .readOnly)
        }

        return Keyframe(rgb: rgb, w: w, h: h, depth: depth, dw: dw, dh: dh,
                        cameraToWorld: frame.camera.transform,
                        intrinsics: frame.camera.intrinsics,
                        imageW: Float(W), imageH: Float(H))
    }
}
