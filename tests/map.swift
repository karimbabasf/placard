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

func apart(_ m: MapLayout) -> Bool {
    m.tiles.indices.allSatisfy { i in m.tiles.indices.allSatisfy { $0 <= i || !m.tiles[i].rect.insetBy(dx: 1, dy: 1).intersects(m.tiles[$0].rect) } }
        && m.tiles.allSatisfy { CGRect(origin: .zero, size: m.size).insetBy(dx: -0.1, dy: -0.1).contains($0.rect) }
}
func rect(_ m: MapLayout, _ id: Int) -> CGRect { m.tiles.first { $0.id == id }!.rect }

// A real desk: one full window over another on the main screen; a tall one, two quarters and a small one on top of it on the left.
let full = CGRect(x: 0, y: 30, width: 2048, height: 1113)
let quarters: [(id: Int, frame: CGRect)] = [(2, CGRect(x: -1024, y: 30, width: 1022, height: 567)), (3, CGRect(x: -1024, y: 585, width: 1022, height: 567)), (4, CGRect(x: -2048, y: 30, width: 1022, height: 1113))]
var m = make([(1, full)] + quarters + [(5, CGRect(x: -2019, y: 59, width: 500, height: 385)), (6, CGRect(x: 0, y: 203, width: 1508, height: 945))])
eq(Set(m.tiles.map(\.id)), [1, 2, 3, 4, 5, 6], "every window has a tile, covered or not")
eq(apart(m), true, "no tile touches another")
eq(m.size.width <= fit.width && m.size.height <= fit.height, true, "map fits")
m = make([(1, full)] + quarters)
eq(rect(m, 4).maxX < rect(m, 2).minX && rect(m, 2).maxY < rect(m, 3).minY && rect(m, 3).maxX < rect(m, 1).minX, true, "tiles sit where the windows sit")
eq(abs(rect(m, 4).width - rect(m, 2).width) < 2 && abs(rect(m, 2).height - rect(m, 3).height) < 12, true, "halves look like halves")
eq(rect(m, 2).minX == rect(m, 3).minX && rect(m, 4).maxY == rect(m, 3).maxY, true, "edges line up")
eq(abs(rect(m, 2).minX - rect(m, 4).maxX - MapLayout.gap) < 0.01 && abs(rect(m, 3).minY - rect(m, 2).maxY - MapLayout.gap) < 0.01, true, "every gap is the same")
eq([2, 3].contains(m.neighbor(of: 1, .left)), true, "left of the main screen is a near quarter")
eq(m.neighbor(of: 2, .down), 3, "down goes to the window below")
eq(m.neighbor(of: 1, .right), nil, "nothing further right")
m = make([(1, full)], away: [7, 8])
eq(rect(m, 7).minY > rect(m, 1).maxY && rect(m, 7).minY == rect(m, 8).minY && apart(m), true, "windows on another Space share a row below")
eq(m.neighbor(of: 1, .down) != nil, true, "down reaches them")
eq(make([], away: [9]).tiles.count, 1, "only windows elsewhere")
eq(make([]).tiles.isEmpty, true, "no windows, no tiles")
eq(make([(1, CGRect(x: 5000, y: 0, width: 800, height: 600))]).tiles.count, 1, "a window off every screen is still reachable")
eq(make([(1, full)], screens: []).tiles.count, 1, "no screens, no crash")
var seed: UInt64 = 7
func roll(_ n: CGFloat) -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) * n }
var bad = 0, tight = 0
for _ in 0..<400 {
    let n = 1 + Int(roll(12))
    let t = make((0..<n).map { ($0, CGRect(x: roll(3600) - 2048, y: roll(800), width: 200 + roll(1800), height: 120 + roll(900))) })
    if t.tiles.count != n || !apart(t) { bad += 1 }
    tight = max(tight, t.tiles.filter { $0.rect.width < 90 || $0.rect.height < 44 }.count)
}
eq(bad, 0, "400 random desks: all windows shown, none overlapping")
eq(tight, 0, "and every tile has room for a name")

let box = "\u{2500}\u{2500}\u{2500}"
eq(TerminalScript.emptyPrompt("text\n\(box)\n\u{276F}\u{A0}\n\(box)\n  bypass"), true, "an empty prompt takes a rename")
eq(TerminalScript.emptyPrompt("\u{276F} Try \"fix lint errors\"\n\(box)"), true, "so does the grey hint")
eq(TerminalScript.emptyPrompt("\u{276F} half a thought\n\(box)"), false, "a draft is left alone")
eq(TerminalScript.emptyPrompt("\u{276F} \n  second line\n\(box)"), false, "a draft on the next line too")
eq(TerminalScript.emptyPrompt("\u{276F} 1. Yes\n  2. No"), false, "and a menu")
eq(TerminalScript.emptyPrompt("~ %"), false, "and a plain shell")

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

let round = Blink.steps.reduce(0) { $0 + $1.seconds }
func time(_ white: Double) -> Double { Blink.steps.filter { $0.white == white }.reduce(0) { $0 + $1.seconds } }
eq(time(1) == time(0) && time(0.5) < 0.2, true, "blink spends as long white as dark")
eq(round > 1, true, "under one blink a second, far from the flashing limit")
eq(Blink.steps.last!.white, 1, "a round ends on white")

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
