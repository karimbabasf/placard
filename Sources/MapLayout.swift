import CoreGraphics

/// Where everything goes on the map: your screens in miniature, a tile per
/// terminal window, and a shelf for windows you could not see or click there.
struct MapLayout: Equatable {
    /// `text` is the part of the tile no other window covers, where its words are centered.
    struct Tile: Equatable { let id: Int; let rect: CGRect; let text: CGRect; let z: Int; let lifted: Bool }

    var size = CGSize.zero
    var screens: [CGRect] = []
    var tiles: [Tile] = []
    var shelf: [Int] = []

    static let label = CGSize(width: 130, height: 48)   // the least room a name and its status need, in map points
    static let inset: CGFloat = 8                       // screen edge to tile, and half of it on each side between tiles
    static let between: CGFloat = 20                    // from one screen to the next

    /// `windows` run front to back in CoreGraphics coordinates; `away` are on another Space or minimized.
    static func make(screens: [CGRect], windows: [(id: Int, frame: CGRect)], away: [Int], fit: CGSize) -> MapLayout {
        var out = MapLayout()
        out.shelf = away
        // Screens without a terminal only make the rest smaller.
        let used = screens.filter { s in windows.contains { overlap($0.frame, s) > 0 } }
        let shown = (used.isEmpty ? Array(screens.prefix(1)) : used).sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        guard let first = shown.first else { return out }
        let all = shown.dropFirst().reduce(first) { $0.union($1) }
        guard all.width > 0, all.height > 0 else { return out }
        // Screens keep their real arrangement, pushed apart by a fixed gap.
        func rank(_ v: CGFloat, _ ends: [CGFloat]) -> CGFloat { CGFloat(ends.filter { $0 <= v + 1 }.count) }
        let cols = shown.map { rank($0.minX, shown.map(\.maxX)) }, rows = shown.map { rank($0.minY, shown.map(\.maxY)) }
        let k = min((fit.width - between * cols.max()!) / all.width, (fit.height - between * rows.max()!) / all.height)
        guard k > 0 else { return out }
        out.screens = shown.indices.map { i in
            CGRect(x: (shown[i].minX - all.minX) * k + cols[i] * between, y: (shown[i].minY - all.minY) * k + rows[i] * between,
                   width: shown[i].width * k, height: shown[i].height * k)
        }
        let bounds = out.screens.reduce(out.screens[0]) { $0.union($1) }
        out.size = bounds.size

        // Edges a few points apart on the desk become one line on the map.
        let xs = snap(shown.flatMap { [$0.minX, $0.maxX] }, windows.flatMap { [$0.frame.minX, $0.frame.maxX] })
        let ys = snap(shown.flatMap { [$0.minY, $0.maxY] }, windows.flatMap { [$0.frame.minY, $0.frame.maxY] })
        var front: [CGRect] = []
        for (i, w) in windows.enumerated() {
            let f = w.frame
            guard let n = shown.indices.max(by: { overlap(f, shown[$0]) < overlap(f, shown[$1]) }), overlap(f, shown[n]) > 0 else { out.shelf.append(w.id); continue }
            let x0 = xs[f.minX] ?? f.minX, x1 = xs[f.maxX] ?? f.maxX, y0 = ys[f.minY] ?? f.minY, y1 = ys[f.maxY] ?? f.maxY
            let on = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).intersection(shown[n])
            let well = out.screens[n].insetBy(dx: inset / 2, dy: inset / 2)
            let kx = well.width / shown[n].width, ky = well.height / shown[n].height
            let r = CGRect(x: well.minX + (on.minX - shown[n].minX) * kx, y: well.minY + (on.minY - shown[n].minY) * ky,
                           width: on.width * kx, height: on.height * ky).insetBy(dx: inset / 2, dy: inset / 2)
            if !r.isNull, let text = clear(r, behind: front) {
                out.tiles.append(Tile(id: w.id, rect: r, text: text, z: windows.count - i, lifted: false))
                front.append(r)
            } else {
                out.shelf.append(w.id)
            }
        }
        // Only a tile lying on another one casts a shadow.
        out.tiles = out.tiles.enumerated().map { i, t in
            Tile(id: t.id, rect: t.rect, text: t.text, z: t.z, lifted: out.tiles[(i + 1)...].contains { overlap($0.rect, t.rect) > 1 })
        }
        return out
    }

    /// Pulls every value within 24 points of an anchor, or of an earlier value, onto it.
    static func snap(_ anchors: [CGFloat], _ values: [CGFloat]) -> [CGFloat: CGFloat] {
        var lines = anchors, out: [CGFloat: CGFloat] = [:]
        for v in values.sorted() {
            if let l = lines.min(by: { abs($0 - v) < abs($1 - v) }), abs(l - v) <= 24 { out[v] = l } else { lines.append(v); out[v] = v }
        }
        return out
    }

    /// The best uncovered rectangle of `r`, or nil when a name would not fit in any.
    static func clear(_ r: CGRect, behind front: [CGRect]) -> CGRect? {
        var free = [r]
        for f in front where overlap(f, r) > 0 {
            free = free.flatMap { a -> [CGRect] in
                guard overlap(a, f) > 0 else { return [a] }
                // CGRect hides a negative width, so each side is checked before it is cut.
                var sides: [CGRect] = []
                if f.minX > a.minX { sides.append(CGRect(x: a.minX, y: a.minY, width: f.minX - a.minX, height: a.height)) }
                if f.maxX < a.maxX { sides.append(CGRect(x: f.maxX, y: a.minY, width: a.maxX - f.maxX, height: a.height)) }
                if f.minY > a.minY { sides.append(CGRect(x: a.minX, y: a.minY, width: a.width, height: f.minY - a.minY)) }
                if f.maxY < a.maxY { sides.append(CGRect(x: a.minX, y: f.maxY, width: a.width, height: a.maxY - f.maxY)) }
                return sides
            }.filter { $0.width >= label.width && $0.height >= label.height }
            free = Array(free.sorted { $0.width * $0.height > $1.width * $1.height }.prefix(32))
        }
        return free.filter { $0.width >= label.width && $0.height >= label.height }.max { $0.width * $0.height < $1.width * $1.height }
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : max(0, r.width) * max(0, r.height)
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
