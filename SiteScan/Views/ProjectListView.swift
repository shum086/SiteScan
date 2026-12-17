import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject var store: ProjectStore
    var openTab: (AppTab) -> Void
    @AppStorage("designerName") private var designerName = ""
    @AppStorage("companyName") private var companyName = ""

    var body: some View {
        NavigationStack {
            List {
                if store.projects.isEmpty {
                    Text("Tap + to start your first site.").foregroundStyle(.secondary)
                }
                ForEach($store.projects) { $project in
                    NavigationLink {
                        ProjectDetailView(project: $project, openTab: openTab)
                            .onAppear { if store.currentProjectID != project.id { store.select(project: project) } }
                    } label: {
                        HStack {
                            Image(systemName: project.id == store.currentProjectID ? "checkmark.circle.fill" : "building.2")
                                .foregroundStyle(project.id == store.currentProjectID ? .green : .secondary)
                            VStack(alignment: .leading) {
                                Text(project.name).font(.headline)
                                Text("\(project.rooms.count) room(s) · \(Format.date.string(from: project.date))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { store.deleteProjects(at: $0) }

                Section("Report signature") {
                    TextField("Your name", text: $designerName)
                    TextField("Company", text: $companyName)
                }
            }
            .navigationTitle("Projects")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { store.addProject() } label: { Image(systemName: "plus") }
                }
            }
        }
    }
}

struct ProjectDetailView: View {
    @EnvironmentObject var store: ProjectStore
    @Binding var project: SiteProject
    var openTab: (AppTab) -> Void
    @State private var webFile: URL?
    @State private var exportError: String?

    var body: some View {
        Form {
            Section("Site") {
                TextField("Project name", text: $project.name)
                TextField("Address (e.g. Blk 123 Tampines St 11 #05-67)", text: $project.address)
                TextField("Client", text: $project.client)
                DatePicker("Site visit", selection: $project.date, displayedComponents: .date)
            }
            Section("Rooms") {
                ForEach($project.rooms) { $room in
                    HStack {
                        TextField("Room name", text: $room.name)
                        Spacer()
                        if room.scanFile != nil { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green) }
                        Button("Open") {
                            store.currentProjectID = project.id
                            store.currentRoomID = room.id
                            openTab(.room)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .onDelete { project.rooms.remove(atOffsets: $0) }
                Button("Add room", systemImage: "plus") {
                    project.rooms.append(RoomRecord(name: "Room \(project.rooms.count + 1)"))
                }
            }
            Section("General notes") {
                TextEditor(text: $project.notes).frame(minHeight: 120)
            }
            Section {
                Button("Make PDF report", systemImage: "doc.richtext") {
                    store.currentProjectID = project.id
                    openTab(.report)
                }
            }
            Section {
                Button("Export for SiteScan web app", systemImage: "globe") {
                    do {
                        webFile = try WebExport.build(project: project, store: store)
                        exportError = nil
                    } catch {
                        exportError = error.localizedDescription
                    }
                }
                if let webFile {
                    ShareLink(item: webFile) {
                        Label("Send file (AirDrop, WhatsApp, Files)", systemImage: "square.and.arrow.up")
                    }
                }
                if let exportError { Text(exportError).foregroundStyle(.red) }
            } footer: {
                Text("Makes one .sitescan.json file with plans, measurements, notes and photos. Open it in the web app on your PC (Import tab).")
            }
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
