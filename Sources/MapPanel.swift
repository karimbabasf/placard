import AppKit
import Carbon
import SwiftUI

/// Takes the keyboard without activating Placard, so closing it leaves you where you were.
final class MapPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, onKey?(e) == true { return }
        super.sendEvent(e)
    }
}

@MainActor
final class MapController: NSObject, NSWindowDelegate {
    let model = MapModel()
    private let hub: Hub
    let panel = MapPanel()
    private var timer: Timer?
    private let blur = NSVisualEffectView()
    private var host: NSHostingView<MapView>!
    private var saved: [Int: CGRect] = [:]      // where arranged windows came from
    private var arranged: Set<Int> = []
    var onToggle: ((Bool) -> Void)?

    init(hub: Hub) {
        self.hub = hub
        super.init()
        // The desktop goes out of focus behind the map.
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        host = NSHostingView(rootView: MapView(model: model))
        host.wantsLayer = true
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        let root = NSView()
        blur.autoresizingMask = [.width, .height]
        root.addSubview(blur)
        root.addSubview(host)
        panel.contentView = root
        model.onClose = { [weak self] in self?.close() }
        model.onNext = { [weak self] in self?.next() }
        panel.delegate = self
        panel.onKey = { [weak self] in self?.key($0) ?? false }
        model.onPick = { [weak self] in self?.pick($0) }
        model.onArrange = { [weak self] in self?.arrange(around: $0) }
        model.onCommit = { [weak self] id, field, text in
            if field == .project { Store.shared.label(window: id, name: text) }
            else if text != self?.hub.item(for: id).name { self?.hub.rename(id, to: text) }
            self?.refresh()
        }
        model.onRemove = { [weak self] in Store.shared.unlabel(window: $0); self?.refresh() }
    }

    func toggle() { model.shown ? close() : open() }

    func open() {
        guard !model.shown else { return }
        hub.scan()
        model.editing = nil
        model.restingMouse = NSEvent.mouseLocation
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let screen { panel.setFrame(screen.frame, display: false) }
        refresh()
        model.selected = model.order.first
        panel.alphaValue = 0
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        // Laid out and drawn once, unseen, so the zoom starts from a finished map.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        model.shown = true
        move(open: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.opening) { [weak self] in
            guard let self, model.shown else { return }
            refresh()
            model.settled = true
        }
        onToggle?(true)
        // Follows windows as they move; runs only while the map is up.
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if self?.model.settled == true { self?.refresh() } } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Opens on the terminal window in front with its name ready to type over.
    func renameFront() {
        guard let w = Windows.onScreen().first else { NSSound.beep(); return }
        open()
        if model.items[w.id] != nil { model.edit(w.id, .name) }
    }

    func close() {
        guard model.shown else { return }
        timer?.invalidate()
        timer = nil
        model.editing = nil
        panel.ignoresMouseEvents = true
        model.shown = false
        model.settled = false
        move(open: false)
        onToggle?(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closing) { [weak self] in
            guard let self, !model.shown else { return }
            panel.orderOut(nil)
            host.layer?.removeAnimation(forKey: "zoom")
        }
    }

    private var screen: NSScreen?
    static let opening = 0.42, closing = 0.26

