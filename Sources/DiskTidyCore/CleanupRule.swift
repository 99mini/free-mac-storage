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

public struct CleanupTarget: Sendable, Hashable {
    public let url: URL
    public let scope: TargetScope

    public init(_ url: URL, scope: TargetScope = .wholeItem) {
        self.url = url.standardizedFileURL
        self.scope = scope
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
    public let risk: RiskLevel
    public let method: CleanupMethod
    public let targets: [CleanupTarget]
    public let blockingApps: [BlockingApp]
    /// 표시 용량이 실제와 다를 수 있는 경우 등 추가 안내.
    public let note: String?

    public init(
        id: String,
        title: String,
        summary: String,
        risk: RiskLevel,
        method: CleanupMethod,
        targets: [CleanupTarget],
        blockingApps: [BlockingApp] = [],
        note: String? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.risk = risk
        self.method = method
        self.targets = targets
        self.blockingApps = blockingApps
        self.note = note
    }
}
