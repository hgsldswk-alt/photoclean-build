import SwiftUI
import WidgetKit

struct CleanupEntry: TimelineEntry {
    let date: Date
    let data: AppData
}

struct CleanupProvider: TimelineProvider {
    func placeholder(in context: Context) -> CleanupEntry {
        var data = AppData(); data.entitlement.purchasedPro = true; data.widgetNewCount = 386; data.widgetUnreviewed = 224
        return CleanupEntry(date: Date(), data: data)
    }
    func getSnapshot(in context: Context, completion: @escaping (CleanupEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : CleanupEntry(date: Date(), data: (try? Store.load()) ?? AppData()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CleanupEntry>) -> Void) {
        let now = Date(), data = (try? Store.load()) ?? AppData()
        let next = now.addingTimeInterval(3600)
        var entries = [CleanupEntry(date: now, data: data)]
        if data.entitlement.trialDays > 0, !data.entitlement.purchasedPro,
           let end = data.entitlement.trialEnd, end > now, end <= next {
            entries.append(CleanupEntry(date: end, data: data))
        }
        completion(Timeline(entries: entries, policy: .after(next)))
    }
}

struct CleanupWidgetView: View {
    let entry: CleanupEntry
    var storageStyle = false
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    private var key: String { CalendarKey.month(entry.date) }
    private var current: Bool { entry.data.widgetMonth == key }
    private var count: Int { preview?.photoCount ?? (current ? entry.data.widgetNewCount : 0) }
    private var unseen: Int { preview?.unreviewedCount ?? (current ? entry.data.widgetUnreviewed : 0) }
    private var ink: Color { Color(red: 34/255, green: 48/255, blue: 74/255) }
    private var pro: Bool { entry.data.entitlement.hasPro(at: entry.date) }
    private var feature: PremiumFeature? {
        if storageStyle { return .widgetStyle }
        switch family {
        case .systemMedium: return .widgetMedium
        case .systemLarge: return .widgetLarge
        case .accessoryRectangular: return .widgetLockScreen
        default: return nil
        }
    }
    private var preview: WidgetPreview? {
        guard !pro, let feature else { return nil }
        return entry.data.widgetPreviews[feature.rawValue]
    }
    private var available: Bool { pro || feature == nil || preview != nil }
    private var launchURL: URL? {
        guard !pro, let feature else { return URL(string: "photoclean://swipe?month=" + key) }
        let host = preview == nil ? "widget" : "widget-preview"
        return URL(string: "photoclean://\(host)?feature=\(feature.rawValue)")
    }

    var body: some View {
        Group {
            if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 3) {
                    Label(L.t("相册清理"), systemImage: "rectangle.stack").font(.caption.bold())
                    if preview != nil { Text(L.t("单次快照")).font(.caption2) }
                    if available { Text(L.f("%@ 张还未整理", unseen.formatted())).font(.caption2) }
                    else { Text(L.t("解锁高级版")).font(.caption2) }
                }.frame(maxWidth: .infinity, alignment: .leading).containerBackground(.fill.tertiary, for: .widget)
            } else {
                homeWidget
            }
        }.widgetURL(launchURL)
    }

    private var homeWidget: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L.t("相册清理"), systemImage: "rectangle.stack").font(.caption.bold())
            if preview != nil { Text(L.t("单次快照")).font(.caption2).foregroundStyle(.secondary) }
            if available && storageStyle {
                Text(Bytes.format(preview?.bytes ?? entry.data.stats.total.bytes))
                    .font(.system(size: 34, weight: .bold, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                Text(L.t("累计整理空间")).font(.caption)
            } else if available {
                let freed = preview?.bytes ?? (pro && family != .systemSmall ? entry.data.stats.monthly[key]?.bytes ?? 0 : 0)
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(freed > 0 ? Bytes.format(freed) : count.formatted())
                            .font(.system(size: 32, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                        Text(freed > 0 ? L.t("本月已整理空间") : L.t("本月新照片")).font(.caption)
                    }
                    if family == .systemMedium || family == .systemLarge {
                        Divider()
                        VStack(alignment: .leading, spacing: 5) {
                            Text(unseen.formatted()).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                            Text(L.t("张还未整理")).font(.caption)
                        }
                    }
                }
                Text(freed > 0 ? L.t("清空「最近删除」后释放") : L.f("%@ 张还未整理", unseen.formatted())).font(.caption2).foregroundStyle(.secondary)
                if family == .systemLarge {
                    ProgressView(value: Double(max(0, count - unseen)), total: Double(max(1, count)))
                    Text(L.t("本月整理进度")).font(.caption)
                }
            } else {
                Label(L.t("解锁高级版"), systemImage: "lock.fill").font(.headline)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(colorScheme == .dark ? Color.white : ink)
        .containerBackground(for: .widget) {
            colorScheme == .dark ? Color(red: 18/255, green: 20/255, blue: 23/255) : Color(red: 247/255, green: 246/255, blue: 243/255)
        }
    }
}

struct PhotoCleanWidget: Widget {
    let kind = "PhotoCleanWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CleanupProvider()) { CleanupWidgetView(entry: $0) }
            .configurationDisplayName(L.t("相册清理"))
            .description(L.t("本月照片与整理进度，一眼看到。"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct PhotoCleanStorageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PhotoCleanStorageWidget", provider: CleanupProvider()) {
            CleanupWidgetView(entry: $0, storageStyle: true)
        }
        .configurationDisplayName(L.t("空间小组件"))
        .description(L.t("在主屏幕查看累计整理空间。"))
        .supportedFamilies([.systemSmall])
    }
}

@main struct PhotoCleanWidgets: WidgetBundle {
    var body: some Widget { PhotoCleanWidget(); PhotoCleanStorageWidget() }
}
