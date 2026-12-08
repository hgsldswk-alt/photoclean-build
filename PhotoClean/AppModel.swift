import SwiftUI
import UIKit
import WidgetKit
import StoreKit

enum Route: Hashable { case months, history, swipe(String), category(Category), albums, album(String, String), backupCheck, activityBudget }
enum Modal: Equatable { case review, celebration, share, paywall, settings, statistics, theme, widget(PremiumFeature) }

struct PremiumRequest {
    let feature: PremiumFeature
    let action: () -> Void
}

enum PlannedReview {
    case backup(URL, [BackupReport.Item])
    case budget(ActivityBudget, revision: Int)
}

@MainActor final class AppModel: ObservableObject {
    @Published var data: AppData
    @Published var assets: [PhotoAsset] = []
    @Published var months: [PhotoMonth] = []
    @Published var analysis = AnalysisResult()
    @Published var access: LibraryAccess = .notDetermined
    @Published var ready = false
    @Published var path: [Route] = []
    @Published var modal: Modal?
    @Published var message: String?
    @Published var fetching = false
    @Published var deleting = false
    @Published private(set) var recheckingDeletion = false
    @Published var cloudPrompt = false
    @Published var reminderPrompt = false
    @Published var receipt = CleanupReceipt()
    @Published var celebrationMonth = CalendarKey.month(Date())
    @Published var deviceFree: Int64 = 0
    @Published var deviceTotal: Int64 = 0
    @Published var scanError: String?
    @Published var readError = false
    @Published var premiumRequest: PremiumRequest?
    @Published private(set) var firstOfferVisible = false
    @Published private(set) var photoRevision = 0
    @Published private(set) var invalidBackupIDs: Set<String> = []
    @Published private(set) var backupStatus: [String: BackupReport.Status] = [:]
    @Published private(set) var reviewIncluded: Set<String> = []
    @Published private var plannedSelection: Set<String>?
    @Published private var libraryRefreshPending = false
    private var plannedReview: PlannedReview?
    @Published private var recentCutoff = CalendarKey.freeHistoryCutoff(at: Date())
    let library: any PhotoLibrary
    let purchases: PurchaseManager
    let demo: Bool
    let testing: Bool
    private(set) var ownChallengePasteboardChange: Int?
    private(set) var testPasteText: String?
    private let defaults: UserDefaults
    private let service: AnalysisService
    private var scan: Task<Void, Never>?
    private var fetchTask: Task<Void, Never>?
    private let changeRefresh = RefreshDebouncer()
    private var queuedRefresh = false
    private var scanPaused = false
    private var pendingAnalysis: [PhotoAsset]?
    private var scanToken = UUID()
    private var generation = UUID()
    private var started = false
    private let skipInitialPaywall: Bool
    private var paywallReturn: Modal?
    private var suppressReview = false
    @Published private(set) var legacyReviewPending = false
    private var cloudDeleteCount: Int?
    private var pendingLink: String?
    private var screenshotAssets: [PhotoAsset] = []
    private var videoAssets: [PhotoAsset] = []
    private var assetIndex: [String: PhotoAsset] = [:]
    private var widgetRefresh: Task<Void, Never>?
    var pro: Bool { data.entitlement.hasPro(at: Date()) }
    var theme: CleanupTheme { CleanupTheme(rawValue: data.theme) ?? .standard }
    var hasFullHistory: Bool { pro || path.contains(.history) }
    var visibleMonths: [PhotoMonth] {
        if hasFullHistory { return months }
        let earliestMonth = CalendarKey.month(recentCutoff)
        return months.prefix(while: { $0.id >= earliestMonth }).compactMap { month in
            let visible = month.id == earliestMonth ? month.assets.filter { $0.created >= recentCutoff } : month.assets
            return visible.isEmpty ? nil : PhotoMonth(id: month.id, assets: visible)
        }
    }
    var hasOlderPhotos: Bool { assets.last.map { $0.created < recentCutoff } ?? false }
    var remaining: Int { data.quota.remaining(at: Date(), pro: pro) }
    var canDeletePartial: Bool { paywallReturn == .review && remaining > 0 && remaining < reviewAssets.count }
    var partialDeleteCount: Int { data.quota.batchCount(selected: reviewAssets.count, at: Date(), pro: pro) }
    var basketAssets: [PhotoAsset] { assets.filter { data.basket.contains($0.id) } }
    var reviewAssets: [PhotoAsset] {
        guard let plannedSelection else { return basketAssets.filter { reviewDefaultSelected($0.id) } }
        return assets.filter { plannedSelection.contains($0.id) }
    }
    var reviewingPlan: Bool { plannedReview != nil }
    var backupChecked: Bool { !backupStatus.isEmpty }
    var reviewHeldAssets: [PhotoAsset] { plannedSelection == nil ? basketAssets.filter { !reviewDefaultSelected($0.id) } : [] }
    private func reviewDefaultSelected(_ id: String) -> Bool {
        !backupChecked || backupStatus[id] == .verified || reviewIncluded.contains(id)
    }
    func recordBackup(_ report: BackupReport) {
        guard !report.sample else { return }
        backupStatus = Dictionary(report.items.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        reviewIncluded = []
    }
    func includeInReview(_ id: String) { guard !deleting else { return }; reviewIncluded.insert(id) }
    var planningReady: Bool { access.readable && !fetching && !libraryRefreshPending && !readError && analysis.complete }
    var planningScope: [PhotoAsset] {
        pro ? assets : assets.filter { $0.created >= recentCutoff || $0.created == .distantPast }
    }
    var manuallyKept: Set<String> { Set(data.reviewed.values.joined()).subtracting(data.basket) }
    var reclaimable: [PhotoAsset] {
        let ids = Set(analysis.similar.flatMap { $0.selectedIDs }).union(analysis.duplicates.flatMap { $0.selectedIDs })
            .union(screenshotAssets.map(\.id)).union(videoAssets.map(\.id))
        return assets.filter { ids.contains($0.id) && (pro || $0.created >= recentCutoff) }
    }
    var latestMonth: PhotoMonth? {
        let visible = visibleMonths
        return visible.first { $0.reviewed(data.reviewed[$0.id] ?? []) < $0.assets.count } ?? visible.first
    }
    var celebrationKeptPhotos: [PhotoAsset] {
        let month = months.first { $0.id == celebrationMonth }
        return PhotoPresentation.kept(in: month, reviewed: data.reviewed[celebrationMonth] ?? [], basket: data.basket)
    }
    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    var challengeGoal: Int { data.challengeGoal ?? ChallengeCode.defaultGoal }
    var challengeInvitation: String { ChallengeCode.invitation(goal: challengeGoal, downloadURL: QRCode.downloadURL) }

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        demo = arguments.contains("-demo")
        let testing = demo && arguments.contains("-ui-testing")
        self.testing = testing
        skipInitialPaywall = arguments.contains("-skip-initial-paywall") || (demo && !(testing && arguments.contains("-show-initial-paywall")))
        defaults = demo ? (UserDefaults(suiteName: "photoclean.demo.v1") ?? .standard) : Store.defaults
        if demo && (arguments.contains("-reset") || !testing) { defaults.removeObject(forKey: Store.key) }
        var initial = (try? Store.load(from: defaults)) ?? AppData()
        if let raw = defaults.data(forKey: Store.key), (try? JSONDecoder().decode(AppData.self, from: raw)) == nil {
            defaults.set(raw, forKey: Store.key + ".unreadable-backup")
        }
        if demo {
            if !arguments.contains("-onboarding") { initial.onboarded = true }
            initial.cloudWarningShown = true; initial.reminderOffered = true
            initial.entitlement.purchasedPro = arguments.contains("-demo-pro")
            if arguments.contains("-demo-legacy") {
                initial.entitlement = Entitlement(proStartedAt: Date(), trialDays: Entitlement.legacyTrialDays)
                initial.introPaywallPending = false
            }
            if let index = arguments.firstIndex(of: "-quota-left"), arguments.indices.contains(index + 1), let left = Int(arguments[index + 1]) {
                initial.quota.used[CalendarKey.day(Date())] = max(0, Quota.freeDailyLimit - max(0, left))
            }
        }
        data = initial
        library = demo ? DemoLibrary(denied: arguments.contains("-denied")) : PhotoKitLibrary()
        purchases = PurchaseManager(demo: demo); service = AnalysisService(demo: demo)
        if testing {
            if !arguments.contains("-keep-clipboard") { UIPasteboard.general.items = [] }
            if let encoded = ProcessInfo.processInfo.environment["PHOTOCLEAN_UI_TEST_PASTE_BASE64"],
               let bytes = Data(base64Encoded: encoded) {
                testPasteText = String(data: bytes, encoding: .utf8)
            }
        }
        library.onChange = { [weak self] in self?.libraryChanged() }
        purchases.onEntitlement = { [weak self] pro, legacy in
            guard let self else { return }
            var entitlement = self.data.entitlement
            entitlement.purchasedPro = pro
            if let legacy { entitlement.restoreLegacyAccess(purchasedAt: legacy) }
            guard entitlement != self.data.entitlement else { return }
            self.data.entitlement = entitlement
            self.persist()
            if self.pro && self.modal == .paywall { self.dismissPaywall() }
            if !self.pro { self.disableAdvancedRemindersIfNeeded() }
        }
    }
    func copyChallengeText(_ text: String) {
        UIPasteboard.general.string = text
        ownChallengePasteboardChange = UIPasteboard.general.changeCount
    }
    func importChallenge(goal: Int) {
        guard ChallengeCode.goalRange.contains(goal), data.challengeGoal != goal else { return }
        data.challengeGoal = goal
        persist()
    }
    deinit { scan?.cancel(); fetchTask?.cancel(); widgetRefresh?.cancel() }
    func start() async {
        guard !started else { return }; started = true
        access = await library.authorization()
        if !Launch.freePeriod { data.entitlement.startLegacyAccessIfNeeded(at: Date()) }
        if data.introPaywallPending && !skipInitialPaywall && !Launch.isFree { await purchases.start() }
        else { Task { await purchases.start() } }
        if data.onboarded && access.readable { offerInitialPaywall() }
        disableAdvancedRemindersIfNeeded()
        ready = true; persist(); updateDiskSpace()
        refresh()
    }
    func begin() async {
        access = await library.requestAuthorization()
        if access.readable { offerInitialPaywall() }
        data.onboarded = true; persist(); refresh()
    }
    func becameActive() async {
        let cutoff = CalendarKey.freeHistoryCutoff(at: Date())
        if cutoff != recentCutoff { recentCutoff = cutoff }
        let next = await library.authorization()
        if next != access {
            access = next
            if ready && next.readable && data.onboarded { offerInitialPaywall() }
            refresh()
        }
        disableAdvancedRemindersIfNeeded()
        updateDiskSpace()
    }
    private func offerInitialPaywall() {
        guard !skipInitialPaywall, !Launch.isFree, data.introPaywallPending else { return }
        let shouldOffer = data.shouldOfferPremiumOnboarding && modal == nil
        data.introPaywallPending = false
        persist()
        guard shouldOffer else { return }
        firstOfferVisible = true
        showPaywall()
    }
    private func libraryChanged() {
        guard !deleting else { return }
        libraryRefreshPending = true
        photoRevision += 1
        changeRefresh.schedule { [weak self] in
            guard let self else { return }
            guard !self.deleting else { return }
            if self.fetching { self.queuedRefresh = true }
            else { self.refresh() }
        }
    }
    func refresh() {
        guard !deleting else { return }
        guard data.onboarded, access.readable else {
            fetchTask?.cancel(); scan?.cancel(); scan = nil; pendingAnalysis = nil
            generation = UUID(); scanToken = UUID()
            assets = []; assetIndex = [:]; months = []; screenshotAssets = []; videoAssets = []; analysis = AnalysisResult(); fetching = false; return
        }
        if fetching { queuedRefresh = true; return }
        generation = UUID()
        let token = generation; fetching = true; readError = false
        libraryRefreshPending = false
        if !scanPaused { scanError = nil }
        fetchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == token, self.queuedRefresh {
                    self.queuedRefresh = false
                    self.libraryChanged()
                }
            }
            do {
                let photos = try await self.library.fetch { [weak self] batch in
                    guard let self, self.generation == token else { return }
                    await self.setAssets(batch, generation: token)
                    guard self.generation == token, !Task.isCancelled else { return }
                    self.startAnalysis(batch)
                }
                guard !Task.isCancelled, self.generation == token else { return }
                await self.setAssets(photos, generation: token)
                guard !Task.isCancelled, self.generation == token else { return }
                self.fetching = false
                let valid = Set(photos.map(\.id)); self.data.basket.formIntersection(valid)
                self.updateWidgetSnapshot(); self.persist(); self.updateDiskSpace()
                self.startAnalysis(photos)
                self.applyLaunchRoute()
                if let month = self.pendingLink { self.pendingLink = nil; self.openMonth(month) }
            } catch is CancellationError { }
            catch {
                guard self.generation == token else { return }
                self.fetching = false; self.readError = true; self.message = L.t("读取相册失败，请重试。"); self.suppressReview = true
            }
        }
    }
    private func setAssets(_ photos: [PhotoAsset], generation token: UUID) async {
        let index = await Task.detached(priority: .userInitiated) {
            (AnalysisCore.months(photos), AnalysisCore.screenshots(photos), AnalysisCore.largeVideos(photos), Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) }))
        }.value
        guard generation == token, !Task.isCancelled else { return }
        if assets != photos { photoRevision += 1 }
        assets = photos; months = index.0; screenshotAssets = index.1; videoAssets = index.2
        assetIndex = index.3; analysis = analysis.restricted(to: assetIndex)
    }
    private func startAnalysis(_ photos: [PhotoAsset]) {
        guard !scanPaused else { return }
        if scan != nil { pendingAnalysis = photos; return }
        let token = UUID(); scanToken = token
        analysis.complete = false
        scan = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.service.run(assets: photos, library: self.library, demo: self.demo, refreshPending: { [weak self] in self?.pendingAnalysis != nil }) { [weak self] result in
                    guard let self, self.scanToken == token else { return }
                    var current = result.restricted(to: self.assetIndex)
                    if self.pendingAnalysis != nil { current.complete = false }
                    self.analysis = current
                }
            } catch is CancellationError { }
            catch { if self.scanToken == token { self.scanError = L.t("分析暂时中断，已完成的进度已保存。") } }
            guard self.scanToken == token else { return }
            self.scan = nil
            if let latest = self.pendingAnalysis {
                self.pendingAnalysis = nil; self.startAnalysis(latest)
            }
        }
    }
    func toggleScan() {
        if scanError != nil { scanPaused = false; scanError = nil; startAnalysis(assets) }
        else {
            scanPaused = true
            scan?.cancel(); scan = nil; scanToken = UUID(); pendingAnalysis = nil
            scanError = L.t("分析已暂停，稍后可继续。")
        }
    }
    func categoryPreview(_ category: Category) -> [PhotoAsset] {
        if category == .similar { return Array((categoryGroups(category).first?.assets ?? []).prefix(3)) }
        if category == .duplicates {
            return PhotoPresentation.groupPreview(categoryGroups(category), avoiding: categoryGroups(.similar).first?.assets.first, demo: demo)
        }
        return Array(categoryAssets(category).prefix(3))
    }
    func categoryGroups(_ category: Category) -> [PhotoGroup] {
        let groups = category == .similar ? analysis.similar : analysis.duplicates
        if pro { return groups }
        return groups.compactMap { group in
            let visible = group.assets.filter { $0.created >= recentCutoff }
            guard visible.count > 1, let first = visible.first else { return nil }
            let best = visible.contains { $0.id == group.bestID } ? group.bestID : first.id
            return PhotoGroup(assets: visible, bestID: best)
        }
    }
    func categoryAssets(_ category: Category) -> [PhotoAsset] {
        switch category {
        case .screenshots: return pro ? screenshotAssets : screenshotAssets.filter { $0.created >= recentCutoff }
        case .videos: return pro ? videoAssets : videoAssets.filter { $0.created >= recentCutoff }
        case .similar, .duplicates: return unique(categoryGroups(category).flatMap(\.assets))
        }
    }
    func openCategory(_ category: Category) {
        guard let feature = category.premiumFeature else { path.append(.category(category)); return }
        requestPremium(feature) { self.path.append(.category(category)) }
    }
    func albumAssets(_ identifiers: [String]) -> [PhotoAsset] { identifiers.compactMap { assetIndex[$0] } }
    private func unique(_ photos: [PhotoAsset]) -> [PhotoAsset] { var seen = Set<String>(); return photos.filter { seen.insert($0.id).inserted } }
    func toggleBasket(_ id: String) {
        guard !deleting else { return }
        if data.basket.contains(id) { data.basket.remove(id) } else { data.basket.insert(id) }; persist()
    }
    func addToBasket(_ ids: Set<String>) { guard !deleting else { return }; data.basket.formUnion(ids); persist() }
    func resetBackupInvalidations() { invalidBackupIDs = [] }
    func reviewBackup(report: BackupReport, ids: Set<String>) async {
        guard !report.sample, !deleting, modal == nil, access.readable, !fetching else { return }
        let items = report.items.filter { ids.contains($0.id) && $0.status == .verified && !invalidBackupIDs.contains($0.id) }
        guard !items.isEmpty else { return }
        let valid = await BackupVerification.recheck(folder: report.folder, items: items)
        guard !Task.isCancelled, !deleting, modal == nil, path.last == .backupCheck, access.readable else { return }
        let accessible = Set(planningScope.map(\.id))
        let accepted = items.filter { valid.contains($0.id) && accessible.contains($0.id) }
        invalidBackupIDs.formUnion(Set(items.map(\.id)).subtracting(accepted.map(\.id)))
        guard !accepted.isEmpty else { message = L.t("备份或照片已变化，请重新核对。"); return }
        plannedReview = .backup(report.folder, accepted)
        plannedSelection = Set(accepted.map(\.id))
        modal = .review
        if accepted.count != items.count { message = L.t("已移出无法再次核对的项目。") }
    }
    func reviewBudget(_ plan: ActivityBudget, revision: Int) {
        guard !deleting, modal == nil, planningReady, !plan.candidates.isEmpty else { return }
        guard revision == photoRevision, budgetIsCurrent(plan) else { message = L.t("图库已变化，请重新生成预算。"); return }
        plannedReview = .budget(plan, revision: revision)
        plannedSelection = Set(plan.candidates.map(\.id))
        modal = .review
    }
    private func budgetIsCurrent(_ plan: ActivityBudget) -> Bool {
        let protected = plan.candidates + plan.witnesses
        let kept = manuallyKept
        guard protected.allSatisfy({ assetIndex[$0.id]?.cacheKey == $0.cacheKey && !data.basket.contains($0.id) }),
              plan.candidates.allSatisfy({ !kept.contains($0.id) }),
              pro || protected.allSatisfy({ $0.created >= recentCutoff }) else { return false }
        if let photoKit = library as? PhotoKitLibrary { return photoKit.unchanged(protected) }
        return demo
    }
    func removeReviewItem(_ id: String) {
        guard !deleting else { return }
        if plannedSelection != nil { plannedSelection?.remove(id) }
        else if reviewIncluded.contains(id) { reviewIncluded.remove(id) }
        else { toggleBasket(id) }
    }
    func mark(_ photo: PhotoAsset, month: String, delete: Bool) {
        data.reviewed[month, default: []].insert(photo.id)
        if delete { data.basket.insert(photo.id) } else { data.basket.remove(photo.id) }
        updateWidgetSnapshot(); persist()
    }
    func undo(_ photo: PhotoAsset, month: String, wasBasket: Bool) {
        data.reviewed[month, default: []].remove(photo.id)
        if wasBasket { data.basket.insert(photo.id) } else { data.basket.remove(photo.id) }
        updateWidgetSnapshot(); persist()
    }
    func openMonth(_ key: String) {
        guard CalendarKey.monthDate(key) != nil else { return }
        if pro || key == CalendarKey.month(Date()) || visibleMonths.contains(where: { $0.id == key }) { path = [.months, .swipe(key)] }
        else { requestPremium(.history) { self.path = [.history, .swipe(key)] } }
    }
    func handleURL(_ url: URL) {
        if url.scheme == "photoclean", url.host == "widget" || url.host == "widget-preview",
           let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "feature" })?.value,
           let feature = PremiumFeature(rawValue: id), PremiumFeature.widgetFeatures.contains(feature) {
            if url.host == "widget-preview", data.widgetPreviews.removeValue(forKey: id) != nil {
                persist()
                openMonth(CalendarKey.month(Date()))
            } else if pro {
                openMonth(CalendarKey.month(Date()))
            } else {
                requestPremium(feature, consumeOnConfirm: false) { self.showWidget(feature) }
            }
            return
        }
        guard url.scheme == "photoclean", url.host == "swipe",
              let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "month" })?.value,
              CalendarKey.monthDate(key) != nil else { return }
        if months.isEmpty { pendingLink = key } else { openMonth(key) }
    }
    func showPaywall() {
        guard modal != .paywall else { return }
        paywallReturn = modal; modal = .paywall; suppressReview = true
    }
    func dismissPaywall() {
        modal = paywallReturn
        paywallReturn = nil
        firstOfferVisible = false
    }
    func dismissModal() {
        switch modal {
        case .paywall: dismissPaywall()
        case .celebration, .share: finishCelebration()
        case .statistics, .theme, .widget: modal = .settings
        case .review: finishPlannedReview(); modal = nil
        default: modal = nil
        }
    }
    private func finishPlannedReview() {
        plannedReview = nil
        plannedSelection = nil
    }
    func requestPremium(_ feature: PremiumFeature, consumeOnConfirm: Bool = true, action: @escaping () -> Void) {
        switch data.premiumAccess(feature, at: Date()) {
        case .included: action()
        case .availableOnce:
            premiumRequest = PremiumRequest(feature: feature) { [weak self] in
                guard let self else { return }
                if consumeOnConfirm { self.recordPremiumUse(feature) }
                action()
            }
        case .locked: showPaywall()
        }
    }
    func recordPremiumUse(_ feature: PremiumFeature) {
        data.recordPremiumUse(feature, at: Date())
        persist()
    }
    func showWidget(_ feature: PremiumFeature) {
        if !pro {
            let bytes = feature == .widgetStyle ? data.stats.total.bytes : data.stats.monthly[data.widgetMonth]?.bytes ?? 0
            data.widgetPreviews[feature.rawValue] = WidgetPreview(photoCount: data.widgetNewCount,
                                                                unreviewedCount: data.widgetUnreviewed, bytes: bytes)
            recordPremiumUse(feature)
        }
        modal = .widget(feature)
    }
    func setTheme(_ theme: CleanupTheme) {
        data.theme = theme.rawValue
        if theme != .standard { recordPremiumUse(.theme) }
        else { persist() }
        modal = .settings
    }
    func deleteRemaining() async {
        guard canDeletePartial else { return }
        paywallReturn = nil; modal = .review
        await attemptDelete(limitTo: partialDeleteCount)
    }
    func attemptDelete(limitTo maximum: Int? = nil) async {
        guard !deleting else { return }
        let quotaDay = Date(), quotaCalendar = Calendar.current
        let basket = reviewAssets
        let count = maximum.map { data.quota.batchCount(selected: min($0, basket.count), at: quotaDay, pro: pro, calendar: quotaCalendar) } ?? basket.count
        let photos = Array(basket.prefix(count))
        guard !photos.isEmpty else { if !basket.isEmpty { showPaywall() }; return }
        guard data.quota.permits(photos.count, at: quotaDay, pro: pro, calendar: quotaCalendar) else { showPaywall(); return }
        guard data.cloudWarningShown else { cloudDeleteCount = maximum; cloudPrompt = true; return }
        deleting = true
        defer {
            recheckingDeletion = false
            deleting = false
            refresh()
        }
        let before = Bytes.total(assets)
        do {
            switch plannedReview {
            case .backup(let folder, let items):
                recheckingDeletion = true
                let selected = Set(photos.map(\.id))
                let valid = await BackupVerification.recheck(folder: folder, items: items.filter { selected.contains($0.id) })
                let invalid = selected.subtracting(valid.intersection(planningScope.map(\.id)))
                if !invalid.isEmpty {
                    invalidBackupIDs.formUnion(invalid)
                    plannedSelection?.subtract(invalid)
                    message = L.t("已移出无法再次核对的项目。")
                    return
                }
            case .budget(let plan, let revision):
                guard !fetching, !libraryRefreshPending, revision == photoRevision, budgetIsCurrent(plan) else {
                    plannedSelection = []
                    message = L.t("图库已变化，请重新生成预算。")
                    return
                }
            case nil: break
            }
            recheckingDeletion = false
            fetchTask?.cancel(); generation = UUID(); fetching = false; queuedRefresh = false
            let success: Bool
            if reviewingPlan, let photoKit = library as? PhotoKitLibrary {
                success = try await photoKit.delete(photos, requireUnchanged: true)
            } else {
                success = try await library.delete(photos)
            }
            guard success else { return }
            let now = Date(), ids = Set(photos.map(\.id))
            if let route = path.last, case .swipe(let month) = route { celebrationMonth = month }
            else if let first = photos.first { celebrationMonth = CalendarKey.month(first.created) }
            else { celebrationMonth = CalendarKey.month(now) }
            data.quota.record(count: photos.count, success: true, at: quotaDay, calendar: quotaCalendar)
            let milestones = data.stats.record(photos, at: now)
            data.basket.subtract(ids)
            finishPlannedReview()
            receipt = CleanupReceipt(count: photos.count, bytes: Bytes.total(photos), approximate: photos.contains(where: \.approximate), date: now, before: before, milestones: milestones)
            await setAssets(assets.filter { !ids.contains($0.id) }, generation: generation)
            updateWidgetSnapshot(); persist()
            CoreReview.shared.record(at: now)
            modal = .celebration
        } catch {
            suppressReview = true
            message = L.t("删除未完成，待删除照片和额度已保留。请重试。")
        }
    }
    func acceptCloudWarning() async {
        data.cloudWarningShown = true; persist()
        let count = cloudDeleteCount; cloudDeleteCount = nil
        await attemptDelete(limitTo: count)
    }
    func finishCelebration() {
        modal = nil; path = []
        legacyReviewPending = !demo && ReviewGate.eligible(stats: data.stats, firstOpen: data.firstOpen, now: Date(), version: version,
            reviewedVersion: data.reviewedVersion, afterPaywallOrError: suppressReview)
        if !legacyReviewPending && !data.reminderOffered && !demo {
            data.reminderOffered = true; persist(); reminderPrompt = true
        }
        suppressReview = false
    }
    var reviewWindowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }

    func requestCleanupReview() -> Bool {
        guard let scene = reviewWindowScene else { return false }
        SKStoreReviewController.requestReview(in: scene)
        legacyReviewPending = false
        data.reviewedVersion = version
        persist()
        return true
    }

    func setReminder(_ enabled: Bool) async {
        if demo { data.reminderEnabled = enabled; persist(); return }
        data.reminderEnabled = await ReminderScheduler.setEnabled(enabled, lastMonthCount: lastMonthPhotoCount)
        if enabled && !data.reminderEnabled { message = L.t("提醒未开启，请在系统设置中允许通知后重试。") }
        persist()
    }
    func setAdvancedReminders() async {
        let included = pro
        let enabled = !data.advancedRemindersEnabled
        let scheduled = if demo { true } else {
            await ReminderScheduler.setAdvanced(enabled, repeating: included)
        }
        guard scheduled else { message = L.t("提醒未开启，请在系统设置中允许通知后重试。"); return }
        if included { data.advancedRemindersEnabled = enabled; persist() }
        else { recordPremiumUse(.reminders) }
    }
    private var lastMonthPhotoCount: Int {
        let previous = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
        return months.first { $0.id == CalendarKey.month(previous) }?.assets.count ?? 0
    }
    private func disableAdvancedRemindersIfNeeded() {
        guard !pro, data.advancedRemindersEnabled else { return }
        data.advancedRemindersEnabled = false
        if !demo { ReminderScheduler.cancelAdvanced() }
        persist()
    }
    func persist() {
        do {
            try Store.save(data, to: defaults)
            if !demo {
                widgetRefresh?.cancel()
                widgetRefresh = Task {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
        catch { message = L.t("保存失败，请保留当前页面并重试。") }
    }
    private func updateWidgetSnapshot() {
        let key = CalendarKey.month(Date()), month = months.first { $0.id == key }
        data.widgetMonth = key; data.widgetNewCount = month?.assets.count ?? 0
        data.widgetUnreviewed = (month?.assets.count ?? 0) - (month?.reviewed(data.reviewed[key] ?? []) ?? 0)
    }
    private func updateDiskSpace() {
        if demo { deviceFree = 23_400_000_000; deviceTotal = 128_000_000_000; return }
        Task.detached {
            let url = URL(fileURLWithPath: NSHomeDirectory())
            let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
            let free = values?.volumeAvailableCapacityForImportantUsage ?? 0, total = Int64(values?.volumeTotalCapacity ?? 0)
            await MainActor.run { [weak self] in self?.deviceFree = free; self?.deviceTotal = total }
        }
    }
    private var launchRouteApplied = false
    private func applyLaunchRoute() {
        guard demo, !launchRouteApplied else { return }; launchRouteApplied = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-months") { path = [.months] }
        if args.contains("-month-complete"), let month = months.first {
            data.reviewed[month.id] = Set(month.assets.map(\.id))
        }
        if args.contains("-swipe"), let month = latestMonth { path = [.swipe(month.id)] }
        if args.contains("-similar") { path = [.category(.similar)] }
        if args.contains("-review") { data.basket = Set(assets.filter { !$0.isVideo }.prefix(12).map(\.id)); persist(); modal = .review }
        if args.contains("-celebrate") {
            celebrationMonth = CalendarKey.month(Date())
            let monthPhotos = months.first { $0.id == celebrationMonth }?.assets ?? []
            let kept = PhotoPresentation.samples(monthPhotos, limit: 5)
            data.reviewed[celebrationMonth, default: []].formUnion(kept.map(\.id))
            data.basket.subtract(kept.map(\.id))
            receipt = CleanupReceipt(count: 128, bytes: 1_480_000_000, date: Date(), before: 9_800_000_000, milestones: ["gb-1"])
            modal = args.contains("-share") ? .share : .celebration
        }
        if args.contains("-paywall") { showPaywall() }
        if args.contains("-settings") { modal = .settings }
    }
}
