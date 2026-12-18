import CoreGraphics

/// Where everything goes on the map: your screens in miniature, a tile per
/// terminal window, and a shelf for windows you could not see or click there.
struct MapLayout: Equatable {
    enum Corner: CaseIterable { case topLeft, bottomLeft, bottomRight, topRight }
    struct Tile: Equatable { let id: Int; let rect: CGRect; let corner: Corner; let z: Int }

    var size = CGSize.zero
    var screens: [CGRect] = []
    var tiles: [Tile] = []
    var shelf: [Int] = []

    static let label = CGSize(width: 190, height: 52)   // room a name and its status need, in map points
    static let gap: CGFloat = 4

    /// `windows` run front to back in CoreGraphics coordinates; `away` are on another Space or minimized.
    static func make(screens: [CGRect], windows: [(id: Int, frame: CGRect)], away: [Int], fit: CGSize) -> MapLayout {
        var out = MapLayout()
        out.shelf = away
        // Screens without a terminal only make the rest smaller.
        let used = screens.filter { s in windows.contains { overlap($0.frame, s) > 0 } }
        let shown = used.isEmpty ? Array(screens.prefix(1)) : used
        guard let first = shown.first else { return out }
        let all = shown.dropFirst().reduce(first) { $0.union($1) }
        guard all.width > 0, all.height > 0 else { return out }
        let k = min(fit.width / all.width, fit.height / all.height)
        func map(_ r: CGRect) -> CGRect {
            CGRect(x: (r.minX - all.minX) * k, y: (r.minY - all.minY) * k, width: r.width * k, height: r.height * k)
        }
        out.size = CGSize(width: all.width * k, height: all.height * k)
        out.screens = shown.map { map($0).insetBy(dx: shown.count > 1 ? gap / 2 : 0, dy: 0) }

        var front: [CGRect] = []
        for (i, w) in windows.enumerated() {
            let r = map(w.frame).intersection(CGRect(origin: .zero, size: out.size)).insetBy(dx: gap / 2, dy: gap / 2)
            // Text that would sit under a window in front moves to the clearest corner.
            let best = r.isNull ? nil : Corner.allCases.map { c in (c, hidden(labelRect(c, in: r), behind: front)) }.min { $0.1 < $1.1 }
            if let best, best.1 < 0.35 {
                out.tiles.append(Tile(id: w.id, rect: r, corner: best.0, z: windows.count - i))
                front.append(r)
            } else {
                out.shelf.append(w.id)
            }
        }
        return out
    }

    static func labelRect(_ c: Corner, in r: CGRect) -> CGRect {
        let w = min(label.width, r.width), h = min(label.height, r.height)
        return CGRect(x: c == .topLeft || c == .bottomLeft ? r.minX : r.maxX - w,
                      y: c == .topLeft || c == .topRight ? r.minY : r.maxY - h, width: w, height: h)
    }

    /// Share of `r` covered by the rects in front, sampled on a grid so overlaps never count twice.
    static func hidden(_ r: CGRect, behind front: [CGRect]) -> Double {
        guard r.width > 0, r.height > 0 else { return 1 }
        var n = 0
        for i in 0..<8 { for j in 0..<4 {
            let p = CGPoint(x: r.minX + r.width * (Double(i) + 0.5) / 8, y: r.minY + r.height * (Double(j) + 0.5) / 4)
            if front.contains(where: { $0.contains(p) }) { n += 1 }
        } }
        return Double(n) / 32
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : r.width * r.height
    }

    enum Direction { case left, right, up, down }

    /// The closest tile that way; the shelf reads as a row under the map.
    func neighbor(of id: Int, _ d: Direction) -> Int? {
        if let i = shelf.firstIndex(of: id) {
            switch d {
            case .left: return i > 0 ? shelf[i - 1] : nil
            case .right: return i + 1 < shelf.count ? shelf[i + 1] : nil
            case .up: return tiles.max { $0.rect.maxY < $1.rect.maxY }?.id
            case .down: return nil
            }
        }
        guard let me = tiles.first(where: { $0.id == id }) else { return tiles.first?.id ?? shelf.first }
        let c = CGPoint(x: me.rect.midX, y: me.rect.midY)
        func score(_ t: Tile) -> CGFloat? {
            let dx = t.rect.midX - c.x, dy = t.rect.midY - c.y
            let (along, across): (CGFloat, CGFloat) = switch d {
            case .left: (-dx, dy); case .right: (dx, dy); case .up: (-dy, dx); case .down: (dy, dx)
            }
            return along > 1 ? along + abs(across) * 2 : nil
        }
        let best = tiles.filter { $0.id != id }.compactMap { t in score(t).map { (t.id, $0) } }.min { $0.1 < $1.1 }?.0
        return best ?? (d == .down ? shelf.first : nil)
    }
}
