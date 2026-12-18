// Draws docs/map.png from sample sessions: docs/make-shot.sh
import SwiftUI

@MainActor func shot(_ path: String) {
    for f in ["Resources/Fonts/Geist-Medium.ttf"] { CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: f) as CFURL, .process, nil) }
    let now = Date()
    let rows: [(String, WorkState, Double, CGRect)] = [
        ("Checkout bug", .needsYou, 250, CGRect(x: 700, y: 300, width: 820, height: 520)),
        ("Rewrite the import job", .working, 130, CGRect(x: 40, y: 50, width: 1000, height: 560)),
        ("Pricing page copy", .yourTurn, 500, CGRect(x: 1180, y: 60, width: 820, height: 500)),
        ("Release notes", .yourTurn, 4000, CGRect(x: 80, y: 560, width: 860, height: 540)),
        ("npm run dev", .running, 0, CGRect(x: 1240, y: 600, width: 760, height: 500)),
        ("Read the API docs", .yourTurn, 90_000, CGRect(x: 1300, y: 80, width: 600, height: 400)),
    ]
    let m = MapModel()
    m.layout = .make(screens: [CGRect(x: 0, y: 0, width: 2048, height: 1152)], windows: rows.enumerated().map { ($0.offset, $0.element.3) }, away: [], fit: CGSize(width: 1000, height: 560))
    m.items = Dictionary(uniqueKeysWithValues: rows.enumerated().map { i, r in (i, MapItem(id: i, name: r.0, state: r.1, since: r.2 > 0 ? now.addingTimeInterval(-r.2) : nil)) })
    m.selected = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) : 1
    m.shown = true
    let r = ImageRenderer(content: MapView(model: m).background(LinearGradient(colors: [Color(hex: 0x4C5257), Color(hex: 0x8C7460), Color(hex: 0x4A3D36)], startPoint: .top, endPoint: .bottom)))
    r.scale = 2
    let rep = NSBitmapImageRep(cgImage: r.cgImage!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
MainActor.assumeIsolated { shot(CommandLine.arguments[1]) }
