//  ViewModel+Repair.swift — 修复 on the open photo (取景 › 修复, `Edit/Repair.swift`): repairs put into the look, each with the
//  place it is taken from looked for on the whole photograph, and changed or taken out again.

import CoreGraphics
import Foundation
import Metal
import QuartzCore
import os

extension ViewModel {
    /// Why nothing can be repaired on this photo now, or nil.
    var repairRefusal: String? {
        if recipe.noFilm == true { return String(localized: "无胶片时不能用：先选一款胶片。") }
        if edgeInTheWay { return String(localized: "修复要在没有片边的画面上做。离开修复时，片边会自动回来。") }
        if originalData == nil { return String(localized: "照片还在载入。") }
        return nil
    }

    /// The repair the panel's controls work on.
    var pickedRepair: RepairSpot? { recipe.repairs?.first { $0.id == editor.repairPicked } }

    /// Where the photograph lies on the screen.
    func repairPlace(_ fit: PictureFit) -> RepairPlace? {
        editor.photograph.map { RepairPlace(source: $0, crop: crop, fit: fit) }
    }

    /// A new repair where a finger was, on the photograph: a tap's one point or a stroke's, as the panel is set.
    func addRepair(_ points: [MaskPoint]) {
        guard let first = points.first, let source = editor.photograph else { return }
        if let why = repairRefusal { editor.repairNote = why; return }
        guard (recipe.repairs?.count ?? 0) < Repairs.maxSpots else {
            editor.repairNote = String(localized: "已经到 \(Repairs.maxSpots) 个修复点了。")
            return
        }
        let set = UserDefaults.standard, line = set.bool(forKey: RepairSettings.line)
        let size = set.object(forKey: line ? RepairSettings.lineSize : RepairSettings.size) as? Double
        let long = crop.shownLongEdge(source: CGSize(width: source.width, height: source.height)) / Double(max(source.width, source.height))
        var spot = RepairSpot(centre: first, radius: (size ?? (line ? RepairSettings.restLineSize : RepairSettings.restSize)) * long)
        if points.count > 1 { spot.along = Array(Repairs.thinned(points).dropFirst()) }
        if set.bool(forKey: RepairSettings.clone) {
            spot.clone = true
            spot.feather = set.object(forKey: RepairSettings.feather) as? Double
            spot.opacity = set.object(forKey: RepairSettings.opacity) as? Double
        }
        putRepair(spot)
    }

    /// `spot`, made or changed, into the look. Where it is taken from is looked for when it has no place, or one that no
    /// longer fits; `again`: another than it has.
    func putRepair(_ spot: RepairSpot, again: Bool = false) {
        guard let source = editor.photograph, let data = originalData, !exporting else { editor.repairHeld = nil; return }
        if editor.repairPicked != spot.id { editor.repairTried = [] }
        editor.repairPicked = spot.id
        editor.repairHeld = spot
        editor.repairLooks &+= 1
        if !again, let shift = spot.shift, Repairs.fits(spot, shift, source) { landRepair(spot); return }
        if again, let shift = spot.shift { editor.repairTried.append(shift) }
        let look = editor.repairLooks, photo = sourceGeneration, tried = again ? editor.repairTried : []
        let hint = originalTypeHint, cache = editingPhotoID.map(previewFrameURL)
        let others = (recipe.repairs ?? []).filter { $0.id != spot.id }
        let inside = RepairPlace(source: source, crop: crop, fit: PictureFit(picture: .zero, view: .zero)).inside
        Task {
            let found = try? await Task.detached(priority: .userInitiated) {
                Repairs.sourced(spot, others: others, tried: tried, on: try Self.previewFrame(data: data, typeHint: hint, cache: cache),
                                source: source, inside: inside)
            }.value
            guard photo == sourceGeneration else { return }
            // Another repair was put meanwhile: a new one still lands, a change to one that has moved on does not.
            guard look == editor.repairLooks || !(recipe.repairs ?? []).contains(where: { $0.id == spot.id }) else { return }
            landRepair(found ?? spot)
        }
    }

    private func landRepair(_ spot: RepairSpot) {
        guard spot.clone != true || spot.shift != nil else {
            editor.repairHeld = nil
            editor.repairNote = String(localized: "照片里没有地方可以取来盖住它：改小一点再试。")
            return
        }
        let before = recipe.repairs
        var spot = spot
        spot.found = nil            // changed by hand: a hand's from now on, the next search leaves it
        edit { r in
            var list = r.repairs ?? []
            if let i = list.firstIndex(where: { $0.id == spot.id }) { list[i] = spot } else { list.append(spot) }
            r.repairs = list
        }
        editor.repairNote = spot.shift == nil ? String(localized: "附近没找到相似的地方，用周围的颜色填平了。可以点“换个来源”，或改用仿制。") : nil
        // Nothing to develop: nothing will come to take the held one's place.
        if recipe.repairs == before { editor.repairHeld = nil }
    }

