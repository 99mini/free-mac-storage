import AppKit

/// "전체 디스크 접근" 권한 확인과 시스템 설정 열기
enum FullDiskAccess {
    /// ~/.Trash 는 이 권한이 있어야 목록을 읽을 수 있으므로 그것으로 확인한다.
    static func isGranted(home: URL) -> Bool {
        let trash = home.appendingPathComponent(".Trash", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) != nil
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// 권한이 없을 때의 대안: Finder에게 휴지통 비우기를 요청한다.
/// 처음 한 번 macOS가 "Finder 제어" 허용을 묻는다. 연결된 모든 디스크의 휴지통이 비워진다.
enum FinderTrash {
    @MainActor
    static func empty() -> String? {
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(&error)
        guard let error else { return nil }
        return error[NSAppleScript.errorMessage] as? String ?? "Finder에게 요청하지 못했습니다."
    }
}
