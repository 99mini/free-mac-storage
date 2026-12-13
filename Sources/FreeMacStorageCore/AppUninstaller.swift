import Foundation

public struct InstalledApp: Identifiable, Sendable, Hashable {
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String?
    public var id: String { url.path }
}

public struct AppLeftover: Identifiable, Sendable, Hashable {
    public let url: URL
    /// 무엇인지 (예: "캐시", "설정")
    public let kind: String
    /// 번들 ID가 아니라 앱 이름으로 찾은 항목. 다른 앱의 것일 수 있어 기본으로 선택하지 않는다.
    public let matchedByName: Bool
    public var id: String { url.path }
}

/// 설치된 앱과, 앱을 지운 뒤에도 ~/Library 에 남는 파일을 찾는다. 아무것도 지우지 않는다.
public enum AppUninstaller {
    /// 응용 프로그램 폴더 바로 아래의 앱 목록. Apple 앱과 `excludedBundleIDs`는 뺀다.
    public static func installedApps(in roots: [URL], excludedBundleIDs: Set<String> = []) -> [InstalledApp] {
        let fm = FileManager.default
        var apps: [InstalledApp] = []
        for root in roots {
            guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for url in children where url.pathExtension == "app" {
                guard let app = app(at: url),
                      !app.bundleID.hasPrefix("com.apple."),
                      !excludedBundleIDs.contains(app.bundleID)
                else { continue }
                apps.append(app)
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func app(at url: URL) -> InstalledApp? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty
        else { return nil }
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApp(
            url: url,
            name: name,
            bundleID: bundleID,
            version: info["CFBundleShortVersionString"] as? String
        )
    }

    /// 앱을 지운 뒤 남는 ~/Library 항목 중 실제로 있는 것.
    public static func leftovers(for app: InstalledApp, home: URL) -> [AppLeftover] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let id = app.bundleID
        // (Library 아래 경로, 설명, 이름으로 찾았는지)
        var candidates: [(String, String, Bool)] = [
            ("Application Support/\(id)", "지원 파일", false),
            ("Caches/\(id)", "캐시", false),
            ("Preferences/\(id).plist", "설정", false),
            ("Containers/\(id)", "컨테이너", false),
            ("Application Scripts/\(id)", "스크립트", false),
            ("Saved Application State/\(id).savedState", "저장된 창 상태", false),
            ("HTTPStorages/\(id)", "웹 저장소", false),
            ("HTTPStorages/\(id).binarycookies", "쿠키", false),
            ("WebKit/\(id)", "웹 데이터", false),
            ("Logs/\(id)", "로그", false),
            ("LaunchAgents/\(id).plist", "자동 실행 항목", false),
        ]
        // 이름이 너무 짧으면 다른 앱 폴더와 겹치기 쉬워 이름으로는 찾지 않는다.
        let folderName = app.url.deletingPathExtension().lastPathComponent
        for name in Set([app.name, folderName]) where name.count >= 3 {
            candidates += [
                ("Application Support/\(name)", "지원 파일", true),
                ("Caches/\(name)", "캐시", true),
                ("Logs/\(name)", "로그", true),
            ]
        }

        var found: [AppLeftover] = []
        var seen = Set<String>()
        for (relative, kind, byName) in candidates {
            let url = library.appendingPathComponent(relative)
            guard !seen.contains(url.path.lowercased()), Cleaner.itemExists(url) else { continue }
            seen.insert(url.path.lowercased())
            found.append(AppLeftover(url: url, kind: kind, matchedByName: byName))
        }

        // 그룹 컨테이너는 "group.<번들 ID>" 또는 "<팀 ID>.<번들 ID>" 형태가 많다.
        let groups = library.appendingPathComponent("Group Containers", isDirectory: true)
        if let children = try? FileManager.default.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil) {
            let lowerID = id.lowercased()
            for child in children {
                let name = child.lastPathComponent.lowercased()
                guard name == "group.\(lowerID)" || name.hasSuffix(".\(lowerID)"),
                      !seen.contains(child.path.lowercased())
                else { continue }
                seen.insert(child.path.lowercased())
                found.append(AppLeftover(url: child, kind: "그룹 컨테이너", matchedByName: false))
            }
        }
        return found
    }
}