    /// A control of the panel moved: the picked repair changed.
    func changeRepair(_ change: (inout RepairSpot) -> Void) {
        guard var spot = editor.repairHeld ?? pickedRepair, let source = editor.photograph else { return }
        change(&spot)
        if spot.clone == true { spot.shift = spot.shift.map { RepairPass.snapped($0, source: source) } }
        putRepair(spot)
    }

    func removePickedRepair() {
        guard let id = editor.repairPicked else { return }
        editor.repairHeld = nil
        editor.repairNote = nil
        edit { $0.repairs = $0.repairs?.filter { $0.id != id } }
        editor.repairPicked = nil
    }

    /// 自动查找: the whole photograph looked over for specks, or for `scratches`, a repair on each, in the place of those the
    /// last search for the same found.
    func findRepairs(scratches: Bool, sensitivity: Double) {
        guard !editor.repairFinding, !exporting, let source = editor.photograph, let data = originalData else { return }
        if let why = repairRefusal { editor.repairNote = why; return }
        editor.repairFinding = true
        editor.repairNote = nil
        editor.repairPicked = nil
        let photo = sourceGeneration, hint = originalTypeHint
        let replaced = { (spot: RepairSpot) in spot.found == true && (spot.along != nil) == scratches }
        let kept = (recipe.repairs ?? []).filter { !replaced($0) }
        let inside = RepairPlace(source: source, crop: crop, fit: PictureFit(picture: .zero, view: .zero)).inside
        Task {
            let started = CACurrentMediaTime()
            let found = try? await Task.detached(priority: .userInitiated) {
                Repairs.search(try ImageDecoder.decode(data: data, maxLongEdge: Repairs.searchEdge, typeHint: hint), scratches: scratches,
                               kept: kept, room: Repairs.maxSpots - kept.count, sensitivity: sensitivity, source: source, inside: inside)
            }.value
            editor.repairFinding = false
            NSLog("SpektraLab repair search: %d found in %.0f ms", found?.spots.count ?? -1, (CACurrentMediaTime() - started) * 1000)
            guard photo == sourceGeneration else { return }
            guard let found, !exporting else { editor.repairNote = String(localized: "没找成，再试一次。"); return }
            edit { r in
                let all = (r.repairs ?? []).filter { !replaced($0) } + found.spots
                r.repairs = all.isEmpty ? nil : all
            }
            let n = found.spots.count
            editor.repairNote = switch (n, scratches) {
            case (0, false): String(localized: "没找到灰尘。可以选“仔细找”，或者直接点照片上的污点。")
            case (0, true): String(localized: "没找到划痕。可以选“仔细找”，或者用“笔画”沿着划痕画一笔。")
            case _ where found.more: String(localized: "只圈出最明显的 \(n) 处。圈错的点一下再删除，太多就选“只找明显的”。")
            case (_, false): String(localized: "找到 \(n) 处，已经修好。圈错的点一下再删除，或者点撤销。")
            case (_, true): String(localized: "修了 \(n) 条划痕。电线、树枝也可能被圈进来，圈错的点一下再删除，或者点撤销。")
            }
        }
    }

    func removeRepairs() {
        editor.repairHeld = nil
        editor.repairNote = nil
        edit { $0.repairs = nil }
    }

    /// The print on the canvas, for a clone's source under the finger; nil where it cannot be read.
    func canvasImage() -> CGImage? {
        guard let t = printTexture, t.pixelFormat == .rgba16Unorm, t.storageMode == .shared else { return nil }
        var pixels = Data(count: t.width * t.height * 8)
        pixels.withUnsafeMutableBytes {
            t.getBytes($0.baseAddress!, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        }
        return CGDataProvider(data: pixels as CFData).flatMap {
            CGImage(width: t.width, height: t.height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: t.width * 8,
                    space: Layer2Renderer.previewSpace,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}

extension Repairs {
    /// The long edge 自动查找 looks at: the Mac's, which takes about 0.8 GB here; a phone that has less looks at a smaller one
    /// (0 free: the simulator).
    static var searchEdge: Int {
        let free = os_proc_available_memory()
        return free > 0 && free < 1_600_000_000 ? 2560 : 4096
    }
}
