import CryptoKit
import UIKit

enum PlanningSamples {
    static func backup(progress: @Sendable (Int, Int) async -> Void) async throws -> BackupReport {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("backup-sample-" + UUID().uuidString, isDirectory: true)
        let originals = folder.appendingPathComponent("Trip", isDirectory: true)
        try manager.createDirectory(at: originals, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let scenarios = ["DSC_0142.jpg", "DSC_0143.jpg", "DSC_0144.jpg", "IMG_0301.jpg", "IMG_0302.jpg"]
        let now = Date()
        let assets = scenarios.indices.map { index in
            PhotoAsset(id: "backup-sample-\(index)", created: now, modified: now, live: index == 3)
        }
        var sources: [String: BackupVerification.Original] = [:]
        for (index, name) in scenarios.enumerated() where index < 4 {
            let appearance = DemoCatalog.Appearance(scene: DemoCatalog.Scene.allCases[index], seed: UInt64(index + 100), screenshot: false)
            let image = DemoSceneRenderer.draw(appearance, size: CGSize(width: 320, height: 240))
            guard let bytes = image.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
            var digests = [SHA256.hash(data: bytes)]
            if index == 3 { digests.append(SHA256.hash(data: Data([0x4C, 0x50, 0x30, 0x31]))) }
            sources[assets[index].id] = .init(name: name, digests: digests)
            let backupName = index == 0 ? "coast-original.jpg" : name
            let backupBytes: Data
            if index == 2 {
                let replacement = DemoCatalog.Appearance(scene: .night, seed: 430, screenshot: false)
                guard let different = DemoSceneRenderer.draw(replacement, size: CGSize(width: 320, height: 240))
                    .jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
                backupBytes = different
            } else { backupBytes = bytes }
            try backupBytes.write(to: originals.appendingPathComponent(backupName), options: .atomic)
        }
        let report = try await BackupVerification.sample(folder: folder, assets: assets, originals: sources, progress: progress)
        let items = report.items.enumerated().map { index, item in
            guard item.name.isEmpty else { return item }
            return BackupReport.Item(asset: item.asset, name: scenarios[index], status: item.status, reason: item.reason)
        }
        return BackupReport(folder: folder, items: items, sample: true, incompleteFolder: report.incompleteFolder)
    }

    static func budget(target: Int64) -> ActivityBudget {
        let anchor = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-30 * 3_600)
        var photos: [PhotoAsset] = []
        var groups: [PhotoGroup] = []
        for activity in 0..<3 {
            for period in 0..<3 {
                for group in 0..<4 {
                    let offset = Double(activity * 18_000 + period * 1_800 + group * 80)
                    let shots = (0..<7).map { shot in
                        let date = anchor.addingTimeInterval(offset + Double(shot * 6))
                        let number = activity * 100 + period * 28 + group * 7 + shot
                        return PhotoAsset(id: "budget-sample-\(number)", created: date, modified: date,
                                          bytes: Int64(6_100_000 + number % 7 * 900_000),
                                          favorite: shot == 0 && group == 0)
                    }
                    photos.append(contentsOf: shots)
                    groups.append(PhotoGroup(assets: shots, bestID: shots[0].id))
                }
            }
        }
        return ActivityBudget.make(target: target, photos: photos, groups: groups, manuallyKept: [], basket: [])
    }
}
