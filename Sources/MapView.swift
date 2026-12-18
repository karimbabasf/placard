import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Ink, the map's palette. White with black letters means one thing: a session needs you.
enum Ink {
    static let well = Color.black.opacity(0.42)
    static let tile = Color(hex: 0x222326), selected = Color(hex: 0x3A3C41)
    static let text = Color(hex: 0xECECEC), quiet = Color(hex: 0xA0A2A7)
    static let call = Color.white, onCall = Color.black, onCallQuiet = Color(hex: 0x55575B)
    static func font(_ size: CGFloat) -> Font { .custom("Geist-Medium", fixedSize: size) }
}

struct MapView: View {
    let model: MapModel
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Color.black.opacity(0.3).contentShape(.rect).onTapGesture { model.onClose() }
            VStack(spacing: MapLayout.between) {
                if model.denied {
                    Text("Placard can't see your windows.\nAllow it to control Terminal in System Settings, Privacy & Security, Automation.").foregroundStyle(Ink.text)
                } else if model.items.isEmpty {
                    Text("No terminal windows open").font(Ink.font(18)).foregroundStyle(Ink.text)
                } else {
                    DeskView(model: model)
                    if !model.layout.shelf.isEmpty { ShelfView(model: model) }
                    KeysView(model: model)
                }
            }
            .multilineTextAlignment(.center)
            .font(Ink.font(14))
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Your screens, with a tile where each window sits.
struct DeskView: View {
    let model: MapModel
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.layout.screens.enumerated()), id: \.offset) { _, s in
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Ink.well)
                    .frame(width: s.width, height: s.height).offset(x: s.minX, y: s.minY)
            }
            ForEach(model.layout.tiles, id: \.id) { t in
                if let item = model.items[t.id] {
                    TileView(model: model, item: item, tile: t)
                        .frame(width: max(1, t.rect.width), height: max(1, t.rect.height))
                        .offset(x: t.rect.minX, y: t.rect.minY)
                        .zIndex(Double(t.z))
                        .animation(still || !model.settled ? nil : .spring(duration: 0.42, bounce: 0.15), value: t.rect)
                }
            }
        }
        .frame(width: model.layout.size.width, height: model.layout.size.height, alignment: .topLeading)
    }
}

/// Windows you can't see (covered, minimized, on another Space) share one bar as wide as the desk.
struct ShelfView: View {
    let model: MapModel
    private var rows: [[Int]] {
        let s = model.layout.shelf
        return stride(from: 0, to: s.count, by: 4).map { Array(s[$0..<min($0 + 4, s.count)]) }
    }

    var body: some View {
        VStack(spacing: MapLayout.inset) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: MapLayout.inset) {
                    ForEach(row, id: \.self) { id in
                        if let item = model.items[id] { TileView(model: model, item: item, tile: nil).frame(height: 48) }
                    }
                }
            }
        }
        .padding(MapLayout.inset)
        .background(Ink.well, in: .rect(cornerRadius: 22, style: .continuous))
        .frame(width: max(480, model.layout.size.width))
    }
}

/// What the keys do. Each one is a button too.
struct KeysView: View {
    let model: MapModel
    var body: some View {
        HStack(spacing: 28) {
            if let e = model.editing {
                key("Return", "Save") { model.commit() }
                key("Esc", "Cancel") { model.editing = nil }
                if e.field == .name { Text("Empty gives the agent's name back").foregroundStyle(Ink.quiet) }
            } else {
                key("Return", "Open") { if let s = model.selected { model.onPick(s) } }
                key("R", "Rename") { if let s = model.selected { model.edit(s, .name) } }
                key("N", "Next waiting") { model.onNext() }
                key("A", "Arrange project") { if let s = model.selected { model.onArrange(s) } }
            }
        }
    }

    private func key(_ k: String, _ what: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 7) { Text(k).foregroundStyle(Ink.text); Text(what).foregroundStyle(Ink.quiet) }.contentShape(.rect)
        }
        .buttonStyle(.plain).focusEffectDisabled()
    }
}

struct TileView: View {
    let model: MapModel
    let item: MapItem
    let tile: MapLayout.Tile?      // nil on the shelf
    @FocusState private var typing: Bool

    private var picked: Bool { model.selected == item.id }
    private var calls: Bool { item.state == .needsYou }
    private var editing: MapModel.Field? { model.editing.flatMap { $0.id == item.id ? $0.field : nil } }
    private var room: CGRect { tile?.text ?? .zero }
    private var quiet: Color { calls ? Ink.onCallQuiet : Ink.quiet }

    var body: some View {
        Button { model.onPick(item.id) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(calls ? Ink.call : picked ? Ink.selected : Ink.tile)
                    .shadow(color: .black.opacity(tile?.lifted == true ? 0.5 : 0), radius: 12, y: 5)
                if let tile {
                    words.padding(.horizontal, 18).frame(width: room.width, height: room.height)
                        .offset(x: room.midX - tile.rect.midX, y: room.midY - tile.rect.midY)
                } else {
                    HStack(spacing: 10) {
                        name.lineLimit(1).layoutPriority(1)
                        if editing == nil { StatusView(item: item, color: quiet).lineLimit(1) }
                    }
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .foregroundStyle(calls ? Ink.onCall : Ink.text)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .animation(.easeOut(duration: 0.12), value: picked)
        .animation(.easeOut(duration: 0.2), value: item.state)
        .onContinuousHover { if case .active = $0 { model.hover(item.id) } }
        .contextMenu { TileMenu(model: model, item: item) }
        .accessibilityLabel("\(item.name), \(item.status)")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var words: some View {
        VStack(spacing: 5) {
            name.font(Ink.font(room.width > 420 ? 22 : 17)).lineLimit(room.height > 90 ? 2 : 1)
            StatusView(item: item, color: quiet)
            if let line = item.line, editing == nil, room.height > 140, room.width > 200 {
                Text(line).font(Ink.font(13)).lineSpacing(2).lineLimit(room.height > 240 ? 3 : 2)
                    .foregroundStyle(quiet).frame(maxWidth: 420).padding(.top, 9)
            }
        }
    }

    @ViewBuilder private var name: some View {
        if let editing {
            TextField(editing == .name ? "Name" : "New project", text: Bindable(model).draft)
                .textFieldStyle(.plain)
                .focused($typing)
                .onAppear { typing = true }
                .onSubmit { model.commit() }
        } else {
            Text(item.name)
        }
    }
}

/// "Working, 2 min". While it works a soft light runs through the words.
struct StatusView: View {
    let item: MapItem
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if item.state == .working, !still {
            TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                let x = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 * 2 - 0.5
                text.foregroundStyle(LinearGradient(colors: [color, .white, color], startPoint: .init(x: x - 0.35, y: 0.5), endPoint: .init(x: x + 0.35, y: 0.5)))
            }
        } else {
            text.foregroundStyle(item.state == .needsYou ? Ink.onCall : color)
        }
    }
    private var text: some View { Text(item.status).monospacedDigit() }
}

struct TileMenu: View {
    let model: MapModel
    let item: MapItem
    var body: some View {
        Button("Rename") { model.edit(item.id, .name) }
        Menu(item.project.map { "Project: \($0)" } ?? "Add to Project") {
            ForEach(model.projects.filter { $0 != item.project }, id: \.self) { p in
                Button(p) { model.onCommit(item.id, .project, p) }
            }
            Button("New Project") { model.edit(item.id, .project) }
            if item.project != nil { Button("Remove from Project") { model.onRemove(item.id) } }
        }
        Divider()
        Button("Arrange Project") { model.onArrange(item.id) }
    }
}
