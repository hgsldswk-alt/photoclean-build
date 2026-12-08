import SwiftUI
import UniformTypeIdentifiers

struct BackupCheckView: View {
    private struct Run: Identifiable, Sendable {
        let id = UUID()
        let folder: URL?
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picking = false
    @State private var run: Run?
    @State private var report: BackupReport?
    @State private var progress: (done: Int, total: Int)?
    @State private var failure: String?
    @State private var selected = Set<String>()
    @State private var statusFilter: BackupReport.Status?
    @State private var reviewRequest: Set<String>?
    private var checkingSelection: Bool { reviewRequest != nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let report { results(report) }
                else { intro }
            }.padding(20)
        }
        .background(Palette.background)
        .navigationTitle(L.t("备份核对"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let folder = urls.first { start(folder: folder) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { failure = L.t("此文件夹无法离线读取。请选择「我的 iPhone」中的文件夹或本地外接盘。") }
            }
        }
        .task(id: run?.id) {
            if let run { await scan(run) }
        }
        .task(id: reviewRequest) {
            if let report, let reviewRequest {
                await model.reviewBackup(report: report, ids: reviewRequest)
                if !Task.isCancelled { self.reviewRequest = nil }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let report, !report.sample, !verified(in: report).isEmpty {
                VStack(spacing: 8) {
                    if checkingSelection { ProgressView(L.t("正在重新核对原件和备份…")) }
                    Button {
                        reviewRequest = selected.intersection(verified(in: report))
                    } label: {
                        Label(L.f("复核所选 %@ 项", selected.intersection(verified(in: report)).count.formatted()),
                              systemImage: "checklist")
                    }
                    .buttonStyle(PlanningAction())
                    .disabled(selected.intersection(verified(in: report)).isEmpty || checkingSelection || model.fetching)
                    .accessibilityIdentifier("backupReviewSelection")
                }.padding(.horizontal, 20).padding(.vertical, 10).background(Palette.background)
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            PlanningIllustration(symbol: "folder", smallSymbol: "checkmark.shield.fill").frame(maxWidth: .infinity)
            Text(L.t("比对备份与照片原件")).font(.title2.bold())
            Text(L.t("从「文件」选择本机或外接盘中的文件夹。SHA-256 逐项比对原件，即使改过文件名也能找到。"))
                .font(.subheadline).foregroundStyle(Palette.sub)
            if !model.pro {
                Text(L.t("免费版核对最近 30 天及未标拍摄日期的原件。")).font(.footnote).foregroundStyle(Palette.sub)
            }
            if run != nil {
                if let progress, progress.total > 0 {
                    ProgressView(L.f("正在核对 %@ / %@", progress.done.formatted(), progress.total.formatted()),
                                 value: Double(progress.done), total: Double(progress.total))
                } else { ProgressView(L.t("正在读取备份文件…")) }
                Button(L.t("取消")) { run = nil; progress = nil }.buttonStyle(PlanningAction(secondary: true))
            } else {
                if model.readError {
                    Button(L.t("重新读取相册")) { model.refresh() }.buttonStyle(PlanningAction(secondary: true))
                }
                chooseFolder
                Button { start(folder: nil) } label: {
                    Label(L.t("试用本地样本"), systemImage: "photo.stack")
                }.buttonStyle(PlanningAction(secondary: true)).accessibilityIdentifier("backupSample")
            }
            if let failure { Label(failure, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(PlanningTone.sand.ink) }
        }.planningPanel(padding: 18)
    }

    private var chooseFolder: some View {
        Button { picking = true } label: { Label(L.t("选择备份文件夹"), systemImage: "folder") }
            .buttonStyle(PlanningAction())
            .disabled(model.fetching || model.readError || checkingSelection)
            .accessibilityIdentifier("backupChooseFolder")
    }

    @ViewBuilder private func results(_ report: BackupReport) -> some View {
        let items = report.items.map { model.invalidBackupIDs.contains($0.id) ? $0.invalidated : $0 }
        VStack(alignment: .leading, spacing: 10) {
            if report.sample { PlanningPill(title: L.t("本地样本"), tone: .blue) }
            Text(L.t("备份核对报告")).font(.title2.bold()).accessibilityIdentifier("backup-report")
            Text(report.sample ? L.t("旅行备份样本") : report.folder.lastPathComponent)
                .font(.subheadline).foregroundStyle(Palette.sub)
            if !report.sample && !model.pro {
                Text(L.t("免费版核对最近 30 天及未标拍摄日期的原件。")).font(.footnote).foregroundStyle(Palette.sub)
            }
            let counts = Dictionary(grouping: items, by: \.status).mapValues(\.count)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            layout {
                ForEach([BackupReport.Status.verified, .unmatched, .unavailable], id: \.self) { status in
                    metric(status, count: counts[status, default: 0])
                }
            }
        }.planningPanel()
        if let failure { Label(failure, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(PlanningTone.sand.ink) }
        if report.incompleteFolder {
            Label(L.t("目录中有文件无法读取，部分项目可能无法核对。"), systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(PlanningTone.sand.ink)
        }
        if !report.sample && !verified(in: report).isEmpty {
            Button {
                let ids = verified(in: report)
                selected = selected.intersection(ids) == ids ? [] : ids
            } label: {
                Label(selected.intersection(verified(in: report)) == verified(in: report) ? L.t("取消全选") : L.t("全选已核对"),
                      systemImage: "checkmark.square")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.disabled(checkingSelection).accessibilityIdentifier("backupSelectVerified")
        }
        let visible = items.filter { statusFilter == nil || statusFilter == $0.status }
        if visible.isEmpty {
            VStack(spacing: 9) {
                PlanningIllustration(symbol: "folder", smallSymbol: "magnifyingglass")
                Text(L.t("此处没有可显示的项目。")).font(.subheadline)
                if statusFilter != nil {
                    Button(L.t("查看全部项目")) { statusFilter = nil }.buttonStyle(PlanningAction(secondary: true))
                }
            }.frame(maxWidth: .infinity).planningPanel()
        }
        ForEach(visible) { item in
            if !report.sample && item.status == .verified {
                Button {
                    if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                } label: { row(item, selectable: true) }
                    .buttonStyle(.plain).disabled(checkingSelection)
                    .accessibilityIdentifier("backupSelect-" + item.id)
                    .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
            } else {
                row(item, selectable: false).accessibilityIdentifier("backupItem-" + item.id)
            }
        }
        Text(L.t("核对范围仅包括媒体文件字节。仅在 iCloud、已编辑或缺少配对组件的项目无法核对。删除前会再核对一次。"))
            .font(.footnote).foregroundStyle(Palette.sub)
        chooseFolder
    }

    private func metric(_ status: BackupReport.Status, count: Int) -> some View {
        Button { statusFilter = statusFilter == status ? nil : status } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(count.formatted()).largeNumber(27)
                Text(status.title).font(.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(status.tone.ink)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(status.tone.fill, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(statusFilter == status ? status.tone.ink : .clear))
        }.buttonStyle(.plain).accessibilityElement(children: .combine)
            .accessibilityIdentifier("backup-count-" + status.key)
            .accessibilityAddTraits(statusFilter == status ? .isSelected : [])
    }

    private func row(_ item: BackupReport.Item, selectable: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            PlanningGlyph(symbol: item.status.symbol, tone: item.status.tone)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name.isEmpty ? item.asset.created.formatted(date: .abbreviated, time: .shortened) : item.name)
                    .font(.subheadline.bold()).lineLimit(1)
                if let reason = item.reason {
                    Text(reason.message).font(.caption).foregroundStyle(Palette.sub)
                } else if item.status == .unmatched {
                    Text(L.t("未找到字节相同的文件。")).font(.caption).foregroundStyle(Palette.sub)
                }
                if item.components.isEmpty {
                    ForEach(item.files, id: \.relativePath) { file in pathLabel(file.relativePath) }
                } else {
                    ForEach(item.components) { component in
                        let path = component.file?.relativePath ?? L.t("未匹配")
                        pathLabel(component.kind == .still ? L.f("静态图 · %@", path) : L.f("配对视频 · %@", path))
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if selectable {
                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .imageScale(.large).foregroundStyle(PlanningTone.mint.ink).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Palette.ink)
        .planningPanel(padding: 11)
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.status.title)
    }

    private func pathLabel(_ path: String) -> some View {
        Text(path).font(.caption).foregroundStyle(Palette.sub).fixedSize(horizontal: false, vertical: true)
    }

    private func verified(in report: BackupReport) -> Set<String> {
        Set(report.items.filter { $0.status == .verified }.map(\.id)).subtracting(model.invalidBackupIDs)
    }

    private func start(folder: URL?) {
        model.resetBackupInvalidations()
        failure = nil
        report = nil
        selected = []
        statusFilter = nil
        progress = nil
        run = Run(folder: folder)
    }

    private func scan(_ job: Run) async {
        let showProgress: @Sendable (Int, Int) async -> Void = { done, total in
            await MainActor.run {
                if run?.id == job.id { progress = (done, total) }
            }
        }
        do {
            let result: BackupReport
            if let folder = job.folder {
                result = try await BackupVerification.scan(folder: folder, assets: model.planningScope, progress: showProgress)
            } else {
                result = try await PlanningSamples.backup(progress: showProgress)
            }
            guard run?.id == job.id, !Task.isCancelled else { return }
            report = result
            model.recordBackup(result)
        } catch {
            guard run?.id == job.id, !Task.isCancelled else { return }
            failure = job.folder == nil ? L.t("本地样本暂不可用，请重试。")
                : L.t("此文件夹无法离线读取。请选择「我的 iPhone」中的文件夹或本地外接盘。")
        }
        run = nil
    }
}

extension BackupReport.Status {
    var key: String {
        switch self {
        case .verified: return "verified"
        case .unmatched: return "unmatched"
        case .unavailable: return "unavailable"
        }
    }
    var title: String {
        switch self {
        case .verified: return L.t("已核对")
        case .unmatched: return L.t("未匹配")
        case .unavailable: return L.t("无法核对")
        }
    }
    var symbol: String {
        switch self {
        case .verified: return "checkmark.shield.fill"
        case .unmatched: return "doc.text.magnifyingglass"
        case .unavailable: return "exclamationmark.shield.fill"
        }
    }
    var tone: PlanningTone {
        switch self {
        case .verified: return .mint
        case .unmatched: return .blue
        case .unavailable: return .sand
        }
    }
}

private extension BackupReport.Reason {
    var message: String {
        switch self {
        case .original: return L.t("原件无法离线读取、已编辑或资源不明确。")
        case .pair: return L.t("实况照片缺少可核对的静态或视频组件。")
        case .folder: return L.t("目录读取不完整，无法确认匹配。")
        case .changed: return L.t("原件或备份已变化，需重新核对。")
        }
    }
}
