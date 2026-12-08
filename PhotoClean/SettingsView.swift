import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var purchases: PurchaseManager
    @Environment(\.openURL) private var openURL
    @State private var activity = false
    @State private var copied = false
    @State private var shareRequested = false
    @State private var exportDocument: CleanupReport?
    @State private var exportPresented = false
    @State private var schedulingReminder = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !Launch.isFree { planCard }
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(L.t("每月提醒"), isOn: Binding(get: { model.data.reminderEnabled }, set: { value in
                        updateReminder { await model.setReminder(value) }
                    })).disabled(schedulingReminder).accessibilityIdentifier("monthlyReminder")
                    Text(L.t("每月 1 日 20:00 提醒，随时可关闭。")).font(.footnote).foregroundStyle(Palette.sub)
                    hairline
                    premiumRow(.reminders, symbol: "bell.badge", color: .teal, id: "advancedReminders",
                               detail: model.data.advancedRemindersEnabled ? L.t("已开启 · 点按关闭") : L.t("每月 25 日和 28 日 20:00 提醒。"),
                               consumeOnConfirm: false) {
                        updateReminder { await model.setAdvancedReminders() }
                    }.disabled(schedulingReminder)
                }.panel()
                VStack(spacing: 12) {
                    premiumRow(.statistics, symbol: "chart.bar.xaxis", color: .blue, id: "openStatistics") { model.modal = .statistics }
                    hairline
                    premiumRow(.export, symbol: "square.and.arrow.up", color: .teal, id: "exportReport", consumeOnConfirm: false) {
                        exportDocument = CleanupReport(stats: model.data.stats)
                        exportPresented = true
                    }
                    hairline
                    premiumRow(.theme, symbol: "paintpalette", color: .orange, id: "openThemes", consumeOnConfirm: false) { model.modal = .theme }
                    if model.theme != .standard {
                        Button(L.t("恢复默认配色")) { model.setTheme(.standard) }.font(.footnote)
                    }
                }.panel()
                VStack(alignment: .leading, spacing: 12) {
                    Text(L.t("小组件")).font(.headline)
                    Text(L.t("在主屏幕添加「相册清理」，默认小号可以直接使用。")).font(.footnote).foregroundStyle(Palette.sub)
                    ForEach(PremiumFeature.widgetFeatures, id: \.self) { feature in
                        hairline
                        premiumRow(feature, symbol: feature.widgetSymbol, color: .blue, id: feature.rawValue, consumeOnConfirm: false) {
                            model.showWidget(feature)
                        }
                    }
                }.panel()
                VStack(alignment: .leading, spacing: 14) {
                    Text(L.t("怎么找回误删")).font(.headline)
                    Text(L.t("误删了？去「照片」的「最近删除」恢复。"))
                    hairline
                    Text(L.t("去「最近删除」清空后，才会立即释放空间。"))
                }.font(.subheadline).panel()
                VStack(alignment: .leading, spacing: 14) {
                    Text(L.t("隐私说明")).font(.headline)
                    Text(L.t("照片与分析结果只在本机处理，不收集数据，不使用分析服务，不上传照片。浏览 iCloud 照片由系统下载预览；购买由 App Store 处理。"))
                    hairline
                    Text(L.t("语言跟随系统，可在系统设置中更改。"))
                }.font(.subheadline).panel()
                VStack(alignment: .leading, spacing: 18) {
                    Button {
                        model.copyChallengeText(model.challengeInvitation)
                        copied = true
                    } label: {
                        Text(L.t("邀请朋友一起清理")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                        .accessibilityIdentifier("inviteFriend")
                    if copied { Text(L.t("邀请文案已复制")).font(.caption).foregroundStyle(Palette.sub) }
                    hairline
                    Button {
                        if model.testing { shareRequested = true }
                        else { activity = true }
                    } label: {
                        Text(L.t("推荐给朋友")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.accessibilityIdentifier("shareApp")
                    if shareRequested {
                        Text(L.t("分享已请求")).font(.caption).foregroundStyle(Palette.sub)
                            .accessibilityIdentifier("share.requested")
                    }
                    hairline
                    Button {
                        if let url = QRCode.downloadURL, let review = URL(string: url.absoluteString + "?action=write-review") { openURL(review) }
                        else { model.message = L.t("上架后即可在 App Store 评分。") }
                    } label: {
                        Text(L.t("为我们评分")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.accessibilityIdentifier("rateApp")
                }.frame(maxWidth: .infinity, alignment: .leading).panel()
                Text(L.f("版本 %@", model.version)).font(.footnote).foregroundStyle(Palette.sub)
                    .frame(maxWidth: .infinity).padding(.vertical, 12).accessibilityIdentifier("appVersion")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
        }.accessibilityIdentifier("settingsPage")
            .sheet(isPresented: $activity) { ShareActivity(items: [model.challengeInvitation]) }
            .fileExporter(isPresented: $exportPresented, document: exportDocument, contentType: .commaSeparatedText,
                          defaultFilename: "PhotoClean-Report.csv") { result in
                if case .success = result { model.recordPremiumUse(.export) }
                else { model.message = L.t("报告未保存，可以重试。") }
                exportDocument = nil
            }
    }
    private var planCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.data.entitlement.purchasedPro {
                PremiumFeatureRow(symbol: "checkmark.seal.fill", color: .teal, title: L.t("已买断，永久使用"))
            } else {
                Button { model.showPaywall() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L.t("解锁高级版")).font(.title2.bold())
                            Text(L.t("不限量整理 · 一次买断")).font(.footnote)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true)
                    }.foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [Palette.primary, Color(red: 0.28, green: 0.41, blue: 0.57)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain).accessibilityIdentifier("settingsPro")
                if let days = model.data.entitlement.remainingDays(at: Date()), days > 0 {
                    Text(L.f("高级功能还剩 %@ 天", days.formatted())).font(.footnote).foregroundStyle(Palette.sub)
                }
            }
            Button { Task { await purchases.restore() } } label: {
                PremiumFeatureRow(symbol: "arrow.clockwise", color: .blue, title: L.t("恢复购买"), trailing: "chevron.right")
            }.buttonStyle(.plain).disabled(purchases.busy).accessibilityIdentifier("settingsRestore")
            if let error = purchases.error { Text(error).font(.footnote).foregroundStyle(Palette.sub) }
            if let note = purchases.note { Text(note).font(.footnote).foregroundStyle(Palette.sub) }
        }.panel()
    }
    private func premiumRow(_ feature: PremiumFeature, symbol: String, color: Color, id: String, detail: String? = nil,
                            consumeOnConfirm: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            model.requestPremium(feature, consumeOnConfirm: consumeOnConfirm, action: action)
        } label: {
            PremiumFeatureRow(symbol: symbol, color: color, title: feature.title, detail: detail,
                              trailing: model.pro ? "chevron.right" : "lock")
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
    private func updateReminder(_ action: @escaping () async -> Void) {
        guard !schedulingReminder else { return }
        schedulingReminder = true
        Task { await action(); schedulingReminder = false }
    }
    private var hairline: some View { Rectangle().fill(Palette.line).frame(height: 0.5).accessibilityHidden(true) }
}
