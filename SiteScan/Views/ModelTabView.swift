import SwiftUI
import SceneKit

/// 3D tab: spin / pinch the scanned room model.
struct ModelTabView: View {
    @EnvironmentObject var store: ProjectStore

    var body: some View {
        VStack(spacing: 0) {
            CurrentRoomHeader()
            if let project = store.currentProject, let room = store.currentRoom {
                if let file = room.modelFile {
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
