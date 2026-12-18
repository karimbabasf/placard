import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Ink, the map's palette. White with black letters means one thing: a session needs you.
enum Ink {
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
                    KeysView(model: model)
                }
            }
            .multilineTextAlignment(.center)
            .font(Ink.font(14))
        }
        .environment(\.colorScheme, .dark)
    }
}

/// A tile for every window, about where it sits on the desk.
struct DeskView: View {
    let model: MapModel
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.layout.tiles, id: \.id) { t in
                if let item = model.items[t.id] {
                    TileView(model: model, item: item, size: t.rect.size)
                        .frame(width: max(1, t.rect.width), height: max(1, t.rect.height))
                        .offset(x: t.rect.minX, y: t.rect.minY)
                        .animation(still || !model.settled ? nil : .spring(duration: 0.42, bounce: 0.15), value: t.rect)
                }
            }
        }
        .frame(width: model.layout.size.width, height: model.layout.size.height, alignment: .topLeading)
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
    let size: CGSize
    @FocusState private var typing: Bool

    private var picked: Bool { model.selected == item.id }
    private var calls: Bool { item.state == .needsYou && !(model.dark && !picked) }
    private var editing: MapModel.Field? { model.editing.flatMap { $0.id == item.id ? $0.field : nil } }
    private var quiet: Color { calls ? Ink.onCallQuiet : Ink.quiet }

    var body: some View {
        Button { model.onPick(item.id) } label: {
            words.padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(calls ? Ink.call : picked ? Ink.selected : Ink.tile, in: .rect(cornerRadius: 18, style: .continuous))
            .foregroundStyle(calls ? Ink.onCall : Ink.text)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .overlay(alignment: .bottom) {
            if picked, model.editing == nil, size.height > 110 {
                RenameButton(color: quiet, strong: calls ? Ink.onCall : Ink.text) { model.edit(item.id, .name) }
            }
        }
        .animation(.easeOut(duration: 0.12), value: picked)
        .animation(.easeOut(duration: 0.2), value: item.state)
        .animation(.easeInOut(duration: 0.09), value: model.dark)
        .onContinuousHover { if case .active = $0 { model.hover(item.id) } }
        .contextMenu { TileMenu(model: model, item: item) }
        .accessibilityLabel("\(item.name), \(item.status)")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var words: some View {
        VStack(spacing: 5) {
            name.font(Ink.font(size.width > 420 ? 22 : 17)).lineLimit(size.height > 90 ? 2 : 1)
            StatusView(item: item, color: quiet, calls: calls, moving: model.settled)
            if let line = item.line, editing == nil, size.height > 160, size.width > 200 {
                Text(line).font(Ink.font(13)).lineSpacing(2).lineLimit(size.height > 240 ? 3 : 2)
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

/// On the tile under the pointer or the arrows.
struct RenameButton: View {
    let color: Color, strong: Color
    let run: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: run) { Text("Rename").font(Ink.font(13)).foregroundStyle(over ? strong : color).padding(.horizontal, 16).padding(.vertical, 12).contentShape(.rect) }
            .buttonStyle(.plain).focusEffectDisabled()
            .onHover { over = $0 }
    }
}

/// "Working, 2 min". While it works a soft light runs through the words.
struct StatusView: View {
    let item: MapItem
    let color: Color
    let calls: Bool
    let moving: Bool       // still while the map zooms, and while it is closed
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if item.state == .working, moving, !still {
            TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                let x = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 * 2 - 0.5
                text.foregroundStyle(LinearGradient(colors: [color, .white, color], startPoint: .init(x: x - 0.35, y: 0.5), endPoint: .init(x: x + 0.35, y: 0.5)))
            }
        } else {
            text.foregroundStyle(calls ? Ink.onCall : color)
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
