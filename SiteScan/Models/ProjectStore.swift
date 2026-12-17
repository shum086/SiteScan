import Foundation
import UIKit
import RoomPlan

/// Saves all projects as JSON in the app's Documents folder.
/// Each project gets its own folder for scans, 3D models and photos.
/// (Files app > On My iPhone > SiteScan shows these files.)
@MainActor
final class ProjectStore: ObservableObject {
    @Published var projects: [SiteProject] = []
    /// The project and room every tab works on.
    @Published var currentProjectID: UUID?
    @Published var currentRoomID: UUID?

    let root: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var indexURL: URL { root.appendingPathComponent("projects.json") }

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        projects = (try? decoder.decode([SiteProject].self, from: data)) ?? []
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(projects) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func folder(for projectID: UUID) -> URL {
        let url = root.appendingPathComponent(projectID.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func fileURL(_ name: String, project projectID: UUID) -> URL {
        folder(for: projectID).appendingPathComponent(name)
    }

    func addProject() {
        let p = SiteProject(name: "New site \(Format.date.string(from: Date()))",
                            rooms: [RoomRecord(name: "Room 1")])
        projects.insert(p, at: 0)
        currentProjectID = p.id
        currentRoomID = p.rooms.first?.id
    }

    // MARK: Current selection

    var projectIndex: Int? { projects.firstIndex { $0.id == currentProjectID } }
    var roomIndex: Int? {
        guard let p = projectIndex else { return nil }
        return projects[p].rooms.firstIndex { $0.id == currentRoomID }
    }
    var currentProject: SiteProject? { projectIndex.map { projects[$0] } }
    var currentRoom: RoomRecord? {
        guard let p = projectIndex, let r = roomIndex else { return nil }
        return projects[p].rooms[r]
    }

    func select(project: SiteProject) {
        currentProjectID = project.id
        currentRoomID = project.rooms.first?.id
    }

    func addRoom() {
        guard let p = projectIndex else { return }
        let room = RoomRecord(name: "Room \(projects[p].rooms.count + 1)")
        projects[p].rooms.append(room)
        currentRoomID = room.id
    }

    /// Change the current room in place (auto-saves).
    func updateRoom(_ change: (inout RoomRecord) -> Void) {
        guard let p = projectIndex, let r = roomIndex else { return }
        change(&projects[p].rooms[r])
    }

    func updateProject(_ change: (inout SiteProject) -> Void) {
        guard let p = projectIndex else { return }
        change(&projects[p])
    }

    func deleteProjects(at offsets: IndexSet) {
        for i in offsets {
            try? FileManager.default.removeItem(at: folder(for: projects[i].id))
        }
        projects.remove(atOffsets: offsets)
        if projectIndex == nil { currentProjectID = nil; currentRoomID = nil }
    }

    /// Folder for finished PDFs, visible in the Files app.
    var reportsFolder: URL {
        let url = root.appendingPathComponent("Reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Files

    func saveScan(_ room: CapturedRoom, roomID: UUID, project projectID: UUID) -> (scan: String?, model: String?) {
        let scanName = "\(roomID.uuidString)-scan.json"
        let modelName = "\(roomID.uuidString)-model.usdz"
        var scanSaved: String?
        var modelSaved: String?
        if let data = try? JSONEncoder().encode(room) {
            try? data.write(to: fileURL(scanName, project: projectID), options: .atomic)
            scanSaved = scanName
        }
        let modelURL = fileURL(modelName, project: projectID)
        try? FileManager.default.removeItem(at: modelURL)
        if (try? room.export(to: modelURL)) != nil {
            modelSaved = modelName
        }
        return (scanSaved, modelSaved)
    }

    /// Moves exported mesh files into the project folder; returns their new names.
    func saveMesh(_ urls: [URL], roomID: UUID, project projectID: UUID) -> [String] {
        urls.compactMap { url in
            let name = "\(roomID.uuidString)-mesh.\(url.pathExtension)"
            let dest = fileURL(name, project: projectID)
            try? FileManager.default.removeItem(at: dest)
            do { try FileManager.default.moveItem(at: url, to: dest); return name } catch { return nil }
        }
    }

    func loadScan(_ fileName: String?, project projectID: UUID) -> CapturedRoom? {
        guard let fileName,
              let data = try? Data(contentsOf: fileURL(fileName, project: projectID)) else { return nil }
        return try? JSONDecoder().decode(CapturedRoom.self, from: data)
    }

    func savePhoto(_ image: UIImage, project projectID: UUID) -> SitePhoto? {
        let name = "photo-\(UUID().uuidString).jpg"
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        do {
            try data.write(to: fileURL(name, project: projectID), options: .atomic)
            return SitePhoto(fileName: name)
        } catch { return nil }
    }

    func loadPhoto(_ photo: SitePhoto, project projectID: UUID) -> UIImage? {
        UIImage(contentsOfFile: fileURL(photo.fileName, project: projectID).path)
    }
}
