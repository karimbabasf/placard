// run: tests/run.sh map
import Foundation

var fails = 0
func eq<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    if got != want { fails += 1 }
    print(got == want ? "ok  " : "FAIL", what, got == want ? "" : "-> \(got), want \(want)")
}
let left = CGRect(x: -2048, y: 0, width: 2048, height: 1152), main = CGRect(x: 0, y: 0, width: 2048, height: 1152)
let fit = CGSize(width: 1400, height: 560)
func make(_ w: [(id: Int, frame: CGRect)], away: [Int] = [], screens: [CGRect] = [main, left]) -> MapLayout {
    MapLayout.make(screens: screens, windows: w, away: away, fit: fit)
}

// A real desk: one full window on the main screen, quarters on the left one.
let full = CGRect(x: 0, y: 30, width: 2048, height: 1113)
var m = make([(1, full), (2, CGRect(x: -1024, y: 30, width: 1022, height: 567)), (3, CGRect(x: -1024, y: 585, width: 1022, height: 567)),
              (4, CGRect(x: -2048, y: 30, width: 1022, height: 1113)), (5, CGRect(x: -2019, y: 59, width: 500, height: 385)), (6, CGRect(x: 0, y: 203, width: 1508, height: 945))])
eq(m.screens.count, 2, "both screens drawn")
eq(m.tiles.map(\.id), [1, 2, 3, 4], "windows you can see are tiles")
eq(m.shelf, [5, 6], "windows fully behind another go to the shelf")
eq(m.tiles.allSatisfy { CGRect(origin: .zero, size: m.size).contains($0.rect) }, true, "tiles stay on the map")
eq(m.size.width <= fit.width && m.size.height <= fit.height, true, "map fits")
eq([2, 3].contains(m.neighbor(of: 1, .left)), true, "left of the main screen is a near quarter")
eq(m.neighbor(of: 2, .down), 3, "down goes to the window below")
eq(m.neighbor(of: 3, .down), 5, "down from the bottom reaches the shelf")
eq(m.neighbor(of: 5, .right), 6, "right walks the shelf")
eq(m.neighbor(of: 6, .up) != nil, true, "up leaves the shelf")
eq(m.neighbor(of: 1, .right), nil, "nothing further right")

m = make([(1, CGRect(x: 100, y: 100, width: 900, height: 500)), (2, CGRect(x: 60, y: 60, width: 1000, height: 1000))])
eq(m.tiles.last.map { $0.text.minY > m.tiles[0].rect.maxY - 1 } ?? false, true, "words move to the uncovered part")
eq(m.tiles.map(\.lifted), [true, false], "only the tile on top casts a shadow")
eq(m.screens.count, 1, "a screen without terminals is left out")
eq(m.tiles[0].z > m.tiles[1].z, true, "front window draws on top")
eq(make([], away: [9]).shelf, [9], "a window on another Space is on the shelf")
eq(make([]).tiles.isEmpty, true, "no windows, no tiles")
eq(make([(1, CGRect(x: 5000, y: 0, width: 800, height: 600))]).shelf, [1], "a window off every screen is still reachable")
eq(make([(1, full)], screens: []).tiles.isEmpty, true, "no screens, no crash")

m = make([(1, CGRect(x: 0, y: 0, width: 1022, height: 567)), (2, CGRect(x: 1, y: 555, width: 1022, height: 597)), (3, CGRect(x: 1026, y: 0, width: 1022, height: 1143))])
eq(m.tiles[0].rect.minX == m.tiles[1].rect.minX && m.tiles[0].rect.maxX == m.tiles[1].rect.maxX, true, "windows a point apart line up")
eq(abs(m.tiles[1].rect.minY - m.tiles[0].rect.maxY - MapLayout.inset) < 0.01 && abs(m.tiles[2].rect.minX - m.tiles[0].rect.maxX - MapLayout.inset) < 0.01, true, "every gap is the same")
eq(abs(m.tiles[2].rect.maxY - m.tiles[1].rect.maxY) < 0.01, true, "bottoms line up")

eq(LastWords.plain("## Done\n**Done**\n- **Map:** press `x` to see [it](http://a)\nmore"), "Map: press x to see it", "first real line, Markdown gone")
func line(_ part: String) -> Data { Data("{\"type\":\"user\"}\n{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"I will fix the test now.\"},\(part)]}}\ngarbage".utf8) }
let edit = line("{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/a/b/sample.py\"}}")
eq(LastWords.last(in: edit, waiting: true), "Edit sample.py", "a waiting session shows what it asks for")
eq(LastWords.last(in: edit, waiting: false), "I will fix the test now.", "otherwise what it last said")
eq(LastWords.last(in: line("{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"git push\\nls\"}}"), waiting: true), "Run git push", "commands show their first line")
eq(LastWords.last(in: Data("x".utf8), waiting: true), nil, "no transcript, no line")

let now = Date()
func item(_ id: Int, _ s: WorkState, _ ago: TimeInterval) -> MapItem { MapItem(id: id, name: "", state: s, since: now.addingTimeInterval(-ago)) }
eq([item(1, .yourTurn, 60), item(2, .needsYou, 60), item(3, .working, 5), item(4, .needsYou, 600), item(5, .yourTurn, 5)].sorted(by: MapItem.order).map(\.id),
   [4, 2, 3, 5, 1], "longest wait first, then working, then most recent")
eq([5.0, 60, 3599, 3600, 86400, 200_000].map(MapItem.age), ["now", "1 min", "59 min", "1 hr", "1 day", "2 days"], "ages")

for n in 1...9 {
    let g = MapController.grid(n, in: main)
    let clash = g.indices.contains { i in g.indices.contains { $0 > i && g[i].intersects(g[$0]) } }
    eq(g.count == n && !clash && g.allSatisfy { main.contains($0) && $0.width > 0 }, true, "arranging \(n) windows: on screen, no overlap")
}
let i = TerminalScript.parse("12\tkarimbaba \u{2014} \u{2733} Fix it\t1,2,3\ttrue\t/dev/ttys001,/dev/ttys002,\nbad line\n")
eq(i[12]?.ttys ?? [], ["/dev/ttys001", "/dev/ttys002"], "every tab's tty read")
eq(i.count, 1, "broken lines skipped")
print(fails == 0 ? "all passed" : "\(fails) failed")
exit(fails == 0 ? 0 : 1)
