import AppKit
import FreeMacStorageCore

/// Dock 아이콘 표시 설정. 끄면 메뉴 막대에서만 동작하는 앱이 된다.
enum DockSettings {
    static let showDockIconKey = "app.showDockIcon"
    static let defaultShowDockIcon = true

    static var showDockIcon: Bool {
        UserDefaults.standard.object(forKey: showDockIconKey) as? Bool ?? defaultShowDockIcon
    }

    @MainActor
    static func apply(_ show: Bool) {
        NSApplication.shared.setActivationPolicy(show ? .regular : .accessory)
        // 정책을 바꾸면 창이 뒤로 숨는 경우가 있어 앱을 다시 앞으로 가져온다.
        DispatchQueue.main.async { NSApp.activate() }
    }
}

/// 업데이트 확인 설정 (UserDefaults)
enum UpdateSettings {
    static let autoCheckKey = "update.autoCheck"
    static let defaultAutoCheck = true
    static let installCommand =
        "curl -fsSL https://raw.githubusercontent.com/\(UpdateChecker.repository)/main/install.sh | bash"

    static var autoCheck: Bool {
        UserDefaults.standard.object(forKey: autoCheckKey) as? Bool ?? defaultAutoCheck
    }
}

/// 공간 부족 알림 설정 (UserDefaults)
enum AlertSettings {
    static let enabledKey = "alert.lowSpace.enabled"
    static let thresholdKey = "alert.lowSpace.thresholdGB"

    static let defaultEnabled = true
    static let defaultThresholdGB = 20
    static let thresholdChoicesGB = [5, 10, 20, 30, 50]

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? defaultEnabled
    }

    static var thresholdBytes: Int64 {
        let gb = UserDefaults.standard.integer(forKey: thresholdKey)
        return Int64(gb > 0 ? gb : defaultThresholdGB) * 1_000_000_000
    }
}
