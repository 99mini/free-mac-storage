import Foundation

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
