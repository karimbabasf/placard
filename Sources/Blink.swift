import AppKit

/// Waiting windows go white for a second, dark for a second, and so on until you
/// answer. One clock drives them all, so they blink together.
@MainActor
final class Blink {
    struct Target: Equatable { let id: Int; let own: [Int] }     // own: the window's background before the flip

    private var targets: [Target] = []
    private var timer: DispatchSourceTimer?
    private var step = 0
    private var due = DispatchTime.now()
    private var still: Set<Int> = []
    /// False while the menu bar and the map should show the dark half of a blink.
    var onBeat: ((Bool) -> Void)?

    /// How white the windows are (1) and for how long: even halves, with one step between to soften the edge.
    nonisolated static let steps: [(white: Double, seconds: Double)] = [(0.5, 0.05), (0, 0.95), (0.5, 0.05), (1, 0.95)]

    func set(_ next: [Target]) {
        let next = next.sorted { $0.id < $1.id }
        guard next != targets else { return }
        // One that stops blinking lands on white; the flip back, if any, is sent after this.
        for t in targets where !next.contains(where: { $0.id == t.id }) { Self.paint(t, 1) }
        let wasIdle = targets.isEmpty
        targets = next
        if next.isEmpty {
            timer?.cancel()
            timer = nil
            onBeat?(true)
        } else if wasIdle {
            step = 0
            due = .now()
            schedule(0.95)
        }
    }

    /// Counts from the last beat, not from now, so the time a repaint takes never shifts the rhythm.
    private func schedule(_ seconds: Double) {
        timer?.cancel()
        due = max(due + seconds, .now())
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: due, leeway: .milliseconds(4))
        t.setEventHandler { MainActor.assumeIsolated { [weak self] in self?.tick() } }
        t.resume()
        timer = t
    }

    private func tick() {
        let s = Self.steps[step]
        // With your hands on the window itself it stays still: you are answering it. Asked once a round, never mid-blink.
        if step == 0 { still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? Set(targets.map(\.id)) : Self.underHand() }
        for t in targets where !still.contains(t.id) { Self.paint(t, s.white) }
        if s.white != 0.5 { onBeat?(s.white == 1) }
        step = (step + 1) % Self.steps.count
        schedule(s.seconds)
    }

    private static func underHand() -> Set<Int> {
        guard let app = NSWorkspace.shared.frontmostApplication, Windows.pids.contains(app.processIdentifier),
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 10,
              let front = Windows.onScreen().first else { return [] }
        return [front.id]
    }

    private static func paint(_ t: Target, _ white: Double) {
        let dark = t.own.reduce(0, +) < 3 * 32768
        let far = dark ? 65535.0 : 0, letters = dark ? 0xD9D9 : 0x1111
        let paper = t.own.map { Int(Double($0) + (far - Double($0)) * white) }
        let ink = Int(Double(letters) + ((65535 - far) - Double(letters)) * white)
        Backend.paint(t.id, paper: paper, ink: [ink, ink, ink])
    }
}
