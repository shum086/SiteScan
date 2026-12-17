import SwiftUI
import SceneKit

/// 3D tab: spin / pinch the scanned room model.
struct ModelTabView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var showMesh = false

    var body: some View {
        VStack(spacing: 0) {
            CurrentRoomHeader()
            if let project = store.currentProject, let room = store.currentRoom {
                let meshFile = room.meshFiles?.first(where: { $0.hasSuffix(".obj") }) ?? room.meshFiles?.first
                if room.modelFile != nil && meshFile != nil {
                    Picker("Model", selection: $showMesh) {
                        Text("Room plan model").tag(false)
                        Text("Mesh scan").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }
                if let file = (showMesh || room.modelFile == nil) ? (meshFile ?? room.modelFile) : room.modelFile {
                    let url = store.fileURL(file, project: project.id)
                    if let scene = try? SCNScene(url: url) {
                        SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                            .id(url)
                        HStack {
                            Text("Drag to spin · pinch to zoom").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            ShareLink(item: url) { Label("Share 3D (USDZ)", systemImage: "square.and.arrow.up") }
                        }
                        .padding()
                    } else {
                        ContentUnavailableView("3D file could not open", systemImage: "cube.transparent")
                    }
                } else {
                    ContentUnavailableView("No scan yet",
                                           systemImage: "cube",
                                           description: Text("Scan this room in the Scan tab first."))
                }
            } else {
                NoSelectionView()
            }
        }
    }
}
