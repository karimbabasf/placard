import Foundation

/// A project: the windows that belong together.
struct Group: Codable, Equatable {
    var id: UUID
    var name: String
    var auto: Bool? = nil        // named by Placard, not by hand
}

struct Saved: Codable {
    var groups: [Group] = []
    var windows: [String: UUID] = [:]               // window id -> group id
    var originalBackground: [String: [Int]] = [:]   // windows flipped right now, with the color to put back
    var tasks: [String: String]? = nil              // window id -> name you typed over the agent's
    var auto: Bool? = nil                           // name projects automatically (default on)
    var flip: Bool? = nil                           // reverse a window while it waits on you (default on)
    var blink: Bool? = nil                          // and blink it (default on)
    var autoSkip: [String]? = nil                   // windows you took out of a project: never sorted again
    var didFirstLaunch: Bool = false
    var mapNames: Bool? = nil                       // auto projects cleared once, when the map replaced the strips
}

@MainActor
final class Store {
    static let shared = Store()
    private(set) var saved = Saved()
    var onChange: (() -> Void)?

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Placard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: data) { saved = s }
        if saved.mapNames != true {
            // Old auto labels came from placeholder session names ("Home", "Fitness"): sort those windows again.
            let auto = Set(saved.groups.filter { $0.auto == true }.map(\.id))
            saved.windows = saved.windows.filter { !auto.contains($0.value) }
            saved.autoSkip = nil
            saved.mapNames = true
            prune()
            write()
        }
    }

    private func write() {
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: url, options: .atomic) }
    }
    private func commit() { prune(); write(); onChange?() }
    private func prune() {
        let used = Set(saved.windows.values)
        saved.groups.removeAll { !used.contains($0.id) }
    }

    var groups: [Group] { saved.groups }
    var auto: Bool { get { saved.auto ?? true } set { saved.auto = newValue; commit() } }
    var flip: Bool { get { saved.flip ?? true } set { saved.flip = newValue; commit() } }
    var blink: Bool { get { saved.blink ?? true } set { saved.blink = newValue; commit() } }
    func markFirstLaunchDone() { saved.didFirstLaunch = true; write() }

    func isSkipped(_ id: Int) -> Bool { saved.autoSkip?.contains(String(id)) ?? false }

    func task(forWindow id: Int) -> String? { saved.tasks?[String(id)] }
    /// Empty text goes back to the agent's own name.
    func setTask(_ text: String, forWindow id: Int) {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        var map = saved.tasks ?? [:]
        map[String(id)] = clean.isEmpty ? nil : clean
        saved.tasks = map
        commit()
    }

    func group(forWindow id: Int) -> Group? {
        guard let gid = saved.windows[String(id)] else { return nil }
        return saved.groups.first { $0.id == gid }
    }
    func group(named name: String) -> Group? {
        saved.groups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
    func windows(in group: Group) -> [Int] {
        saved.windows.filter { $0.value == group.id }.compactMap { Int($0.key) }.sorted()
    }

    /// Joins a project by name, or starts one.
    func label(window id: Int, name: String, auto: Bool = false) {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !clean.isEmpty else { return }
        let g = group(named: clean) ?? Group(id: UUID(), name: clean, auto: auto ? true : nil)
        if !saved.groups.contains(where: { $0.id == g.id }) { saved.groups.append(g) }
        saved.windows[String(id)] = g.id
        commit()
    }

    func rename(_ group: Group, to name: String) {
        guard let i = saved.groups.firstIndex(where: { $0.id == group.id }) else { return }
        saved.groups[i].name = name
        commit()
    }

    /// Takes a window out of its project for good.
    func unlabel(window id: Int) {
        saved.windows.removeValue(forKey: String(id))
        saved.autoSkip = Array(Set((saved.autoSkip ?? []) + [String(id)]))
        commit()
    }

    /// Drops an automatic project so a new conversation in the window gets sorted again.
    func clearAutoLabel(window id: Int) {
        saved.windows.removeValue(forKey: String(id))
        commit()
    }

    /// Forgets windows that closed.
    func keepOnly(windows alive: Set<Int>) {
        func live(_ k: String) -> Bool { alive.contains(Int(k) ?? -1) }
        let before = saved.windows.count + saved.originalBackground.count + (saved.tasks?.count ?? 0) + (saved.autoSkip?.count ?? 0)
        saved.windows = saved.windows.filter { live($0.key) }
        saved.originalBackground = saved.originalBackground.filter { live($0.key) }
        saved.tasks = saved.tasks?.filter { live($0.key) }
        saved.autoSkip = saved.autoSkip?.filter(live)
        let after = saved.windows.count + saved.originalBackground.count + (saved.tasks?.count ?? 0) + (saved.autoSkip?.count ?? 0)
        if after != before { prune(); write() }
    }

    var flipped: [Int: [Int]] { Dictionary(uniqueKeysWithValues: saved.originalBackground.compactMap { k, v in Int(k).map { ($0, v) } }) }
    /// Written to disk at once, so a killed Placard still puts the color back at its next launch.
    func setOriginal(_ rgb: [Int]?, for id: Int) { saved.originalBackground[String(id)] = rgb; write() }
}
