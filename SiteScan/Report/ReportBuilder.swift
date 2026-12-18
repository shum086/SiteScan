import UIKit
import RoomPlan

/// Builds the A4 site measurement PDF.
@MainActor
enum ReportBuilder {
    static func build(project: SiteProject, store: ProjectStore,
                      designer: String, company: String) throws -> URL {
        let safeName = project.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = store.reportsFolder.appendingPathComponent("\(safeName) - Site Report.pdf")
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)   // A4
        let renderer = UIGraphicsPDFRenderer(bounds: page)

        try renderer.writePDF(to: url) { ctx in
            let w = PDFWriter(ctx: ctx, page: page,
                              footer: "\(project.name) · \(company.isEmpty ? "Site report" : company)")

            // Cover / summary
            w.newPage()
            w.text("SITE MEASUREMENT REPORT", font: .systemFont(ofSize: 22, weight: .bold))
            w.text(project.name, font: .systemFont(ofSize: 16, weight: .semibold))
            w.rule()
            w.table(headers: ["Item", "Details"], rows: [
                ["Address", project.address.isEmpty ? "-" : project.address],
                ["Client", project.client.isEmpty ? "-" : project.client],
                ["Site visit", Format.date.string(from: project.date)],
                ["Prepared by", [designer, company].filter { !$0.isEmpty }.joined(separator: ", ").ifEmpty("-")],
                ["Report date", Format.date.string(from: Date())],
            ], widths: [0.3, 0.7])

            var summaries: [UUID: RoomSummary] = [:]
            for room in project.rooms {
                if let captured = store.loadScan(room.scanFile, project: project.id) {
                    summaries[room.id] = RoomSummary(room: captured)
                }
            }

            w.gap(10)
            w.text("Rooms", font: .systemFont(ofSize: 14, weight: .bold))
            w.table(headers: ["Room", "L x W (mm)", "Floor area (m²)", "Ceiling ht (mm)", "Perimeter (mm)"],
                    rows: project.rooms.map { room in
                        let s = summaries[room.id]
                        return [room.name,
                                s.map { "\(Format.mm($0.length)) x \(Format.mm($0.width))" } ?? "not scanned",
                                s.map { $0.areaText.replacingOccurrences(of: " m²", with: "") } ?? "-",
                                s.map { Format.mm($0.ceilingHeight) } ?? "-",
                                s.map { Format.mm($0.perimeter) } ?? "-"]
                    },
                    widths: [0.24, 0.22, 0.18, 0.18, 0.18])

            if !project.notes.isEmpty {
                w.gap(10)
                w.text("General notes", font: .systemFont(ofSize: 14, weight: .bold))
                w.paragraphs(project.notes)
            }

            w.gap(10)
            w.text("All dimensions in millimetres (mm), areas in m². " + Format.accuracyNote,
                   font: .italicSystemFont(ofSize: 9), color: .darkGray)

            // Per room
            for room in project.rooms {
                w.newPage()
                w.text(room.name, font: .systemFont(ofSize: 18, weight: .bold))

                if let s = summaries[room.id] {
                    w.table(headers: ["Room size L x W", "Floor area", "Ceiling height", "Perimeter"],
                            rows: [[s.sizeText, s.areaText, s.ceilingText, "\(Format.mm(s.perimeter)) mm"]],
                            widths: [0.27, 0.2, 0.33, 0.2])
                    let planHeight: CGFloat = 430
                    let rect = CGRect(x: w.margin, y: w.y, width: w.contentWidth, height: planHeight)
                    UIColor(white: 0.97, alpha: 1).setFill()
                    UIBezierPath(rect: rect).fill()
                    PlanRenderer.draw(s, in: rect)
                    w.y += planHeight + 8
                    w.text("Plan not to scale on paper. Scale bar = 1000 mm. Red tags: W = wall. Blue tags: D = door, WD = window, OP = opening. " + Format.accuracyNote,
                           font: .systemFont(ofSize: 8), color: .darkGray)

                    w.text("Walls", font: .systemFont(ofSize: 12, weight: .bold))
                    w.table(headers: ["Tag", "Length (mm)", "Height (mm)"],
                            rows: s.walls.map { [$0.tag, Format.mm($0.width), Format.mm($0.height)] },
                            widths: [0.2, 0.4, 0.4])

                    let openings = s.doors + s.windows + s.openings
                    if !openings.isEmpty {
                        w.text("Doors, windows & openings", font: .systemFont(ofSize: 12, weight: .bold))
                        w.table(headers: ["Tag", "Width (mm)", "Height (mm)", "Sill / bottom from floor (mm)"],
                                rows: openings.map { [$0.tag, Format.mm($0.width), Format.mm($0.height), Format.mm(max(0, $0.bottomAboveFloor))] },
                                widths: [0.15, 0.25, 0.25, 0.35])
                    }

                    if !s.furniture.isEmpty {
                        w.text("Detected items (existing)", font: .systemFont(ofSize: 12, weight: .bold))
                        w.table(headers: ["Item", "W x D x H (mm)"],
                                rows: s.furniture.map { [$0.tag, "\(Format.mm($0.size.x)) x \(Format.mm($0.size.z)) x \(Format.mm($0.size.y))"] },
                                widths: [0.4, 0.6])
                    }
                }

                if let ply = room.meshFiles?.first(where: { $0.hasSuffix(".ply") }),
                   let mesh = MeshIO.readPLY(store.fileURL(ply, project: project.id)),
                   let imgs = MeshIO.reportImages(mesh) {
                    w.text("3D LiDAR scan: top view (plan)", font: .systemFont(ofSize: 12, weight: .bold))
                    w.image(imgs.plan, maxHeight: 380)
                    w.text("Top view of the coloured LiDAR mesh, ceiling cut away. Scale bar = 1000 mm. Use measurements below for exact sizes.",
                           font: .systemFont(ofSize: 8), color: .darkGray)
                    w.text("3D view", font: .systemFont(ofSize: 12, weight: .bold))
                    w.image(imgs.view, maxHeight: 300)
                } else if summaries[room.id] == nil {
                    w.text("No LiDAR scan for this room.", font: .systemFont(ofSize: 11), color: .darkGray)
                }

                if !room.measurements.isEmpty {
                    w.text("Tape measurements", font: .systemFont(ofSize: 12, weight: .bold))
                    w.table(headers: ["Description", "Length (mm)"],
                            rows: room.measurements.map { [$0.label, Format.mm($0.millimetres)] },
                            widths: [0.7, 0.3])
                }

                if !room.notes.isEmpty {
                    w.text("Notes", font: .systemFont(ofSize: 12, weight: .bold))
                    w.paragraphs(room.notes)
                }

                // Photos: 2 per row
                let photos = room.photos.compactMap { p in store.loadPhoto(p, project: project.id).map { (p, $0) } }
                if !photos.isEmpty {
                    w.text("Site photos", font: .systemFont(ofSize: 12, weight: .bold))
                    let cellW = (w.contentWidth - 12) / 2
                    let cellH: CGFloat = 200
                    var col = 0
                    for (photo, image) in photos {
                        if col == 0 { w.ensure(cellH + 30) }
                        let x = w.margin + CGFloat(col) * (cellW + 12)
                        let box = CGRect(x: x, y: w.y, width: cellW, height: cellH)
                        image.draw(in: aspectFit(image.size, in: box))
                        let caption = NSAttributedString(string: photo.caption.isEmpty ? " " : photo.caption,
                                                         attributes: [.font: UIFont.systemFont(ofSize: 9)])
                        caption.draw(in: CGRect(x: x, y: box.maxY + 2, width: cellW, height: 24))
                        col += 1
                        if col == 2 { col = 0; w.y += cellH + 30 }
                    }
                    if col == 1 { w.y += cellH + 30 }
                }
            }
        }
        return url
    }

    private static func aspectFit(_ size: CGSize, in box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return box }
        let s = min(box.width / size.width, box.height / size.height)
        let w = size.width * s, h = size.height * s
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }
}

