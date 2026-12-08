import SwiftUI
import UIKit

@main @MainActor struct PhotoCleanApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup { RootView().environmentObject(model).environmentObject(model.purchases).tint(Palette.accent) }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack(path: $model.path) {
            Group {
                if !model.ready { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.background) }
                else if model.access == .denied || model.access == .restricted { DeniedView() }
                else if model.firstOfferVisible || !model.data.onboarded || model.access == .notDetermined { OnboardingView() }
                else { HomeView() }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .months, .history: MonthsView()
                case .swipe(let month): SwipeView(month: month)
                case .category(let category): CategoryView(category: category)
                case .albums: AlbumsView()
                case .album(let id, let title): AlbumSwipeView(id: id, title: title)
                case .backupCheck: BackupCheckView()
                case .activityBudget: ActivityBudgetView()
                }
            }
        }
        .environment(\.cleanupTheme, model.theme)
        .tint(model.theme == .standard ? Palette.accent : model.theme.color)
        .foregroundStyle(Palette.ink)
        .sheet(isPresented: Binding(get: { model.modal != nil }, set: { if !$0 { model.dismissModal() } })) { ModalHost() }
        .modifier(PremiumPrompt(inSheet: false))
        .alert(L.t("提示"), isPresented: Binding(get: { model.message != nil && model.modal == nil }, set: { if !$0 { model.message = nil } })) {
            Button(L.t("知道了")) { model.message = nil }.accessibilityIdentifier("dismissMessage")
        } message: { Text(model.message ?? "") }
        .confirmationDialog(L.t("每月提醒整理一次？"), isPresented: $model.reminderPrompt, titleVisibility: .visible) {
            Button(L.t("开启每月提醒")) { Task { await model.setReminder(true) } }.accessibilityIdentifier("enableReminderOffer")
            Button(L.t("以后再说"), role: .cancel) {}.accessibilityIdentifier("laterReminder")
        } message: { Text(L.t("每月 1 日 20:00 提醒，随时可关闭。")) }
        .reviewAfterCoreAction(when: reviewHome, alreadyRequested: model.data.reviewedVersion == model.version) { model.requestCleanupReview() }
        .task(id: reviewHome && model.legacyReviewPending && phase == .active) {
            guard reviewHome, model.legacyReviewPending, phase == .active else { return }
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            guard !Task.isCancelled, reviewHome, model.data.reviewedVersion != model.version else { return }
            CoreReview.shared.attemptIfPerformed { model.requestCleanupReview() }
        }
        .task { await model.start() }
        .onChange(of: phase) { _, next in if next == .active { Task { await model.becameActive() } } }
        .onOpenURL { model.handleURL($0) }
    }
    private var reviewHome: Bool {
        model.ready && model.modal == nil && model.path.isEmpty && !model.demo && !model.deleting && !model.purchases.busy
            && !model.reminderPrompt && !model.cloudPrompt && model.message == nil && model.scanError == nil
            && !model.readError && model.reviewWindowScene != nil
    }
}

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Image(systemName: "rectangle.stack").font(.system(size: 64, weight: .ultraLight)).padding(.top, 60)
                Text(L.t("留下喜欢的，给手机一点空间。")).font(.system(size: 34, weight: .bold))
                Text(L.t("先核对备份原件，也可以按活动规划腾出的空间。请授权访问要整理的照片。"))
                Label(L.t("照片只在手机里处理，不上传。"), systemImage: "lock.shield")
                Label(L.t("删除后可在系统「最近删除」中恢复。"), systemImage: "arrow.uturn.backward")
                Button(L.t("开始整理")) { Task { await model.begin() } }.buttonStyle(SolidButton()).accessibilityIdentifier("startCleaning")
                Text(Launch.isFree ? L.t("没有广告，所有功能免费使用。") : L.t("无广告。买断一次，永久使用；免费也能每天整理。"))
                    .font(.footnote).foregroundStyle(Palette.sub)
            }.padding(28)
        }.background(Palette.background).navigationTitle(L.t("相册清理"))
    }
}

struct DeniedView: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 20) {
                        PhotoStackIllustration(locked: true).frame(maxWidth: .infinity).padding(.vertical, 10)
                        Text(L.t("允许访问相册，才能开始整理。")).font(.title2.bold())
                        Text(L.t("照片只在手机里处理。你可以允许全部访问，也可以只选择部分照片。"))
                            .foregroundStyle(Palette.sub)
                        Button(L.t("去设置打开")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.buttonStyle(SolidButton()).accessibilityIdentifier("openPhotoSettings")
                    }.panel()
                }.padding(24).frame(minHeight: geometry.size.height)
            }
        }.background(Palette.background).navigationTitle(L.t("相册清理"))
    }
}

struct ModalHost: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button {
                    model.dismissModal()
                } label: {
                    Image(systemName: "xmark").font(.subheadline.bold()).frame(width: 36, height: 36)
                        .background(Palette.line, in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L.t("关闭")).accessibilityIdentifier("closeSheet").disabled(model.deleting)
            }.padding(.horizontal, 20).padding(.top, 8)
            Divider().overlay(Palette.line)
            Group {
                switch model.modal {
                case .review: ReviewView()
                case .celebration: CelebrationView()
                case .share: SharingView()
                case .paywall: PaywallView()
                case .settings: SettingsView()
                case .statistics: CleanupStatisticsView()
                case .theme: CleanupThemeView()
                case .widget(let feature): WidgetShowcaseView(feature: feature)
                case nil: Color.clear
                }
            }
        }.background(Palette.background).foregroundStyle(Palette.ink)
        .environment(\.cleanupTheme, model.theme)
        .modifier(PremiumPrompt(inSheet: true))
        .interactiveDismissDisabled(model.deleting || requiresExplicitClose)
        .alert(L.t("提示"), isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button(L.t("知道了")) { model.message = nil }.accessibilityIdentifier("dismissMessage")
        } message: { Text(model.message ?? "") }
    }
    private var title: String {
        switch model.modal {
        case .review: return L.t("确认待删除")
        case .celebration: return L.t("整理完成")
        case .share: return L.t("分享这份清爽")
        case .paywall: return L.t("解锁高级版")
        case .settings: return L.t("设置")
        case .statistics: return L.t("整理统计")
        case .theme: return L.t("主题配色")
        case .widget: return L.t("小组件预览")
        case nil: return ""
        }
    }
    private var requiresExplicitClose: Bool {
        switch model.modal {
        case .paywall, .statistics, .theme, .widget: return true
        default: return false
        }
    }
}

private struct PremiumPrompt: ViewModifier {
    @EnvironmentObject private var model: AppModel
    let inSheet: Bool

    func body(content: Content) -> some View {
        content.alert(L.t("高级功能可免费体验 1 次"), isPresented: Binding(
            get: { model.premiumRequest != nil && (model.modal != nil) == inSheet },
            set: { if !$0 { model.premiumRequest = nil } }
        ), presenting: model.premiumRequest) { request in
            Button(L.t("现在体验")) {
                model.premiumRequest = nil
                request.action()
            }.accessibilityIdentifier("confirmPremiumUse")
            Button(L.t("取消"), role: .cancel) { model.premiumRequest = nil }
        } message: { request in
            Text(request.feature.title)
        }
    }
}
