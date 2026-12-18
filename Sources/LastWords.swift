import Foundation

/// One line from the end of a Claude transcript: what it last said, or what it
/// asks to do while it waits on you.
enum LastWords {
    private static let queue = DispatchQueue(label: "placard.lastwords", qos: .userInitiated)
    nonisolated(unsafe) private static var cache: [String: (mtime: Date, waiting: Bool, line: String?)] = [:]

    static func read(_ sessions: [Session], _ completion: @escaping @MainActor ([String: String]) -> Void) {
        queue.async {
            var out: [String: String] = [:]
            for s in sessions {
                let path = "\(NSHomeDirectory())/.claude/projects/\(Namer.slug(s.cwd))/\(s.id).jsonl", waiting = s.state == .needsYou
                guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { continue }
                if let c = cache[s.id], c.mtime == m, c.waiting == waiting { out[s.id] = c.line; continue }
                // Usually the last 400 KB hold it; a run of screenshots can push it further back.
                let line = [400_000, 6_000_000].lazy.compactMap { tail(path, $0).flatMap { last(in: $0, waiting: waiting) } }.first
                cache[s.id] = (m, waiting, line)
                out[s.id] = line
            }
            Task { @MainActor in completion(out) }
        }
    }

    /// Transcripts run to many megabytes; the end is all that matters here.
    private static func tail(_ path: String, _ length: UInt64) -> Data? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > length ? size - length : 0)
        return try? fh.readToEnd()
    }

    static func last(in data: Data, waiting: Bool) -> String? {
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], o["type"] as? String == "assistant",
                  o["isSidechain"] as? Bool != true, let parts = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            for p in parts.reversed() {
                if waiting, p["type"] as? String == "tool_use", let ask = request(p) { return ask }
                if p["type"] as? String == "text", let t = plain(p["text"] as? String ?? "") { return t }
            }
        }
        return nil
    }

    /// "Edit sample.py", "Run git push", or the question itself.
    private static func request(_ p: [String: Any]) -> String? {
        let name = p["name"] as? String ?? "", input = p["input"] as? [String: Any] ?? [:]
        if let q = (input["questions"] as? [[String: Any]])?.first?["question"] as? String { return plain(q) }
        if let f = input["file_path"] as? String { return "\(name) \((f as NSString).lastPathComponent)" }
        if let c = input["command"] as? String { return "Run " + String(c.split(separator: "\n").first ?? "").prefix(120) }
        return name.isEmpty ? nil : name.split(separator: "_").last.map { "Use \($0)" }
    }

    /// The first real sentence line, without Markdown.
    static func plain(_ text: String) -> String? {
        for raw in text.split(separator: "\n") {
            var t = raw.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") || t.hasPrefix("|") || t.hasPrefix("```") || t.hasPrefix("<") { continue }
            t = t.replacingOccurrences(of: "^([-*>]|[0-9]+[.)])\\s+", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            // "Done" and "You" are headings in bold.
            if t.count < 12 && raw.contains("**") || t.isEmpty { continue }
            return String(t.prefix(180))
        }
        return nil
    }
}
