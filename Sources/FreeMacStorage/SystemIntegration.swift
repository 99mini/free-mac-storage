import AppKit
import ServiceManagement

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
