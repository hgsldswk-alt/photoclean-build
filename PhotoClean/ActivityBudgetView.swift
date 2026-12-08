import SwiftUI

struct ActivityBudgetView: View {
    private struct Request: Equatable {
        let target: Int64?
        let albumID: String?
        let sample: Bool
        let ready: Bool
        let revision: Int
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var target: Int64?
    @State private var albums: [CleanupAlbum] = []
    @State private var selectedAlbum: String?
    @State private var sample = false
    @State private var plan: ActivityBudget?
    @State private var planRevision: Int?
    private let targets: [Int64] = [500_000_000, 1_000_000_000, 2_000_000_000, 5_000_000_000]

    private var request: Request {
        Request(target: target, albumID: selectedAlbum, sample: sample, ready: model.planningReady, revision: model.photoRevision)
    }

    var body: some View {
        let job = request
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                controls
                if let plan, sample || (model.planningReady && planRevision == model.photoRevision) {
                    result(plan)
                } else if target != nil {
                    if model.readError && !sample {
                        Button(L.t("重新读取相册")) { model.refresh() }.buttonStyle(PlanningAction())
                    } else if model.scanError != nil && !sample && !model.planningReady {
                        Button(L.t("继续分析")) { model.toggleScan() }.buttonStyle(PlanningAction())
                    } else {
                        ProgressView(L.t("正在准备活动预算…")).planningPanel()
                    }
                }
            }.padding(20)
        }
        .background(Palette.background)
        .navigationTitle(L.t("活动空间预算"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { albums = await model.library.albums() }
        .task(id: job) { await build(job) }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L.t("想腾出多少空间？")).font(.headline)
                Spacer(minLength: 8)
                if sample {
                    Button {
                        selectTarget(target, sample: false)
                    } label: {
                        Label(L.t("返回我的照片"), systemImage: "arrow.uturn.backward")
                    }.font(.footnote.weight(.semibold)).frame(minHeight: 44)
                } else if !albums.isEmpty {
                    Menu {
                        Button(L.t("当前可整理照片")) { chooseAlbum(nil) }
                        ForEach(albums) { album in Button(album.title) { chooseAlbum(album.id) } }
                    } label: {
                        Label(albums.first { $0.id == selectedAlbum }?.title ?? L.t("当前可整理照片"), systemImage: "line.3.horizontal.decrease")
                            .font(.footnote.weight(.semibold)).frame(minHeight: 44).lineLimit(1)
                    }.accessibilityIdentifier("budgetScope")
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: typeSize >= .xxLarge ? 2 : 4), spacing: 7) {
                ForEach(targets, id: \.self) { bytes in
                    Button {
                        selectTarget(bytes, sample: sample)
                    } label: {
                        Text(Bytes.format(bytes)).font(.subheadline.bold()).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(target == bytes ? .white : PlanningTone.blue.ink)
                            .background(target == bytes ? Palette.primary : PlanningTone.blue.fill, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityIdentifier("budget-target-" + String(bytes))
                        .accessibilityAddTraits(target == bytes ? .isSelected : [])
                }
            }
            if target == nil {
                Text(L.t("按 3 小时的拍摄间隔分活动，每个有照片的 30 分钟段至少留一张。"))
                    .font(.subheadline).foregroundStyle(Palette.sub)
                Button {
                    selectTarget(1_000_000_000, sample: true)
                } label: {
                    Label(L.t("试用本地样本"), systemImage: "photo.stack")
                }.buttonStyle(PlanningAction(secondary: true)).accessibilityIdentifier("budgetSample")
            }
        }.planningPanel()
    }

