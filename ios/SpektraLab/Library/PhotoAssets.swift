//  PhotoAssets.swift — reading the system Photos library in place: the original file of an asset
//  (its RAW when it has one), and thumbnails. Nothing here writes to Photos.

import Photos
import UIKit
import UniformTypeIdentifiers

enum PhotoAssets {
    /// Read access to the whole library (or the photos the person picked under limited access).
    static func authorize() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func asset(_ localIdentifier: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject
    }

    /// Those of `ids` that are in Photos, as far as the app may look; one in Photos' Recently Deleted is not.
    static func existing(_ ids: [String]) -> Set<String> {
        var there = Set<String>()
        guard !ids.isEmpty else { return there }        // asking Photos anything can bring up its question for access
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in there.insert(a.localIdentifier) }
        return there
    }

    /// The file a photo was taken as: the RAW of a RAW + JPEG pair, else the original photo
    /// (never Photos' edited rendition).
    static func originalResource(_ asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let isRAW: (PHAssetResource) -> Bool = { UTType($0.uniformTypeIdentifier)?.conforms(to: .rawImage) ?? false }
        return resources.first { $0.type == .alternatePhoto && isRAW($0) }
            ?? resources.first { $0.type == .photo }
            ?? resources.first
    }

    /// The original's bytes, downloaded from iCloud if they are not on the phone.
    static func originalData(_ asset: PHAsset) async throws -> (data: Data, type: String?) {
        guard let resource = originalResource(asset) else {
            throw DecodeError.unreadable(String(localized: "这张照片在相册里没有原图"))
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        var data = Data()
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().requestData(for: resource, options: options,
                                                         dataReceivedHandler: { data.append($0) },
                                                         completionHandler: { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
        return (data, resource.uniformTypeIdentifier)
    }

    /// The beginning of the original, where a camera writes about the picture. Nothing when the original is in iCloud only.
    static func head(_ asset: PHAsset, bytes: Int) async -> Data {
        guard let resource = originalResource(asset) else { return Data() }
        let pieces = AsyncStream<Data> { out in
            let request = PHAssetResourceManager.default().requestData(for: resource, options: nil, dataReceivedHandler: { out.yield($0) },
                                                                       completionHandler: { _ in out.finish() })
            out.onTermination = { _ in PHAssetResourceManager.default().cancelDataRequest(request) }
        }
        var data = Data()
        for await piece in pieces {
            data.append(piece)
            if data.count >= bytes { break }
        }
        return data
    }

    /// Save a file into Photos as it is (a DNG stays a DNG). Returns the new asset's identifier.
    static func save(_ data: Data, uti: String) async throws -> String {
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = uti
            request.addResource(with: .photo, data: data, options: options)
            box.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw DecodeError.unreadable(String(localized: "照片没能存进相册")) }
        return id
    }

    /// The sharp one, or the quick one when it does not come (in iCloud only, and no network).
    static func thumbnail(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let all = AsyncStream<UIImage> { out in
            let request = thumbnails(asset, side: side, manager: .default()) { image, last in
                if let image { out.yield(image) }
                if last { out.finish() }
            }
            out.onTermination = { _ in PHImageManager.default().cancelImageRequest(request) }
        }
        var best: UIImage?
        for await image in all { best = image }
        return best
    }

    /// What Photos has of it on the phone, small. Waits for it: never on the main thread.
    static func small(_ asset: PHAsset, side: CGFloat) -> UIImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true        // with the quick format it answers nothing
        options.resizeMode = .fast
        var picture: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) {
            image, _ in picture = image
        }
        guard let picture, case let k = side / max(min(picture.size.width, picture.size.height), 1), k < 0.6 else { return picture }
        return picture.preparingThumbnail(of: CGSize(width: picture.size.width * k, height: picture.size.height * k))
    }

    /// A quick picture, a few frames later, then the sharp one, which may have to come from iCloud.
    static func thumbnails(_ asset: PHAsset, side: CGFloat, manager: PHImageManager,
                           take: @escaping (UIImage?, _ last: Bool) -> Void) -> PHImageRequestID {
        manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: quick) { image, info in
            take(image, (info?[PHImageResultIsDegradedKey] as? Bool) != true)
        }
    }

    private static var quick: PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return options
    }

    /// `thumbnails` of these will soon be asked for: Photos makes them ready, for the very same request only.
    static func expect(_ assets: [PHAsset], side: CGFloat, manager: PHCachingImageManager) {
        manager.stopCachingImagesForAllAssets()
        manager.startCachingImages(for: assets, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: quick)
    }
}