    /// The whole map moves as one piece from the center of the screen: a soft
    /// start, a fast middle, a long soft landing. The window server scales a
    /// finished picture, so nothing is drawn again on the way.
    private func move(open: Bool) {
        let seconds = open ? Self.opening : Self.closing
        let curve = open ? CAMediaTimingFunction(controlPoints: 0.4, 0, 0.1, 1) : CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        NSAnimationContext.runAnimationGroup {
            $0.duration = seconds
            $0.timingFunction = curve
            panel.animator().alphaValue = open ? 1 : 0
        }
        guard let layer = host.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let c = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        func scaled(_ k: CGFloat) -> CATransform3D {
            CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), k, k, 1), -c.x, -c.y, 0)
        }
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = scaled(open ? 0.88 : 1)
        a.toValue = scaled(open ? 1 : 0.94)
        a.duration = seconds
        a.timingFunction = curve
        a.fillMode = .both
        a.isRemovedOnCompletion = open
        layer.add(a, forKey: "zoom")
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    /// Reads where the windows are now and lays the map out again.
    func refresh() {
        let known = Set(hub.info.keys)
        // Before the first answer from Terminal, show every window it has.
        func mine(_ w: TermWindow) -> Bool { known.isEmpty || known.contains(w.id) }
        let on = Windows.onScreen().filter(mine), seen = Set(on.map(\.id))
        let away = Windows.all().filter { mine($0) && !seen.contains($0.id) && known.contains($0.id) }.map(\.id).sorted()
        guard let size = (screen ?? NSScreen.main)?.frame.size else { return }
        // Without the menu bar and Dock, a full window fills its screen on the map too.
        let layout = MapLayout.make(screens: NSScreen.screens.map { Windows.cgRect($0.visibleFrame) }, windows: on.map { ($0.id, $0.frame) }, away: away,
                                    fit: CGSize(width: min(1480, size.width * 0.8), height: min(640, size.height * 0.6)))
        let items = Dictionary(uniqueKeysWithValues: (on.map(\.id) + away).map { ($0, hub.item(for: $0)) })
        // Only real changes reach SwiftUI.
        if model.layout != layout { model.layout = layout }
        if model.items != items { model.items = items }
        let projects = Store.shared.groups.map(\.name).sorted()
        if model.projects != projects { model.projects = projects }
        if model.denied != TerminalScript.denied { model.denied = TerminalScript.denied }
        if model.selected.map({ items[$0] == nil }) ?? true { model.selected = model.order.first }
    }

    private func pick(_ id: Int) {
        if model.editing?.id == id { return }
        close()
        hub.raise(id)
    }

    private func key(_ e: NSEvent) -> Bool {
        if model.editing != nil {
            guard Int(e.keyCode) == kVK_Escape else { return false }
            model.editing = nil
            return true
        }
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        func go(_ d: MapLayout.Direction) {
            if let s = model.selected, let n = model.layout.neighbor(of: s, d) { model.selected = n }
        }
        model.restingMouse = NSEvent.mouseLocation
        switch Int(e.keyCode) {
        case kVK_Escape: close()
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space: if let s = model.selected { pick(s) }
        case kVK_LeftArrow: go(.left)
        case kVK_RightArrow: go(.right)
        case kVK_UpArrow: go(.up)
        case kVK_DownArrow: go(.down)
        case kVK_Tab:
            let o = model.order
            guard !o.isEmpty else { break }
            let i = model.selected.flatMap(o.firstIndex) ?? 0
            model.selected = o[(i + (e.modifierFlags.contains(.shift) ? o.count - 1 : 1)) % o.count]
        case kVK_ANSI_N: next()
        case kVK_ANSI_A: if let s = model.selected { arrange(around: s) }
        case kVK_ANSI_R: if let s = model.selected { model.edit(s, .name) }
        default: return false
        }
        return true
    }

    // MARK: moves

    /// The window that has waited longest, or the one after it when that is already in front.
    func next() {
        let w = hub.waiting, front = Windows.onScreen().first?.id
        guard let pick = w.first(where: { $0.id != front }) ?? w.first else { open(); return }
        close()
        hub.raise(pick.id)
    }

    /// Tiles a window's whole project on its screen. Again puts everything back.
    func arrange(around id: Int) {
        let ids = Store.shared.group(forWindow: id).map(Store.shared.windows) ?? [id]
        if arranged == Set(ids), !saved.isEmpty {
            let back = ids.compactMap { i in saved[i].map { (i, $0) } }
            arranged = []
            saved = [:]
            Backend.setBounds(back)
            return
        }
        let frames = Dictionary(Windows.all().map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        saved = frames.filter { ids.contains($0.key) }
        arranged = Set(ids)
        let anchor = frames[id].map(Windows.cocoaRect)
        func share(_ s: NSScreen) -> CGFloat { anchor.map { let r = $0.intersection(s.frame); return r.isNull ? 0 : r.width * r.height } ?? 0 }
        guard let vf = NSScreen.screens.max(by: { share($0) < share($1) })?.visibleFrame else { return }
        Backend.setBounds(Array(zip([id] + ids.filter { $0 != id }, Self.grid(ids.count, in: Windows.cgRect(vf)))))
    }

    nonisolated static func grid(_ n: Int, in area: CGRect, gap: CGFloat = 8) -> [CGRect] {
        let a = area.insetBy(dx: gap, dy: gap), rows = n <= 3 ? 1 : 2
        return (0..<n).map { i in
            let r = i / Int(ceil(Double(n) / Double(rows))), top = Int(ceil(Double(n) / Double(rows)))
            let cols = r == 0 ? top : n - top       // a short last row fills the width
            let w = (a.width - gap * CGFloat(cols - 1)) / CGFloat(cols), h = (a.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            return CGRect(x: a.minX + CGFloat(r == 0 ? i : i - top) * (w + gap), y: a.minY + CGFloat(r) * (h + gap), width: w, height: h)
        }
    }
}
