import Foundation

public enum RiskLevel: String, Sendable, CaseIterable {
    /// 다시 받을 수 있는 캐시나 임시파일. 지워도 필요할 때 자동으로 다시 생긴다.
    case safe
    /// 개발 도구나 사용자 데이터. 쓰고 있는지 확인한 뒤 지워야 한다.
    case review
}

public enum CleanupMethod: String, Sendable {
    /// 바로 삭제해서 공간을 즉시 확보한다. 캐시처럼 다시 받을 수 있는 것에만 쓴다.
    case delete
    /// 휴지통으로 옮긴다. 휴지통을 비워야 공간이 확보되지만 되돌릴 수 있다.
    case trash
}

public enum TargetScope: String, Sendable {
    /// 폴더 자체를 정리한다.
    case wholeItem
    /// 폴더는 남기고 안의 항목만 정리한다.
    case contents
}

public enum RuleCategory: String, Sendable, CaseIterable {
    /// 앱 캐시, 로그, 임시 복제본처럼 누구에게나 생기는 정크 파일.
    case junk
    /// 개발 도구가 남기는 캐시와 데이터.
    case developer
    /// 휴지통. 비우면 되돌릴 수 없다.
    case trash
}

/// `contents` 범위에서 폴더 안의 어떤 항목을 정리할지 고르는 조건.
public struct ChildFilter: Sendable, Hashable {
    /// 이름이 정확히 같으면 건너뛴다 (대소문자 무시).
    public var excludedNames: Set<String>
    /// 이 접두어로 시작하면 건너뛴다 (대소문자 무시).
    public var excludedPrefixes: [String]
    /// 항목 이름이 실행 중인 앱의 번들 ID나 이름과 같으면 건너뛴다.
    public var skipRunningApps: Bool
    /// 번들 ID가 아닌 폴더 이름 → 그 폴더를 쓰는 앱의 번들 ID (예: "Google" → Chrome).
    public var appAliases: [String: String]

    public init(
        excludedNames: Set<String> = [],
        excludedPrefixes: [String] = [],
        skipRunningApps: Bool = false,
        appAliases: [String: String] = [:]
    ) {
        self.excludedNames = Set(excludedNames.map { $0.lowercased() })
        self.excludedPrefixes = excludedPrefixes.map { $0.lowercased() }
        self.skipRunningApps = skipRunningApps
        self.appAliases = Dictionary(uniqueKeysWithValues: appAliases.map { ($0.key.lowercased(), $0.value) })
    }

    /// - Parameter running: 실행 중인 앱의 번들 ID와 이름 (소문자).
    public func includes(_ name: String, running: Set<String>) -> Bool {
        let lower = name.lowercased()
        if excludedNames.contains(lower) { return false }
        if excludedPrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        if skipRunningApps {
            if running.contains(lower) { return false }
            if let alias = appAliases[lower], running.contains(alias.lowercased()) { return false }
        }
        return true
    }
}

public struct CleanupTarget: Sendable, Hashable {
    public let url: URL
    public let scope: TargetScope
    public let filter: ChildFilter?

    public init(_ url: URL, scope: TargetScope = .wholeItem, filter: ChildFilter? = nil) {
        self.url = url.standardizedFileURL
        self.scope = scope
        self.filter = filter
    }
}

/// 이 앱이 실행 중이면 해당 규칙은 정리하지 않는다.
public struct BlockingApp: Sendable, Hashable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public struct CleanupRule: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let category: RuleCategory
    public let risk: RiskLevel
    public let method: CleanupMethod
    public let targets: [CleanupTarget]
    public let blockingApps: [BlockingApp]
    /// 표시 용량이 실제와 다를 수 있는 경우 등 추가 안내.
    public let note: String?
    /// macOS가 보호하는 위치라서 "전체 디스크 접근" 권한이 있어야 읽고 지울 수 있다.
    public let requiresFullDiskAccess: Bool

    public init(
        id: String,
        title: String,
        summary: String,
        category: RuleCategory = .developer,
        risk: RiskLevel,
        method: CleanupMethod,
        targets: [CleanupTarget],
        blockingApps: [BlockingApp] = [],
        note: String? = nil,
        requiresFullDiskAccess: Bool = false
    ) {
        self.requiresFullDiskAccess = requiresFullDiskAccess
        self.id = id
        self.title = title
        self.summary = summary
        self.category = category
        self.risk = risk
        self.method = method
        self.targets = targets
        self.blockingApps = blockingApps
        self.note = note
    }
}
