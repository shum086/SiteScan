import SwiftUI
import SceneKit

/// 3D tab: the coloured LiDAR scan (or the room-plan model). Tap "Measure" then two points.
struct ModelTabView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var scene: SCNScene?
    @State private var loadedKey = ""
    @State private var loading = false
    @State private var showPlanModel = false
    @State private var measuring = false
    @State private var distanceMM: Double?
    @State private var resetToken = UUID()
    @State private var askName = false
    @State private var name = ""
    @State private var info = ""

    var body: some View {
        VStack(spacing: 0) {
            CurrentRoomHeader()
            if let project = store.currentProject, let room = store.currentRoom {
                let plyName = room.meshFiles?.first(where: { $0.hasSuffix(".ply") })
                if plyName != nil && room.modelFile != nil {
                    Picker("Model", selection: $showPlanModel) {
                        Text("3D scan").tag(false)
                        Text("Floor-plan model").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal).padding(.top, 6)
                }
                ZStack(alignment: .top) {
                    if let scene {
                        MeshSceneView(scene: scene, measuring: measuring, resetToken: resetToken) { distanceMM = $0 }
                    } else if loading {
                        ProgressView("Opening 3D…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView("No 3D scan yet", systemImage: "cube",
                                               description: Text("Go to the Scan tab and press SCAN."))
                    }
                    if measuring {
                        Text(distanceMM.map { "\(Format.mm($0)) mm" } ?? "Tap the first point, then the second")
                            .font(distanceMM == nil ? .subheadline : .title.bold())
                            .monospacedDigit()
                            .padding(10)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 10)
                    }
                }
                .task(id: "\(project.id)-\(room.id)-\(plyName ?? "")-\(room.modelFile ?? "")-\(showPlanModel)") {
                    await load(project: project, room: room, ply: plyName)
                }

                HStack {
                    if scene != nil {
                        Button(measuring ? "Done" : "Measure", systemImage: "ruler") {
                            measuring.toggle()
                            distanceMM = nil
                            resetToken = UUID()
                        }
                        .buttonStyle(.borderedProminent)
                        if measuring, distanceMM != nil {
                            Button("Save") { askName = true }.buttonStyle(.bordered)
                        }
                    }
                    Spacer()
                    if let files = room.meshFiles, !files.isEmpty {
                        Menu {
                            ForEach(files, id: \.self) { f in
                                ShareLink(item: store.fileURL(f, project: project.id)) {
                                    Text((f as NSString).pathExtension.uppercased())
                                }
                            }
                        } label: { Label("Export", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal).padding(.vertical, 8)
                if !info.isEmpty {
                    Text(info).font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                }
            } else {
                NoSelectionView()
            }
        }
        .alert("Name this measurement", isPresented: $askName) {
            TextField("e.g. Wall A to window", text: $name)
            Button("Save") {
                if let d = distanceMM {
                    let label = name.isEmpty ? "3D measurement \((store.currentRoom?.measurements.count ?? 0) + 1)" : name
                    store.updateRoom { $0.measurements.append(SiteMeasurement(label: label, millimetres: d)) }
                }
                name = ""; distanceMM = nil; resetToken = UUID()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func load(project: SiteProject, room: RoomRecord, ply: String?) async {
        measuring = false; distanceMM = nil
        if let ply, !showPlanModel {
            let url = store.fileURL(ply, project: project.id)
            loading = true; scene = nil
            let mesh = await Task.detached(priority: .userInitiated) { MeshIO.readPLY(url) }.value
            loading = false
            if let mesh {
                scene = MeshIO.scene(mesh)
                let (lo, hi) = mesh.bounds
                let e = hi - lo
                info = "Approx. \(Format.mm(e.x)) x \(Format.mm(e.z)) x \(Format.mm(e.y)) mm (W x D x H) · \(mesh.triangleCount.formatted()) triangles"
            } else { info = "Could not open the 3D scan file." }
        } else if let model = room.modelFile {
            scene = try? SCNScene(url: store.fileURL(model, project: project.id))
            info = "Floor-plan model from the room-plan scan."
        } else {
            scene = nil; info = ""
        }
    }
}

/// SceneKit view with orbit controls and tap-to-measure.
struct MeshSceneView: UIViewRepresentable {
    let scene: SCNScene
    let measuring: Bool
    let resetToken: UUID
    var onDistance: (Double?) -> Void

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = scene
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = true
        v.backgroundColor = .secondarySystemBackground
        v.antialiasingMode = .multisampling4X
        v.defaultCameraController.interactionMode = .orbitTurntable
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        v.addGestureRecognizer(tap)
        context.coordinator.view = v
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if v.scene !== scene { v.scene = scene; c.clear() }
        if c.lastReset != resetToken { c.lastReset = resetToken; c.clear() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: MeshSceneView
        weak var view: SCNView?
        var lastReset: UUID
        private var points: [SCNVector3] = []
        private let marks = SCNNode()

        init(_ p: MeshSceneView) { parent = p; lastReset = p.resetToken }

        func clear() {
            marks.childNodes.forEach { $0.removeFromParentNode() }
            points.removeAll()
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard parent.measuring, let v = view, let scene = v.scene else { return }
            if marks.parent !== scene.rootNode { scene.rootNode.addChildNode(marks) }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true])
            guard let hit = hits.first(where: { !$0.node.isDescendant(of: marks) }) else { return }
            if points.count >= 2 { clear() }
            let p = hit.worldCoordinates
            points.append(p)
            let s = SCNSphere(radius: 0.012)
            s.firstMaterial?.diffuse.contents = UIColor.systemRed
            s.firstMaterial?.lightingModel = .constant
            s.firstMaterial?.readsFromDepthBuffer = false
            let n = SCNNode(geometry: s); n.position = p; n.renderingOrder = 10
            marks.addChildNode(n)
            if points.count == 2 {
                let a = points[0], b = points[1]
                let src = SCNGeometrySource(vertices: [a, b])
                let el = SCNGeometryElement(indices: [Int32(0), Int32(1)], primitiveType: .line)
                let line = SCNGeometry(sources: [src], elements: [el])
                line.firstMaterial?.diffuse.contents = UIColor.systemRed
                line.firstMaterial?.lightingModel = .constant
                line.firstMaterial?.readsFromDepthBuffer = false
                let ln = SCNNode(geometry: line); ln.renderingOrder = 10
                marks.addChildNode(ln)
                let d = sqrt(pow(b.x - a.x, 2) + pow(b.y - a.y, 2) + pow(b.z - a.z, 2))
                parent.onDistance(Double(d) * 1000)
            } else {
                parent.onDistance(nil)
            }
        }
    }
}

private extension SCNNode {
    func isDescendant(of other: SCNNode) -> Bool {
        var n: SCNNode? = self
        while let cur = n { if cur === other { return true }; n = cur.parent }
        return false
    }
}
