//  ViewModel+Pairs.swift — library settings and half-frame pairs. Split out of ViewModel+Library.swift (2026-12-03).

import Foundation
import SwiftUI
import Metal
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import ImageIO
import CoreImage
import Observation
import os

extension ViewModel {
    // MARK: - library settings


    /// What a new photo starts with: the standard look, or the last one closed in the editor.
    static let newPhotoKey = "SpektraLab.newPhotoUsesLast"

    static let lastRecipeKey = "SpektraLab.lastRecipe"

    /// What a new photo starts with (设置 › 冲洗 › 新照片, as the Mac's default stock pair): "" 无胶片 (the original),
    /// "last" the last look closed in the editor, "recipe:<uuid>" a saved recipe, or "<film>|<paper>" (paper "" = the
    /// film's own rule, `paper(for:)`). Before it, a bool: "上次使用" or not.
    static let newPhotoLookKey = "SpektraLab.newPhotoLook"

    var newPhotoLook: String {
        UserDefaults.standard.string(forKey: Self.newPhotoLookKey)
            ?? (UserDefaults.standard.bool(forKey: Self.newPhotoKey) ? "last" : "")
    }

    var newPhotoRecipe: PhotoRecipe {
        let choice = newPhotoLook
        var plain = PhotoRecipe.standard
        if choice.hasPrefix("recipe:"), let id = UUID(uuidString: String(choice.dropFirst(7))),
           let saved = savedRecipes.first(where: { $0.id == id }) {
            return Self.forImport(saved.recipe)
        }
        if choice == "last", let data = UserDefaults.standard.data(forKey: Self.lastRecipeKey),
           let recipe = try? JSONDecoder().decode(PhotoRecipe.self, from: data) {
            return Self.forImport(recipe)
        }
        let parts = choice.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if let film = parts.first, !film.isEmpty, choice != "last", films.contains(where: { $0.id == film }) {
            plain.filmStock = film
            let chosen = parts.count > 1 ? parts[1] : ""
            plain.printStock = !chosen.isEmpty && catalog.canPrint(film: film, on: chosen) ? chosen : paper(for: film)
            return normalized(plain)
        }
        plain.noFilm = true          // an import starts as itself; the owner picks a film when developing
        return plain
    }

    /// Imports meter with the engine, whatever the inherited look's meter (相机 belongs to camera shots).
    static func forImport(_ recipe: PhotoRecipe) -> PhotoRecipe {
        var inherited = recipe
        if inherited.exposureMethod == PhotoRecipe.newPhotoMeter { inherited.exposureMethod = nil }
        return inherited
    }

    func toggleFavorite(_ id: UUID) {
        guard let i = library.firstIndex(where: { $0.id == id }) else { return }
        library[i].favorite.toggle()
        saveLibraryManifest()
    }

    /// Bytes the wall keeps on disk (originals and thumbnails).
    func libraryBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: libraryRoot, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: - half-frame pairs


