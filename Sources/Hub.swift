import AppKit

/// What the map and the menu bar show for one terminal window.
struct MapItem: Identifiable, Equatable {
    let id: Int
    var name: String
    var project: String?
    var state: WorkState
    var since: Date?
    var tty: String?
    var line: String? = nil        // what the session last said, or asks for

    var status: String {
        let word = switch state {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .yourTurn: "Your turn"
        case .running: "Running"
        case .none: "Shell"
        }
        guard let since, since > .distantPast else { return word }
        return word + ", " + Self.age(Date().timeIntervalSince(since))
    }

    static func age(_ s: TimeInterval) -> String {
        switch s {
        case ..<60: "now"
        case ..<3600: "\(Int(s / 60)) min"
        case ..<86400: "\(Int(s / 3600)) hr"
        default: Int(s / 86400) == 1 ? "1 day" : "\(Int(s / 86400)) days"
        }
    }

    private var rank: Int { switch state { case .needsYou: 0; case .working: 1; case .yourTurn: 2; case .running: 3; case .none: 4 } }
    /// Waiting first and longest wait first; everything else by most recent.
    static func order(_ a: MapItem, _ b: MapItem) -> Bool {
        if a.rank != b.rank { return a.rank < b.rank }
        let x = a.since ?? .distantPast, y = b.since ?? .distantPast
        if x != y { return a.state == .needsYou ? x < y : x > y }
        return a.id < b.id
    }
}

/// Knows every terminal window and the Claude session in it. Once a second it
/// looks at Claude's session files (about 0.1 ms); it asks Terminal for its
/// windows only when a session it can't place appears or the map opens.
@MainActor
final class Hub {
    private(set) var info: [Int: TerminalScript.Info] = [:]
    private var sessions: [String: Session] = [:]      // by tty
    private var tries: [String: Int] = [:]             // scans spent looking for a session's window
    private var timer: Timer?
    private var scanning = false
    private var rescan = false
    private var beats = 0
    private var unflippedAt: [Int: CFTimeInterval] = [:]
    let blink = Blink()
    var onChange: (() -> Void)?

