import Foundation

struct ActivityBudget: Sendable {
    struct Period: Identifiable, Sendable {
        let id: Int
        let start: Date
        let kept: [PhotoAsset]
        let candidates: [PhotoAsset]
    }

    struct Activity: Identifiable, Sendable {
        var id: Date { start }
        let start: Date
        let end: Date
        let periods: [Period]
        let keptCount: Int
        let candidates: [PhotoAsset]
        let gap: Int64
        let gapIsEstimated: Bool
    }

    let target: Int64
    let activities: [Activity]
    let candidates: [PhotoAsset]
    let witnesses: [PhotoAsset]
    let undatedCount: Int
    var planned: Int64 { Bytes.total(candidates) }
    var measured: Int64 { Bytes.total(candidates.filter { !$0.approximate }) }
    var gap: Int64 { max(0, target - planned) }
    var isEstimated: Bool { candidates.contains(where: \.approximate) }

    static func make(target: Int64, photos: [PhotoAsset], groups: [PhotoGroup],
                     manuallyKept: Set<String>, basket: Set<String>) -> Self {
        let index = Dictionary(photos.filter { !$0.isVideo && $0.created > .distantPast }.map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        let dated = index.values.sorted { $0.created == $1.created ? $0.id < $1.id : $0.created < $1.created }
        var events: [[PhotoAsset]] = []
        var lastDate: Date?
        for photo in dated {
            if let lastDate, photo.created.timeIntervalSince(lastDate) < 3 * 3_600 {
                events[events.count - 1].append(photo)
            } else {
                events.append([photo])
            }
            lastDate = photo.created
        }

        var representativeFor = [String: PhotoAsset]()
        let groupKeepers = Set(groups.map(\.bestID))
        for group in groups {
            guard let anchor = group.assets.first(where: { $0.id == group.bestID }),
                  let best = index[group.bestID], best.cacheKey == anchor.cacheKey, !basket.contains(best.id) else { continue }
            for member in group.assets where member.id != best.id {
                guard index[member.id]?.cacheKey == member.cacheKey else { continue }
                representativeFor[member.id] = best
            }
        }
        let eligible = index.values.filter {
            representativeFor[$0.id] != nil && !groupKeepers.contains($0.id) && !$0.favorite && !$0.live && !$0.burstPick
                && !manuallyKept.contains($0.id) && !basket.contains($0.id) && $0.bytes > 0
        }
        let eligibleIDs = Set(eligible.map(\.id))
        let segments = events.compactMap { event -> (Date, Date, [Int: [PhotoAsset]])? in
            guard let start = event.first?.created, let end = event.last?.created else { return nil }
            return (start, end, Dictionary(grouping: event) { Int($0.created.timeIntervalSince(start) / 1_800) })
        }
        var periodKeeperFor = [String: PhotoAsset]()
        var periodKeepers = Set<String>()
        for (_, _, periods) in segments {
            for period in periods.values {
                let available = period.filter { !basket.contains($0.id) }
                let alreadyKept = available.filter { !eligibleIDs.contains($0.id) }
                guard let keeper = AnalysisCore.best(alreadyKept.isEmpty ? available : alreadyKept) else { continue }
                periodKeepers.insert(keeper.id)
                for photo in period { periodKeeperFor[photo.id] = keeper }
            }
        }
        let ranked = eligible.filter { !periodKeepers.contains($0.id) }.sorted {
            if $0.approximate != $1.approximate { return !$0.approximate }
            return $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
        }
        var selected: [PhotoAsset] = []
        var bytes: Int64 = 0
        var witnesses: [String: PhotoAsset] = [:]
        for photo in ranked {
            guard bytes < max(0, target) else { break }
            guard let group = representativeFor[photo.id], let period = periodKeeperFor[photo.id] else { continue }
            selected.append(photo)
            bytes += photo.bytes
            witnesses[group.id] = group
            witnesses[period.id] = period
        }

        let ids = Set(selected.map(\.id))
        var accounted: Int64 = 0
        var containsEstimate = false
        let activities = segments.reversed().map { start, end, buckets in
            let periods = buckets.keys.sorted().map { slot in
                let members = buckets[slot, default: []]
                return Period(id: slot, start: start.addingTimeInterval(Double(slot) * 1_800),
                              kept: members.filter { !ids.contains($0.id) }, candidates: members.filter { ids.contains($0.id) })
            }
            let proposed = periods.flatMap(\.candidates)
            accounted += Bytes.total(proposed)
            containsEstimate = containsEstimate || proposed.contains(where: \.approximate)
            return Activity(start: start, end: end, periods: periods, keptCount: periods.reduce(0) { $0 + $1.kept.count },
                            candidates: proposed, gap: max(0, target - accounted), gapIsEstimated: containsEstimate)
        }
        let undated = Set(photos.filter { !$0.isVideo && $0.created <= .distantPast }.map(\.id)).count
        return Self(target: target, activities: activities, candidates: selected, witnesses: Array(witnesses.values), undatedCount: undated)
    }
}

extension ActivityBudget {
    static func rangeLabel(_ start: Date, _ end: Date, now: Date = Date(),
                           calendar: Calendar = .current, locale: Locale = .current) -> String {
        func formatter(_ template: String) -> DateFormatter {
            let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate(template); return f
        }
        let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: now)
        let day = formatter(sameYear ? "MMMd" : "yMMMd")
        let time = DateFormatter(); time.locale = locale; time.calendar = calendar; time.timeZone = calendar.timeZone
        time.dateStyle = .none; time.timeStyle = .short
        let gap = locale.language.languageCode?.identifier == "en" ? ", " : " "
        let head = day.string(from: start) + gap + time.string(from: start)
        guard end > start else { return head }
        let startDay = calendar.startOfDay(for: start)
        let days = calendar.dateComponents([.day], from: startDay, to: calendar.startOfDay(for: end)).day ?? 0
        let tail = days <= 1 ? time.string(from: end) : day.string(from: end) + gap + time.string(from: end)
        return head + " – " + tail
    }
}
