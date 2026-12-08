import Foundation

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30
    var purchasedPro: Bool
    var proStartedAt: Date?
    var trialDays: Int

    init(purchasedPro: Bool = false, proStartedAt: Date? = nil, trialDays: Int = 0) {
        self.purchasedPro = purchasedPro
        self.proStartedAt = proStartedAt
        self.trialDays = trialDays
    }

    enum CodingKeys: String, CodingKey { case purchasedPro, proStartedAt, trialDays }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        purchasedPro = try values.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        proStartedAt = try values.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialDays = max(0, try values.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays)
    }

    var trialEnd: Date? { proStartedAt?.addingTimeInterval(Double(trialDays) * 86400) }

    mutating func startLegacyAccessIfNeeded(at now: Date) {
        if trialDays > 0 && proStartedAt == nil { proStartedAt = now }
    }

    mutating func restoreLegacyAccess(purchasedAt: Date) {
        guard trialDays == 0 || proStartedAt == nil else { return }
        trialDays = Self.legacyTrialDays
        proStartedAt = purchasedAt
    }

    func hasPro(at now: Date) -> Bool {
        if Launch.isFree || purchasedPro { return true }
        guard trialDays > 0 else { return false }
        return trialEnd.map { now < $0 } ?? true
    }

    func remainingDays(at now: Date) -> Int? {
        guard !Launch.isFree, !purchasedPro, trialDays > 0 else { return nil }
        guard let trialEnd else { return trialDays }
        let left = ceil(trialEnd.timeIntervalSince(now) / 86400)
        return Int(min(Double(trialDays), max(0, left)))
    }
}

enum PremiumFeature: String {
    case history, similar, duplicates, videos, albums, statistics, export, theme, reminders
    case widgetMedium, widgetLarge, widgetStyle, widgetLockScreen

    static let widgetFeatures: [Self] = [.widgetMedium, .widgetLarge, .widgetStyle, .widgetLockScreen]
}

struct WidgetPreview: Codable {
    let photoCount: Int
    let unreviewedCount: Int
    let bytes: Int64
}

enum CleanupTheme: String, CaseIterable, Identifiable {
    case standard, forest, ocean, terracotta
    var id: String { rawValue }
}

enum PremiumAccess: Equatable { case included, availableOnce, locked }

extension AppData {
    func premiumAccess(_ feature: PremiumFeature, at now: Date) -> PremiumAccess {
        if entitlement.hasPro(at: now) { return .included }
        return usedPremiumFeatures.contains(feature.rawValue) ? .locked : .availableOnce
    }

    mutating func recordPremiumUse(_ feature: PremiumFeature, at now: Date) {
        if premiumAccess(feature, at: now) == .availableOnce { usedPremiumFeatures.insert(feature.rawValue) }
    }

    var shouldOfferPremiumOnboarding: Bool { introPaywallPending && entitlement.trialDays == 0 && !entitlement.purchasedPro }
}
