//  LUTShelf.swift — the person's 3D LUTs (upstream 2.5.0's managed LUTs, DESIGN §7) and the 后期 › LUT panel.
//
//  A `.cube` is parsed as hostile input by upstream's `CubeParser` (`CubeLUT.swift`) and kept as its normalised copy,
//  `<library>/luts/<id>.spklut` (id = the table's content hash, so one table imported twice is one entry), listed with
//  its name and declared encoding in `luts.json`. The list is handed to `LUTRegistry.shared`, which the Layer 2 pass
//  reads (`Layer2LUT.swift`). A photo keeps only a `LUTReference` (id, name, on, intensity) in its 后期 adjustments.

import SwiftUI
import UniformTypeIdentifiers

final class LUTShelf: ObservableObject {
    struct Entry: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var encoding: LUTEncoding
        var size: Int
    }

    @Published private(set) var entries: [Entry] = []
    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("luts.json") }

    init(root: URL) {
        folder = root.appendingPathComponent("luts", isDirectory: true)
        if let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = list.filter { FileManager.default.fileExists(atPath: file($0.id).path) }
        }
        publish()
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".spklut") }

    private func publish() {
        LUTRegistry.shared.set(Dictionary(uniqueKeysWithValues: entries.map {
            ($0.id, LUTRegistry.Entry(encoding: $0.encoding, file: file($0.id)))
        }))
        if let data = try? JSONEncoder().encode(entries) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    /// Reads and keeps `url` (a `.cube`): the new entry, or the one already holding the same table.
    func add(_ url: URL, encoding: LUTEncoding) throws -> Entry {
        let table = try CubeParser.parse(contentsOf: url)
        if let kept = entries.first(where: { $0.id == table.id }) { return kept }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try table.normalisedBytes.write(to: file(table.id), options: .atomic)
        let entry = Entry(id: table.id, name: url.deletingPathExtension().lastPathComponent, encoding: encoding, size: table.size)
        entries.append(entry)
        publish()
        return entry
    }

    func setEncoding(_ e: LUTEncoding, of id: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].encoding = e
        publish()
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(id))
        entries.removeAll { $0.id == id }
        publish()
    }
}

extension UTType {
    /// `.cube` (Resolve / Adobe): no system type, so by its extension.
    static let cubeLUT = UTType(filenameExtension: "cube", conformingTo: .data) ?? .data
}

struct LUTPanel: View {
    var model: ViewModel
    @ObservedObject var shelf: LUTShelf
    @State private var importing = false
    @State private var refusal: String?
    @State private var removing: LUTShelf.Entry?

    private var ref: LUTReference? { model.adjustments.lut }

    private func set(_ change: (inout LUTReference?) -> Void) {
        var a = model.adjustments
        change(&a.lut)
        model.setAdjustments(a)
    }

    var body: some View {
        ToolScroll {
            Text(String(localized: "LUT 库 · 点一下用在这张照片上，长按删除")).font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { importing = true } label: {
                        Image(systemName: "plus").font(.title3)
                            .frame(width: 56, height: 56)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .accessibilityLabel(String(localized: "导入 LUT"))
                    tile(nil)
                    ForEach(shelf.entries) { tile($0) }
                }
            }
            if let ref {
                if !shelf.entries.contains(where: { $0.id == ref.id }) {
                    Note(String(localized: "这张照片用的 LUT「\(ref.name)」已经不在库里了，重新导入同一个文件就会回来。"))
                }
                ToggleRow(title: String(localized: "启用"), note: nil,
                          isOn: Binding(get: { ref.on }, set: { v in set { $0?.on = v } }))
                FinishSlider(title: String(localized: "强度"), value: Binding(get: { ref.intensity }, set: { v in set { $0?.intensity = v.rounded() } }),
                             range: LUTReference.intensityRange, rest: 100, text: { String(format: "%.0f%%", $0) })
                if let entry = shelf.entries.first(where: { $0.id == ref.id }) {
                    ChipRow(title: String(localized: "输入"),
                            options: LUTEncoding.allCases.map { ($0.rawValue, $0.title) },
                            selected: entry.encoding.rawValue) { raw in
                        if let e = LUTEncoding(rawValue: raw) { shelf.setEncoding(e, of: entry.id); model.setAdjustments(model.adjustments) }
                    }
                }
            }
            Note(String(localized: "LUT 是后期的最后一步：在光线、色彩、曲线和局部调整之后套用在整张成片上。大多数网上下载的 .cube 是 sRGB（Rec. 709 视频 LUT 选 Rec. 709）。开了 HDR 时增益按套了 LUT 的画面算。"))
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.cubeLUT, .data]) { result in
            guard let url = try? result.get() else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            do {
                let entry = try shelf.add(url, encoding: .default)
                set { $0 = LUTReference(id: entry.id, name: entry.name) }
            } catch let r as LUTRefusal {
                refusal = r.line
            } catch {
                refusal = error.localizedDescription
            }
        }
        .alert(String(localized: "这个文件用不了"), isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button(String(localized: "好")) {}
        } message: { Text(refusal ?? "") }
        .confirmationDialog(String(localized: "从 LUT 库删除「\(removing?.name ?? "")」？用过它的照片会显示它不见了，重新导入同一个文件就恢复。"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(String(localized: "删除"), role: .destructive) {
                if let r = removing { shelf.delete(r.id); model.setAdjustments(model.adjustments) }
            }
        }
    }

    @ViewBuilder private func tile(_ entry: LUTShelf.Entry?) -> some View {
        let chosen = entry.map { $0.id == ref?.id } ?? (ref == nil)
        Button {
            set { $0 = entry.map { LUTReference(id: $0.id, name: $0.name, intensity: ref?.intensity ?? 100) } }
        } label: {
            VStack(spacing: 2) {
                Text(entry?.name ?? String(localized: "无")).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                if let entry { Text("\(entry.size)³").font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 56, minHeight: 56)
            .background(chosen ? Color.labRed.opacity(0.35) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? Color.labRed : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let entry { Button(String(localized: "删除"), role: .destructive) { removing = entry } }
        }
    }
}
