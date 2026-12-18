import AppKit
import CoreGraphics

enum WorkState { case none, running, working, yourTurn, needsYou }

enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Placard.log")
    static func write(_ line: String) {
        let text = "\(Date()) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(text.data(using: .utf8)!); try? h.close() }
        else { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}

struct TermWindow {
    let id: Int
    let frame: CGRect   // global, top-left origin (CoreGraphics space)
}

enum Windows {
    static let bundleID = "com.apple.Terminal"

    /// runningApplications(withBundleIdentifier:) sometimes comes back empty for a
    /// moment while Terminal is running, which would look like every window closed.
    /// Keep the process until it has really exited.
    private static var cached: NSRunningApplication?
    static var terminalApp: NSRunningApplication? {
        if let c = cached, !c.isTerminated, kill(c.processIdentifier, 0) == 0 { return c }
        cached = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        return cached
    }

    /// Every running terminal app Placard knows: Terminal.app plus the others.
    /// Cached for a second: the open map asks four times a second.
    private static var appsCache: (at: CFTimeInterval, apps: [NSRunningApplication]) = (0, [])
    static var apps: [NSRunningApplication] {
        let now = CACurrentMediaTime()
        if now - appsCache.at > 1 {
            let ids = Set([bundleID] + Others.bundleIDs)
            var found = NSWorkspace.shared.runningApplications.filter { ids.contains($0.bundleIdentifier ?? "") && !$0.isTerminated }
            if let t = terminalApp, !found.contains(where: { $0.processIdentifier == t.processIdentifier }) { found.append(t) }
            appsCache = (now, found)
        }
        return appsCache.apps
    }
    static var pids: Set<Int32> { Set(apps.map(\.processIdentifier)) }

    /// Terminal windows on screen now, front to back.
    static func onScreen() -> [TermWindow] { list(.optionOnScreenOnly) }
    /// Every terminal window, on any Space, minimized or not.
    static func all() -> [TermWindow] { list(.optionAll) }

    private static func list(_ option: CGWindowListOption) -> [TermWindow] {
        let pids = pids
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? Int,
                  let owner = w[kCGWindowOwnerPID as String] as? Int32, pids.contains(owner),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
                  r.height > 60, r.width > 120 else { return nil }
            return TermWindow(id: id, frame: r)
        }
    }

    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func cocoaRect(_ cg: CGRect) -> NSRect {
        NSRect(x: cg.minX, y: primaryHeight - cg.maxY, width: cg.width, height: cg.height)
    }

    static func cgRect(_ ns: NSRect) -> CGRect {
        CGRect(x: ns.minX, y: primaryHeight - ns.maxY, width: ns.width, height: ns.height)
    }
}

/// Talks to Terminal over Apple Events through osascript, off the main thread.
enum TerminalScript {
    private static let queue = DispatchQueue(label: "placard.osascript")

    /// Set when macOS refuses Apple Events: the map says how to allow them.
    nonisolated(unsafe) static var denied = false

