import UIKit
import RoomPlan
import simd

/// A flat, top-down version of a RoomPlan scan. All lengths in metres.
struct RoomSummary {
    struct Item {
        let tag: String
        let a: CGPoint          // plan start point (x, z)
        let b: CGPoint          // plan end point
        let width: Float        // length along wall
        let height: Float
        let bottomAboveFloor: Float  // sill / head reference
    }
    struct Furniture {
        let tag: String
        let corners: [CGPoint]
        let size: simd_float3
    }

    var walls: [Item] = []
    var doors: [Item] = []
    var windows: [Item] = []
    var openings: [Item] = []
    var furniture: [Furniture] = []
    /// Typical floor-to-ceiling height (median of wall heights, so one tall wall can't skew it).
    var ceilingHeight: Float = 0
    /// Lowest and highest wall heights, to flag sloping or stepped ceilings.
    var ceilingMin: Float = 0
    var ceilingMax: Float = 0
    var floorArea: Double?
    /// True when RoomPlan gave no floor shape and the area is length x width.
    var floorAreaIsEstimate = false
    /// Everything drawn (walls + furniture), used to fit the drawing.
    var bounds: CGRect = .zero
    /// Walls only: the room's overall length x width.
    var roomBounds: CGRect = .zero

    var perimeter: Float { walls.reduce(0) { $0 + $1.width } }
    /// Longer side first, in metres.
    var length: Float { Float(max(roomBounds.width, roomBounds.height)) }
    var width: Float { Float(min(roomBounds.width, roomBounds.height)) }

    init(room: CapturedRoom) {
        // Floor level = lowest wall bottom.
        let floorY = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0

        // RoomPlan's world axes point wherever the phone faced at the start, so a room
        // can come out rotated. Find the main wall direction and square the plan up to it.
        var c4: Float = 0, s4: Float = 0
        for w in room.walls {
            let d = SIMD2<Float>(w.transform.columns.0.x, w.transform.columns.0.z)
            guard simd_length(d) > 0.0001 else { continue }
            let a = atan2(d.y, d.x)
            c4 += cos(4 * a) * w.dimensions.x
            s4 += sin(4 * a) * w.dimensions.x
        }
        let rot = (c4 == 0 && s4 == 0) ? 0 : atan2(s4, c4) / 4
        let cr = cos(-rot), sr = sin(-rot)
        func flat(_ x: Float, _ z: Float) -> CGPoint {
            CGPoint(x: CGFloat(x * cr - z * sr), y: CGFloat(x * sr + z * cr))
        }

        func item(_ s: CapturedRoom.Surface, tag: String) -> Item {
            let t = s.transform
            let c = t.columns.3
            var d = SIMD2<Float>(t.columns.0.x, t.columns.0.z)
            if simd_length(d) < 0.0001 { d = SIMD2(1, 0) }
            d = simd_normalize(d)
            let hw = s.dimensions.x / 2
            return Item(tag: tag,
                        a: flat(c.x - d.x * hw, c.z - d.y * hw),
                        b: flat(c.x + d.x * hw, c.z + d.y * hw),
                        width: s.dimensions.x,
                        height: s.dimensions.y,
                        bottomAboveFloor: (c.y - s.dimensions.y / 2) - floorY)
        }

        walls = room.walls.enumerated().map { item($1, tag: "W\($0 + 1)") }
        doors = room.doors.enumerated().map { item($1, tag: "D\($0 + 1)") }
        windows = room.windows.enumerated().map { item($1, tag: "WD\($0 + 1)") }
        openings = room.openings.enumerated().map { item($1, tag: "OP\($0 + 1)") }

        let heights = room.walls.map { $0.dimensions.y }.sorted()
        if !heights.isEmpty {
            ceilingHeight = heights[heights.count / 2]
            ceilingMin = heights.first ?? 0
            ceilingMax = heights.last ?? 0
        }

        furniture = room.objects.map { obj in
            let t = obj.transform
            let c = SIMD2<Float>(t.columns.3.x, t.columns.3.z)
            let ax = SIMD2<Float>(t.columns.0.x, t.columns.0.z) * obj.dimensions.x / 2
            let az = SIMD2<Float>(t.columns.2.x, t.columns.2.z) * obj.dimensions.z / 2
            let pts = [c - ax - az, c + ax - az, c + ax + az, c - ax + az].map { flat($0.x, $0.y) }
            return Furniture(tag: String(describing: obj.category).capitalized, corners: pts, size: obj.dimensions)
        }

        func box(_ pts: [CGPoint]) -> CGRect {
            guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(),
                  let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return .zero }
            return CGRect(x: minX, y: minY, width: max(maxX - minX, 0.5), height: max(maxY - minY, 0.5))
        }
        let wallPts = walls.flatMap { [$0.a, $0.b] }
        roomBounds = box(wallPts)
        bounds = box(wallPts + furniture.flatMap { $0.corners })

