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
    /// moment while Terminal is running, which used to tear down every strip.
    /// Keep the process until it has really exited.
    private static var cached: NSRunningApplication?
    static var terminalApp: NSRunningApplication? {
        if let c = cached, !c.isTerminated, kill(c.processIdentifier, 0) == 0 { return c }
        cached = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        return cached
    }

    /// On-screen windows, front to back: the Terminal ones, plus every window id in z-order.
    /// Every running terminal app Placard knows: Terminal.app plus the others.
    /// Cached for a second, because the overlay asks every frame.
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

    /// Brings back the app that owns the frontmost terminal window.
    static func activateFront() {
        let front = snapshot().terminal.first
        let pid = front.flatMap { w -> Int32? in
            var ptrs: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(w.id))]
            guard let arr = CFArrayCreate(nil, &ptrs, 1, nil) else { return nil }
            return (CGWindowListCreateDescriptionFromArray(arr) as? [[String: Any]])?.first?[kCGWindowOwnerPID as String] as? Int32
        }
        (pid.flatMap { NSRunningApplication(processIdentifier: $0) } ?? terminalApp)?.activate()
    }

    static func snapshot() -> (terminal: [TermWindow], order: [Int]) {
        let pids = pids
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return ([], []) }
        var term: [TermWindow] = []
        var order: [Int] = []
        for w in list {
            guard let num = w[kCGWindowNumber as String] as? Int else { continue }
            order.append(num)
            guard let owner = w[kCGWindowOwnerPID as String] as? Int32, pids.contains(owner),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b),
                  r.height > 60, r.width > 120
            else { continue }
            term.append(TermWindow(id: num, frame: r))
        }
        return (term, order)
    }

    /// Every Terminal window that still exists, on any Space, minimized or not.
    static func allTerminalIDs() -> Set<Int>? {
        let pids = pids
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        var ids = Set<Int>()
        for w in list where pids.contains(w[kCGWindowOwnerPID as String] as? Int32 ?? -1) && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let n = w[kCGWindowNumber as String] as? Int { ids.insert(n) }
        }
        return ids
    }

    /// Cheap read of just these windows: frame when on screen, nothing otherwise.
    static func frames(for ids: [Int]) -> [Int: CGRect] {
        guard !ids.isEmpty else { return [:] }
        var ptrs: [UnsafeRawPointer?] = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let arr = CFArrayCreate(nil, &ptrs, ptrs.count, nil),
              let list = CGWindowListCreateDescriptionFromArray(arr) as? [[String: Any]] else { return [:] }
        var out: [Int: CGRect] = [:]
        for w in list {
            guard let id = w[kCGWindowNumber as String] as? Int,
                  (w[kCGWindowIsOnscreen as String] as? Bool) == true,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b) else { continue }
            out[id] = r
        }
        return out
    }

    static func frontTerminalWindow() -> TermWindow? { snapshot().terminal.first }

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

    /// Scripts line up on one queue by default; pass `haywireQueue` for one that
    /// must not wait behind the one-second status poll.
    static func run(_ source: String, on queue: DispatchQueue = queue, completion: (@MainActor (String?) -> Void)? = nil) {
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
                if p.terminationStatus == 0 { result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines) }
                else if let errPipe = p.standardError as? Pipe {
                    let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    Log.write("osascript \(p.terminationStatus): \(msg.prefix(300))")
                }
            } catch {}
            if let completion { Task { @MainActor in completion(result) } }
        }
    }

    static func list(_ ints: [Int]) -> String { "{" + ints.map(String.init).joined(separator: ", ") + "}" }

    struct Info { let title: String; let bg: [Int]; let busy: Bool; let prompt: Bool; var tty: String? = nil }

    /// AppleScript: sets `flag` to "1" when window `w`, titled `n`, shows a Claude prompt.
    private static let promptCheck = """
              set flag to "0"
              if n contains (character id 10035) then
                set c to contents of selected tab of w
                if length of c > 3000 then set c to text -3000 thru -1 of c
                if \(Prompts.markers.map { "c contains \"\($0)\"" }.joined(separator: " or ")) then set flag to "1"
              end if
    """

    /// Each window's id, title, busy flag, first-tab background color and tty. It no
    /// longer reads screen text: Claude's session files say when it waits on you.
    static func titles(_ completion: @escaping @MainActor ([Int: Info]) -> Void) {
        let src = """
        set T to character id 9
        set NL to character id 10
        tell application "Terminal"
          set out to ""
          repeat with w in windows
            try
              set n to name of w
              set flag to "0"
              set bg to background color of tab 1 of w
              set out to out & (id of w) & T & n & T & (item 1 of bg) & "," & (item 2 of bg) & "," & (item 3 of bg) & T & (busy of selected tab of w) & T & flag & T & (tty of selected tab of w) & NL
            end try
          end repeat
          return out
        end tell
        """
        run(src) { text in
            var map: [Int: Info] = [:]
            for line in (text ?? "").split(separator: "\n") {
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 5, let id = Int(parts[0]) else { continue }
                let bg = parts[2].split(separator: ",").compactMap { Int($0) }
                map[id] = Info(title: parts[1], bg: bg, busy: parts[3] == "true", prompt: parts[4] == "1", tty: parts.count > 5 ? parts[5] : nil)
            }
            completion(map)
        }
    }

    /// Title and prompt flag of just these windows, off the slow poll's queue: the
    /// quick look that stops a flash. nil when the script failed; a closed window is absent.
    static func watch(_ ids: [Int], _ completion: @escaping @MainActor ([Int: (title: String, prompt: Bool)]?) -> Void) {
        let src = """
        set T to character id 9
        set NL to character id 10
        tell application "Terminal"
          set out to ""
          repeat with i in \(list(ids))
            try
              set w to window id (i as integer)
              set n to name of w
        \(promptCheck)
              set out to out & (i as integer) & T & n & T & flag & NL
            end try
          end repeat
          return out
        end tell
        """
        run(src, on: haywireQueue) { text in
            guard let text else { completion(nil); return }
            var map: [Int: (title: String, prompt: Bool)] = [:]
            for line in text.split(separator: "\n") {
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 3, let id = Int(parts[0]) else { continue }
                map[id] = (parts[1], parts[2] == "1")
            }
            completion(map)
        }
    }

    static func raise(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        // Last one first, so the first window ends on top.
        let src = """
        tell application "Terminal"
          repeat with i in \(list(ids.reversed()))
            try
              set miniaturized of window id i to false
              set index of window id i to 1
            end try
          end repeat
          activate
        end tell
        """
        run(src)
    }

    static func setBounds(_ items: [(Int, CGRect)]) {
        let lines = items.map { id, r in
            "try\nset bounds of window id \(id) to {\(Int(r.minX)), \(Int(r.minY)), \(Int(r.maxX)), \(Int(r.maxY))}\nend try"
        }.joined(separator: "\n")
        run("tell application \"Terminal\"\n\(lines)\nend tell") { _ in raise(items.map { $0.0 }) }
    }

    static func setBackground(_ id: Int, _ rgb: [Int]) {
        guard rgb.count == 3 else { return }
        let c = "{\(rgb[0]), \(rgb[1]), \(rgb[2])}"
        let src = """
        tell application "Terminal"
          try
            repeat with t in tabs of window id \(id)
              if background color of t is not \(c) then set background color of t to \(c)
            end repeat
          end try
        end tell
        """
        run(src)
    }

    /// Christmas frames: (background, text). Deep backgrounds, bright letters.
    private static let christmasRaw: [[Double]] = [
        [0.62, 0.04, 0.10, 0.55, 1.00, 0.62],
        [0.03, 0.42, 0.17, 1.00, 0.86, 0.25],
        [0.55, 0.38, 0.00, 1.00, 1.00, 1.00],
        [0.04, 0.26, 0.12, 1.00, 0.32, 0.36],
        [0.70, 0.08, 0.14, 1.00, 1.00, 1.00],
        [0.05, 0.50, 0.22, 1.00, 0.40, 0.42],
    ]
    /// Blended frames between the pairs, so colors flow instead of strobing.
    static let christmas: [([Int], [Int])] = {
        let steps = 5
        var out: [([Int], [Int])] = []
        for i in 0..<christmasRaw.count {
            let a = christmasRaw[i], b = christmasRaw[(i + 1) % christmasRaw.count]
            for k in 0..<steps {
                let t = Double(k) / Double(steps)
                let v = zip(a, b).map { Int((($0 * (1 - t)) + $1 * t) * 65535) }
                out.append((Array(v[0..<3]), Array(v[3..<6])))
            }
        }
        return out
    }()

    static let haywireQueue = DispatchQueue(label: "placard.haywire", attributes: .concurrent)

    /// A running color cycle that can be cut short.
    final class Flash: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func cancel() {
            lock.lock(); cancelled = true; let p = process; lock.unlock()
            if let p, p.isRunning { p.terminate() }
        }

        fileprivate func launch(_ p: Process) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !cancelled, (try? p.run()) != nil else { return false }
            process = p
            return true
        }
    }

    /// Marks the flash script's command line so strays can be found.
    private static let flashMarker = "placard-flash"

    /// A Placard that was killed leaves its flash scripts running, and they
    /// would repaint over the restore.
    static func killStrayFlashes() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-f", flashMarker]
        if (try? p.run()) != nil { p.waitUntilExit() }
    }

    /// Waits for every queued script: quit must not outrun its own restores.
    static func drain() {
        queue.sync {}
        haywireQueue.sync(flags: .barrier) {}
    }

    /// One run of the color cycle on every tab of a window, about 7.5 s unless
    /// cancelled (60 frames, each 50 ms plus three Apple Events); the manager
    /// starts the next run while the agent still needs you.
    static func haywire(_ id: Int, done: @escaping @MainActor () -> Void) -> Flash {
        func c(_ v: [Int]) -> String { "{\(v[0]), \(v[1]), \(v[2])}" }
        let frames = christmas.map { "{\(c($0.0)), \(c($0.1))}" }.joined(separator: ", ")
        let src = """
        -- \(flashMarker)
        tell application "Terminal"
          try
            set w to window id \(id)
            repeat 2 times
              repeat with f in {\(frames)}
                repeat with t in tabs of w
                  set background color of t to item 1 of f
                  set normal text color of t to item 2 of f
                  set bold text color of t to item 2 of f
                end repeat
                delay 0.05
              end repeat
            end repeat
          end try
        end tell
        """
        let flash = Flash()
        haywireQueue.async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", src]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            if flash.launch(p) { p.waitUntilExit() }
            Task { @MainActor in done() }
        }
        return flash
    }

    /// Puts a window's colors back after a flash. Text colors come from the tab's
    /// profile, never from a reading of the tab: a reading taken mid-flash is a
    /// flash color, and restoring it leaves the text yellow. `bg` nil means the
    /// profile's background too.
    static func restoreColors(_ id: Int, bg: [Int]?, completion: (@MainActor (String?) -> Void)? = nil) {
        let back = bg.flatMap { $0.count == 3 ? "{\($0[0]), \($0[1]), \($0[2])}" : nil } ?? "background color of s"
        run("""
        tell application "Terminal"
          try
            repeat with t in tabs of window id \(id)
              try
                set s to settings set (name of current settings of t)
              on error
                set s to default settings
              end try
              set normal text color of t to normal text color of s
              set bold text color of t to bold text color of s
              set background color of t to \(back)
            end repeat
          end try
        end tell
        """, on: haywireQueue, completion: completion)
    }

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

    static let idleGlyph: Unicode.Scalar = "\u{2733}"
    static let workGlyphs = CharacterSet(charactersIn: "\u{25D0}\u{25D1}\u{25D2}\u{25D3}\u{2736}\u{273B}\u{273D}\u{00B7}*")
        .union(CharacterSet(charactersIn: "\u{2800}"..."\u{28FF}"))

    /// Claude Code puts a spinner glyph in the title while it works and a
    /// six-spoke asterisk when it waits for you. Any other busy tab is "running".
    static func state(title: String, busy: Bool, prompt: Bool = false) -> WorkState {
        let parts = title.components(separatedBy: " \u{2014} ")
        for part in parts {
            guard let first = part.trimmingCharacters(in: .whitespaces).unicodeScalars.first else { continue }
            if first == idleGlyph { return prompt ? .needsYou : .yourTurn }
            if workGlyphs.contains(first) { return .working }
        }
        return busy ? .running : .none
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
