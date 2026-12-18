import CoreGraphics

/// Where everything goes on the map: each screen's windows side by side, about
/// where they sit on the desk. Tiles never overlap and never sit inside anything,
/// so a covered window is as easy to read and click as the one on top of it.
struct MapLayout: Equatable {
    struct Tile: Equatable { let id: Int; let rect: CGRect }

    var size = CGSize.zero
    var tiles: [Tile] = []

    static let gap: CGFloat = 8            // between tiles
    static let between: CGFloat = 28       // from one screen to the next
    static let row: CGFloat = 84           // windows on another Space, or minimized

    static func make(screens: [CGRect], windows: [(id: Int, frame: CGRect)], away: [Int], fit: CGSize) -> MapLayout {
        var out = MapLayout()
        // A window belongs to the screen that shows most of it; one off every screen joins the away row.
        var on: [Int: [(id: Int, frame: CGRect)]] = [:], lost: [Int] = []
        for w in windows {
            if let n = screens.indices.max(by: { overlap(w.frame, screens[$0]) < overlap(w.frame, screens[$1]) }), overlap(w.frame, screens[n]) > 0 {
                on[n, default: []].append((w.id, w.frame.intersection(screens[n])))
            } else { lost.append(w.id) }
        }
        let shown = on.keys.sorted { (screens[$0].minX, screens[$0].minY) < (screens[$1].minX, screens[$1].minY) }
        let away = lost + away, rows = (away.count + 4) / 5
        let below = CGFloat(rows) * row + CGFloat(max(0, rows - 1)) * gap
        var floor: CGFloat = 0
        if let first = shown.first {
            let all = shown.dropFirst().reduce(screens[first]) { $0.union(screens[$1]) }
            // Screens keep their real arrangement, pushed apart by a fixed gap.
            func rank(_ v: CGFloat, _ ends: [CGFloat]) -> CGFloat { CGFloat(ends.filter { $0 <= v + 1 }.count) }
            let cols = shown.map { n in rank(screens[n].minX, shown.map { screens[$0].maxX }) }, lines = shown.map { n in rank(screens[n].minY, shown.map { screens[$0].maxY }) }
            let room = fit.height - (rows > 0 ? below + between : 0)
            let k = max(0.01, min((fit.width - between * cols.max()!) / all.width, (room - between * lines.max()!) / all.height))
            for (i, n) in shown.enumerated() {
                let s = screens[n]
                let r = CGRect(x: (s.minX - all.minX) * k + cols[i] * between, y: (s.minY - all.minY) * k + lines[i] * between, width: s.width * k, height: s.height * k)
                split(on[n]!, box: s, into: r, &out.tiles)
                out.size = CGSize(width: max(out.size.width, r.maxX), height: max(out.size.height, r.maxY))
            }
            floor = out.size.height + (rows > 0 ? between : 0)
        } else {
            out.size.width = min(fit.width, 900)
        }
        for (i, id) in away.enumerated() {
            let y = i / 5, n = min(5, away.count - y * 5), w = (out.size.width - gap * CGFloat(n - 1)) / CGFloat(n)
            out.tiles.append(Tile(id: id, rect: CGRect(x: CGFloat(i % 5) * (w + gap), y: floor + CGFloat(y) * (row + gap), width: w, height: row)))
        }
        if rows > 0 { out.size.height = floor + below }
        return out
    }

