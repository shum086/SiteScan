import SwiftUI
import ARKit
import SceneKit

/// Tape-measure tab: aim the centre dot, tap "+" for point A, then point B.
struct MeasureTabView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var measuring = false

    var body: some View {
        VStack(spacing: 0) {
            CurrentRoomHeader()
            if let room = store.currentRoom {
                List {
                    Section {
                        Button {
                            measuring = true
                        } label: {
                            Label("Start measuring", systemImage: "ruler")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .listRowInsets(EdgeInsets())
                    } footer: {
                        Text("LiDAR measuring is good to about ±1 cm at short range. Check critical sizes (e.g. cabinet niches) with a laser or tape before fabrication.")
                    }

                    Section("Saved measurements (mm)") {
                        if room.measurements.isEmpty {
                            Text("None yet").foregroundStyle(.secondary)
                        }
                        ForEach(room.measurements) { m in
                            HStack {
                                TextField("Label", text: Binding(
                                    get: { store.currentRoom?.measurements.first { $0.id == m.id }?.label ?? "" },
                                    set: { value in
                                        store.updateRoom { r in
                                            if let i = r.measurements.firstIndex(where: { $0.id == m.id }) {
                                                r.measurements[i].label = value
                                            }
                                        }
                                    }))
                                Spacer()
                                Text("\(Format.mm(m.millimetres)) mm").monospacedDigit().bold()
                            }
                        }
                        .onDelete { offsets in store.updateRoom { $0.measurements.remove(atOffsets: offsets) } }
                    }
                }
                .fullScreenCover(isPresented: $measuring) {
                    MeasureView { label, mm in
                        let name = label.isEmpty ? "Measurement \(room.measurements.count + 1)" : label
                        store.updateRoom { $0.measurements.append(SiteMeasurement(label: name, millimetres: mm)) }
                    }
                }
            } else {
                NoSelectionView()
            }
        }
    }
}

struct MeasureView: View {
    var onSave: (String, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ar = MeasureController()
    @State private var askName = false
    @State private var name = ""

    var body: some View {
        ZStack {
            ARViewRepresentable(view: ar.sceneView).ignoresSafeArea()

            // Aim dot
            Circle().stroke(.white, lineWidth: 2).frame(width: 22, height: 22)
                .overlay(Circle().fill(.yellow).frame(width: 5, height: 5))
                .shadow(radius: 2)

            VStack {
                Text(ar.distanceMM.map { "\(Format.mm($0)) mm" } ?? ar.status)
                    .font(ar.distanceMM == nil ? .subheadline : .largeTitle.bold())
                    .monospacedDigit()
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 60)
                Spacer()
                HStack(spacing: 24) {
                    Button("Close") { dismiss() }
                        .buttonStyle(.bordered)
                    Button { ar.addPoint() } label: {
                        Image(systemName: "plus").font(.title.bold())
                            .frame(width: 70, height: 70)
                            .background(.white, in: Circle())
                            .foregroundStyle(.black)
                    }
                    Button("Save") { askName = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(ar.distanceMM == nil)
                }
                .padding(.bottom, 40)
            }
        }
        .onAppear { ar.start() }
        .onDisappear { ar.pause() }
        .alert("Name this measurement", isPresented: $askName) {
            TextField("e.g. Kitchen wall length", text: $name)
            Button("Save") {
                if let d = ar.distanceMM { onSave(name, d) }
                name = ""
                ar.reset()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

final class MeasureController: NSObject, ObservableObject {
    let sceneView = ARSCNView(frame: .zero)
    @Published var distanceMM: Double?
    @Published var status = "Aim the dot at a surface, then tap +"
    private var points: [SCNVector3] = []
    private var nodes: [SCNNode] = []

    func start() {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh   // uses LiDAR
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        sceneView.autoenablesDefaultLighting = true
        sceneView.session.run(config)
    }

    func pause() { sceneView.session.pause() }

    func addPoint() {
        let centre = CGPoint(x: sceneView.bounds.midX, y: sceneView.bounds.midY)
        // Snap to a detected wall/floor first (most stable), else use the LiDAR depth estimate.
        func cast(_ target: ARRaycastQuery.Target) -> ARRaycastResult? {
            guard let q = sceneView.raycastQuery(from: centre, allowing: target, alignment: .any) else { return nil }
            return sceneView.session.raycast(q).first
        }
        guard let hit = cast(.existingPlaneGeometry) ?? cast(.estimatedPlane) else {
            status = "No surface found. Move closer and try again."
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if points.count >= 2 { reset() }
        let t = hit.worldTransform.columns.3
        let p = SCNVector3(t.x, t.y, t.z)
        points.append(p)
        addSphere(at: p)

        if points.count == 2 {
            let a = points[0], b = points[1]
            let d = sqrt(pow(b.x - a.x, 2) + pow(b.y - a.y, 2) + pow(b.z - a.z, 2))
            distanceMM = Double(d) * 1000
            addLine(a, b)
        } else {
            status = "Now aim at the second point and tap +"
        }
    }

    func reset() {
        nodes.forEach { $0.removeFromParentNode() }
        nodes.removeAll()
        points.removeAll()
        distanceMM = nil
        status = "Aim the dot at a surface, then tap +"
    }

    private func addSphere(at p: SCNVector3) {
        let sphere = SCNSphere(radius: 0.006)
        sphere.firstMaterial?.diffuse.contents = UIColor.systemYellow
        let node = SCNNode(geometry: sphere)
        node.position = p
        sceneView.scene.rootNode.addChildNode(node)
        nodes.append(node)
    }

    private func addLine(_ a: SCNVector3, _ b: SCNVector3) {
        let source = SCNGeometrySource(vertices: [a, b])
        let element = SCNGeometryElement(indices: [Int32(0), Int32(1)], primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        geometry.firstMaterial?.diffuse.contents = UIColor.systemYellow
        geometry.firstMaterial?.lightingModel = .constant
        let node = SCNNode(geometry: geometry)
        sceneView.scene.rootNode.addChildNode(node)
        nodes.append(node)
    }
}

struct ARViewRepresentable: UIViewRepresentable {
    let view: ARSCNView
    func makeUIView(context: Context) -> ARSCNView { view }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}
