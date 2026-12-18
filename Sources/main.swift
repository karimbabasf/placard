import AppKit
import Carbon
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let hub = Hub()
    private lazy var map = MapController(hub: hub)
    private var termSource: DispatchSourceSignal?
    private var asked = Set<String>()

    func applicationDidFinishLaunching(_ note: Notification) {
        if let font = Bundle.main.url(forResource: "Fonts/Geist-Medium", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
        // kill, logout and build.sh --install send SIGTERM: quit cleanly so flipped windows get their colors back.
        signal(SIGTERM, SIG_IGN)
        termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource?.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        termSource?.resume()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.target = self
            b.action = #selector(statusClick)
            b.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        hub.onChange = { [weak self] in
            self?.showCount()
            if self?.map.model.settled == true { self?.map.refresh() }
        }
        hub.blink.onBeat = { [weak self] white in
            guard let self else { return }
            blinkedOff = !white
            showCount()
            if map.model.shown, map.model.dark == white { map.model.dark = !white }
        }
        map.onToggle = { [weak self] on in self?.statusItem.button?.highlight(on) }
        Store.shared.onChange = { [weak self] in self?.hub.flip() }
        showCount()
        hub.start()

        // Control+Option, on keys Rectangle leaves free.
        Hotkeys.shared.register(key: kVK_Space) { [weak self] in self?.map.toggle() }
        Hotkeys.shared.register(key: kVK_Tab) { [weak self] in self?.map.next() }
        // With Command as well: next to each other, and swapped on PC keyboards.
        for mods in [Hotkeys.ctrlOpt, UInt32(controlKey | cmdKey)] {
            Hotkeys.shared.register(key: kVK_ANSI_L, mods: mods) { [weak self] in self?.map.renameFront() }
        }
        Hotkeys.shared.register(key: kVK_ANSI_A) { [weak self] in self?.arrangeFront() }

        requestAutomation()
        // A terminal opened after Placard gets its consent prompt when it launches.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bundle = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? ""
            guard bundle == Windows.bundleID || Others.bundleIDs.contains(bundle) else { return }
            MainActor.assumeIsolated { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.requestAutomation() } }
        }
        if !Store.shared.saved.didFirstLaunch {
            try? SMAppService.mainApp.register()
            Store.shared.markFirstLaunchDone()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hub.restoreAll()
        Backend.drain()
        Log.write("quit: colors restored")
    }

    /// Asks for "control Terminal" (and Ghostty, iTerm2) in-process, so the dialog
    /// is attributed to Placard. Comes to the front only when macOS has to ask.
    private func requestAutomation() {
        let running = Windows.apps.compactMap(\.bundleIdentifier)
        if running.contains(where: { $0 != Windows.bundleID }), !Others.trusted { Others.requestAccess() }
        let scripted = running.filter { [Windows.bundleID, "com.mitchellh.ghostty", "com.googlecode.iterm2"].contains($0) && !asked.contains($0) }
        asked.formUnion(scripted)
        for bundle in scripted {
            DispatchQueue.global(qos: .userInitiated).async {
                let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
                var status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
                if status == -1744 {    // macOS would have to ask
                    DispatchQueue.main.sync { NSApp.activate(ignoringOtherApps: true) }
                    status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                }
                Log.write("automation permission \(bundle) status \(status)")
                DispatchQueue.main.async { MainActor.assumeIsolated { self.hub.scan() } }
            }
        }
    }

    // MARK: menu bar

    private func showCount() {
        guard let b = statusItem.button else { return }
        let n = hub.waiting.count
        let now = [n, blinkedOff && n > 0 ? 1 : 0]
        guard now != shownCount else { return }
        // Both halves of a blink are pictures of one size, so the menu bar never shifts.
        if n > 0, n != shownCount[0] { chips = [Self.chip("\(n) waiting", solid: true), Self.chip("\(n) waiting", solid: false)] }
        shownCount = now
        b.title = n == 0 ? "All clear" : ""
        b.image = n == 0 ? nil : chips[now[1]]
        b.setAccessibilityLabel(n == 0 ? "Placard, all clear" : "Placard, \(n) waiting")
    }
    private var shownCount = [-1, 0]
    private var blinkedOff = false
    private var chips: [NSImage] = []

    /// Letters cut out of a solid block. A template image, so macOS keeps it the
    /// reverse of whatever the menu bar looks like.
    private static func chip(_ text: String, solid: Bool) -> NSImage {
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.menuBarFont(ofSize: 0)])
        let t = s.size(), size = NSSize(width: ceil(t.width) + 12, height: 18)
        let img = NSImage(size: size, flipped: false) { r in
            if solid {
                NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
                NSGraphicsContext.current?.cgContext.setBlendMode(.destinationOut)
            }
            s.draw(at: NSPoint(x: 6, y: (r.height - t.height) / 2))
            return true
        }
        img.isTemplate = true
        return img
    }

    @objc private func statusClick() {
        let e = NSApp.currentEvent
        guard e?.type == .rightMouseDown || e?.modifierFlags.contains(.control) == true else { map.toggle(); return }
        map.close()
        statusItem.menu = settingsMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func settingsMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "", on: Bool? = nil) {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
            it.keyEquivalentModifierMask = [.control, .option]
            it.target = self
            it.state = on == true ? .on : .off
            menu.addItem(it)
        }
        add("Open Map", #selector(openMap), key: " ")
        add("Next Waiting", #selector(nextWaiting), key: "\t")
        add("Rename Front Window", #selector(renameFront), key: "l")
        add("Arrange Project", #selector(arrangeFront), key: "a")
        menu.addItem(.separator())
        add("Reverse Waiting Windows", #selector(toggleFlip), on: Store.shared.flip)
        add("Blink Them", #selector(toggleBlink), on: Store.shared.blink)
        add("Sort Windows into Projects", #selector(toggleAuto), on: Store.shared.auto)
        add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Placard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    @objc private func openMap() { map.open() }
    @objc private func nextWaiting() { map.next() }
    @objc private func arrangeFront() { if let w = Windows.onScreen().first { map.arrange(around: w.id) } else { NSSound.beep() } }
    @objc private func toggleBlink() { Store.shared.blink.toggle() }
    @objc private func toggleFlip() { Store.shared.flip.toggle() }
    @objc private func renameFront() { map.renameFront() }
    @objc private func toggleAuto() { Store.shared.auto.toggle() }
    @objc private func toggleLogin() {
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() } else { try? SMAppService.mainApp.register() }
    }

    // MARK: URLs

    /// placard://map   placard://next   placard://rename?name=Checkout&tty=/dev/ttys003   (no name: type it)
    /// placard://label?name=API&tty=/dev/ttys003   (or &window=12345)
    /// placard://unlabel?tty=/dev/ttys003   placard://raise?name=API   placard://tile?name=API
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "placard" { handle(url) }
    }

    private func handle(_ url: URL) {
        let q = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                           uniquingKeysWith: { a, _ in a })
        let name = q["name"] ?? "", store = Store.shared
        func withWindow(_ body: @escaping @MainActor (Int) -> Void) {
            if let w = q["window"].flatMap(Int.init) { body(w) }
            else if let tty = q["tty"], !tty.isEmpty { Backend.window(forTTY: tty) { if let id = $0 { body(id) } } }
            else if let w = Windows.onScreen().first { body(w.id) }
        }
        switch url.host ?? "" {
        case "map": map.toggle()
        case "next": map.next()
        case "label" where !name.isEmpty: withWindow { store.label(window: $0, name: name) }
        case "rename" where q["name"] == nil: map.renameFront()
        case "rename": withWindow { [hub] in hub.rename($0, to: name) }
        case "unlabel": withWindow { store.unlabel(window: $0) }
        case "raise": if let g = store.group(named: name) { Backend.raise(store.windows(in: g)) }
        case "tile": if let id = store.group(named: name).flatMap({ store.windows(in: $0).first }) { map.arrange(around: id) }
        default: break
        }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
