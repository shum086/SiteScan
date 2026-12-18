import Foundation

/// One tap-to-measure result, stored in millimetres.
struct SiteMeasurement: Identifiable, Codable, Hashable {
    var id = UUID()
    var label: String
    var millimetres: Double
    var date = Date()
}

struct SitePhoto: Identifiable, Codable, Hashable {
    var id = UUID()
    var fileName: String
    var caption: String = ""
}

struct RoomRecord: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    /// RoomPlan scan saved as JSON (CapturedRoom is Codable).
    var scanFile: String?
    /// 3D model exported as USDZ.
    var modelFile: String?
    var measurements: [SiteMeasurement] = []
    var photos: [SitePhoto] = []
    var notes: String = ""
    /// LiDAR mesh scan files (obj / ply / stl / usdz). Optional so older saves still load.
    var meshFiles: [String]?
}

struct SiteProject: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var address: String = ""
    var client: String = ""
    var date = Date()
    var notes: String = ""
    var rooms: [RoomRecord] = []
}

enum Format {
    static let mmFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.groupingSeparator = ","
        return f
    }()

    /// Metres -> "3,250"
    static func mm(_ metres: Float) -> String { mm(Double(metres) * 1000) }
    static func mm(_ millimetres: Double) -> String {
        mmFormatter.string(from: NSNumber(value: millimetres.rounded())) ?? "\(Int(millimetres))"
    }

    /// Printed on every plan and PDF.
    static let accuracyNote = "Measured with iPhone LiDAR (Apple RoomPlan). Accuracy about ±1–2 cm (±10–20 mm). Check critical sizes with a laser or tape before fabrication or ordering."

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()
}