        // Floor area from RoomPlan floor polygons (iOS 17+).
        let areas = room.floors.map { floor -> Double in
            let p = floor.polygonCorners
            guard p.count >= 3 else { return 0 }
            func shoelace(_ u: (simd_float3) -> Float, _ v: (simd_float3) -> Float) -> Double {
                var sum: Double = 0
                for i in 0..<p.count {
                    let j = (i + 1) % p.count
                    sum += Double(u(p[i]) * v(p[j]) - u(p[j]) * v(p[i]))
                }
                return abs(sum) / 2
            }
            return max(shoelace({ $0.x }, { $0.y }), shoelace({ $0.x }, { $0.z }), shoelace({ $0.y }, { $0.z }))
        }.reduce(0, +)
        if areas > 0 {
            floorArea = areas
        } else if !walls.isEmpty {
            floorArea = Double(length * width)
            floorAreaIsEstimate = true
        }
    }

    /// "4,250 x 3,100 mm"
    var sizeText: String { "\(Format.mm(length)) x \(Format.mm(width)) mm" }
    /// "12.35 m²" (or "approx. 12.4 m²")
    var areaText: String {
        guard let floorArea else { return "-" }
        return floorAreaIsEstimate ? String(format: "approx. %.1f m²", floorArea) : String(format: "%.2f m²", floorArea)
    }
    /// "2,650 mm" or "2,600 to 2,950 mm" when the ceiling is not level.
    var ceilingText: String {
        if ceilingMax - ceilingMin > 0.05 {
            return "\(Format.mm(ceilingHeight)) mm (varies \(Format.mm(ceilingMin)) to \(Format.mm(ceilingMax)))"
        }
        return "\(Format.mm(ceilingHeight)) mm"
    }
}

