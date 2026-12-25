import SwiftUI
import UserNotifications

/// 續簽提醒。App 無法得知 SideStore 是否已續簽，所以用固定週期提醒，由使用者回報完成。
@MainActor
final class RenewReminder: ObservableObject {
    @Published var enabled: Bool { didSet { save() } }
    @Published var days: Int { didSet { save() } }
    /// 只使用其中的時與分。
    @Published var time: Date { didSet { save() } }
    @Published private(set) var lastRenewed: Date
    @Published private(set) var denied = false

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private static let prefix = "renew-"

    init() {
        let calendar = Calendar.current
        enabled = defaults.bool(forKey: "renew.enabled")
        days = defaults.object(forKey: "renew.days") as? Int ?? 4
        let minutes = defaults.object(forKey: "renew.minutes") as? Int ?? 20 * 60
        time = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        lastRenewed = defaults.object(forKey: "renew.last") as? Date ?? Date()
        // 每次開啟都補排，讓之後的通知不會用完。
        if enabled { Task { await schedule() } }
    }

    func markRenewed() {
        lastRenewed = Date()
        save()
    }

    /// 從上次續簽起，每隔 days 天一次；沒有回報完成也會繼續提醒。
    private func upcoming(_ count: Int) -> [DateComponents] {
        let calendar = Calendar.current
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        let start = calendar.startOfDay(for: lastRenewed)
        var result: [DateComponents] = []
        var offset = days
        while result.count < count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let date = calendar.date(bySettingHour: clock.hour ?? 20, minute: clock.minute ?? 0, second: 0, of: day)
            else { break }
            if date > Date() {
                result.append(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date))
            }
            offset += days
        }
        return result
    }

    var next: Date? {
        guard enabled, let first = upcoming(1).first else { return nil }
        return Calendar.current.date(from: first)
    }

    private func save() {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        defaults.set(enabled, forKey: "renew.enabled")
        defaults.set(days, forKey: "renew.days")
        defaults.set((clock.hour ?? 20) * 60 + (clock.minute ?? 0), forKey: "renew.minutes")
        defaults.set(lastRenewed, forKey: "renew.last")
        Task { await schedule() }
    }

    private func schedule() async {
        // 識別碼固定，重複排程會覆蓋舊的，不會累積。
        let ids = (0..<12).map { "\(Self.prefix)\($0)" }
        guard enabled else {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            return
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        denied = !granted
        // 等待授權期間設定可能已改變，所以在這裡才讀取目前的值。
        guard granted, enabled else { return }

        let content = UNMutableNotificationContent()
        content.title = "該續簽側載 App 了"
        content.body = "連上 Wi-Fi，在 WireGuard 開啟「SideStore」隧道，再到 SideStore 按 Refresh All。完成後回 JoyRoute 按「我已續簽」。"
        content.sound = .default
        for (id, components) in zip(ids, upcoming(ids.count)) {
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }
}

struct RenewReminderSection: View {
    @EnvironmentObject private var reminder: RenewReminder
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Toggle("提醒我續簽", isOn: $reminder.enabled)
            if reminder.enabled {
                Picker("頻率", selection: $reminder.days) {
                    ForEach([3, 4, 5], id: \.self) { Text("每 \($0) 天").tag($0) }
                }
                DatePicker("時間", selection: $reminder.time, displayedComponents: .hourAndMinute)
                if let next = reminder.next {
                    LabeledContent("下次提醒", value: next.formatted(date: .abbreviated, time: .shortened))
                }
                Button("我已續簽，重新倒數") { reminder.markRenewed() }
                if reminder.denied {
                    Text("通知未開啟。請到「設定 → 通知 → JoyRoute」允許通知。").foregroundStyle(.red)
                }
            }
            Button("開啟 SideStore") {
                if let url = URL(string: "sidestore://") { openURL(url) }
            }
        } header: {
            Text("續簽提醒")
        } footer: {
            Text("免費 Apple ID 的簽章 7 天到期。這裡只會提醒，不會自動續簽，也無法偵測 SideStore 是否已完成。")
        }
    }
}