/// Simple top-to-bottom page layout helper.
final class PDFWriter {
    let ctx: UIGraphicsPDFRendererContext
    let page: CGRect
    let footer: String
    let margin: CGFloat = 40
    var y: CGFloat = 40
    private var pageNumber = 0

    init(ctx: UIGraphicsPDFRendererContext, page: CGRect, footer: String) {
        self.ctx = ctx
        self.page = page
        self.footer = footer
    }

    var contentWidth: CGFloat { page.width - margin * 2 }
    private var bottom: CGFloat { page.height - margin - 16 }

    func newPage() {
        ctx.beginPage()
        pageNumber += 1
        y = margin
        let attr = NSAttributedString(string: "\(footer)    Page \(pageNumber)",
                                      attributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.gray])
        attr.draw(at: CGPoint(x: margin, y: page.height - margin + 4))
    }

    func ensure(_ height: CGFloat) {
        if y + height > bottom { newPage() }
    }

    func gap(_ h: CGFloat) { y += h }

    func rule() {
        ensure(8)
        UIColor.lightGray.setFill()
        UIRectFill(CGRect(x: margin, y: y, width: contentWidth, height: 0.7))
        y += 8
    }

    func text(_ string: String, font: UIFont, color: UIColor = .black, spacing: CGFloat = 6) {
        let attr = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let h = ceil(attr.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        ensure(h)
        attr.draw(with: CGRect(x: margin, y: y, width: contentWidth, height: h),
                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        y += h + spacing
    }

    func image(_ img: UIImage, maxHeight: CGFloat) {
        guard img.size.width > 0, img.size.height > 0 else { return }
        let scale = min(contentWidth / img.size.width, maxHeight / img.size.height)
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        ensure(size.height + 6)
        img.draw(in: CGRect(x: margin + (contentWidth - size.width) / 2, y: y, width: size.width, height: size.height))
        y += size.height + 6
    }

    func paragraphs(_ string: String) {
        for line in string.components(separatedBy: .newlines) {
            text(line.isEmpty ? " " : line, font: .systemFont(ofSize: 10), spacing: 2)
        }
        y += 4
    }

    func table(headers: [String], rows: [[String]], widths: [CGFloat]) {
        let font = UIFont.systemFont(ofSize: 9)
        let bold = UIFont.systemFont(ofSize: 9, weight: .bold)
        func drawRow(_ cells: [String], font: UIFont, fill: UIColor?) {
            let heights = zip(cells, widths).map { cell, frac -> CGFloat in
                NSAttributedString(string: cell, attributes: [.font: font])
                    .boundingRect(with: CGSize(width: contentWidth * frac - 8, height: .greatestFiniteMagnitude),
                                  options: [.usesLineFragmentOrigin], context: nil).height
            }
            let h = ceil(heights.max() ?? 10) + 8
            ensure(h)
            if let fill {
                fill.setFill()
                UIRectFill(CGRect(x: margin, y: y, width: contentWidth, height: h))
            }
            var x = margin
            for (cell, frac) in zip(cells, widths) {
                NSAttributedString(string: cell, attributes: [.font: font])
                    .draw(with: CGRect(x: x + 4, y: y + 4, width: contentWidth * frac - 8, height: h),
                          options: [.usesLineFragmentOrigin], context: nil)
                x += contentWidth * frac
            }
            UIColor(white: 0.85, alpha: 1).setFill()
            UIRectFill(CGRect(x: margin, y: y + h - 0.5, width: contentWidth, height: 0.5))
            y += h
        }
        drawRow(headers, font: bold, fill: UIColor(white: 0.92, alpha: 1))
        for (i, row) in rows.enumerated() {
            drawRow(row, font: font, fill: i % 2 == 1 ? UIColor(white: 0.975, alpha: 1) : nil)
        }
        y += 10
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
