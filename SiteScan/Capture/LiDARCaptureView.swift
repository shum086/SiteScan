import SwiftUI
import RealityKit

/// Main flow: camera opens with live LiDAR mesh → Record → walk → Stop → 3D model is built and saved.
struct LiDARCaptureView: View {
    /// Called after the files are saved to the current room.
    var onFinished: () -> Void
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var rec = LiDARRecorder()

    enum Phase { case ready, recording, processing, failed(String) }
    @State private var phase: Phase = .ready
    @State private var progress: Double = 0
    @State private var started = Date()

    var body: some View {
        ZStack {
            CaptureARView(view: rec.arView).ignoresSafeArea()

            VStack {
                // Top status
                HStack(spacing: 10) {
                    if case .recording = phase {
                        TimelineView(.periodic(from: started, by: 1)) { ctx in
                            let s = Int(ctx.date.timeIntervalSince(started))
                            Label(String(format: "%d:%02d", s / 60, s % 60), systemImage: "record.circle.fill")
                                .foregroundStyle(.red).monospacedDigit().bold()
                        }
                    }
                    Text(rec.status).font(.subheadline).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
                .padding(.top, 8)

                if case .recording = phase {
                    HStack {
                        Label("\(rec.meshCount) mesh", systemImage: "cube.transparent")
                        Label("\(rec.keyframeCount) colour frames", systemImage: "photo.stack")
                    }
                    .font(.caption.bold())
                    .padding(6)
                    .background(.ultraThinMaterial, in: Capsule())
                }

                Spacer()

                bottomBar
                    .padding(.bottom, 30)
            }

            if case .processing = phase {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView(value: progress).progressViewStyle(.linear).frame(width: 240).tint(.white)
                    Text(progress < 0.15 ? "Joining LiDAR mesh…" : progress < 0.96 ? "Colouring from camera frames…" : "Saving 3D files…")
                        .foregroundStyle(.white).bold()
                    Text("\(Int(progress * 100))%").foregroundStyle(.white).monospacedDigit()
                }
            }
        }
        .statusBarHidden()
        .onAppear { rec.startPreview() }
        .onDisappear { rec.stop() }
    }

    @ViewBuilder private var bottomBar: some View {
        switch phase {
        case .ready:
            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered).tint(.white)
                    .frame(width: 90)
                Spacer()
                Button {
                    started = Date()
                    rec.startRecording()
                    phase = .recording
                } label: {
                    Circle().fill(.red).frame(width: 74, height: 74)
                        .overlay(Circle().stroke(.white, lineWidth: 5).frame(width: 86, height: 86))
                }
                .accessibilityLabel("Start recording")
                .disabled(!LiDARRecorder.isSupported)
                Spacer()
                Color.clear.frame(width: 90, height: 1)
            }
            .padding(.horizontal, 24)
        case .recording:
            Button { finish() } label: {
                RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 34, height: 34)
                    .frame(width: 74, height: 74)
                    .background(Circle().fill(.white))
            }
            .accessibilityLabel("Stop and build 3D")
        case .processing:
            EmptyView()
        case .failed(let message):
            VStack(spacing: 10) {
                Text(message).foregroundStyle(.white).padding(8)
                    .background(.red.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func finish() {
        let capture = rec.finishCapture()
        guard !capture.anchors.isEmpty else {
            phase = .failed("No LiDAR mesh was captured. Try again and move slowly.")
            return
        }
        guard let project = store.currentProject, let room = store.currentRoom else {
            phase = .failed("No project open.")
            return
        }
        phase = .processing
        progress = 0
        let projectID = project.id, roomID = room.id
        DispatchQueue.global(qos: .userInitiated).async {
            let mesh = MeshBuilder.build(capture) { p in
                DispatchQueue.main.async { progress = max(progress, min(p, 0.96)) }
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
            do {
                let files = try MeshIO.writeAll(mesh, folder: folder)
                DispatchQueue.main.async {
                    progress = 1
                    let names = store.saveMesh(files, roomID: roomID, project: projectID)
                    store.updateRoom { $0.meshFiles = names }
                    onFinished()
                    dismiss()
                }
            } catch {
                DispatchQueue.main.async { phase = .failed("Could not save: \(error.localizedDescription)") }
            }
        }
    }
}

struct CaptureARView: UIViewRepresentable {
    let view: ARView
    func makeUIView(context: Context) -> ARView { view }
    func updateUIView(_ uiView: ARView, context: Context) {}
}
