import AppKit
import ServiceManagement
import UserNotifications

/// macOS 알림. 앱 번들이 아니면 UNUserNotificationCenter가 예외를 던지므로 아무것도 하지 않는다.
enum Notifier {
    static func requestAuthorization() {
        guard Bundle.main.isAppBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notifyLowSpace(available: Int64, threshold: Int64) {
        guard Bundle.main.isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = "디스크 공간이 부족합니다"
        content.body = "남은 공간이 \(available.formattedBytes)입니다 (기준 \(threshold.formattedBytes)). "
            + "Free Mac Storage에서 정크 파일을 정리해 보세요."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "low-space", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// 로그인 시 자동 실행 (macOS 로그인 항목)
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var needsApproval: Bool { status == .requiresApproval }

    static func set(_ enabled: Bool) throws {
        guard enabled != isEnabled else { return }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

extension Bundle {
    /// 앱 번들로 실행 중인지 (`swift run`은 번들이 아니라서 로그인 항목·알림을 쓸 수 없다)
    var isAppBundle: Bool { bundleURL.pathExtension == "app" && bundleIdentifier != nil }

    var shortVersion: String? { infoDictionary?["CFBundleShortVersionString"] as? String }
}