/// Draws the 2D plan with mm dimensions. Works for both screen images and PDF pages.
enum PlanRenderer {
    static func image(for summary: RoomSummary, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            draw(summary, in: CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10))
        }
    }

    /// A share-ready picture (for WhatsApp): title, plan, sizes and the accuracy note.
    static func shareImage(for s: RoomSummary, title: String, subtitle: String) -> UIImage {
        let size = CGSize(width: 1600, height: 1900)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let titleAttr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.black]
            let subAttr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 28), .foregroundColor: UIColor.darkGray]
            NSAttributedString(string: title, attributes: titleAttr).draw(at: CGPoint(x: 50, y: 40))
            NSAttributedString(string: subtitle, attributes: subAttr).draw(at: CGPoint(x: 50, y: 100))
            draw(s, in: CGRect(x: 20, y: 150, width: size.width - 40, height: 1500))
            let lines = "Room \(s.sizeText)   ·   Floor area \(s.areaText)   ·   Ceiling \(s.ceilingText)\n\(Format.accuracyNote)"
            let para = NSMutableParagraphStyle(); para.lineSpacing = 6
            NSAttributedString(string: lines, attributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.darkGray, .paragraphStyle: para])
                .draw(in: CGRect(x: 50, y: 1680, width: size.width - 100, height: 200))
        }
    }

    /// Draw into the current UIKit graphics context.
    static func draw(_ s: RoomSummary, in rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), s.bounds.width > 0 else { return }
        let pad: CGFloat = 60
        let area = rect.insetBy(dx: pad, dy: pad)
        let scale = min(area.width / s.bounds.width, area.height / s.bounds.height)
        let offX = area.minX + (area.width - s.bounds.width * scale) / 2
        let offY = area.minY + (area.height - s.bounds.height * scale) / 2
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: offX + (p.x - s.bounds.minX) * scale, y: offY + (p.y - s.bounds.minY) * scale)
        }
        let centre = map(CGPoint(x: s.bounds.midX, y: s.bounds.midY))
        let wallWidth = min(max(0.1 * scale, 2), 8)
        let font = UIFont.systemFont(ofSize: max(9, min(14, rect.width / 60)), weight: .medium)
        let tagFont = UIFont.systemFont(ofSize: max(7, min(11, rect.width / 80)), weight: .bold)

        ctx.saveGState()
        ctx.setLineCap(.square)

        // Furniture (dashed grey)
        ctx.setStrokeColor(UIColor.systemGray2.cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        for f in s.furniture {
            let pts = f.corners.map(map)
            ctx.addLines(between: pts + [pts[0]])
            ctx.strokePath()
            let c = CGPoint(x: pts.map(\.x).reduce(0, +) / 4, y: pts.map(\.y).reduce(0, +) / 4)
            drawText(f.tag, at: c, angle: 0, font: tagFont, color: .systemGray)
        }
        ctx.setLineDash(phase: 0, lengths: [])

        // Walls
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(wallWidth)
        for w in s.walls {
            ctx.move(to: map(w.a)); ctx.addLine(to: map(w.b)); ctx.strokePath()
        }

        // Clear wall where doors / windows / openings are
        func knockOut(_ i: RoomSummary.Item) {
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(wallWidth + 2)
            ctx.setLineCap(.butt)
            ctx.move(to: map(i.a)); ctx.addLine(to: map(i.b)); ctx.strokePath()
        }

        for o in s.openings {
            knockOut(o)
            ctx.setStrokeColor(UIColor.systemGray.cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: map(o.a)); ctx.addLine(to: map(o.b)); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }

        for w in s.windows {
            knockOut(w)
            let a = map(w.a), b = map(w.b)
            let n = normal(a, b, wallWidth / 3)
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1)
            for k: CGFloat in [-1, 1] {
                ctx.move(to: CGPoint(x: a.x + n.x * k, y: a.y + n.y * k))
                ctx.addLine(to: CGPoint(x: b.x + n.x * k, y: b.y + n.y * k))
            }
            ctx.strokePath()
        }

        for d in s.doors {
            knockOut(d)
            let a = map(d.a), b = map(d.b)
            let r = hypot(b.x - a.x, b.y - a.y)
            // Swing into the room (towards plan centre)
            var n = normal(a, b, r)
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            if (centre.x - mid.x) * n.x + (centre.y - mid.y) * n.y < 0 { n = CGPoint(x: -n.x, y: -n.y) }
            let leafEnd = CGPoint(x: a.x + n.x, y: a.y + n.y)
            ctx.setStrokeColor(UIColor.systemBrown.cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: a); ctx.addLine(to: leafEnd); ctx.strokePath()
            let start = atan2(b.y - a.y, b.x - a.x)
            let end = atan2(n.y, n.x)
            var delta = end - start
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            ctx.setLineWidth(0.8)
            ctx.addArc(center: a, radius: r, startAngle: start, endAngle: end, clockwise: delta < 0)
            ctx.strokePath()
        }

        // Dimensions + tags
        for w in s.walls {
            let a = map(w.a), b = map(w.b)
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            var n = normal(a, b, wallWidth + 14)
            if (centre.x - mid.x) * n.x + (centre.y - mid.y) * n.y > 0 { n = CGPoint(x: -n.x, y: -n.y) }
            let angle = atan2(b.y - a.y, b.x - a.x)
            drawText(Format.mm(w.width), at: CGPoint(x: mid.x + n.x, y: mid.y + n.y), angle: angle, font: font, color: .black)
            drawText(w.tag, at: CGPoint(x: mid.x - n.x, y: mid.y - n.y), angle: angle, font: tagFont, color: .systemRed)
        }
        for i in s.doors + s.windows + s.openings {
            let a = map(i.a), b = map(i.b)
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            var n = normal(a, b, wallWidth + 26)
            if (centre.x - mid.x) * n.x + (centre.y - mid.y) * n.y < 0 { n = CGPoint(x: -n.x, y: -n.y) }
            drawText("\(i.tag) \(Format.mm(i.width))", at: CGPoint(x: mid.x + n.x, y: mid.y + n.y),
                     angle: atan2(b.y - a.y, b.x - a.x), font: tagFont, color: .systemBlue)
        }

        // Overall length and width dimension lines (top and right of the room).
        let rb = s.roomBounds
        if rb.width > 0 {
            let tl = map(CGPoint(x: rb.minX, y: rb.minY)), br = map(CGPoint(x: rb.maxX, y: rb.maxY))
            let off: CGFloat = 40
            ctx.setStrokeColor(UIColor.darkGray.cgColor)
            ctx.setLineWidth(0.8)
            func dimLine(_ p1: CGPoint, _ p2: CGPoint, tick: CGPoint) {
                ctx.move(to: p1); ctx.addLine(to: p2)
                for p in [p1, p2] {
                    ctx.move(to: CGPoint(x: p.x - tick.x, y: p.y - tick.y))
                    ctx.addLine(to: CGPoint(x: p.x + tick.x, y: p.y + tick.y))
                }
                ctx.strokePath()
            }
            let topY = tl.y - off, rightX = br.x + off
            dimLine(CGPoint(x: tl.x, y: topY), CGPoint(x: br.x, y: topY), tick: CGPoint(x: 4, y: 4))
            dimLine(CGPoint(x: rightX, y: tl.y), CGPoint(x: rightX, y: br.y), tick: CGPoint(x: 4, y: -4))
            drawText(Format.mm(Float(rb.width)), at: CGPoint(x: (tl.x + br.x) / 2, y: topY), angle: 0, font: font, color: .darkGray)
            drawText(Format.mm(Float(rb.height)), at: CGPoint(x: rightX, y: (tl.y + br.y) / 2), angle: -.pi / 2, font: font, color: .darkGray)
        }

        // Overall size + scale bar
        let overall = "Room \(s.sizeText) · Area \(s.areaText) · Ceiling \(Format.mm(s.ceilingHeight)) mm"
        drawText(overall, at: CGPoint(x: rect.midX, y: rect.minY + 12), angle: 0, font: font, color: .darkGray)
        let barStart = CGPoint(x: rect.minX + 12, y: rect.maxY - 14)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: barStart); ctx.addLine(to: CGPoint(x: barStart.x + scale, y: barStart.y)); ctx.strokePath()
        drawText("1000 mm", at: CGPoint(x: barStart.x + scale / 2, y: barStart.y - 10), angle: 0, font: tagFont, color: .black)

        ctx.restoreGState()
    }

    private static func normal(_ a: CGPoint, _ b: CGPoint, _ length: CGFloat) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(hypot(dx, dy), 0.0001)
        return CGPoint(x: -dy / len * length, y: dx / len * length)
    }

    static func drawText(_ text: String, at p: CGPoint, angle: CGFloat, font: UIFont, color: UIColor) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        var a = angle
        if a > .pi / 2 { a -= .pi }
        if a < -.pi / 2 { a += .pi }
        let attr = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .backgroundColor: UIColor.white.withAlphaComponent(0.8)
        ])
        let size = attr.size()
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: a)
        attr.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        ctx.restoreGState()
    }
}
