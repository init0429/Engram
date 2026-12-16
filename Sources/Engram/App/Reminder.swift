import AppKit
import UserNotifications

/// 공부 계획 시간에 알림을 건다.
/// "언제, 어디서 하겠다"를 미리 정해 두면 실제로 하게 될 가능성이 높아진다 (Gollwitzer & Sheeran, 2006).
enum Reminder {
    private static let prefix = "engram.plan."

    /// .app 으로 실행했을 때만 알림을 쓸 수 있다 (실행 파일을 바로 띄우면 알림 센터가 앱을 모른다)
    static var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    /// 계획한 요일·시간마다 되풀이되는 알림을 다시 건다
    static func reschedule() {
        guard available else { return }
        let settings = StudySettings.shared
        let center = UNUserNotificationCenter.current()
        let all = (1...7).map { "\(prefix)\($0)" }
        guard settings.reminderOn, !settings.reminderDays.isEmpty else {
            center.removePendingNotificationRequests(withIdentifiers: all)
            return
        }
        let off = (1...7).filter { !settings.reminderDays.contains($0) }.map { "\(prefix)\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: off)

        let content = UNMutableNotificationContent()
        content.title = "공부할 시간이에요"
        let place = settings.studyPlace.trimmingCharacters(in: .whitespacesAndNewlines)
        content.body = place.isEmpty
            ? "정해 둔 시간이에요. 10분만 해도 연속 기록이 이어져요."
            : "\(place)에서 시작해 볼까요? 10분만 해도 연속 기록이 이어져요."
        content.sound = .default

        for day in settings.reminderDays {
            var when = DateComponents()
            when.weekday = day
            when.hour = settings.reminderMinutes / 60
            when.minute = settings.reminderMinutes % 60
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
            let request = UNNotificationRequest(identifier: "\(prefix)\(day)", content: content, trigger: trigger)
            center.add(request) { _ in }
        }
    }

    /// 알림 권한을 묻는다. 결과는 메인 스레드로 돌려준다.
    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        guard available else {
            done(false)
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { done(granted) }
        }
    }

    static func status(_ done: @escaping (UNAuthorizationStatus) -> Void) {
        guard available else {
            done(.denied)
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async { done(status) }
        }
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
    }
}
