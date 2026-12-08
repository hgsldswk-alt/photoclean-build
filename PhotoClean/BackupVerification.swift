import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import Photos

struct BackupReport: Sendable {
    enum Status: Hashable, Sendable { case verified, unmatched, unavailable }
    enum Reason: Equatable, Sendable { case original, pair, folder, changed }
    struct File: Sendable {
        let path: [String]
        let reading: BackupFiles.Reading
        var digest: SHA256.Digest { reading.digest }
        var relativePath: String { path.joined(separator: "/") }
    }
    struct Component: Identifiable, Sendable {
        enum Kind: Hashable, Sendable { case still, movie }
        let kind: Kind
        let file: File?
        var id: Kind { kind }
    }
    struct Item: Identifiable, Sendable {
        var id: String { asset.id }
        let asset: PhotoAsset
        let name: String
        let status: Status
        var files: [File] = []
        var components: [Component] = []
        var reason: Reason?

        var invalidated: Self {
            Self(asset: asset, name: name, status: .unavailable, reason: .changed)
        }
    }
    let folder: URL
    let items: [Item]
    let sample: Bool
    let incompleteFolder: Bool
}

enum BackupVerification {
    struct Original: Sendable {
        let name: String
        let digests: [SHA256.Digest]
    }
    private enum Problem: Error { case unsupported, unavailable, pair }

    static func scan(folder: URL, assets: [PhotoAsset], progress: @Sendable (Int, Int) async -> Void) async throws -> BackupReport {
        guard folder.startAccessingSecurityScopedResource() else { throw Problem.unsupported }
        defer { folder.stopAccessingSecurityScopedResource() }
        return try await compare(folder: folder, assets: assets, sample: false, progress: progress, original: readOriginal)
    }

    static func recheck(folder: URL, items: [BackupReport.Item]) async -> Set<String> {
        guard folder.startAccessingSecurityScopedResource() else { return [] }
        defer { folder.stopAccessingSecurityScopedResource() }
        guard (try? BackupFiles.checkFolder(folder)) != nil else { return [] }
        var valid = Set<String>()
        for item in items {
            guard !Task.isCancelled else { return [] }
            guard item.status == .verified,
                  let original = try? await readOriginal(item.asset),
                  original.digests == item.files.map(\.digest) else { continue }
            var allReadable = true
            for file in item.files {
                guard let reading = try? BackupFiles.reading(folder: folder, path: file.path),
                      reading == file.reading else { allReadable = false; break }
            }
            if allReadable { valid.insert(item.id) }
        }
        return valid
    }

    static func sample(folder: URL, assets: [PhotoAsset], originals: [String: Original],
                       progress: @Sendable (Int, Int) async -> Void) async throws -> BackupReport {
        try await compare(folder: folder, assets: assets, sample: true, progress: progress) { asset in
            guard let original = originals[asset.id] else { throw Problem.unavailable }
            return original
        }
    }