    @ViewBuilder private func result(_ plan: ActivityBudget) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if sample { PlanningPill(title: L.t("本地样本"), tone: .blue) }
            Text(L.t("活动预算方案")).font(.title2.bold()).accessibilityIdentifier("budget-plan")
            Text(byteLabel(plan.planned, estimated: plan.isEstimated)).largeNumber(38)
                .accessibilityLabel(L.f("预计释放 %@", byteLabel(plan.planned, estimated: plan.isEstimated)))
                .accessibilityIdentifier("budgetPlanned")
            StorageLine(fraction: Double(plan.planned) / Double(max(1, plan.target)), height: 7)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text(L.f("目标 %@", Bytes.format(plan.target))).foregroundStyle(Palette.sub)
                Text(L.f("缺口 %@", byteLabel(plan.gap, estimated: plan.isEstimated)))
                    .foregroundStyle(plan.gap > 0 ? PlanningTone.sand.ink : PlanningTone.mint.ink)
                    .accessibilityIdentifier("budgetGap")
            }.font(.subheadline.bold())
            if plan.isEstimated {
                Text(L.f("已知大小 %@，其余为估算。", Bytes.format(plan.measured))).font(.caption).foregroundStyle(Palette.sub)
            }
        }.planningPanel()
        if plan.candidates.isEmpty {
            VStack(spacing: 9) {
                PlanningIllustration(symbol: "chart.bar.xaxis", smallSymbol: "checkmark.shield")
                Text(L.t("没有同时符合相似度与留存规则的候选。"))
                    .font(.subheadline).multilineTextAlignment(.center)
                if selectedAlbum != nil && !sample {
                    Button(L.t("查看全部可整理照片")) { chooseAlbum(nil) }.buttonStyle(PlanningAction(secondary: true))
                } else if !sample {
                    Button(L.t("试用本地样本")) { selectTarget(plan.target, sample: true) }.buttonStyle(PlanningAction(secondary: true))
                }
            }.frame(maxWidth: .infinity).planningPanel()
        } else if !sample, let planRevision {
            Button { model.reviewBudget(plan, revision: planRevision) } label: {
                Label(L.f("复核 %@ 个候选", plan.candidates.count.formatted()), systemImage: "checklist")
            }.buttonStyle(PlanningAction()).accessibilityIdentifier("budgetReviewSelection")
        }
        if !plan.activities.isEmpty {
            Text(L.t("按活动留存")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(plan.activities) { activity in activityRow(activity) }
        }
        Text(L.t("收藏、实况和手动保留的照片始终保留。释放量按候选文件大小计算。"))
            .font(.footnote).foregroundStyle(Palette.sub)
        if plan.undatedCount > 0 {
            Text(L.f("另有 %@ 张照片缺少拍摄时间，已保留。", plan.undatedCount.formatted()))
                .font(.footnote).foregroundStyle(Palette.sub)
        }
    }

    private func activityRow(_ activity: ActivityBudget.Activity) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(activity.periods) { period in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(period.start.formatted(date: .omitted, time: .shortened)).font(.subheadline.bold())
                        Text(L.f("保留 %@ 张 · 候选 %@ 张", period.kept.count.formatted(), period.candidates.count.formatted()))
                            .font(.caption).foregroundStyle(Palette.sub)
                        if !sample && !period.kept.isEmpty {
                            ScrollView(.horizontal) {
                                LazyHStack(spacing: 5) {
                                    ForEach(period.kept) { photo in
                                        PhotoThumbnail(asset: photo).frame(width: 52, height: 52)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }.scrollIndicators(.hidden)
                        }
                    }
                }
            }.padding(.top, 8)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                PlanningGlyph(symbol: "clock.arrow.circlepath", tone: .mint)
                VStack(alignment: .leading, spacing: 5) {
                    Text(ActivityBudget.rangeLabel(activity.start, activity.end)).font(.subheadline.bold())
                        .multilineTextAlignment(.leading).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("budgetActivityTitle")
                    Text(L.f("保留 %@ 张 · 预计释放 %@", activity.keptCount.formatted(),
                             byteLabel(Bytes.total(activity.candidates), estimated: activity.candidates.contains(where: \.approximate))))
                        .font(.footnote).foregroundStyle(Palette.sub).accessibilityIdentifier("budgetActivityKept")
                    PlanningPill(title: L.f("累计缺口 %@", byteLabel(activity.gap, estimated: activity.gapIsEstimated)),
                                 tone: activity.gap == 0 ? .mint : .sand)
                }.foregroundStyle(Palette.ink)
            }.padding(.vertical, 3)
        }.planningPanel(padding: 12).accessibilityIdentifier("budgetActivity")
    }

    private func byteLabel(_ bytes: Int64, estimated: Bool) -> String {
        let count = Bytes.format(bytes)
        return estimated ? L.f("约 %@", count) : count
    }

    private func interval(_ start: Date, _ end: Date) -> String {
        if start == end { return start.formatted(date: .abbreviated, time: .shortened) }
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: start, to: end)
    }

    private func selectTarget(_ bytes: Int64?, sample: Bool) {
        guard target != bytes || self.sample != sample else { return }
        plan = nil
        target = bytes
        self.sample = sample
    }

    private func chooseAlbum(_ id: String?) {
        guard selectedAlbum != id else { return }
        plan = nil
        selectedAlbum = id
    }

    private func build(_ job: Request) async {
        guard let target = job.target, job.sample || job.ready else { return }
        let result: ActivityBudget
        if job.sample {
            result = await Task.detached { PlanningSamples.budget(target: target) }.value
        } else {
            var photos = model.planningScope
            if let albumID = job.albumID {
                let ids = Set(await model.library.albumPhotoIDs(albumID))
                photos = photos.filter { ids.contains($0.id) }
            }
            let groups = model.analysis.budgetGroups
            let basket = model.data.basket
            let manual = model.manuallyKept
            guard job == request, !Task.isCancelled else { return }
            let scoped = photos
            result = await Task.detached(priority: .userInitiated) {
                ActivityBudget.make(target: target, photos: scoped, groups: groups, manuallyKept: manual, basket: basket)
            }.value
        }
        guard job == request, !Task.isCancelled else { return }
        plan = result
        planRevision = job.revision
    }
}
