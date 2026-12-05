import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var purchases: PurchaseManager
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero
                if model.canDeletePartial || model.remaining == 0 {
                    Text(L.f("今日还可免费删除 %@ 张。其余照片会保留在待删除中。", model.remaining.formatted()))
                        .font(.footnote).foregroundStyle(Palette.sub).accessibilityIdentifier("quotaExplanation")
                }
                VStack(spacing: 15) {
                    PremiumFeatureRow(symbol: "sparkles", color: .blue, title: L.t("不限量智能整理"),
                        detail: L.t("快速找出相似照片、重复照片和大视频，一次清理更多。"))
                    PremiumFeatureRow(symbol: "rectangle.stack", color: .teal, title: L.t("完整历史与相簿"),
                        detail: L.t("翻看全部月份，也可以从自己的相簿开始。"))
                    PremiumFeatureRow(symbol: "chart.bar.xaxis", color: .orange, title: L.t("整理统计与导出"),
                        detail: L.t("查看每月腾出的空间，把整理报告存为 CSV。"))
                    PremiumFeatureRow(symbol: "square.grid.2x2", color: .blue, title: L.t("更多小组件与主题"),
                        detail: L.t("定制主屏幕和锁屏，在喜欢的配色里整理。"))
                    PremiumFeatureRow(symbol: "bell.badge", color: .teal, title: L.t("提前多次提醒"),
                        detail: L.t("月底前收到提醒，轻松保持相册清爽。"))
                }.panel()
                comparison
                if typeSize.isAccessibilitySize { purchaseControls }
            }.frame(maxWidth: 580).padding(20).frame(maxWidth: .infinity)
        }.accessibilityIdentifier("paywall")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typeSize.isAccessibilitySize { purchaseControls }
        }
    }

    private var hero: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { heroText; Spacer(minLength: 0); PhotoStackIllustration() }
            VStack(alignment: .leading, spacing: 4) { PhotoStackIllustration(); heroText }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Palette.primary, Color(red: 0.29, green: 0.42, blue: 0.59)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 4)
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L.t("一次买断 · 永久使用"), systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.87))
            Text(L.t("给整个相册腾空间")).font(.title2.bold()).foregroundStyle(.white)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var purchaseControls: some View {
        VStack(spacing: 8) {
            if let error = purchases.error { Text(error).font(.caption).foregroundStyle(Palette.sub) }
            if let note = purchases.note { Text(note).font(.caption).foregroundStyle(Palette.sub) }
            Button {
                Task {
                    if purchases.productLoadFailed { await purchases.loadProduct() }
                    else { await purchases.buy() }
                }
            } label: {
                HStack(spacing: 10) {
                    if purchases.busy || (purchases.product == nil && !purchases.productLoadFailed && !model.demo) {
                        ProgressView().tint(.white).controlSize(.small).accessibilityHidden(true)
                    } else { Image(systemName: "lock.open.fill") }
                    Text(purchaseTitle)
                }.multilineTextAlignment(.center)
            }.buttonStyle(SolidButton()).disabled(purchases.busy || purchases.loadingProduct)
                .accessibilityIdentifier(purchases.productLoadFailed ? "retryProduct" : "buyPro")
            Text(L.t("一次买断 · 永久使用")).font(.caption.weight(.semibold))
            Text(L.t("无订阅、无广告")).font(.caption).foregroundStyle(Palette.sub)
            if model.canDeletePartial {
                Button(L.f("先删除前 %@ 张", model.partialDeleteCount.formatted())) { Task { await model.deleteRemaining() } }
                    .buttonStyle(QuietButton()).disabled(purchases.busy || model.deleting).accessibilityIdentifier("deleteRemainingQuota")
            }
            ViewThatFits(in: .horizontal) {
                HStack { continueFree; Spacer(minLength: 14); restore }
                VStack(spacing: 0) { continueFree; restore }
            }.font(.footnote.weight(.semibold))
        }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 6)
            .frame(maxWidth: 580).frame(maxWidth: .infinity).background(Palette.background)
    }

    private var continueFree: some View {
        Button(L.t("继续用免费版")) { model.dismissPaywall() }.accessibilityIdentifier("tomorrow")
            .frame(minHeight: 44)
    }

    private var restore: some View {
        Button(L.t("恢复购买")) { Task { await purchases.restore() } }
            .disabled(purchases.busy).accessibilityIdentifier("restorePurchases").frame(minHeight: 44)
    }

    private var purchaseTitle: String {
        if let product = purchases.product { return L.f("一次买断 %@", product.displayPrice) }
        if purchases.productLoadFailed { return L.t("重新加载价格") }
        return L.t("一次买断")
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 12) {
            GridRow {
                Text(L.t("功能"))
                Text(L.t("免费版"))
                Text(L.t("高级版")).foregroundStyle(Palette.accent)
            }.fontWeight(.bold)
            Divider()
            comparisonRow(L.t("每天删除"), L.f("%@ 张", Quota.freeDailyLimit.formatted()), L.t("不限张数"))
            comparisonRow(L.t("照片范围"), L.t("仅近期"), L.t("完整历史"))
            comparisonRow(L.t("小组件"), L.t("默认小号"), L.t("全部样式"))
            comparisonRow(L.t("提醒"), L.t("每月提醒"), L.t("提前多次"))
        }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).panel()
            .accessibilityIdentifier("planComparison")
    }

    private func comparisonRow(_ title: String, _ free: String, _ pro: String) -> some View {
        GridRow {
            Text(title).fontWeight(.semibold)
            Text(free).foregroundStyle(Palette.sub)
            Text(pro).fontWeight(.semibold)
        }
    }
}

struct PremiumFeatureRow: View {
    let symbol: String
    let color: Color
    let title: String
    var detail: String? = nil
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .foregroundStyle(color).frame(width: 40, height: 40)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Palette.sub) }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let trailing { Image(systemName: trailing).font(.caption.weight(.semibold)).foregroundStyle(Palette.sub).accessibilityHidden(true) }
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }
}
