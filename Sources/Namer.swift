import Foundation

/// Names new agent windows with Claude (the `claude` CLI on your own plan):
/// a one-word group, reused when the task belongs to an open group or a known
/// project, and a task of at most three words. One call covers every window
/// waiting for a name, so windows on the same project land together.
enum Namer {
    struct Ask { let id: Int; let title: String; let prompt: String?; let cwd: String? }
    struct Pick: Equatable { let group: String; let task: String }

    static let claude: String? = {
        let home = NSHomeDirectory()
        return [home + "/.local/bin/claude", home + "/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// Your own project notes, one per line, "Name: what it is". Optional.
    static let notesPath: String = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Placard/projects.txt").path

    private static let queue = DispatchQueue(label: "placard.namer")

    static func name(_ asks: [Ask], groups: [(name: String, tasks: [String])], projects: [String],
                     completion: @escaping @MainActor ([Int: Pick]) -> Void) {
        guard let claude, !asks.isEmpty else { Task { @MainActor in completion([:]) }; return }
        let prompt = request(asks, groups: groups, projects: projects, notes: (try? String(contentsOfFile: notesPath, encoding: .utf8)) ?? "")
        queue.async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: claude)
            // Hooks, settings, MCP servers and tools off: a bare one-shot answer.
            p.arguments = ["-p", "--model", "haiku", "--setting-sources", "", "--settings", "{\"disableAllHooks\":true}",
                           "--strict-mcp-config", "--tools", "", "--no-session-persistence", "--system-prompt", system]
            p.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            var env = ProcessInfo.processInfo.environment
            env.removeValue(forKey: "CLAUDE_CODE_PLUGIN_DIRS")
            p.environment = env
            let input = Pipe(), out = Pipe()
            p.standardInput = input
            p.standardOutput = out
            p.standardError = Pipe()
            var picks: [Int: Pick] = [:]
            let began = Date()
            do {
                try p.run()
                input.fileHandleForWriting.write(Data(prompt.utf8))
                try? input.fileHandleForWriting.close()
                let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 45, execute: watchdog)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                watchdog.cancel()
                let text = String(data: data, encoding: .utf8) ?? ""
                picks = parse(text, ids: Set(asks.map(\.id)))
                Log.write(String(format: "namer: %d of %d named in %.1f s", picks.count, asks.count, Date().timeIntervalSince(began))
                          + (p.terminationStatus == 0 ? "" : ", exit \(p.terminationStatus)") + (picks.isEmpty ? ": \(text.prefix(200))" : ""))
            } catch {
                Log.write("namer: could not run claude: \(error)")
            }
            Task { @MainActor in completion(picks) }
        }
    }

    static let system = """
    You label terminal windows where AI coding agents work, so their owner can tell them apart at a glance.
    Each window comes with the agent's own name for its conversation (the most reliable clue), the folder it runs in, and the first message typed into it.
    Give each window a group: ONE word naming the project or product the work is for.
    - If it belongs with an open group or a known project, use that exact name. Windows on the same project share a group.
    - A known project's notes say what it covers: a task about a person, client or tool that a note mentions goes to that project.
    - The folder is strong evidence when it is a project folder; the home folder says nothing.
    - A known project or open group name always wins. Otherwise never a person's name and never a filler word (Task, Fix, Bug, Misc, Question, Work): coin a short topic noun from the work itself (Mail, Hardware, Shopping).
    Reply with JSON only, no prose: {"windows":[{"id":1,"group":"Name"}]}
    """

    static func request(_ asks: [Ask], groups: [(name: String, tasks: [String])], projects: [String], notes: String) -> String {
        var s = ""
        let notes = notes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if !notes.isEmpty { s += "Known projects (preferred names):\n" + notes.map { "- " + $0 }.joined(separator: "\n") + "\n\n" }
        if !projects.isEmpty { s += "Project folders on this Mac: " + projects.joined(separator: ", ") + "\n\n" }
        if !groups.isEmpty {
            s += "Open groups:\n" + groups.map { g in "- " + g.name + (g.tasks.isEmpty ? "" : ": " + g.tasks.prefix(4).joined(separator: "; ")) }
                .joined(separator: "\n") + "\n\n"
        }
        s += "Windows to label:\n"
        for a in asks {
            s += "- id \(a.id): agent's name for it \"\(a.title)\""
            if let c = a.cwd { s += ", folder " + (c as NSString).abbreviatingWithTildeInPath }
            if let p = a.prompt { s += ", first message \"\(p)\"" }
            s += "\n"
        }
        return s
    }

    /// Reads the reply; anything malformed is dropped, and that window falls back to the plain rules.
    static func parse(_ text: String, ids: Set<Int>) -> [Int: Pick] {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let obj = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any],
              let list = obj["windows"] as? [[String: Any]] else { return [:] }
        var out: [Int: Pick] = [:]
        for w in list {
            guard let id = (w["id"] as? Int) ?? (w["id"] as? String).flatMap(Int.init), ids.contains(id),
                  let group = oneWord(w["group"] as? String ?? "") else { continue }
            out[id] = Pick(group: group, task: threeWords(w["task"] as? String ?? ""))
        }
        return out
    }

    /// "thanks ai" reads as "ThanksAI"; "acme" as "Acme".
    static func oneWord(_ raw: String) -> String? {
        let parts = raw.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let first = parts.first else { return nil }
        var word = parts.count > 1 && parts.joined().count <= 14
            ? parts.enumerated().map { $0.offset == 0 ? $0.element : ($0.element.count <= 2 ? $0.element.uppercased() : TerminalScript.display($0.element)) }.joined()
            : first
        word = String(word.prefix(16))
        return TerminalScript.display(word)
    }

    static func threeWords(_ raw: String) -> String {
        let words = raw.split(whereSeparator: { $0.isWhitespace }).prefix(3)
        return String(words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters).prefix(32))
    }

    /// The first thing you typed in the Claude session running as `pid`:
    /// ~/.claude/sessions/<pid>.json names the session, its transcript holds the message.
    static func firstPrompt(claudePid pid: pid_t) -> String? {
        let home = NSHomeDirectory()
        guard let d = FileManager.default.contents(atPath: "\(home)/.claude/sessions/\(pid).json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let sid = j["sessionId"] as? String, let cwd = j["cwd"] as? String,
              let fh = FileHandle(forReadingAtPath: "\(home)/.claude/projects/\(slug(cwd))/\(sid).jsonl") else { return nil }
        defer { try? fh.close() }
        let data = (try? fh.read(upToCount: 1 << 20)) ?? Data()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  o["type"] as? String == "user", o["isMeta"] as? Bool != true,
                  let msg = o["message"] as? [String: Any] else { continue }
            var text = msg["content"] as? String
            if text == nil, let parts = msg["content"] as? [[String: Any]] {
                text = parts.first { $0["type"] as? String == "text" }?["text"] as? String
            }
            guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !t.hasPrefix("<") else { continue }
            return String(t.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'").prefix(500))
        }
        return nil
    }

    /// Claude Code's transcript folder name: every character but letters and digits becomes "-".
    static func slug(_ path: String) -> String {
        String(path.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "-" })
    }
}
