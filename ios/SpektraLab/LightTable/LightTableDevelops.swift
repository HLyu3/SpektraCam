//  LightTableDevelops.swift — how the light table reads the library (`ViewModel` frames, slides, large develops) and
//  `LargeDevelops`, the background queue of 3072 px develops for films on the table. Split out of LightTablePane.swift (2026-12-03).

import SwiftUI
import UniformTypeIdentifiers
import ImageIO

extension ViewModel {
    /// Every photo of the library as the light table reads it.
    var lightTableFrames: [LibraryFrame] {
        let print = UserDefaults.standard.object(forKey: Self.lightTablePrintKey) as? Bool ?? false
        let scales = UserDefaults.standard.dictionary(forKey: Self.lightTableScalesKey) as? [String: Double] ?? [:]
        return library.map { p in
            let url = thumbnailURL(for: p.id)
            let base = LightTableFrames.sizeMM(of: p, print: print)
            let k = scales[p.id.uuidString] ?? 1
            let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return LibraryFrame(id: p.id, sizeMM: CGSize(width: base.width * k, height: base.height * k), thumbnail: url,
                                large: largeDevelopURL(for: p.id), stamp: stamp,
                                caption: filmName(for: p.recipe.filmID))
        }
    }

    var lightTableStoreURL: URL { libraryRootURL.appendingPathComponent(LightTableStore.fileName) }

    /// Films lie at print size (true) or as the negative (false).
    static let lightTablePrintKey = "SpektraLab.lightTablePrint"
    /// Each film's own scale from a pinch, by photo id.
    static let lightTableScalesKey = "SpektraLab.lightTableScales"

    /// A film's pinch scale (1 when it has none).
    func lightTableScale(_ id: UUID) -> Double {
        (UserDefaults.standard.dictionary(forKey: Self.lightTableScalesKey) as? [String: Double])?[id.uuidString] ?? 1
    }

    /// Forget the pinch scales of these films, or of all.
    func resetLightTableScales(_ ids: [UUID]?) {
        NSLog("SpektraLab lighttable: reset scales %@", ids.map { "\($0.count)" } ?? "all")
        guard let ids else { UserDefaults.standard.removeObject(forKey: Self.lightTableScalesKey); return }
        var scales = UserDefaults.standard.dictionary(forKey: Self.lightTableScalesKey) as? [String: Double] ?? [:]
        for id in ids { scales[id.uuidString] = nil }
        UserDefaults.standard.set(scales, forKey: Self.lightTableScalesKey)
    }

    /// A pinch ended: the film's scale against its base size, kept for next time.
    func setLightTableSize(_ id: UUID, _ size: CGSize) {
        guard let p = library.first(where: { $0.id == id }) else { return }
        let print = UserDefaults.standard.object(forKey: Self.lightTablePrintKey) as? Bool ?? false
        let base = LightTableFrames.sizeMM(of: p, print: print)
        var scales = UserDefaults.standard.dictionary(forKey: Self.lightTableScalesKey) as? [String: Double] ?? [:]
        scales[id.uuidString] = Double(size.width / max(base.width, 0.01))
        UserDefaults.standard.set(scales, forKey: Self.lightTableScalesKey)
        NSLog("SpektraLab lighttable: scale %@ = %.3f (size %.1f, base %.1f)", id.uuidString, scales[id.uuidString] ?? 0,
              size.width, base.width)
    }

    /// The 2048 px develop kept beside the thumbnail for the light table and the slide show.
    func largeDevelopURL(for id: UUID) -> URL { libraryRootURL.appendingPathComponent("\(id.uuidString)-large.jpg") }

    /// That develop, made now if missing or older than the thumbnail. Nil while the engine is busy elsewhere.
    /// The large develop's long edge: past the phone screen's own pixels (2868 on a 17 Pro Max), so a full-screen
    /// photo in the viewer is not upscaled. It was 2048, which the owner saw as soft.
    static let largeDevelopEdge = 3072

    /// The kept large develop, if it is current (no newer thumbnail, i.e. the look has not changed since) — never made.
    func keptLargeDevelop(for id: UUID) -> UIImage? {
        guard let url = keptLargeDevelopURL(for: id), let image = UIImage(contentsOfFile: url.path),
              max(image.size.width, image.size.height) * image.scale >= CGFloat(Self.largeDevelopEdge) - 8 else { return nil }
        DevelopCache.touch(url)
        return image
    }

    /// The kept large develop's file if it is current (not older than the thumbnail), without reading it.
    func keptLargeDevelopURL(for id: UUID) -> URL? {
        let url = largeDevelopURL(for: id)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let thumb = (try? thumbnailURL(for: id).resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
        guard let made = (try? url.resourceValues(forKeys: keys))?.contentModificationDate, made >= thumb else { return nil }
        return url
    }

    func largeDevelop(for id: UUID) async -> UIImage? {
        let url = largeDevelopURL(for: id)
        if let kept = keptLargeDevelop(for: id) { return kept }
        guard let image = await slideImage(for: id, longEdge: Self.largeDevelopEdge) else { return nil }
        if let data = image.jpegData(compressionQuality: 0.9) { try? data.write(to: url, options: .atomic) }
        return image
    }
}

/// Makes the films' large develops one at a time, as the table asks for them, and tells it when one lands.
@MainActor
final class LargeDevelops {
    private var queue: [UUID] = []
    private var running = false
    weak var table: LightTableController?
    let model: ViewModel
    init(model: ViewModel) { self.model = model }

    func want(_ ids: Set<UUID>) {
        want(ordered: ids.sorted(by: { $0.uuidString < $1.uuidString }))
    }

    /// In this order (the table's films first, then the tray's), each once.
    /// Leaving the light table: nothing more is made in the background.
    func stop() { queue.removeAll() }

    func want(ordered ids: [UUID]) {
        for id in ids where !queue.contains(id) { queue.append(id) }
        pump()
    }

    private func pump() {
        guard !running, !queue.isEmpty else { return }
        running = true
        let id = queue.removeFirst()
        let onTable = table?.model.order.contains(id) ?? false
        if onTable { table?.setMaking([id: -1]) }
        Task { @MainActor in
            let made = await model.largeDevelop(for: id) != nil
            running = false
            if onTable { table?.setMaking([:]) }
            if made { if onTable { table?.rendersChanged() } } else { queue.removeAll() }      // engine busy: asked again later
            pump()
        }
    }
}
