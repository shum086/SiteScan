import SwiftUI

@main
struct SiteScanApp: App {
    @StateObject private var store = ProjectStore()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(store)
                // Auto-save every change.
                .onChange(of: store.projects) { store.save() }
        }
    }
}

enum AppTab: Hashable { case scan, room, model, measure, report }

struct MainTabView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var tab: AppTab = .scan

    var body: some View {
        TabView(selection: $tab) {
            ScanHomeView(openTab: { tab = $0 })
                .tabItem { Label("Scan", systemImage: "viewfinder") }
                .tag(AppTab.scan)
            ModelTabView()
                .tabItem { Label("3D", systemImage: "cube") }
                .tag(AppTab.model)
            ScanTabView()
                .tabItem { Label("Room", systemImage: "square.split.bottomrightquarter") }
                .tag(AppTab.room)
            MeasureTabView()
                .tabItem { Label("Measure", systemImage: "ruler") }
                .tag(AppTab.measure)
            ReportTabView()
                .tabItem { Label("PDF", systemImage: "doc.richtext") }
                .tag(AppTab.report)
        }
    }
}

/// Shown at the top of each work tab: which project and room you are on.
struct CurrentRoomHeader: View {
    @EnvironmentObject var store: ProjectStore

    var body: some View {
        if let project = store.currentProject {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.headline).lineLimit(1)
                    Text(project.address.isEmpty ? "No address" : project.address)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Menu {
                    ForEach(project.rooms) { room in
                        Button(room.name) { store.currentRoomID = room.id }
                    }
                    Divider()
                    Button("Add room", systemImage: "plus") { store.addRoom() }
                } label: {
                    Label(store.currentRoom?.name ?? "Pick room", systemImage: "square.split.bottomrightquarter")
                        .font(.subheadline.bold())
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.thinMaterial)
        }
    }
}

/// Shown when no project/room is chosen yet.
struct NoSelectionView: View {
    var body: some View {
        ContentUnavailableView("No project open",
                               systemImage: "folder.badge.questionmark",
                               description: Text("Go to the Scan tab and press SCAN, or open a project from the folder button."))
    }
}
