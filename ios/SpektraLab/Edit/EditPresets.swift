//  EditPresets.swift — 后期 › 预设 (upstream 2.5.0's Edit Presets, DESIGN §6): a named piece of 后期 — only the groups
//  it holds (光线 / 曲线 / 色彩 / LUT) — that replaces just those groups when applied, never the film, crop, masks or
//  repairs. Kept in `<library>/edit-presets.json` as upstream's file is (`{"version": 1, "presets": [...]}`, same item
//  keys), so the format is shared. Simplified: no favourites, no "made by a newer build" holding, written whole.

import SwiftUI

/// A group of 后期 a preset can hold, as upstream writes it.
enum EditPresetGroup: String, CaseIterable, Codable, Sendable, Identifiable {
    case light = "light", curve = "curve", colour = "colour", lut = "lut"
    var id: String { rawValue }
    var tool: Adjustments.Tool {
        switch self {
        case .light: .light
        case .curve: .curve
        case .colour: .colour
        case .lut: .lut
        }
    }
    var title: String { tool.title }
}

struct EditPreset: Codable, Identifiable, Equatable, Sendable {
    enum CodingKeys: String, CodingKey { case id, version, name, groups, adjustments, created }
    var id = UUID()
    var name: String
    var groups: Set<EditPresetGroup>
    /// 后期 as saved: the held groups' fields, every other group at rest.
    var adjustments: Adjustments
    var created = Date()

    init(name: String, groups: Set<EditPresetGroup>, from current: Adjustments) {
        self.name = name
        self.groups = groups
        var held = Adjustments()
        for g in groups { held.take(g.tool, from: current) }
        adjustments = held
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        groups = try c.decode(Set<EditPresetGroup>.self, forKey: .groups)
        adjustments = try c.decode(Adjustments.self, forKey: .adjustments)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(1, forKey: .version)
        try c.encode(name, forKey: .name)
        try c.encode(groups.sorted { $0.rawValue < $1.rawValue }, forKey: .groups)
        try c.encode(adjustments, forKey: .adjustments)
        try c.encode(created, forKey: .created)
    }

    /// `target` with this preset's groups written into it, nothing else.
    func applied(to target: Adjustments) -> Adjustments {
        var out = target
        for g in EditPresetGroup.allCases where groups.contains(g) { out.take(g.tool, from: adjustments) }
        out.enabled = true
        return out
    }

    var groupsLine: String { EditPresetGroup.allCases.filter(groups.contains).map(\.title).joined(separator: " · ") }
}

final class EditPresetShelf: ObservableObject {
    private struct File: Codable { var version = 1; var presets: [EditPreset] }

    @Published private(set) var presets: [EditPreset] = []
    private let url: URL

    init(root: URL) {
        url = root.appendingPathComponent("edit-presets.json")
        // An item this build cannot read is dropped from the list but the file is only rewritten on a change.
        if let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) {
            presets = file.presets
        }
    }

    private func store() {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(File(presets: presets)) { try? data.write(to: url, options: .atomic) }
    }

    func add(_ p: EditPreset) { presets.insert(p, at: 0); store() }
    func delete(_ id: UUID) { presets.removeAll { $0.id == id }; store() }
    func rename(_ id: UUID, to name: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        presets[i].name = name; store()
    }
}

struct EditPresetPanel: View {
    let model: ViewModel
    @ObservedObject var shelf: EditPresetShelf
    @State private var saving = false
    @State private var name = ""
    @State private var groups: Set<EditPresetGroup> = []
    @State private var renaming: EditPreset?
    @State private var note: String?

    var body: some View {
        ToolScroll {
            Button {
                groups = Set(EditPresetGroup.allCases.filter { !model.adjustments.isNeutral($0.tool) })
                name = ""
                saving = true
            } label: {
                Label(String(localized: "把现在的后期存为预设…"), systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.labCream)
            if saving {
                HStack(spacing: 6) {
                    ForEach(EditPresetGroup.allCases) { g in
                        let on = groups.contains(g)
                        Button(g.title) { if on { groups.remove(g) } else { groups.insert(g) } }
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10).frame(minHeight: 32)
                            .background(on ? Color.labRed.opacity(0.4) : Color.white.opacity(0.08), in: Capsule())
                            .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(Color.labCream)
                HStack {
                    TextField(String(localized: "预设名称"), text: $name).textFieldStyle(.roundedBorder)
                    Button(String(localized: "保存")) {
                        let title = name.trimmingCharacters(in: .whitespaces)
                        shelf.add(EditPreset(name: title.isEmpty ? String(localized: "预设 \(shelf.presets.count + 1)") : title,
                                             groups: groups, from: model.adjustments))
                        saving = false
                        note = String(localized: "已存好")
                    }
                    .disabled(groups.isEmpty)
                }
            }
            ForEach(shelf.presets) { p in
                Button {
                    model.setAdjustments(p.applied(to: model.adjustments))
                    note = String(localized: "已套用「\(p.name)」")
                } label: {
                    HStack {
                        Text(p.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(p.groupsLine).font(.caption).foregroundStyle(Color.labCream.opacity(0.6))
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.labCream)
                .contextMenu {
                    Button(String(localized: "重命名"), systemImage: "pencil") { renaming = p; name = p.name }
                    Button(String(localized: "删除"), systemImage: "trash", role: .destructive) { shelf.delete(p.id) }
                }
            }
            Note(note ?? String(localized: "预设只保存后期里选中的部分（光线、曲线、色彩、LUT），套用时只替换这些，胶片、裁剪、局部和修复都不动。长按预设可以重命名或删除。"))
        }
        .alert(String(localized: "重命名预设"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(String(localized: "预设名称"), text: $name)
            Button(String(localized: "好")) { if let p = renaming { shelf.rename(p.id, to: name.trimmingCharacters(in: .whitespaces)) } }
            Button(String(localized: "取消"), role: .cancel) {}
        }
    }
}