    static func run(_ source: String, completion: (@MainActor (String?) -> Void)? = nil) {
        guard Windows.terminalApp != nil else {
            if let completion { Task { @MainActor in completion(nil) } }
            return
        }
        queue.async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            var result: String?
            do {
                try p.run()
                let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: watchdog)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 { denied = false; result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines) }
                else if let errPipe = p.standardError as? Pipe {
                    let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    if msg.contains("-1743") { denied = true }
                    Log.write("osascript \(p.terminationStatus): \(msg.prefix(300))")
                }
            } catch {}
            if let completion { Task { @MainActor in completion(result) } }
        }
    }

    static func list(_ ints: [Int]) -> String { "{" + ints.map(String.init).joined(separator: ", ") + "}" }

    struct Info { let title: String; let bg: [Int]; let busy: Bool; let ttys: [String] }

    /// Each window's id, title, busy flag, background color and the tty of every tab.
    /// nil when the script failed, so a hiccup never reads as "every window closed".
    static func titles(_ completion: @escaping @MainActor ([Int: Info]?) -> Void) {
        let src = """
        set T to character id 9
        set NL to character id 10
        tell application "Terminal"
          set out to ""
          repeat with w in windows
            try
              set bg to background color of selected tab of w
              set ts to ""
              repeat with b in tabs of w
                set ts to ts & (tty of b) & ","
              end repeat
              set out to out & (id of w) & T & (name of w) & T & (item 1 of bg) & "," & (item 2 of bg) & "," & (item 3 of bg) & T & (busy of selected tab of w) & T & ts & NL
            end try
          end repeat
          return out
        end tell
        """
        guard Windows.terminalApp != nil else { Task { @MainActor in completion([:]) }; return }
        run(src) { text in completion(text.map(parse)) }
    }

    static func parse(_ text: String) -> [Int: Info] {
        var map: [Int: Info] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: "\t")
            guard parts.count >= 5, let id = Int(parts[0]) else { continue }
            map[id] = Info(title: parts[1], bg: parts[2].split(separator: ",").compactMap { Int($0) }, busy: parts[3] == "true",
                           ttys: parts[4].split(separator: ",").map(String.init).filter(TTY.valid))
        }
        return map
    }

    /// Brings windows forward, the first one on top; `tty` also picks the tab it runs in.
    static func raise(_ ids: [Int], tty: String? = nil) {
        guard !ids.isEmpty else { return }
        let tab = tty.flatMap { TTY.valid($0) ? $0 : nil }.map { """
              repeat with t in tabs of window id i
                if tty of t is "\($0)" then set selected of t to true
              end repeat
        """ } ?? ""
        run("""
        tell application "Terminal"
          repeat with i in \(list(ids.reversed()))
            try
              set miniaturized of window id i to false
              set index of window id i to 1
        \(tab)
            end try
          end repeat
          activate
        end tell
        """)
    }

    static func setBounds(_ items: [(Int, CGRect)]) {
        let lines = items.map { id, r in
            "try\nset bounds of window id \(id) to {\(Int(r.minX)), \(Int(r.minY)), \(Int(r.maxX)), \(Int(r.maxY))}\nend try"
        }.joined(separator: "\n")
        run("tell application \"Terminal\"\n\(lines)\nend tell") { _ in raise(items.map { $0.0 }) }
    }

    /// Reverses a window: dark ones turn white with black letters, light ones the other way.
    static func flip(_ id: Int, white: Bool) {
        let paper = white ? "{65535, 65535, 65535}" : "{0, 0, 0}", letters = white ? "{0, 0, 0}" : "{65535, 65535, 65535}"
        run("""
        tell application "Terminal"
          repeat with t in tabs of window id \(id)
            set background color of t to \(paper)
            set normal text color of t to \(letters)
            set bold text color of t to \(letters)
            set cursor color of t to \(letters)
          end repeat
        end tell
        """)
    }

    /// Colors sent straight to Terminal as Apple Events that nobody waits for: a
    /// script launch costs about a hundred times more, too much for a blink.
    static func paint(_ id: Int, paper: [Int], ink: [Int]) {
        func code(_ s: String) -> FourCharCode { s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
        func object(_ want: String, _ form: String, _ data: NSAppleEventDescriptor, in from: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
            let r = NSAppleEventDescriptor.record()
            r.setDescriptor(.init(typeCode: code(want)), forKeyword: code("want"))
            r.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
            r.setDescriptor(data, forKeyword: code("seld"))
            r.setDescriptor(from, forKeyword: code("from"))
            return r.coerce(toDescriptorType: code("obj "))
        }
        func color(_ c: [Int]) -> NSAppleEventDescriptor {
            let l = NSAppleEventDescriptor.list()
            for v in c { l.insert(.init(int32: Int32(v)), at: 0) }      // 0 means at the end
            return l
        }
        guard let pid = Windows.terminalApp?.processIdentifier,
              let window = object("cwin", "ID  ", .init(int32: Int32(id)), in: .null()),
              let tab = object("prop", "prop", .init(typeCode: code("tcnt")), in: window) else { return }
        for (property, value) in [("pbcl", paper), ("ptxc", ink), ("pbtc", ink)] {
            guard let target = object("prop", "prop", .init(typeCode: code(property)), in: tab) else { continue }
            let e = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("setd"), targetDescriptor: .init(processIdentifier: pid),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            e.setParam(target, forKeyword: code("----"))
            e.setParam(color(value), forKeyword: code("data"))
            _ = try? e.sendEvent(options: [.noReply, .neverInteract], timeout: 1)
        }
    }

    /// Letters come back from the tab's profile, never from a reading of the tab:
    /// a reading taken while it is flipped is a flipped color.
    static func unflip(_ id: Int, _ own: [Int]) {
        guard own.count == 3 else { return }
        run("""
        tell application "Terminal"
          repeat with t in tabs of window id \(id)
            try
              set s to settings set (name of current settings of t)
            on error
              set s to default settings
            end try
            set background color of t to {\(own[0]), \(own[1]), \(own[2])}
            set normal text color of t to normal text color of s
            set bold text color of t to bold text color of s
            set cursor color of t to cursor color of s
          end repeat
        end tell
        """)
    }

    /// Types Claude's own /rename into a session, only onto an empty prompt: the last
    /// prompt line must hold nothing (or the grey "Try ..." hint) with the box's edge
    /// right under it, so a draft is never touched. Says whether it was sent.
    static func renameSession(_ id: Int, tty: String, _ name: String, _ completion: @escaping @MainActor (Bool) -> Void) {
        guard TTY.valid(tty) else { Task { @MainActor in completion(false) }; return }
        run("tell application \"Terminal\" to get contents of (first tab of window id \(id) whose tty is \"\(tty)\")") { text in
            guard let text, emptyPrompt(text) else { completion(false); return }
            let line = "/rename " + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            run("tell application \"Terminal\" to do script \"\(line.trimmingCharacters(in: .whitespaces))\" in (first tab of window id \(id) whose tty is \"\(tty)\")") { completion($0 != nil) }
        }
    }

    static func emptyPrompt(_ screen: String) -> Bool {
        let lines = screen.components(separatedBy: .newlines)
        guard let i = lines.lastIndex(where: { $0.hasPrefix("\u{276F}") }), i + 1 < lines.count else { return false }
        let typed = lines[i].dropFirst().trimmingCharacters(in: .whitespaces)
        return (typed.isEmpty || typed.hasPrefix("Try \"")) && lines[i + 1].hasPrefix("\u{2500}")
    }

    /// The title bar of a window without an agent: your name for it, or nil for its own title.
    static func setTitle(_ id: Int, _ name: String?) {
        let text = (name ?? "").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        run("""
        tell application "Terminal"
          set t to selected tab of window id \(id)
          set custom title of t to "\(text)"
          set title displays custom title of t to \(name != nil)
        end tell
        """)
    }

    /// Waits for every queued script: quit must not outrun its own restores.
    static func drain() { queue.sync {} }

    static func window(forTTY tty: String, _ completion: @escaping @MainActor (Int?) -> Void) {
        let safe = tty.replacingOccurrences(of: "\"", with: "")
        let src = """
        tell application "Terminal"
          repeat with w in windows
            repeat with t in tabs of w
              if tty of t is "\(safe)" then return id of w
            end repeat
          end repeat
        end tell
        """
        run(src) { completion($0.flatMap { Int($0) }) }
    }

    struct AutoPick: Equatable {
        let name: String
        var shorten: Group? = nil   // an auto-named group to cut to the shared word
    }

    private static let stopWords: Set<String> = [
        "a", "an", "the", "for", "to", "of", "and", "in", "on", "with", "my", "is", "it", "this", "that", "how", "what", "why",
        "fix", "make", "add", "build", "update", "check", "write", "debug", "review", "create", "help", "set", "get", "run",
        "test", "find", "look", "show", "change", "move", "remove", "delete", "improve", "clean", "refactor", "implement",
        "start", "stop", "finish", "use", "try", "please", "can", "could", "you", "me", "we", "let", "lets", "new", "now",
        "just", "quick", "also", "still", "so", "like", "really", "ok", "okay", "hey", "hi", "do", "work", "working",
    ]

    /// Folder names too generic to name a project after.
    private static let genericFolders: Set<String> = [
        "developer", "projects", "project", "code", "src", "source", "dev", "repos", "repo", "git", "github", "work",
        "sites", "desktop", "documents", "downloads", "tmp", "temp", "scratch", "scratchpad", "app", "apps", "test",
        "tests", "docs", "notes", "web", "api", "site", "main", "old", "new", "build", "dist", "lib", "bin", "private",
    ]

    /// Group for a window whose agent just got its first task title, in order:
    /// a group the task names; the project the agent runs in (git root of its
    /// working directory); a project folder the task names; an auto-named group
    /// whose first word the task leads with; else the first two real words.
    static func autoName(title: String, cwd: String?, groups: [Group], projects: [String] = Projects.names()) -> AutoPick? {
        let task = subtitle(from: title)
        guard !task.isEmpty, task.caseInsensitiveCompare("Claude Code") != .orderedSame else { return nil }
        let lower = task.lowercased()
        func mentions(_ name: String) -> Bool {
            let n = name.lowercased()
            guard !n.isEmpty else { return false }
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: n) + "(?![\\p{L}\\p{N}])"
            return lower.range(of: pattern, options: .regularExpression) != nil
        }
        /// A project joins the group it belongs to: "acme-admin" joins "Acme",
        /// and "placard" joins an auto-named "Placard Background" (cut to "Placard").
        func joining(_ project: String) -> AutoPick {
            let p = project.lowercased()
            if let g = groups.first(where: { g in
                let n = g.name.lowercased()
                return p == n || p.hasPrefix(n + "-") || p.hasPrefix(n + "_") || p.hasPrefix(n + ".")
            }) { return AutoPick(name: g.name) }
            if let g = groups.first(where: { $0.auto == true && $0.name.split(separator: " ").first?.lowercased() == p }) {
                return AutoPick(name: g.name, shorten: g)
            }
            return AutoPick(name: display(project))
        }

        if let g = groups.sorted(by: { $0.name.count > $1.name.count }).first(where: { mentions($0.name) }) { return AutoPick(name: g.name) }
        if let p = project(cwd: cwd) ?? titleFolder(title) { return joining(p) }
        if let p = projects.filter({ $0.count >= 4 && mentions($0) }).max(by: { $0.count < $1.count }) { return joining(p) }

        let words = task.split(whereSeparator: { $0 == " " || $0 == "/" || $0 == ":" || $0 == "," }).map(String.init).filter { w in
            !stopWords.contains(w.lowercased()) && w.rangeOfCharacter(from: .letters) != nil
        }
        for w in words.prefix(2) where w.count >= 4 {
            if let g = groups.first(where: { $0.name.split(separator: " ").first?.lowercased() == w.lowercased() }) {
                let multi = g.name.contains(" ")
                return AutoPick(name: g.name, shorten: g.auto == true && multi ? g : nil)
            }
        }
        guard !words.isEmpty else { return nil }
        return AutoPick(name: words.prefix(2).map(display).joined(separator: " "))
    }

    static func isGenericFolder(_ name: String) -> Bool { genericFolders.contains(name.lowercased()) }

    /// "acme" reads as "Acme"; names with their own capitals stay.
    static func display(_ name: String) -> String {
        guard let f = name.first, name == name.lowercased() else { return name }
        return f.uppercased() + name.dropFirst()
    }

    /// The git root (or folder) an agent works in; nil for home and generic folders.
    static func project(cwd: String?) -> String? {
        guard var dir = cwd, !dir.isEmpty else { return nil }
        let home = NSHomeDirectory()
        if dir.hasSuffix("/") && dir.count > 1 { dir.removeLast() }
        guard dir != home, dir != "/" else { return nil }
        var cur = dir
        while cur.count > home.count, cur != "/" {
            if FileManager.default.fileExists(atPath: cur + "/.git") { dir = cur; break }
            cur = (cur as NSString).deletingLastPathComponent
        }
        let name = (dir as NSString).lastPathComponent
        guard !name.isEmpty, !name.hasPrefix("."), !genericFolders.contains(name.lowercased()) else { return nil }
        return String(name.prefix(24))
    }

    /// Terminal can show the folder as the first part of its title.
    private static func titleFolder(_ title: String) -> String? {
        let parts = title.components(separatedBy: " \u{2014} ")
        guard parts.count > 1 else { return nil }
        let dir = parts[0].trimmingCharacters(in: .whitespaces)
        guard !dir.isEmpty, dir != NSUserName(), dir != "~", !dir.hasPrefix("-"), !genericFolders.contains(dir.lowercased()) else { return nil }
        return String(dir.prefix(24))
    }

    /// Short readable subtitle from a Terminal window title. Terminal joins the
    /// parts with an em dash: directory, task title (Claude Code), process, size.
    static func subtitle(from title: String) -> String {
        var parts = title.components(separatedBy: " \u{2014} ").map { $0.trimmingCharacters(in: .whitespaces) }
        if let last = parts.last, last.range(of: "^\\d+\u{00D7}\\d+$", options: .regularExpression) != nil { parts.removeLast() }
        let glyphs = CharacterSet(charactersIn: "\u{25D0}\u{25D1}\u{25D2}\u{25D3}\u{2733}\u{2736}\u{273B}\u{273D}\u{00B7}\u{2022}* ")
            .union(CharacterSet(charactersIn: "\u{2800}"..."\u{28FF}"))
        if let task = parts.dropFirst().first(where: { $0.unicodeScalars.first.map { glyphs.contains($0) } ?? false }) {
            return task.trimmingCharacters(in: glyphs)
        }
        if parts.count > 1 { return parts[1].trimmingCharacters(in: glyphs) }
        // Ghostty, iTerm2 and the rest show the program's title alone: "✳ Task".
        return (parts.first ?? "").trimmingCharacters(in: glyphs)
    }
}

