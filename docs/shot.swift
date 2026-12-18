// Draws docs/map.png from sample sessions: docs/make-shot.sh
import SwiftUI

@MainActor func shot(_ path: String) {
    for f in ["Resources/Fonts/Geist-Medium.ttf"] { CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: f) as CFURL, .process, nil) }
    let now = Date()
    let rows: [(String, WorkState, Double, CGRect, String)] = [
        ("Checkout bug", .needsYou, 250, CGRect(x: 2060, y: 0, width: 1020, height: 560), "Run npm run db:migrate"),
        ("Rewrite the import job", .working, 130, CGRect(x: 0, y: 0, width: 2048, height: 1122), "The parser is done. Moving the old rows over now, then I'll run the whole suite against a copy of production."),
        ("Pricing page copy", .yourTurn, 500, CGRect(x: 3086, y: 0, width: 1010, height: 1122), "Three headlines to pick from. I'd go with the second, it says the price."),
        ("Release notes", .yourTurn, 4000, CGRect(x: 2061, y: 566, width: 1020, height: 556), "Draft is in CHANGELOG.md, nothing is published."),
        ("Read the API docs", .yourTurn, 90_000, CGRect(x: 200, y: 180, width: 900, height: 700), "Read all 14 pages. Auth is the part that changed."),
        ("Fix the flaky test", .working, 30, CGRect(x: 2300, y: 280, width: 900, height: 700), "Found it: the clock is read twice."),
    ]
    let m = MapModel()
    let z = [0, 1, 2, 3, 4, 5]
    m.layout = .make(screens: [CGRect(x: 0, y: 0, width: 2048, height: 1122), CGRect(x: 2048, y: 0, width: 2048, height: 1122)], windows: z.map { ($0, rows[$0].3) }, away: [], fit: CGSize(width: 1400, height: 640))
    m.items = Dictionary(uniqueKeysWithValues: rows.enumerated().map { i, r in (i, MapItem(id: i, name: r.0, state: r.1, since: now.addingTimeInterval(-r.2), line: r.4.isEmpty ? nil : r.4)) })
    m.selected = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) : 1
    m.shown = true
    let r = ImageRenderer(content: MapView(model: m).frame(width: 1640, height: 820).background(LinearGradient(colors: [Color(hex: 0x4C5257), Color(hex: 0x8C7460), Color(hex: 0x4A3D36)], startPoint: .top, endPoint: .bottom)))
    r.scale = 2
    let rep = NSBitmapImageRep(cgImage: r.cgImage!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
MainActor.assumeIsolated { shot(CommandLine.arguments[1]) }