    private static func compare(folder: URL, assets: [PhotoAsset], sample: Bool,
                                progress: @Sendable (Int, Int) async -> Void,
                                original: (PhotoAsset) async throws -> Original) async throws -> BackupReport {
        let index = try BackupFiles.index(folder: folder, sample: sample)
        var items: [BackupReport.Item] = []
        await progress(0, assets.count)
        for asset in assets {
            try Task.checkCancellation()
            let item: BackupReport.Item
            do {
                let source = try await original(asset)
                let matches = source.digests.map { index.files[$0] ?? [] }
                func currentMatch(_ files: [BackupReport.File]) -> BackupReport.File? {
                    files.first { (try? BackupFiles.reading(folder: folder, path: $0.path, sample: sample)) == $0.reading }
                }
                if asset.live {
                    let still = matches.first.flatMap(currentMatch)
                    let movie = matches.count == 2 ? currentMatch(matches[1]) : nil
                    var paired = false
                    if let still, let movie { paired = (try? await pairMatches(still, movie, in: folder, sample: sample)) == true }
                    item = BackupReport.Item(asset: asset, name: source.name, status: paired ? .verified : .unavailable,
                                             files: paired ? [still, movie].compactMap { $0 } : [],
                                             components: [.init(kind: .still, file: still), .init(kind: .movie, file: movie)],
                                             reason: paired ? nil : .pair)
                } else if matches.count == 1, !matches[0].isEmpty {
                    let file = currentMatch(matches[0])
                    item = BackupReport.Item(asset: asset, name: source.name, status: file == nil ? .unavailable : .verified,
                                             files: file.map { [$0] } ?? [], reason: file == nil ? .changed : nil)
                } else {
                    item = BackupReport.Item(asset: asset, name: source.name, status: index.incomplete ? .unavailable : .unmatched,
                                             reason: index.incomplete ? .folder : nil)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                item = BackupReport.Item(asset: asset, name: sample ? "" : originalName(asset), status: .unavailable, reason: .original)
            }
            items.append(item)
            if items.count.isMultiple(of: 16) || items.count == assets.count { await progress(items.count, assets.count) }
        }
        try Task.checkCancellation()
        try BackupFiles.checkFolder(folder, sample: sample)
        return BackupReport(folder: folder, items: items, sample: sample, incompleteFolder: index.incomplete)
    }

    private static func originalName(_ asset: PhotoAsset) -> String {
        guard let source = PHAsset.fetchAssets(withLocalIdentifiers: [asset.id], options: nil).firstObject else { return "" }
        return PHAssetResource.assetResources(for: source).first?.originalFilename ?? ""
    }

    private static func readOriginal(_ asset: PhotoAsset) async throws -> Original {
        guard let source = PHAsset.fetchAssets(withLocalIdentifiers: [asset.id], options: nil).firstObject,
              matches(asset, source: source) else { throw Problem.unavailable }
        let resources = PHAssetResource.assetResources(for: source)
        let required: [PHAssetResourceType]
        switch (source.mediaType, asset.live) {
        case (.image, false): required = [.photo]
        case (.image, true): required = [.photo, .pairedVideo]
        case (.video, false): required = [.video]
        default: throw Problem.unsupported
        }
        let ordered = required.compactMap { type in resources.first { $0.type == type } }
        guard ordered.count == required.count, resources.count == required.count,
              let first = ordered.first else { throw Problem.unsupported }
        var hashes: [SHA256.Digest] = []
        for resource in ordered { hashes.append(try await resourceDigest(resource)) }
        guard let current = PHAsset.fetchAssets(withLocalIdentifiers: [asset.id], options: nil).firstObject,
              matches(asset, source: current) else { throw Problem.unavailable }
        return Original(name: first.originalFilename, digests: hashes)
    }

    static func matches(_ asset: PhotoAsset, source: PHAsset) -> Bool {
        asset.id == source.localIdentifier && asset.created == (source.creationDate ?? .distantPast)
            && asset.modified == (source.modificationDate ?? source.creationDate ?? .distantPast)
            && asset.favorite == source.isFavorite && asset.isVideo == (source.mediaType == .video)
            && asset.live == source.mediaSubtypes.contains(.photoLive)
    }

    private static func resourceDigest(_ resource: PHAssetResource) async throws -> SHA256.Digest {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let manager = PHAssetResourceManager.default()
        let request = ResourceHashRequest(manager: manager)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard request.bind(continuation) else { return }
                let id = manager.requestData(for: resource, options: options) { bytes in
                    request.append(bytes)
                } completionHandler: { error in
                    request.finish(error)
                }
                request.setID(id)
            }
        } onCancel: {
            request.cancel()
        }
    }

    private static func pairMatches(_ photo: BackupReport.File, _ movie: BackupReport.File,
                                    in folder: URL, sample: Bool) async throws -> Bool {
        guard let stillID = try BackupFiles.stillIdentifier(folder: folder, path: photo.path, sample: sample) else { return false }
        let movieURL = try BackupFiles.checkedFile(folder: folder, path: movie.path, sample: sample)
        let metadata = try await AVURLAsset(url: movieURL).loadMetadata(for: .quickTimeMetadata)
        let identifiers = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: AVMetadataIdentifier.quickTimeMetadataContentIdentifier)
        guard identifiers.count == 1, let identifier = identifiers.first else { return false }
        let value: String? = try await identifier.load(AVAsyncProperty<AVMetadataItem, String?>.stringValue)
        guard value == stillID else { return false }
        return try BackupFiles.reading(folder: folder, path: photo.path, sample: sample) == photo.reading
            && BackupFiles.reading(folder: folder, path: movie.path, sample: sample) == movie.reading
    }
}

private final class ResourceHashRequest: @unchecked Sendable {
    private let lock = NSLock()
    private let manager: PHAssetResourceManager
    private var continuation: CheckedContinuation<SHA256.Digest, Error>?
    private var id: PHAssetResourceDataRequestID?
    private var cancelled = false
    private var hasher = SHA256()
    private var readBytes = false

    init(manager: PHAssetResourceManager) { self.manager = manager }

    func bind(_ continuation: CheckedContinuation<SHA256.Digest, Error>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { continuation.resume(throwing: CancellationError()); return false }
        self.continuation = continuation
        return true
    }

    func setID(_ id: PHAssetResourceDataRequestID) {
        lock.lock()
        self.id = id
        let stop = cancelled
        lock.unlock()
        if stop { manager.cancelDataRequest(id) }
    }

    func append(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        hasher.update(data: data)
        readBytes = readBytes || !data.isEmpty
    }

    func finish(_ error: Error?) {
        lock.lock()
        let current = continuation
        continuation = nil
        let digest = readBytes ? hasher.finalize() : nil
        lock.unlock()
        if let error { current?.resume(throwing: error) }
        else if let digest { current?.resume(returning: digest) }
        else { current?.resume(throwing: CocoaError(.fileReadCorruptFile)) }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = continuation
        continuation = nil
        let requestID = id
        lock.unlock()
        current?.resume(throwing: CancellationError())
        if let requestID { manager.cancelDataRequest(requestID) }
    }
}