    /// Compose two library photographs into one half-frame piece and add it to the wall.
    /// Each is cut to an 18 × 24 hole, metered alone, and set beside the other.
    @discardableResult
    func makePair(_ spec: PairSpec, replacing: UUID? = nil) async -> UUID? {
        guard libraryBusy == nil,
              let left = library.first(where: { $0.id == spec.left }),
              let right = library.first(where: { $0.id == spec.right }) else { return nil }
        libraryBusy = String(localized: "正在合成双拼…")
        defer { libraryBusy = nil }
        func upright(_ p: LibraryPhoto) -> CGSize {
            let long = CGFloat(max(p.pixelWidth, p.pixelHeight)), a = CGFloat(max(p.sourceAspect, 0.01))
            return a >= 1 ? CGSize(width: long, height: long / a) : CGSize(width: long * a, height: long)
        }
        // Each window's shared edge at full resolution (its height; its width on a turned piece); the larger sets the
        // piece (capped), the other is scaled to it.
        let turned = spec.isTurned
        let places = [(left, spec.leftPlace), (right, spec.rightPlace)]
        let native = places.map { p, place -> Double in
            let size = upright(p), r = PairComposer.window(place, in: size, turned: turned)
            return Double(turned ? r.width * size.width : r.height * size.height)
        }
        let holeHeight = min(native.max() ?? 0, 6000)
        var sources: [(Data, String?, Int, PairPlacement)] = []
        do {
            for (i, item) in places.enumerated() {
                // Decode only as large as this window needs at `holeHeight`.
                let long = Double(max(item.0.pixelWidth, item.0.pixelHeight))
                let k = min(1, holeHeight / max(native[i], 1))
                sources.append((try await originalData(for: item.0), item.0.typeIdentifier,
                                max(1, Int((long * k).rounded())), item.1))
            }
        } catch {
            libraryMessage = String(localized: "双拼失败：\(error.localizedDescription)")
            return nil
        }
        let target = Int(holeHeight.rounded())
        do {
            let heif = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                var holes: [DecodedFrame] = []
                for (data, type, longEdge, place) in sources {
                    let whole = try ImageDecoder.decode(data: data, maxLongEdge: longEdge,
                                                        typeHint: type.flatMap(UTType.init))
                    let size = CGSize(width: whole.width, height: whole.height)
                    let r = PairComposer.window(place, in: size, turned: turned)
                    let x = Int((r.minX * size.width).rounded()), y = Int((r.minY * size.height).rounded())
                    let cut = whole.cropped(to: (x, y, min(Int((r.width * size.width).rounded()), whole.width - x),
                                                 min(Int((r.height * size.height).rounded()), whole.height - y)))
                    holes.append(turned ? PairComposer.scaled(cut, toWidth: target) : PairComposer.scaled(cut, toHeight: target))
                }
                let gains = [(spec.leftEV, spec.leftColour), (spec.rightEV, spec.rightColour)].enumerated().map { i, hole in
                    let k = Float(pow(2, PairComposer.meter(holes[i]) + hole.0)), c = (hole.1 ?? PairColour()).gains
                    return (k * c.0, k * c.1, k * c.2)
                }
                return try PairComposer.heif(PairComposer.compose(holes[0], holes[1], gains: gains, turned: turned))
            }.value
            // 编辑双拼: the same photo's file made again — its look, crop, favourite and place on the wall stay; its
            // develops go, so the next view or open develops the new picture.
            if let replacing, let index = library.firstIndex(where: { $0.id == replacing }) {
                let photo = library[index]
                try heif.write(to: originalURL(for: photo), options: .atomic)
                if let size = ExportWriter.pixelSize(of: heif) {
                    library[index].pixelWidth = size.width
                    library[index].pixelHeight = size.height
                    library[index].sourceAspect = Double(size.width) / Double(max(size.height, 1))
                }
                library[index].pair = spec
                // Its 虚拟副本 read the same file: their size and develops follow too.
                let sharing = library.indices.filter { library[$0].assetID == nil && library[$0].fileName == photo.fileName }
                for i in sharing {
                    library[i].pixelWidth = library[index].pixelWidth
                    library[i].pixelHeight = library[index].pixelHeight
                    library[i].sourceAspect = library[index].sourceAspect
                    for url in [previewFrameURL(for: library[i].id), largeDevelopURL(for: library[i].id)] {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
                saveLibraryManifest()
                for i in sharing { queueDevelop(library[i].id) }
                libraryMessage = String(localized: "双拼已更新")
                return replacing
            }
            let pairs = highestNumber(after: ["双拼 ", "Pair "])
            let id = try await addPhoto(data: heif, name: String(format: String(localized: "双拼 %02d"), pairs + 1), typeHint: .heic)
            if let index = library.firstIndex(where: { $0.id == id }) {
                library[index].pair = spec
                library[index].recipe = left.recipe
                saveLibraryManifest()
            }
            libraryMessage = String(localized: "已生成双拼：\(left.name) + \(right.name)")
            return id
        } catch {
            libraryMessage = String(localized: "双拼失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// A photograph as a double exposure takes it: decoded at most `longEdge`, its own crop, straighten, turns and
    /// white balance applied (linear ProPhoto). Nil when it cannot be read.
    func doubleSourceFrame(_ id: UUID, longEdge: Int) async -> DecodedFrame? {
        guard let photo = library.first(where: { $0.id == id }), let data = try? await originalData(for: photo) else { return nil }
        let crop = photo.crop, gains = photo.recipe.sceneBalance, repairs = photo.recipe.repairs, type = photo.typeIdentifier
        return try? await Task.detached(priority: .userInitiated) {
            try ImageDecoder.decode(data: data, maxLongEdge: longEdge, typeHint: type.flatMap(UTType.init))
                .healed(repairs).applying(crop).balanced(gains)
        }.value
    }

    /// 多重曝光: the two pictures as they show themselves, metered, lit and ADDED (linear) at the bottom's shape, saved
    /// as a new photo with the bottom's look (its white balance already in the pixels) — or, `replacing`, into that
    /// double exposure's own file (its look and crop kept).
    func makeDouble(_ spec: DoubleSpec, replacing: UUID? = nil) async -> UUID? {
        guard libraryBusy == nil,
              let bottom = library.first(where: { $0.id == spec.bottom }),
              let top = library.first(where: { $0.id == spec.top }) else { return nil }
        libraryBusy = String(localized: "正在合成多重曝光…")
        defer { libraryBusy = nil }
        let frameLong = min(Double(max(bottom.pixelWidth, bottom.pixelHeight)), DoubleSpec.longEdgeCap)
        // The top as large as its window needs: more when zoomed in, never past its own size.
        // …and never more than the memory left holds: the bottom, the composed picture and the top are float RGB
        // (12 B/px) at once, the top twice when it is turned. A zoomed-in 48 MP top alone was ~580 MB.
        // shortcut: area taken as long² × 0.75 (4:3), not measured on a device.
        let floatBytes = 12.0 * 0.75
        let room = Double(os_proc_available_memory()) - 600e6 - 2 * frameLong * frameLong * floatBytes
        let topFits = (max(room, 150e6) / (floatBytes * (spec.topOrientation?.isOriented == true ? 2 : 1))).squareRoot()
        let topLong = min(Double(max(top.pixelWidth, top.pixelHeight)), topFits,
                          frameLong * max(spec.topPlace.zoom, 1) / max(top.crop.map { max($0.width, $0.height) } ?? 1, 0.1))
        guard let base = await doubleSourceFrame(bottom.id, longEdge: Int(frameLong.rounded())),
              let picture = await doubleSourceFrame(top.id, longEdge: max(1, Int(topLong.rounded()))) else {
            libraryMessage = String(localized: "多重曝光失败：\(String(localized: "读不到原图"))")
            return nil
        }
        do {
            let heif = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                try PairComposer.heif(DoubleSpec.compose(bottom: base, top: picture.applying(spec.topOrientation), spec: spec))
            }.value
            if let replacing, let index = library.firstIndex(where: { $0.id == replacing }) {
                let photo = library[index]
                try heif.write(to: originalURL(for: photo), options: .atomic)
                if let size = ExportWriter.pixelSize(of: heif) {
                    library[index].pixelWidth = size.width
                    library[index].pixelHeight = size.height
                    library[index].sourceAspect = Double(size.width) / Double(max(size.height, 1))
                }
                library[index].double = spec
                // Its 虚拟副本 read the same file: their size and develops follow too.
                let sharing = library.indices.filter { library[$0].assetID == nil && library[$0].fileName == photo.fileName }
                for i in sharing {
                    library[i].pixelWidth = library[index].pixelWidth
                    library[i].pixelHeight = library[index].pixelHeight
                    library[i].sourceAspect = library[index].sourceAspect
                    for url in [previewFrameURL(for: library[i].id), largeDevelopURL(for: library[i].id)] {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
                saveLibraryManifest()
                for i in sharing { queueDevelop(library[i].id) }
                libraryMessage = String(localized: "多重曝光已更新")
                return replacing
            }
            let count = highestNumber(after: ["多重曝光 ", "Double Exposure "])
            let id = try await addPhoto(data: heif, name: String(format: String(localized: "多重曝光 %02d"), count + 1), typeHint: .heic)
            if let index = library.firstIndex(where: { $0.id == id }) {
                library[index].double = spec
                var look = bottom.recipe
                look.sceneBalance = nil          // in the pixels already, each exposure its own
                library[index].recipe = look
                saveLibraryManifest()
            }
            libraryMessage = String(localized: "已生成多重曝光：\(bottom.name) + \(top.name)")
            return id
        } catch {
            libraryMessage = String(localized: "多重曝光失败：\(error.localizedDescription)")
            return nil
        }
    }
}