/// Project folder names under the usual code roots, so a task that names one
/// ("fix the acme checkout") lands in that project's group.
enum Projects {
    nonisolated(unsafe) private static var cache: (at: Date, names: [String]) = (.distantPast, [])
    private static let roots = ["Developer", "Projects", "projects", "Code", "code", "src", "dev", "repos", "git", "GitHub", "Documents/GitHub", "work", "Sites"]

    static func names() -> [String] {
        if Date().timeIntervalSince(cache.at) < 60 { return cache.names }
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var out = Set<String>()
        func dirs(_ path: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: path)) ?? []).filter { n in
                var isDir: ObjCBool = false
                return !n.hasPrefix(".") && n != "node_modules" && fm.fileExists(atPath: path + "/" + n, isDirectory: &isDir) && isDir.boolValue
            }
        }
        for r in roots {
            let root = home + "/" + r
            for d in dirs(root) {
                out.insert(d)
                // one level deeper only for real repos: ~/Developer/Apps/placard
                if !fm.fileExists(atPath: root + "/" + d + "/.git") {
                    for d2 in dirs(root + "/" + d) where fm.fileExists(atPath: root + "/" + d + "/" + d2 + "/.git") { out.insert(d2) }
                }
            }
        }
        let names = out.filter { !TerminalScript.isGenericFolder($0) }.sorted()
        cache = (Date(), names)
        return names
    }
}
