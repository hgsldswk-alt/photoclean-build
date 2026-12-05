import Foundation
import UserNotifications

enum ReminderScheduler {
    static let identifier = "photoclean-monthly"
    private static let earlyDays = [25, 28]
    private static var earlyIdentifiers: [String] { earlyDays.map { "photoclean-early-\($0)" } }

    static func cancelAdvanced() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: earlyIdentifiers)
    }

    static func setEnabled(_ enabled: Bool, lastMonthCount: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard enabled else {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            return false
        }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = L.t("花两分钟，整理相册")
        content.body = L.f("上个月有 %@ 张照片，滑一遍，留下喜欢的。", String(lastMonthCount))
        content.sound = .default
        var date = DateComponents(); date.day = 1; date.hour = 20; date.minute = 0
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: true)))
            return true
        } catch { return false }
    }

    static func setAdvanced(_ enabled: Bool, repeating: Bool) async -> Bool {
        guard enabled else { cancelAdvanced(); return true }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = L.t("花两分钟，整理相册")
        content.body = L.t("月底前整理一遍，给下个月留出空间。")
        content.sound = .default
        let calendar = Calendar.current
        let now = Date()
        let cutoff = DateComponents(day: earlyDays[0], hour: 20, minute: 0)
        guard let first = calendar.nextDate(after: now, matching: cutoff, matchingPolicy: .nextTime) else { return false }
        let cycle = calendar.dateComponents([.year, .month], from: first)
        do {
            for (day, id) in zip(earlyDays, earlyIdentifiers) {
                let date = DateComponents(year: repeating ? nil : cycle.year, month: repeating ? nil : cycle.month,
                                          day: day, hour: 20, minute: 0)
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: repeating)))
            }
            return true
        } catch {
            cancelAdvanced()
            return false
        }
    }
}
