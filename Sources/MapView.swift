import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Ink, the map's palette. White with black letters means one thing: a session needs you.
enum Ink {
    static let panel = Color(hex: 0x1B1B1D), well = Color(hex: 0x131315)
    static let idle = Color(hex: 0x29292C), working = Color(hex: 0x3B3B40), selected = Color(hex: 0x55555B)
    static let text = Color(hex: 0xECECEA), quiet = Color(hex: 0xA5A5A1)
    static let call = Color(hex: 0xDCDCD9), callSelected = Color.white, onCall = Color.black
    static let font = Font.custom("Geist-Medium", fixedSize: 14)
}

struct MapView: View {
    let model: MapModel
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.denied {
                Text("Placard can't see your windows. Allow it to control Terminal in System Settings, Privacy & Security, Automation.")
                    .foregroundStyle(Ink.text).padding(12).frame(maxWidth: 560, alignment: .leading)
            } else if model.items.isEmpty {
                Text("No terminal windows open.").foregroundStyle(Ink.quiet).padding(12)
            } else {
                ZStack(alignment: .topLeading) {
                    ForEach(model.layout.screens, id: \.minX) { s in
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.well)
                            .frame(width: s.width, height: s.height).offset(x: s.minX, y: s.minY)
                    }
                    ForEach(model.layout.tiles, id: \.id) { t in
                        if let item = model.items[t.id] {
                            TileView(model: model, item: item, corner: t.corner, lifted: true)
                                .frame(width: max(1, t.rect.width), height: max(1, t.rect.height))
                                .offset(x: t.rect.minX, y: t.rect.minY)
                                .zIndex(Double(t.z))
                                .animation(still ? nil : .spring(duration: 0.42, bounce: 0.15), value: t.rect)
                        }
                    }
                }
                .frame(width: model.layout.size.width, height: model.layout.size.height, alignment: .topLeading)
                if !model.layout.shelf.isEmpty { ShelfView(model: model) }
                Text(model.editing == nil ? "Return to open    R to rename    N for next waiting    A to arrange the project"
                                          : "Return to save    Empty goes back to the agent's name    Esc to cancel")
                    .foregroundStyle(Ink.quiet).padding(.horizontal, 11).padding(.vertical, 2)
            }
        }
        .font(Ink.font)
        .padding(12)
        .background(Ink.panel, in: .rect(cornerRadius: 24, style: .continuous))
        .compositingGroup()
        .shadow(color: .black.opacity(0.5), radius: 32, y: 18)
        .scaleEffect(model.shown || still ? 1 : 0.975)
        .opacity(model.shown ? 1 : 0)
        .animation(model.shown ? .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.2) : .easeOut(duration: 0.11), value: model.shown)
        .padding(MapPanel.margin)
        .environment(\.colorScheme, .dark)
    }
}

/// Windows you can't see: fully covered, minimized, or on another Space.
struct ShelfView: View {
    let model: MapModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Out of sight").foregroundStyle(Ink.quiet).padding(.leading, 11)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 4)], spacing: 4) {
                ForEach(model.layout.shelf, id: \.self) { id in
                    if let item = model.items[id] {
                        TileView(model: model, item: item, corner: .topLeft, lifted: false).frame(height: 56)
                    }
                }
            }
        }
        .frame(width: max(240, model.layout.size.width))
    }
}

struct TileView: View {
    let model: MapModel
    let item: MapItem
    let corner: MapLayout.Corner
    let lifted: Bool
    @FocusState private var typing: Bool

    private var picked: Bool { model.selected == item.id }
    private var calls: Bool { item.state == .needsYou }
    private var right: Bool { corner == .topRight || corner == .bottomRight }
    private var alignment: Alignment {
        switch corner { case .topLeft: .topLeading; case .topRight: .topTrailing; case .bottomLeft: .bottomLeading; case .bottomRight: .bottomTrailing }
    }
    private var fill: Color {
        if calls { return picked ? Ink.callSelected : Ink.call }
        return picked ? Ink.selected : item.state == .working || item.state == .running ? Ink.working : Ink.idle
    }

    var body: some View {
        Button { model.onPick(item.id) } label: {
            VStack(alignment: right ? .trailing : .leading, spacing: 2) {
                if let e = model.editing, e.id == item.id { editor(e.field) } else { Text(item.name).lineLimit(1) }
                Text(item.status).lineLimit(1).monospacedDigit()
                    .foregroundStyle(calls ? Ink.onCall : picked || item.state == .working ? Ink.text : Ink.quiet)
            }
            .foregroundStyle(calls ? Ink.onCall : Ink.text)
            .padding(.horizontal, 11).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill)
                    .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 7, y: 4)
            }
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

    private func editor(_ field: MapModel.Field) -> some View {
        TextField(field == .name ? "Name" : "New project", text: Bindable(model).draft)
            .textFieldStyle(.plain)
            .focused($typing)
            .onAppear { typing = true }
            .onSubmit { model.commit() }
            .onExitCommand { model.editing = nil }
    }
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
