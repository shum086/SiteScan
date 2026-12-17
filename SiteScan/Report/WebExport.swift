import UIKit

/// One-file export of a project for the SiteScan web app
/// (plans in metres, photos as JPEG base64).
@MainActor
enum WebExport {
    struct Pt: Codable { let x: Double; let y: Double }
    struct Item: Codable { let tag: String; let a: Pt; let b: Pt; let width: Double; let height: Double; let bottom: Double }
    struct Furniture: Codable { let tag: String; let corners: [Pt]; let width: Double; let depth: Double; let height: Double }
    struct Plan: Codable {
        let ceilingHeight: Double
        let floorArea: Double?
        let walls: [Item]; let doors: [Item]; let windows: [Item]; let openings: [Item]
        let furniture: [Furniture]
    }
    struct Photo: Codable { let caption: String; let jpegBase64: String }
    struct Measure: Codable { let label: String; let mm: Double }
    struct Room: Codable { let name: String; let notes: String; let measurements: [Measure]; let photos: [Photo]; let plan: Plan? }
    struct Project: Codable { let name: String; let address: String; let client: String; let date: Date; let notes: String }
    struct File: Codable { var format = "sitescan-project"; var version = 1; let project: Project; let rooms: [Room] }

    static func build(project: SiteProject, store: ProjectStore) throws -> URL {
        func pt(_ p: CGPoint) -> Pt { Pt(x: Double(p.x), y: Double(p.y)) }
        func item(_ i: RoomSummary.Item) -> Item {
            Item(tag: i.tag, a: pt(i.a), b: pt(i.b), width: Double(i.width), height: Double(i.height), bottom: Double(i.bottomAboveFloor))
        }
        let rooms: [Room] = project.rooms.map { room in
            var plan: Plan?
            if let captured = store.loadScan(room.scanFile, project: project.id) {
                let s = RoomSummary(room: captured)
                plan = Plan(ceilingHeight: Double(s.ceilingHeight), floorArea: s.floorArea,
                            walls: s.walls.map(item), doors: s.doors.map(item),
                            windows: s.windows.map(item), openings: s.openings.map(item),
                            furniture: s.furniture.map {
                                Furniture(tag: $0.tag, corners: $0.corners.map(pt),
                                          width: Double($0.size.x), depth: Double($0.size.z), height: Double($0.size.y))
                            })
            }
            let photos: [Photo] = room.photos.compactMap { p in
                guard let img = store.loadPhoto(p, project: project.id),
                      let data = resized(img, maxSide: 1600).jpegData(compressionQuality: 0.75) else { return nil }
                return Photo(caption: p.caption, jpegBase64: data.base64EncodedString())
            }
            return Room(name: room.name, notes: room.notes,
                        measurements: room.measurements.map { Measure(label: $0.label, mm: $0.millimetres) },
                        photos: photos, plan: plan)
        }
        let file = File(project: Project(name: project.name, address: project.address, client: project.client,
                                         date: project.date, notes: project.notes),
                        rooms: rooms)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        let safeName = project.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = store.reportsFolder.appendingPathComponent("\(safeName).sitescan.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
