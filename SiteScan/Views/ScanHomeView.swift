import SwiftUI

/// Main screen: one big Scan button, then the scans of the current project.
struct ScanHomeView: View {
    @EnvironmentObject var store: ProjectStore
    var openTab: (AppTab) -> Void
    @State private var capturing = false
    @State private var showProjects = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 14) {
                        Button(action: startScan) {
                            ZStack {
                                Circle().fill(.red.gradient).frame(width: 150, height: 150)
                                    .shadow(color: .red.opacity(0.35), radius: 16, y: 6)
                                VStack(spacing: 4) {
                                    Image(systemName: "viewfinder").font(.system(size: 40, weight: .bold))
                                    Text("SCAN").font(.title3.bold())
                                }
                                .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!LiDARRecorder.isSupported)
                        Text(LiDARRecorder.isSupported
                             ? "Press Scan, then the red button. Walk slowly around the room or object. Press Stop to build the 3D model."
                             : "This iPhone has no LiDAR sensor. Use an iPhone Pro or iPad Pro.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }

                if let project = store.currentProject {
                    Section {
                        ForEach(project.rooms) { room in
                            Button {
                                store.currentRoomID = room.id
                                openTab(room.meshFiles?.isEmpty == false || room.modelFile != nil ? .model : .room)
                            } label: {
                                HStack {
                                    Image(systemName: room.meshFiles?.isEmpty == false ? "cube.fill" : "square.dashed")
                                        .foregroundStyle(room.meshFiles?.isEmpty == false ? .blue : .secondary)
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
