import Foundation

/// 메뉴 막대에 표시할 수 있는 정보
enum MenuBarItem: String, CaseIterable, Identifiable {
    case freeSpace
    case diskUsage
    case cpu
    case memory
    case battery
    case network
    case junk

    var id: String { rawValue }

    /// 설정 화면에 보이는 이름
    var title: String {
        switch self {
        case .freeSpace: "남은 디스크 공간"
        case .diskUsage: "디스크 사용률"
        case .cpu: "CPU 사용률"
        case .memory: "메모리 사용률"
        case .battery: "배터리 잔량"
        case .network: "네트워크 속도 (업로드/다운로드)"
        case .junk: "정리할 수 있는 정크 파일"
        }
    }

    /// 메뉴 막대에서 값 앞에 붙는 짧은 이름
    var shortLabel: String {
        switch self {
        case .freeSpace: ""  // 디스크 아이콘과 "GB"만으로 뜻이 통한다
        case .diskUsage: "디스크"
        case .cpu: "CPU"
        case .memory: "메모리"
        case .battery: "배터리"
        case .network: ""
        case .junk: "정크"
        }
    }

    /// 메뉴 막대에서 값 앞에 붙는 아이콘 (배터리는 잔량에 따라 따로 고른다)
    var symbol: String {
        switch self {
        case .freeSpace, .diskUsage: "internaldrive"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .battery: "battery.100percent"
        case .network: "network"
        case .junk: "trash"
        }
    }

    /// 몇 초마다 바뀌는 값이라 자주 새로 읽어야 하는지
    var isLive: Bool {
        switch self {
        case .cpu, .memory, .network, .battery: true
        case .freeSpace, .diskUsage, .junk: false
        }
    }
}

/// 메뉴 막대에 표시되는 항목 하나 (아이콘 + 글자)
struct MenuBarSegment: Identifiable, Equatable {
    let id: MenuBarItem
    let symbol: String
    let text: String
    /// 공간 부족 경고 표시
    var isWarning = false
}

/// 메뉴 막대 설정 (UserDefaults에 저장)
enum MenuBarSettings {
    static let itemsKey = "menuBar.items"
    static let showIconKey = "menuBar.showIcon"
    static let showLabelsKey = "menuBar.showLabels"
    static let intervalKey = "menuBar.liveInterval"

    static let defaultItems = MenuBarItem.freeSpace.rawValue
    static let defaultInterval = 3.0
    /// 항목마다 아이콘이 붙으므로 이름(예: "CPU")은 기본으로 숨긴다.
    static let defaultShowLabels = false
    /// 자주 바뀌는 항목이 없을 때의 갱신 주기
    static let slowInterval = 30.0

    /// 저장된 문자열 → 항목 목록 (표시 순서는 MenuBarItem 선언 순서)
    static func items(from raw: String) -> [MenuBarItem] {
        let selected = Set(raw.split(separator: ",").map(String.init))
        return MenuBarItem.allCases.filter { selected.contains($0.rawValue) }
    }

    static func encode(_ items: some Sequence<MenuBarItem>) -> String {
        let selected = Set(items)
        return MenuBarItem.allCases.filter(selected.contains).map(\.rawValue).joined(separator: ",")
    }

    static var currentItems: [MenuBarItem] {
        items(from: UserDefaults.standard.string(forKey: itemsKey) ?? defaultItems)
    }

    static var currentInterval: Double {
        let value = UserDefaults.standard.double(forKey: intervalKey)
        return value > 0 ? value : defaultInterval
    }
}