    /// Cuts `r` in two where the desk has a clean line between windows, else down
    /// the middle of the crowd, until every window has a piece to itself.
    private static func split(_ ws: [(id: Int, frame: CGRect)], box: CGRect, into r: CGRect, _ out: inout [Tile]) {
        guard ws.count > 1 else { if let w = ws.first { out.append(Tile(id: w.id, rect: r)) }; return }
        func lo(_ f: CGRect, _ across: Bool) -> CGFloat { across ? f.minX : f.minY }
        func hi(_ f: CGRect, _ across: Bool) -> CGFloat { across ? f.maxX : f.maxY }
        var best: (across: Bool, at: CGFloat, first: Int)?
        for across in [true, false] {
            for w in ws {
                let at = lo(w.frame, across), first = ws.filter { hi($0.frame, across) <= at + 24 }.count
                guard first > 0, ws.allSatisfy({ hi($0.frame, across) <= at + 24 || lo($0.frame, across) >= at - 24 }) else { continue }
                // A clean line is no use if a side ends up too thin for a name.
                let side = (across ? r.width : r.height) / CGFloat(ws.count)
                guard side * CGFloat(min(first, ws.count - first)) * 0.7 >= (across ? 100 : 56) else { continue }
                if best == nil || abs(ws.count - 2 * first) < abs(ws.count - 2 * best!.first) { best = (across, at, first) }
            }
        }
        let across = best?.across ?? (r.width > r.height * 1.3), a: [(id: Int, frame: CGRect)], b: [(id: Int, frame: CGRect)]
        var share: CGFloat, cut: CGFloat
        if let best {
            a = ws.filter { hi($0.frame, across) <= best.at + 24 }
            b = ws.filter { hi($0.frame, across) > best.at + 24 }
            cut = best.at
            share = (cut - lo(box, across)) / (hi(box, across) - lo(box, across))
            // A sliver on the desk still needs room for a name.
            let even = CGFloat(a.count) / CGFloat(ws.count)
            share = min(max(share, even * 0.7), 1 - (1 - even) * 0.7)
            // Almost a half or a third is one, so neighbors line up across columns.
            for n in [0.5, 1.0 / 3, 2.0 / 3] as [CGFloat] where abs(share - n) < 0.04 { share = n }
        } else {
            let sorted = ws.sorted { l, m in
                let x = lo(l.frame, across) + hi(l.frame, across), y = lo(m.frame, across) + hi(m.frame, across)
                return x == y ? l.id < m.id : x < y
            }
            a = Array(sorted[..<((ws.count + 1) / 2)])
            b = Array(sorted[((ws.count + 1) / 2)...])
            share = CGFloat(a.count) / CGFloat(ws.count)
            cut = lo(box, across) + share * (hi(box, across) - lo(box, across))
        }
        if across {
            let w = (r.width - gap) * share, c = min(max(cut, box.minX), box.maxX)
            split(a, box: CGRect(x: box.minX, y: box.minY, width: c - box.minX, height: box.height), into: CGRect(x: r.minX, y: r.minY, width: w, height: r.height), &out)
            split(b, box: CGRect(x: c, y: box.minY, width: box.maxX - c, height: box.height), into: CGRect(x: r.minX + w + gap, y: r.minY, width: r.width - gap - w, height: r.height), &out)
        } else {
            let h = (r.height - gap) * share, c = min(max(cut, box.minY), box.maxY)
            split(a, box: CGRect(x: box.minX, y: box.minY, width: box.width, height: c - box.minY), into: CGRect(x: r.minX, y: r.minY, width: r.width, height: h), &out)
            split(b, box: CGRect(x: box.minX, y: c, width: box.width, height: box.maxY - c), into: CGRect(x: r.minX, y: r.minY + h + gap, width: r.width, height: r.height - gap - h), &out)
        }
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : r.width * r.height
    }

    enum Direction { case left, right, up, down }

    /// The closest tile that way.
    func neighbor(of id: Int, _ d: Direction) -> Int? {
        guard let me = tiles.first(where: { $0.id == id }) else { return tiles.first?.id }
        let c = CGPoint(x: me.rect.midX, y: me.rect.midY)
        func score(_ t: Tile) -> CGFloat? {
            let dx = t.rect.midX - c.x, dy = t.rect.midY - c.y
            let (along, across): (CGFloat, CGFloat) = switch d {
            case .left: (-dx, dy); case .right: (dx, dy); case .up: (-dy, dx); case .down: (dy, dx)
            }
            return along > 1 ? along + abs(across) * 2 : nil
        }
        return tiles.filter { $0.id != id }.compactMap { t in score(t).map { (t.id, $0) } }.min { $0.1 < $1.1 }?.0
    }
}
