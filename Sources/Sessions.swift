import Foundation

/// Claude Code keeps one file per running session in ~/.claude/sessions/<pid>.json
/// with its live status (idle, busy, waiting on a permission prompt), its folder
/// and the name it gives the conversation. Reading those files is exact and costs
/// no Apple Events, so it beats reading titles and screen text wherever it exists.
struct Session: Equatable {
    let pid: pid_t
    let id: String
    let status: String      // "idle", "busy", "waiting"
    let name: String
    let cwd: String
    var source = ""         // where the name came from: "derived" is a placeholder
    var since = Date.distantPast   // when the status last changed
    var reason = ""         // what it waits for: "permission prompt", "input needed", "dialog open"
    var held = true         // false for the first moments of a wait, which may answer itself
    var tty: String? = nil

    /// Claude also says "waiting" while you have one of its own menus open (/theme,
    /// /model). That is you at work, not a call for you.
    static let grace = 1.5
    var state: WorkState {
        switch status {
        case "busy": return .working
        case "waiting" where reason == "dialog open": return .yourTurn
        case "waiting": return held ? .needsYou : .working
        default: return .yourTurn
        }
    }

    /// Claude starts a session with a placeholder ("placard-3f", or with remote
    /// control "<this Mac>-shimmering-corbato") and swaps in a real name after the
    /// first exchange. A placeholder says nothing about the work.
    var hasRealName: Bool {
        if name.isEmpty || source == "derived" { return false }
        if source == "auto" || source == "user" { return true }
        let slug = name.range(of: "^[a-z0-9._-]+$", options: .regularExpression) != nil
        if slug && name.hasPrefix(Self.host + "-") { return false }
        return name.range(of: "^[a-z0-9._-]+-[0-9a-f]{2}$", options: .regularExpression) == nil
    }
    static let host = (ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "mac").lowercased()

    static func parse(_ data: Data) -> Session? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (j["pid"] as? Int).map(pid_t.init), let id = j["sessionId"] as? String,
              (j["kind"] as? String ?? "interactive") == "interactive" else { return nil }
        return Session(pid: pid, id: id, status: j["status"] as? String ?? "idle",
                       name: (j["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                       cwd: j["cwd"] as? String ?? "", source: j["nameSource"] as? String ?? "",
                       since: (j["statusUpdatedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .distantPast,
                       reason: j["waitingFor"] as? String ?? "")
    }
}

enum Sessions {
    nonisolated(unsafe) static var dir = NSHomeDirectory() + "/.claude/sessions"
    nonisolated(unsafe) private static var files: [String: (mtime: Date, session: Session?)] = [:]
    nonisolated(unsafe) private static var ttyOf: [pid_t: String] = [:]

    /// Live sessions by tty. Re-reads only files whose mtime moved; about 0.1 ms
    /// for ten sessions. `procs` is needed only when a new session appears.
    static func byTTY(_ procs: () -> Procs) -> [String: Session] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }
        var seen = Set<String>()
        var fresh = false
        for n in names {
            let path = dir + "/" + n
            seen.insert(path)
            guard let m = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { continue }
            if files[path]?.mtime == m { continue }
            let s = fm.contents(atPath: path).flatMap(Session.parse)
            if let s, files[path]?.session?.pid != s.pid { fresh = true }
            files[path] = (m, s)
        }
        for k in files.keys where !seen.contains(k) { files.removeValue(forKey: k) }

        let live = files.values.compactMap(\.session).filter { kill($0.pid, 0) == 0 }
        if fresh || live.contains(where: { ttyOf[$0.pid] == nil }) {
            let p = procs()
            for s in live where ttyOf[s.pid] == nil { ttyOf[s.pid] = p.list.first { $0.pid == s.pid }?.tty }
        }
        let alive = Set(live.map(\.pid))
        ttyOf = ttyOf.filter { alive.contains($0.key) }
        var out: [String: Session] = [:]
        for var s in live {
            guard let t = ttyOf[s.pid] else { continue }
            s.tty = t
            s.held = s.status != "waiting" || Date().timeIntervalSince(s.since) >= Session.grace
            // Two sessions on one tty: the newer file (a fresh `claude` after the old one) wins.
            if let old = out[t], old.pid > s.pid { continue }
            out[t] = s
        }
        return out
    }
}
