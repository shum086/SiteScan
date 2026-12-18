import SwiftUI
import PhotosUI
import RoomPlan
import ARKit

struct ScanTabView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var showScanner = false
    @State private var showMeshScanner = false
    @State private var showCamera = false
    @State private var libraryItems: [PhotosPickerItem] = []
    @State private var planImage: UIImage?
    @State private var summary: RoomSummary?
    @State private var sharePicture: UIImage?

    var body: some View {
        VStack(spacing: 0) {
            CurrentRoomHeader()
            if let project = store.currentProject, let room = store.currentRoom {
                content(project: project, room: room)
            } else {
                NoSelectionView()
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            RoomScanView { captured in
                guard let project = store.currentProject, let room = store.currentRoom else { return }
                let files = store.saveScan(captured, roomID: room.id, project: project.id)
                store.updateRoom {
                    $0.scanFile = files.scan
                    $0.modelFile = files.model
                }
                refreshPlan()
            }
        }
        .fullScreenCover(isPresented: $showMeshScanner) {
            LiDARCaptureView { }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in addPhoto(image) }.ignoresSafeArea()
        }
        .onChange(of: libraryItems) {
            let items = libraryItems
            libraryItems = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        addPhoto(image)
                    }
                }
            }
        }
        .onAppear(perform: refreshPlan)
        .onChange(of: store.currentRoomID) { refreshPlan() }
        .onChange(of: store.currentRoom?.scanFile) { refreshPlan() }
    }

    @ViewBuilder
    private func content(project: SiteProject, room: RoomRecord) -> some View {
        List {
            Section {
                if RoomCaptureSession.isSupported {
                    Button {
                        showScanner = true
                    } label: {
                        Label(room.scanFile == nil ? "Floor plan scan (walls, doors, windows)" : "Re-do floor plan scan",
                              systemImage: "camera.metering.matrix")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowInsets(EdgeInsets())
                } else {
                    Text("This iPhone has no LiDAR. Use an iPhone Pro / iPad Pro.")
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("Tip: walk slowly along the walls, point at corners, doors and windows. Good light helps.")
            }

            Section {
                if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
                    Button {
                        showMeshScanner = true
                    } label: {
                        Label(room.meshFiles?.isEmpty == false ? "Re-do 3D scan" : "3D scan (camera + LiDAR)",
                              systemImage: "cube.transparent")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(room.meshFiles ?? [], id: \.self) { name in
                    ShareLink(item: store.fileURL(name, project: project.id)) {
                        Label("Share \((name as NSString).pathExtension.uppercased()) file", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("3D mesh")
            } footer: {
                Text("Coloured LiDAR mesh. Exports PLY, OBJ, STL and USDZ for SketchUp, Blender, Rhino or the SiteScan web app.")
            }

            if let planImage {
                Section {
                    Image(uiImage: planImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 380)
                    if let sharePicture {
                        ShareLink(item: Image(uiImage: sharePicture),
                                  preview: SharePreview("\(room.name) plan", image: Image(uiImage: planImage))) {
                            Label("Share plan picture (WhatsApp)", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)
                    }
                } header: {
                    Text("2D plan (mm)")
                } footer: {
                    Text(Format.accuracyNote)
                }
            }

            if let summary {
                Section("Room summary") {
                    LabeledContent("Room size (L x W)", value: summary.sizeText)
                    LabeledContent("Floor area", value: summary.areaText)
                    LabeledContent("Ceiling height", value: summary.ceilingText)
                    LabeledContent("Perimeter", value: "\(Format.mm(summary.perimeter)) mm")
                    LabeledContent("Walls", value: "\(summary.walls.count)")
                    LabeledContent("Doors / windows / openings", value: "\(summary.doors.count) / \(summary.windows.count) / \(summary.openings.count)")
                }
                Section("Wall lengths (mm)") {
                    ForEach(summary.walls, id: \.tag) { w in
                        LabeledContent(w.tag, value: Format.mm(w.width))
                    }
                }
                let items = summary.doors + summary.windows + summary.openings
                if !items.isEmpty {
                    Section("Doors, windows, openings (W x H mm)") {
                        ForEach(items, id: \.tag) { i in
                            LabeledContent(i.tag, value: "\(Format.mm(i.width)) x \(Format.mm(i.height))")
                        }
                    }
                }
            }

            Section("Photos") {
                HStack {
                    Button("Camera", systemImage: "camera") { showCamera = true }
                        .buttonStyle(.bordered)
                    PhotosPicker(selection: $libraryItems, maxSelectionCount: 10, matching: .images) {
                        Label("Library", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(room.photos) { photo in
                    PhotoRow(projectID: project.id, photo: photo)
                }
                .onDelete { offsets in store.updateRoom { $0.photos.remove(atOffsets: offsets) } }
            }

            Section("Room notes") {
                TextEditor(text: Binding(
                    get: { store.currentRoom?.notes ?? "" },
                    set: { value in store.updateRoom { $0.notes = value } }
                ))
                .frame(minHeight: 100)
            }
        }
    }

    private func addPhoto(_ image: UIImage) {
        guard let project = store.currentProject,
              let photo = store.savePhoto(image, project: project.id) else { return }
        store.updateRoom { $0.photos.append(photo) }
    }

    private func refreshPlan() {
        guard let project = store.currentProject, let room = store.currentRoom,
              let captured = store.loadScan(room.scanFile, project: project.id) else {
            planImage = nil
            summary = nil
            sharePicture = nil
            return
        }
        let s = RoomSummary(room: captured)
        summary = s
        planImage = PlanRenderer.image(for: s, size: CGSize(width: 1000, height: 1000))
        sharePicture = PlanRenderer.shareImage(
            for: s, title: room.name,
            subtitle: [project.name, project.address].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

struct PhotoRow: View {
    @EnvironmentObject var store: ProjectStore
    let projectID: UUID
    let photo: SitePhoto

    var body: some View {
        HStack(alignment: .top) {
            if let img = store.loadPhoto(photo, project: projectID) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: 80, height: 80).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            TextField("Caption (e.g. DB box location)", text: Binding(
                get: { store.currentRoom?.photos.first { $0.id == photo.id }?.caption ?? "" },
                set: { value in
                    store.updateRoom { room in
                        if let i = room.photos.firstIndex(where: { $0.id == photo.id }) {
                            room.photos[i].caption = value
                        }
                    }
                }
            ), axis: .vertical)
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
