import CryptoKit
import XCTest

final class PlanningTests: XCTestCase {

    func testActivityRangeLabelIsShortAcrossMidnight() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let en = Locale(identifier: "en_US")
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 23))!
        let end = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 0, minute: 4))!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8))!
        let label = ActivityBudget.rangeLabel(start, end, now: now, calendar: cal, locale: en)
        XCTAssertFalse(label.contains("2026"), label)
        XCTAssertFalse(label.contains("Dec 7"), label)
        XCTAssertTrue(label.hasPrefix("Dec 6"), label)
        XCTAssertLessThanOrEqual(label.count, 30, label)
        let far = ActivityBudget.rangeLabel(start, end.addingTimeInterval(3 * 86_400), now: now, calendar: cal, locale: en)
        XCTAssertTrue(far.contains("Dec 10"), far)
        let lastYear = ActivityBudget.rangeLabel(start, end, now: now.addingTimeInterval(400 * 86_400), calendar: cal, locale: en)
        XCTAssertTrue(lastYear.contains("2026"), lastYear)
    }

    func testBackupScenarioHashesRenamesAndRejectsMismatchesAndIncompletePairs() async throws {
        let report = try await PlanningSamples.backup { _, _ in }
        XCTAssertTrue(report.sample)
        XCTAssertEqual(report.items.map(\.status), [.verified, .verified, .unmatched, .unavailable, .unavailable])
        XCTAssertEqual(report.items.first?.files.first?.relativePath, "Trip/coast-original.jpg")
        XCTAssertEqual(report.items[3].reason, .pair)
        XCTAssertNotNil(report.items[3].components.first?.file)
        XCTAssertNil(report.items[3].components.last?.file)
        XCTAssertEqual(report.items[4].reason, .original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: report.folder.path))
    }

    func testHashReadRejectsSymlinksAndDetectsReplacementOfTheSameSize() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("original")
        let original = Data(repeating: 7, count: 1_100_000)
        try original.write(to: file)
        let reading = try BackupFiles.reading(folder: folder, path: ["original"], sample: true)
        XCTAssertEqual(reading.digest, SHA256.hash(data: original))
        try Data(repeating: 8, count: original.count).write(to: file, options: .atomic)
        XCTAssertNotEqual(try BackupFiles.reading(folder: folder, path: ["original"], sample: true).digest, reading.digest)
        let replaced = try BackupFiles.reading(folder: folder, path: ["original"], sample: true)
        try Data(repeating: 8, count: original.count).write(to: file, options: .atomic)
        let replacedAgain = try BackupFiles.reading(folder: folder, path: ["original"], sample: true)
        XCTAssertEqual(replaced.digest, replacedAgain.digest)
        XCTAssertNotEqual(replaced.stamp, replacedAgain.stamp)
        let symlink = folder.appendingPathComponent("link")
        try manager.createSymbolicLink(at: symlink, withDestinationURL: file)
        XCTAssertThrowsError(try BackupFiles.reading(folder: folder, path: ["link"], sample: true))
        XCTAssertThrowsError(try BackupFiles.reading(folder: folder, path: ["..", "original"], sample: true))
        try original.write(to: folder.appendingPathComponent("original.ICLOUD"))
        XCTAssertThrowsError(try BackupFiles.reading(folder: folder, path: ["original.ICLOUD"], sample: true))
    }

    func testBudgetKeepsCoverageAndGroupAnchorAndStopsAtGoal() {
        let anchor = photo("anchor", 0)
        let largest = photo("largest", 60, 900)
        let smaller = photo("smaller", 90, 300)
        let favorited = photo("favorite", 110, 2_000, favorite: true)
        let manual = photo("manual", 120, 1_500)
        let live = photo("live", 150, 1_500, live: true)
        let lonePeriod = photo("new-period", 1_800, 1_000)
        let nextActivity = photo("new-activity", 12_600, 1_100)
        let undated = PhotoAsset(id: "undated", created: .distantPast, modified: .distantPast, bytes: 9_000)
        let photos = [anchor, largest, smaller, favorited, manual, live, lonePeriod, nextActivity, undated]
        let group = PhotoGroup(assets: photos, bestID: anchor.id)
        let plan = ActivityBudget.make(target: 800, photos: photos + [largest], groups: [group, group], manuallyKept: [manual.id], basket: [])
        XCTAssertEqual(plan.candidates.map(\.id), [largest.id])
        XCTAssertEqual(plan.planned, 900)
        XCTAssertEqual(plan.gap, 0)
        XCTAssertEqual(plan.activities.count, 2)
        XCTAssertEqual(plan.activities.last?.periods.count, 2)
        XCTAssertEqual(plan.undatedCount, 1)
        XCTAssertTrue(plan.witnesses.contains { $0.id == anchor.id })
        XCTAssertTrue(plan.activities.flatMap(\.periods).allSatisfy { !$0.kept.isEmpty })
    }

    func testBudgetCountsEstimatedSavingsSeparatelyAndRejectsExistingBasketAnchor() {
        let anchor = photo("anchor", 0)
        let measured = photo("measured", 60, 60)
        let estimated = photo("estimated", 100, 300, approximate: true)
        let photos = [anchor, measured, estimated]
        let group = PhotoGroup(assets: photos, bestID: anchor.id)
        let partial = ActivityBudget.make(target: 500, photos: photos, groups: [group], manuallyKept: [], basket: [])
        XCTAssertEqual(partial.candidates.map(\.id), [measured.id, estimated.id])
        XCTAssertEqual(partial.measured, 60)
        XCTAssertEqual(partial.gap, 140)
        XCTAssertTrue(partial.isEstimated)
        XCTAssertTrue(ActivityBudget.make(target: 500, photos: photos, groups: [group], manuallyKept: [],
                                          basket: [anchor.id]).candidates.isEmpty)
    }

    func testBudgetDoesNotTreatATransitiveVisionMatchAsADirectMatchToAnchor() {
        let a = photo("a", 0, favorite: true)
        let b = photo("b", 100)
        let c = photo("c", 200)
        let result = AnalysisCore.classify([a, b, c]) { lhs, rhs in
            Set([lhs.id, rhs.id]) == Set([a.id, c.id]) ? 0.2 : 0.02
        }
        XCTAssertEqual(result.duplicates.first?.assets.count, 3)
        XCTAssertEqual(result.budgetGroups.first?.assets.map(\.id), [a.id, b.id])
        let stale = AnalysisResult(budgetGroups: result.budgetGroups).restricted(to: [b.id: b, c.id: c])
        XCTAssertTrue(stale.budgetGroups.isEmpty)
    }

    private func photo(_ id: String, _ offset: TimeInterval, _ bytes: Int64 = 100, favorite: Bool = false,
                       live: Bool = false, approximate: Bool = false) -> PhotoAsset {
        let date = Date(timeIntervalSince1970: 1_790_000_000 + offset)
        return PhotoAsset(id: id, created: date, modified: date, bytes: bytes, approximate: approximate, favorite: favorite, live: live)
    }
}
