import SwiftUI
import UniformTypeIdentifiers

extension PremiumFeature {
    var title: String {
        switch self {
        case .history: return L.t("完整历史")
        case .similar: return Category.similar.title
        case .duplicates: return Category.duplicates.title
        case .videos: return Category.videos.title
        case .albums: return L.t("按相簿整理")
        case .statistics: return L.t("整理统计")
        case .export: return L.t("导出 CSV 报告")
        case .theme: return L.t("主题配色")
        case .reminders: return L.t("提前多次提醒")
        case .widgetMedium: return L.t("中号进度小组件")
        case .widgetLarge: return L.t("大号进度小组件")
        case .widgetStyle: return L.t("空间小组件")
        case .widgetLockScreen: return L.t("锁屏小组件")
        }
    }

    var widgetSymbol: String {
        switch self {
        case .widgetMedium: return "rectangle"
        case .widgetLarge: return "square"
        case .widgetStyle: return "internaldrive"
        case .widgetLockScreen: return "lock.rectangle"
        default: return "square.grid.2x2"
        }
    }
}

struct CleanupStatisticsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let stats = model.data.stats
                let peak = max(1, stats.monthly.values.map(\.bytes).max() ?? 0)
                VStack(alignment: .leading, spacing: 8) {
                    Text(L.t("累计整理空间")).font(.headline)
                    Text(Bytes.format(stats.total.bytes)).largeNumber(34)
                    Text(L.f("整理了 %@ 张照片", stats.total.count.formatted())).foregroundStyle(Palette.sub)
                }.frame(maxWidth: .infinity, alignment: .leading).panel()
                if stats.monthly.isEmpty { EmptyState(title: L.t("整理照片后，这里会显示每月统计。")) }
                ForEach(stats.monthly.keys.sorted(by: >), id: \.self) { month in
                    if let total = stats.monthly[month] {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(CalendarKey.monthTitle(month)).font(.headline)
                            Text(L.f("%@ 张 · %@", total.count.formatted(), Bytes.format(total.bytes)))
                                .font(.subheadline).foregroundStyle(Palette.sub)
                            StorageLine(fraction: Double(total.bytes) / Double(peak), height: 8)
                        }.panel().accessibilityElement(children: .combine)
                    }
                }
            }.padding(22)
        }.accessibilityIdentifier("statisticsPage")
    }
}

struct CleanupReport: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let contents: Data

    init(stats: Stats) {
        let header = "month,deleted_items,bytes"
        let rows = stats.monthly.keys.sorted().compactMap { month -> String? in
            guard CalendarKey.monthDate(month) != nil, let total = stats.monthly[month] else { return nil }
            return "\(month),\(total.count),\(total.bytes)"
        }
        contents = Data((([header] + rows).joined(separator: "\r\n") + "\r\n").utf8)
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        contents = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: contents) }
}

struct CleanupThemeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(CleanupTheme.allCases) { theme in
                    Button { model.setTheme(theme) } label: {
                        PremiumFeatureRow(symbol: "paintpalette.fill", color: theme.highlight, title: theme.title,
                                          trailing: model.theme == theme ? "checkmark" : nil).panel()
                    }.buttonStyle(.plain).accessibilityIdentifier("theme-" + theme.rawValue)
                }
            }.padding(22)
        }
    }
}

private extension CleanupTheme {
    var title: String {
        switch self {
        case .standard: return L.t("经典墨蓝")
        case .forest: return L.t("松林绿")
        case .ocean: return L.t("海岸蓝")
        case .terracotta: return L.t("陶土红")
        }
    }
}

struct WidgetShowcaseView: View {
    @EnvironmentObject private var model: AppModel
    let feature: PremiumFeature

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(feature.title).font(.title2.bold())
                VStack(alignment: .leading, spacing: 14) {
                    Label(L.t("相册清理"), systemImage: "rectangle.stack").font(.caption.bold())
                    if feature == .widgetStyle {
                        Text(Bytes.format(model.data.stats.total.bytes)).largeNumber(28)
                        Text(L.t("累计整理空间")).font(.footnote)
                    } else if feature == .widgetLockScreen {
                        Label(L.f("%@ 张还未整理", model.data.widgetUnreviewed.formatted()), systemImage: "photo.on.rectangle")
                            .font(.headline)
                    } else {
                        HStack(alignment: .top, spacing: 24) {
                            VStack(alignment: .leading) {
                                Text(model.data.widgetNewCount.formatted()).largeNumber(30)
                                Text(L.t("本月新照片")).font(.footnote)
                            }
                            VStack(alignment: .leading) {
                                Text(model.data.widgetUnreviewed.formatted()).largeNumber(30)
                                Text(L.t("张还未整理")).font(.footnote)
                            }
                        }
                        if feature == .widgetLarge {
                            StorageLine(fraction: 1 - Double(model.data.widgetUnreviewed) / Double(max(1, model.data.widgetNewCount)), height: 8)
                        }
                    }
                }.frame(maxWidth: .infinity, minHeight: feature == .widgetLarge ? 210 : 85, alignment: .leading).panel()
                Text(model.pro ? L.t("在主屏幕或锁屏的小组件列表里添加相册清理。") :
                     L.t("添加小组件即可查看这次的整理快照，点按小组件结束体验。"))
                    .font(.footnote).foregroundStyle(Palette.sub)
            }.padding(22)
        }.accessibilityIdentifier("widgetShowcase")
    }
}
