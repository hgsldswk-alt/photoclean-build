import CryptoKit
import Foundation
import ImageIO

enum BackupFiles {
    struct Reading: Equatable, Sendable {
        struct Stamp: Equatable, Sendable {
            let size: Int
            let modified: Date
            let device: UInt64
            let inode: UInt64
        }
        let digest: SHA256.Digest
        let stamp: Stamp
    }

    struct Index {
        var files: [SHA256.Digest: [BackupReport.File]] = [:]
        var incomplete = false
    }

    private enum NodeKind: Equatable { case directory, package, file }

    private static let volumeKeys: Set<URLResourceKey> = [
        .volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRemovableKey
    ]
    private static var unsafe: CocoaError { CocoaError(.fileReadNoPermission) }

    static func checkFolder(_ folder: URL, sample: Bool = false) throws {
        guard folder.isFileURL else { throw unsafe }
        let canonical = folder.resolvingSymlinksInPath().standardizedFileURL
        if sample {
            let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
            guard canonical.pathComponents.starts(with: temporary.pathComponents),
                  canonical.pathComponents.count > temporary.pathComponents.count else { throw unsafe }
        }
        guard try nodeKind(folder, sample: sample) == .directory else { throw unsafe }
        if sample { return }
        let parts = canonical.pathComponents
        let mobile = Array(parts.dropFirst(parts.dropFirst().first == "private" ? 2 : 1))
        let localDocuments = mobile.starts(with: ["var", "mobile", "Containers", "Data", "Application"])
            && mobile.count >= 7 && UUID(uuidString: mobile[5]) != nil && mobile[6] == "Documents"
        let volume = try folder.resourceValues(forKeys: volumeKeys)
        let externalMount = parts.starts(with: ["/", "Volumes"]) || mobile.starts(with: ["var", "mnt"])
            || mobile.starts(with: ["var", "mobile", "Library", "LiveFiles"])
        let external = externalMount && (volume.volumeIsRemovable == true || volume.volumeIsInternal == false)
        guard volume.volumeIsLocal == true, localDocuments || external else { throw unsafe }
    }

    static func index(folder: URL, sample: Bool) throws -> Index {
        try checkFolder(folder, sample: sample)
        return try coordinated(folder) { root in
            try checkFolder(root, sample: sample)
            var index = Index()
            let prefix = root.standardizedFileURL.pathComponents
            guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [],
                                                               options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                               errorHandler: { _, _ in index.incomplete = true; return true })
            else { throw unsafe }
            for case let url as URL in entries {
                try Task.checkCancellation()
                do {
                    switch try nodeKind(url, sample: sample) {
                    case .directory: continue
                    case .package:
                        entries.skipDescendants()
                        continue
                    case .file: break
                    }
                    let relative = url.standardizedFileURL.pathComponents
                    guard relative.starts(with: prefix), relative.count > prefix.count else { throw unsafe }
                    let path = Array(relative.dropFirst(prefix.count))
                    let file = try checkedFile(folder: root, path: path, sample: sample)
                    let reading = try read(file, sample: sample)
                    index.files[reading.digest, default: []].append(.init(path: path, reading: reading))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    entries.skipDescendants()
                    index.incomplete = true
                }
            }
            return index
        }
    }

    static func reading(folder: URL, path: [String], sample: Bool = false) throws -> Reading {
        try checkFolder(folder, sample: sample)
        let file = try checkedFile(folder: folder, path: path, sample: sample)
        let reading = try coordinated(file) { coordinatedFile in
            guard try checkedFile(folder: folder, path: path, sample: sample).standardizedFileURL == coordinatedFile.standardizedFileURL else { throw unsafe }
            return try read(coordinatedFile, sample: sample)
        }
        try checkFolder(folder, sample: sample)
        return reading
    }

    static func stillIdentifier(folder: URL, path: [String], sample: Bool) throws -> String? {
        let file = try checkedFile(folder: folder, path: path, sample: sample)
        return try coordinated(file) { coordinatedFile in
            guard try checkedFile(folder: folder, path: path, sample: sample).standardizedFileURL == coordinatedFile.standardizedFileURL else { throw unsafe }
            guard let image = CGImageSourceCreateWithURL(coordinatedFile as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
                  let apple = properties[kCGImagePropertyMakerAppleDictionary as String] as? NSDictionary,
                  let identifier = (apple["17"] ?? apple[NSNumber(value: 17)]) as? String,
                  !identifier.isEmpty else { return nil }
            return identifier
        }
    }

    static func checkedFile(folder: URL, path: [String], sample: Bool) throws -> URL {
        guard !path.isEmpty else { throw unsafe }
        var file = folder
        for (index, component) in path.enumerated() {
            guard !component.isEmpty, component != ".", component != "..", !component.contains("/") else { throw unsafe }
            let isDirectory = index != path.count - 1
            file = file.appendingPathComponent(component, isDirectory: isDirectory)
            let expected: NodeKind = isDirectory ? .directory : .file
            guard try nodeKind(file, sample: sample) == expected else { throw unsafe }
        }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let destination = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard destination.starts(with: root), destination.count == root.count + path.count else { throw unsafe }
        return file
    }

    private static func nodeKind(_ url: URL, sample: Bool) throws -> NodeKind {
        let manager = FileManager.default
        let attributes = try manager.attributesOfItem(atPath: url.path)
        guard let type = attributes[.type] as? FileAttributeType,
              type == .typeDirectory || type == .typeRegular,
              !url.lastPathComponent.lowercased().hasSuffix(".icloud") else { throw unsafe }

        let fresh = URL(fileURLWithPath: url.path, isDirectory: type == .typeDirectory)
        let ubiquitous = try? fresh.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem
        guard ubiquitous == false || (ubiquitous == nil && sample && !manager.isUbiquitousItem(at: fresh)) else {
            throw unsafe
        }
        if type == .typeDirectory {
            return try fresh.resourceValues(forKeys: [.isPackageKey]).isPackage == true ? .package : .directory
        }
        return .file
    }

    private static func coordinated<T>(_ url: URL, read body: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { coordinatedURL in
            result = Result { try body(coordinatedURL) }
        }
        if let error { throw error }
        guard let result else { throw unsafe }
        return try result.get()
    }

    private static func stamp(_ url: URL) throws -> Reading.Stamp {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue > 0,
              let modified = attributes[.modificationDate] as? Date,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw unsafe }
        return Reading.Stamp(size: size.intValue, modified: modified, device: device.uint64Value, inode: inode.uint64Value)
    }

    private static func read(_ url: URL, sample: Bool) throws -> Reading {
        let before = try stamp(url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var count = 0
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
            count += bytes.count
            guard count <= before.size else { throw unsafe }
        }
        guard try nodeKind(url, sample: sample) == .file,
              count == before.size, try stamp(url) == before else { throw unsafe }
        return Reading(digest: hash.finalize(), stamp: before)
    }
}