    func start() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        scan()
    }

    private func beat() {
        let now = Sessions.byTTY { Procs.all() }
        if !renames.isEmpty { beats += 1; if beats % 3 == 0 { sendRenames() } }
        guard now != sessions else { return }
        // A session that just began waiting needs a fresh color reading before it is flipped.
        let begins = now.contains { $0.value.state == .needsYou && sessions[$0.key]?.state != .needsYou }
        sessions = now
        readLastWords()
        tries = tries.filter { now[$0.key] != nil }
        let placed = Set(info.values.flatMap(\.ttys))
        let lost = now.keys.filter { !placed.contains($0) && tries[$0, default: 0] < 3 }
        if begins || !lost.isEmpty {
            for t in lost { tries[t, default: 0] += 1 }
            scan()
        }
        settle()
    }

    /// Asks every terminal for its windows. Calls that overlap fold into one more run.
    func scan() {
        if scanning { rescan = true; return }
        scanning = true
        let began = CACurrentMediaTime()
        Backend.titles { [weak self] map in
            guard let self else { return }
            scanning = false
            if let map {
                // A color read while a window was flipped is not its own: keep the one known before.
                let flipped = Store.shared.flipped
                info = Dictionary(uniqueKeysWithValues: map.map { [info, unflippedAt] id, i in
                    guard let own = flipped[id] ?? ((unflippedAt[id] ?? 0) >= began ? info[id]?.bg : nil) else { return (id, i) }
                    return (id, TerminalScript.Info(title: i.title, bg: own, busy: i.busy, ttys: i.ttys))
                })
                Store.shared.keepOnly(windows: Set(Windows.all().map(\.id)).union(map.keys))
            }
            settle()
            if rescan { rescan = false; scan() }
        }
    }

    private func settle() {
        flip()
        sortProjects()
        onChange?()
    }

    // MARK: windows

    func session(for id: Int) -> Session? {
        // A window with several tabs shows its most urgent one.
        info[id]?.ttys.compactMap { sessions[$0] }.min { rank($0) < rank($1) }
    }
    private func rank(_ s: Session) -> Int { s.state == .needsYou ? 0 : s.state == .working ? 1 : 2 }

    func item(for id: Int) -> MapItem {
        let store = Store.shared, i = info[id], s = session(for: id)
        let title = i.map { TerminalScript.subtitle(from: $0.title) } ?? ""
        if let sent = sentNames[id], s?.name == sent || s == nil { sentNames[id] = nil }
        let name = store.task(forWindow: id) ?? sentNames[id] ?? (s.map { $0.hasRealName ? $0.name : "New session" }) ?? (title.isEmpty ? "Terminal" : title)
        return MapItem(id: id, name: name, project: store.group(forWindow: id)?.name,
                       state: s?.state ?? (i?.busy == true ? .running : .none), since: s?.since, tty: s?.tty, line: s.flatMap { lines[$0.id] })
    }

    private var lines: [String: String] = [:]           // by session
    /// Reads the end of transcripts that changed, when a session changes state: ready before the map opens.
    private func readLastWords() {
        LastWords.read(Array(sessions.values)) { [weak self] in
            guard let self, $0 != lines else { return }
            lines = $0
            onChange?()
        }
    }

    var waiting: [MapItem] { info.keys.map(item).filter { $0.state == .needsYou }.sorted(by: MapItem.order) }

    func raise(_ id: Int) { Backend.raise([id], tty: session(for: id)?.tty) }

    // MARK: the flip

    /// A window that waits on you turns white with black letters, once and still, until you answer.
    func flip() {
        let store = Store.shared, flipped = store.flipped
        // Settled first: a blink sent after the colors go back would stain the window.
        blink.set(!store.flip || !store.blink ? [] : info.compactMap { id, i in
            session(for: id)?.state == .needsYou ? Blink.Target(id: id, own: flipped[id] ?? i.bg) : nil
        }.filter { $0.own.count == 3 })
        for (id, i) in info {
            let wants = store.flip && session(for: id)?.state == .needsYou
            if wants, flipped[id] == nil, i.bg.count == 3 {
                store.setOriginal(i.bg, for: id)
                Backend.flip(id, white: i.bg.reduce(0, +) < 3 * 32768)
                Log.write("flipped \(id): \(session(for: id)?.reason ?? "")")
            } else if !wants, let own = flipped[id] {
                Backend.unflip(id, own)
                unflippedAt[id] = CACurrentMediaTime() + 1
                store.setOriginal(nil, for: id)
                info[id] = TerminalScript.Info(title: i.title, bg: own, busy: i.busy, ttys: i.ttys)
                Log.write("unflipped \(id)")
            }
        }
    }

    func restoreAll() {
        blink.set([])
        for (id, own) in Store.shared.flipped {
            Backend.unflip(id, own)
            Store.shared.setOriginal(nil, for: id)
        }
    }

    // MARK: names

    private var renames: [Int: String] = [:]             // waiting for the session's prompt to be free
    private var renaming = Set<Int>()

    /// Your name for a window. On the map at once; a Claude session is renamed for
    /// real (title bar, prompt, resume list) as soon as it is idle with an empty
    /// prompt. Empty text asks Claude for a name of its own.
    func rename(_ id: Int, to text: String) {
        Store.shared.setTask(text, forWindow: id)
        let name = Store.shared.task(forWindow: id) ?? ""
        if session(for: id) != nil, !Others.isOther(id) { renames[id] = name } else { Backend.setTitle(id, name.isEmpty ? nil : name) }
        Log.write("renamed \(id)")
        sendRenames()
        onChange?()
    }

    private func sendRenames() {
        for (id, name) in renames where !renaming.contains(id) {
            guard info[id] != nil else { renames[id] = nil; continue }
            guard let s = session(for: id), s.status == "idle", let tty = s.tty else { continue }
            renaming.insert(id)
            TerminalScript.renameSession(id, tty: tty, name.components(separatedBy: .newlines).joined(separator: " ")) { [weak self] sent in
                guard let self else { return }
                renaming.remove(id)
                guard sent else { return }
                if renames[id] == name { renames[id] = nil }
                // Claude's own name is yours now, so the map follows it from here.
                Store.shared.setTask("", forWindow: id)
                sentNames[id] = name.isEmpty ? nil : name
                Log.write("session in \(id) renamed")
            }
        }
    }
    /// Covers the second between sending a name and Claude writing it down.
    private var sentNames: [Int: String] = [:]

    // MARK: projects

    private var labeledSession: [Int: String] = [:]     // window -> session its automatic project came from
    private var naming = false
    private var tried = Set<Int>()                      // Claude had its go; these fall back to the plain rules

    /// Sorts each agent window into a project once its session has a real name:
    /// Claude picks one word, the plain rules step in when Claude gives no answer.
    private func sortProjects() {
        let store = Store.shared
        guard store.auto, !naming else { return }
        var asks: [Namer.Ask] = []
        for id in info.keys.sorted() {
            guard let s = session(for: id), s.hasRealName else { continue }
            if let g = store.group(forWindow: id) {
                // A new conversation in the same window gets sorted again.
                guard g.auto == true, let was = labeledSession[id], was != s.id else { continue }
                labeledSession[id] = nil
                tried.remove(id)
                store.clearAutoLabel(window: id)
            }
            guard !store.isSkipped(id) else { continue }
            if Namer.claude != nil, !tried.contains(id) {
                asks.append(Namer.Ask(id: id, title: s.name, prompt: Namer.firstPrompt(claudePid: s.pid), cwd: s.cwd))
            } else if let pick = TerminalScript.autoName(title: s.name, cwd: s.cwd, groups: store.groups) {
                labeledSession[id] = s.id
                store.label(window: id, name: pick.name, auto: true)
                if let g = pick.shorten, let word = g.name.split(separator: " ").first { store.rename(g, to: String(word)) }
                Log.write("sorted \(id) into \(pick.name) by rule")
            }
        }
        guard !asks.isEmpty else { return }
        naming = true
        tried.formUnion(asks.map(\.id))
        let groups = store.groups.map { g in (name: g.name, tasks: store.windows(in: g).map { item(for: $0).name }) }
        Namer.name(asks, groups: groups, projects: Projects.names().filter { !$0.hasPrefix("_") }) { [weak self] picks in
            guard let self else { return }
            naming = false
            for a in asks where store.group(forWindow: a.id) == nil && !store.isSkipped(a.id) {
                guard let p = picks[a.id] else { continue }
                labeledSession[a.id] = session(for: a.id)?.id
                store.label(window: a.id, name: p.group, auto: true)
                Log.write("sorted \(a.id) into \(p.group)")
            }
            settle()
        }
    }
}
