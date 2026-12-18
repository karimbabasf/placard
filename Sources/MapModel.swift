import AppKit
import Observation

/// Everything the map draws.
@MainActor @Observable
final class MapModel {
    enum Field { case name, project }

    var layout = MapLayout()
    var items: [Int: MapItem] = [:]
    var selected: Int?
    var shown = false
    /// False until the map has opened: its first layout must land in place, not fly in.
    var settled = false
    var dark = false               // the dark half of a blink
    var denied = false
    var editing: (id: Int, field: Field)?
    var draft = ""
    var projects: [String] = []

    @ObservationIgnored var onClose: () -> Void = {}
    @ObservationIgnored var onNext: () -> Void = {}
    @ObservationIgnored var onPick: (Int) -> Void = { _ in }
    @ObservationIgnored var onArrange: (Int) -> Void = { _ in }
    @ObservationIgnored var onCommit: (Int, Field, String) -> Void = { _, _, _ in }
    @ObservationIgnored var onRemove: (Int) -> Void = { _ in }
    /// The pointer often rests where the map opens: hover counts only once it moves.
    @ObservationIgnored var restingMouse = CGPoint.zero

    /// Walking order for Tab, and where the selection starts.
    var order: [Int] {
        layout.tiles.compactMap { items[$0.id] }.sorted(by: MapItem.order).map(\.id)
    }

    func hover(_ id: Int) {
        guard editing == nil, NSEvent.mouseLocation != restingMouse else { return }
        selected = id
    }

    func edit(_ id: Int, _ field: Field) {
        selected = id
        draft = field == .name ? items[id]?.name ?? "" : ""
        editing = (id, field)
    }

    func commit() {
        guard let e = editing else { return }
        editing = nil
        onCommit(e.id, e.field, draft)
    }
}
