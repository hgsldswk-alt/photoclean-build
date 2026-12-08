import XCTest

final class LaunchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    func testPaidBuild() { XCTAssertFalse(Launch.freePeriod); XCTAssertFalse(Launch.isFree) }
    func testLegacySaveWithoutTrialDaysKeepsThirtyDaysFromOriginalStart() throws {
        let value = now.timeIntervalSinceReferenceDate
        let old = Data("{\"purchasedPro\":false,\"proStartedAt\":\(value)}".utf8)
        var entitlement = try JSONDecoder().decode(Entitlement.self, from: old)
        let end = now.addingTimeInterval(30 * 86400)
        entitlement.startLegacyAccessIfNeeded(at: now.addingTimeInterval(86400))
        XCTAssertEqual(entitlement.trialDays, 30)
        XCTAssertEqual(entitlement.trialEnd, end)
        XCTAssertEqual(entitlement.remainingDays(at: end.addingTimeInterval(-1)), 1)
        XCTAssertTrue(entitlement.hasPro(at: end.addingTimeInterval(-1)))
        XCTAssertFalse(entitlement.hasPro(at: end))
        XCTAssertEqual(entitlement.remainingDays(at: end), 0)
    }
    func testPurchasedAlwaysPro() {
        let entitlement = Entitlement(purchasedPro: true)
        XCTAssertTrue(entitlement.hasPro(at: now.addingTimeInterval(400 * 86400)))
        XCTAssertNil(entitlement.remainingDays(at: now))
    }
    func testNewInstallIsFreeImmediatelyAndStaysFreeAfterRelaunch() throws {
        var data = AppData()
        data.entitlement.startLegacyAccessIfNeeded(at: now)
        XCTAssertEqual(data.entitlement.trialDays, 0)
        XCTAssertNil(data.entitlement.trialEnd)
        XCTAssertFalse(data.entitlement.hasPro(at: now))
        XCTAssertTrue(data.shouldOfferPremiumOnboarding)
        data.introPaywallPending = false
        let reopened = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(data))
        XCTAssertFalse(reopened.shouldOfferPremiumOnboarding)
        XCTAssertFalse(reopened.entitlement.hasPro(at: now.addingTimeInterval(86400)))
        XCTAssertTrue(reopened.quota.permits(5, at: now, pro: reopened.entitlement.hasPro(at: now)))
        XCTAssertFalse(reopened.quota.permits(6, at: now, pro: reopened.entitlement.hasPro(at: now)))
    }
    func testPrePaidReleaseSaveStartsItsOriginalAccessOnlyOnce() throws {
        let raw = Data(#"{"onboarded":true,"entitlement":{"purchasedPro":false}}"#.utf8)
        var data = try JSONDecoder().decode(AppData.self, from: raw)
        XCTAssertFalse(data.shouldOfferPremiumOnboarding)
        XCTAssertNil(data.entitlement.proStartedAt)
        XCTAssertTrue(data.entitlement.hasPro(at: now))
        data.entitlement.startLegacyAccessIfNeeded(at: now)
        data.entitlement.startLegacyAccessIfNeeded(at: now.addingTimeInterval(86400))
        XCTAssertEqual(data.entitlement.proStartedAt, now)
        XCTAssertEqual(data.entitlement.remainingDays(at: now), 30)
    }
    func testRestoringLegacyTransactionUsesOriginalDateAndNeverRestartsAccess() {
        var entitlement = Entitlement()
        let original = now.addingTimeInterval(-31 * 86400)
        entitlement.restoreLegacyAccess(purchasedAt: original)
        entitlement.restoreLegacyAccess(purchasedAt: now)
        XCTAssertEqual(entitlement.proStartedAt, original)
        XCTAssertFalse(entitlement.hasPro(at: now))
    }
    func testRestoringAnOlderTransactionDoesNotShortenAnExistingAccessPeriod() {
        var entitlement = Entitlement(proStartedAt: now, trialDays: Entitlement.legacyTrialDays)
        entitlement.restoreLegacyAccess(purchasedAt: now.addingTimeInterval(-31 * 86400))
        XCTAssertEqual(entitlement.remainingDays(at: now), 30)
    }
    func testSingleUseIsLocalPerFeatureAndPurchasesDoNotConsumeIt() throws {
        var data = AppData()
        XCTAssertEqual(data.premiumAccess(.export, at: now), .availableOnce)
        data.recordPremiumUse(.export, at: now)
        data.entitlement.purchasedPro = true
        XCTAssertFalse(data.shouldOfferPremiumOnboarding)
        XCTAssertEqual(data.premiumAccess(.export, at: now), .included)
        data.recordPremiumUse(.statistics, at: now)
        data.entitlement.purchasedPro = false
        let restored = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(restored.premiumAccess(.export, at: now), .locked)
        XCTAssertEqual(restored.premiumAccess(.statistics, at: now), .availableOnce)
        XCTAssertEqual(restored.premiumAccess(.widgetLockScreen, at: now), .availableOnce)
    }
}
