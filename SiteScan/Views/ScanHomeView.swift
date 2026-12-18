import SwiftUI
import RoomPlan

/// Main screen: one big Scan button, then the scans of the current project.
struct ScanHomeView: View {
    @EnvironmentObject var store: ProjectStore
    var openTab: (AppTab) -> Void
    @State private var capturing = false
    @State private var planScanning = false
    @State private var showProjects = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 14) {
                        Button(action: startPlanScan) {
                            ZStack {
                                Circle().fill(.red.gradient).frame(width: 150, height: 150)
                                    .shadow(color: .red.opacity(0.35), radius: 16, y: 6)
                                VStack(spacing: 4) {
                                    Image(systemName: "viewfinder").font(.system(size: 40, weight: .bold))
                                    Text("SCAN ROOM").font(.headline.bold())
                                }
                                .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!RoomCaptureSession.isSupported)
                        Text(RoomCaptureSession.isSupported
                             ? "Scans one room into a measured floor plan: wall lengths, doors, windows, ceiling height and area."
                             : "This iPhone has no LiDAR sensor. Use an iPhone Pro or iPad Pro.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if LiDARRecorder.isSupported {
                            Button(action: startScan) {
                                Label("3D colour scan (objects, details)", systemImage: "cube.transparent")
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }

                if let project = store.currentProject {
                    Section {
                        ForEach(project.rooms) { room in
                            Button {
                                store.currentRoomID = room.id
                                openTab(room.scanFile == nil && room.meshFiles?.isEmpty == false ? .model : .room)
                            } label: {
                                HStack {
                                    Image(systemName: room.scanFile != nil ? "square.split.bottomrightquarter.fill" : room.meshFiles?.isEmpty == false ? "cube.fill" : "square.dashed")
                                        .foregroundStyle(room.scanFile != nil || room.meshFiles?.isEmpty == false ? .blue : .secondary)
                                    VStack(alignment: .leading) {
                                        Text(room.name).foregroundStyle(.primary)
                                        Text(summary(room)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                            }
                        }
                    } header: {
                        Text("Scans in \(project.name)")
                    }
                }
            }
            .navigationTitle("SiteScan")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showProjects = true } label: { Label("Projects", systemImage: "folder") }
                }
            }
            .sheet(isPresented: $showProjects) {
                ProjectListView(openTab: { tab in
                    showProjects = false
                    openTab(tab)
                })
            }
            .fullScreenCover(isPresented: $capturing) {
                LiDARCaptureView { openTab(.model) }
            }
            .fullScreenCover(isPresented: $planScanning) {
                RoomScanView { captured in
                    guard let project = store.currentProject, let room = store.currentRoom else { return }
                    let files = store.saveScan(captured, roomID: room.id, project: project.id)
                    store.updateRoom {
                        $0.scanFile = files.scan
                        $0.modelFile = files.model
                    }
                    openTab(.room)
                }
            }
        }
    }

    private func summary(_ room: RoomRecord) -> String {
        var parts: [String] = []
        if room.meshFiles?.isEmpty == false { parts.append("3D scan") }
        if room.scanFile != nil { parts.append("floor plan") }
        if !room.measurements.isEmpty { parts.append("\(room.measurements.count) measurements") }
        if !room.photos.isEmpty { parts.append("\(room.photos.count) photos") }
        return parts.isEmpty ? "Not scanned yet" : parts.joined(separator: " · ")
    }

    /// Floor plan scan: reuse the current room if it has no plan yet, else add a new room.
    private func startPlanScan() {
        if store.currentProject == nil { store.addProject() }
        if let room = store.currentRoom, room.scanFile == nil {
            // reuse the empty room
        } else {
            store.addRoom()
        }
        planScanning = true
    }

    /// Makes a project if needed and a new room for this scan, then opens the camera.
    private func startScan() {
        if store.currentProject == nil { store.addProject() }
        if let room = store.currentRoom, room.meshFiles == nil || room.meshFiles?.isEmpty == true {
            // reuse the empty room
        } else {
            store.addRoom()
        }
        capturing = true
    }
}
