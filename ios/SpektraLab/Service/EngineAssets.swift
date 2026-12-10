//  EngineAssets.swift — where the film engine finds its baked resources.
//
//  The build packs constants, profiles and the metallib into one file, `engine-assets.bin`, at the root of the .app
//  (`ios/Tools/pack-engine-assets.py`): sideloading installers fail to copy an app with dozens of loose resource files.
//  The first launch after an install unpacks it into Caches; later launches find the folder and skip the work.

import Foundation

extension SpektraEngine {
    /// The folder holding `spektralab_constants.bin`. `SPEKTRAFILM_ENGINE_RESOURCES` overrides it (tests, the Mac).
    /// A build that skipped `build-engine.sh bundle` gets a path that does not exist, and the engine's error names it.
    static func defaultResources() -> URL {
        if let folder = ProcessInfo.processInfo.environment["SPEKTRAFILM_ENGINE_RESOURCES"], !folder.isEmpty {
            return URL(fileURLWithPath: folder)
        }
        guard let archive = Bundle.main.url(forResource: "engine-assets", withExtension: "bin") else {
            return Bundle.main.bundleURL.appending(path: "engine-assets-missing")
        }
        return EngineAssets.unpacked(archive) ?? Bundle.main.bundleURL.appending(path: "engine-assets-unreadable")
    }
}

enum EngineAssets {
    static let marker = "spektralab_constants.bin"

    /// The archive's files in Caches, unpacked once per build of the archive.
    static func unpacked(_ archive: URL) -> URL? {
        let files = FileManager.default
        guard let caches = files.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let attributes = try? files.attributesOfItem(atPath: archive.path),
              let size = attributes[.size] as? Int,
              let stamp = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970
        else { return nil }
        // Size and date name the archive: an update installs a new file, so it gets a folder of its own.
        let name = "engine-\(size)-\(Int(stamp))"
        let root = caches.appending(path: name, directoryHint: .isDirectory)
        if files.fileExists(atPath: root.appending(path: marker).path) { return root }

        let staging = caches.appending(path: "engine-unpacking", directoryHint: .isDirectory)
        try? files.removeItem(at: staging)
        guard let blob = try? Data(contentsOf: archive, options: .alwaysMapped),
              (try? unpack(blob, into: staging)) != nil
        else { try? files.removeItem(at: staging); return nil }
        // Moved into place in one step: a half-written folder is never taken for a whole one.
        try? files.removeItem(at: root)
        guard (try? files.moveItem(at: staging, to: root)) != nil else { return nil }
        // Earlier builds' folders (25 MB each) go.
        for old in (try? files.contentsOfDirectory(atPath: caches.path)) ?? []
        where old.hasPrefix("engine-") && old != name {
            try? files.removeItem(at: caches.appending(path: old))
        }
        return root
    }

    enum Malformed: Error { case header, truncated, name }

    /// The format: "SPKA", a little-endian UInt32 file count, then per file a UInt16 name length, the UTF-8 name
    /// (a relative path), a UInt32 byte count and the bytes.
    static func unpack(_ blob: Data, into folder: URL) throws {
        var reader = Reader(blob: blob)
        guard try reader.bytes(4) == Data("SPKA".utf8) else { throw Malformed.header }
        let count = try reader.integer(UInt32.self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for _ in 0 ..< count {
            let name = String(decoding: try reader.bytes(Int(try reader.integer(UInt16.self))), as: UTF8.self)
            // A name may hold folders, never climb out of the archive's own.
            guard !name.isEmpty, !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else {
                throw Malformed.name
            }
            let payload = try reader.bytes(Int(try reader.integer(UInt32.self)))
            let target = folder.appending(path: name)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try payload.write(to: target)
        }
    }

    private struct Reader {
        let blob: Data
        var at = 0
        init(blob: Data) { self.blob = blob; at = blob.startIndex }

        mutating func bytes(_ n: Int) throws -> Data {
            guard n >= 0, at + n <= blob.endIndex else { throw Malformed.truncated }
            defer { at += n }
            return blob[at ..< at + n]
        }

        mutating func integer<T: FixedWidthInteger>(_: T.Type) throws -> T {
            let raw = try bytes(MemoryLayout<T>.size)
            return T(littleEndian: raw.withUnsafeBytes { $0.loadUnaligned(as: T.self) })
        }
    }
}
