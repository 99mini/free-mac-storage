import Foundation

public struct CleanupFailure: Sendable, Hashable {
    public let path: String
    public let reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

public struct SkippedRule: Sendable, Hashable {
    public let title: String
    public let reason: String
}

public struct CleanupReport: Sendable {
    public var deletedCount = 0
    public var trashedCount = 0
    public var failures: [CleanupFailure] = []
    public var skipped: [SkippedRule] = []
    public var availableBefore: Int64?
    public var availableAfter: Int64?
    /// 명령 실행처럼 항목 수로 나타낼 수 없는 결과 설명
    public var notes: [String] = []

    public init() {}

    /// 폴더 크기 합이 아니라 정리 전후 디스크 여유 공간의 차이.
    public var freedBytes: Int64? {
        guard let before = availableBefore, let after = availableAfter else { return nil }
        return max(0, after - before)
    }
}

public struct Cleaner: Sendable {
    public let paths: SystemPaths
    private let safety: SafetyGuard
    private let logger: CleanupLogger?

    public init(paths: SystemPaths, logger: CleanupLogger? = nil) {
        self.paths = paths
        self.safety = SafetyGuard(paths: paths)
        self.logger = logger
    }

    /// 실행 중이라서 이 규칙을 막는 앱 목록.
    public func blockers(for rule: CleanupRule, runningBundleIDs: Set<String>) -> [BlockingApp] {
        rule.blockingApps.filter { runningBundleIDs.contains($0.bundleID) }
    }

    /// 규칙을 실행하면 실제로 정리될 항목 목록. 아무것도 지우지 않는다.
    /// - Parameter runningApps: 실행 중인 앱의 번들 ID와 이름. 필터가 실행 중인 앱의 캐시를 건너뛸 때 쓴다.
    public func plan(for rule: CleanupRule, runningApps: Set<String> = []) throws -> [URL] {
        let fm = FileManager.default
        let running = Set(runningApps.map { $0.lowercased() })
        var items: [URL] = []
        for target in rule.targets {
            guard Self.itemExists(target.url) else { continue }
            switch target.scope {
            case .wholeItem:
                try safety.validateRemovable(target.url)
                items.append(target.url)
            case .contents:
                try safety.validateContainer(target.url)
                let children = try fm.contentsOfDirectory(at: target.url, includingPropertiesForKeys: nil, options: [])
                for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    if let filter = target.filter, !filter.includes(child.lastPathComponent, running: running) {
                        continue
                    }
                    try safety.validateRemovable(child)
                    items.append(child)
                }
            }
        }
        return items
    }

    /// 규칙을 실행하면 정리될 항목들의 크기 합. 경로가 안전 검사를 통과하지 못하면 0.
    public func measure(_ rule: CleanupRule, runningApps: Set<String> = []) -> Int64 {
        guard let items = try? plan(for: rule, runningApps: runningApps) else { return 0 }
        var total: Int64 = 0
        for item in items {
            if Task.isCancelled { break }
            total += DirectorySizer.allocatedSize(of: item)
        }
        return total
    }

    /// - Parameter runningBundleIDs: 실행 중인 앱의 번들 ID (이름을 함께 넣어도 된다).
    public func run(rules: [CleanupRule], runningBundleIDs: Set<String>) -> CleanupReport {
        let fm = FileManager.default
        var report = CleanupReport()
        report.availableBefore = VolumeStatus.read(for: paths.home)?.available
        logger?.log("정리 시작: \(rules.map(\.id).joined(separator: ", "))")

        for rule in rules {
            let blocking = blockers(for: rule, runningBundleIDs: runningBundleIDs)
            if !blocking.isEmpty {
                let names = blocking.map(\.name).joined(separator: ", ")
                report.skipped.append(SkippedRule(title: rule.title, reason: "\(names) 실행 중"))
                logger?.log("건너뜀 \(rule.id): \(names) 실행 중")
                continue
            }

            let items: [URL]
            do {
                items = try plan(for: rule, runningApps: runningBundleIDs)
            } catch {
                report.skipped.append(SkippedRule(title: rule.title, reason: error.localizedDescription))
                logger?.log("건너뜀 \(rule.id): \(error.localizedDescription)")
                continue
            }

            for item in items {
                do {
                    // 계획과 실행 사이에 경로가 바뀌었을 수 있으니 한 번 더 검사한다.
                    try safety.validateRemovable(item)
                    switch rule.method {
                    case .delete:
                        try fm.removeItem(at: item)
                        report.deletedCount += 1
                        logger?.log("삭제 \(item.path)")
                    case .trash:
                        try fm.trashItem(at: item, resultingItemURL: nil)
                        report.trashedCount += 1
                        logger?.log("휴지통 \(item.path)")
                    }
                } catch {
                    report.failures.append(CleanupFailure(path: item.path, reason: error.localizedDescription))
                    logger?.log("실패 \(item.path): \(error.localizedDescription)")
                }
            }
        }

        report.availableAfter = VolumeStatus.read(for: paths.home)?.available
        if let freed = report.freedBytes {
            logger?.log("정리 끝: 확보 \(freed) bytes")
        }
        return report
    }

    /// 사용자가 고른 항목(큰 파일, 앱과 남은 파일 등)을 휴지통으로 옮긴다.
    /// 각 항목은 옮기기 직전에 안전 검사를 거친다.
    /// - Parameter move: 테스트에서 실제 휴지통 대신 다른 동작을 넣을 때 쓴다.
    public func trash(
        _ urls: [URL],
        move: (URL) throws -> Void = Cleaner.moveToTrash
    ) -> CleanupReport {
        let safety = safety
        let items: [TrashItem] = urls.map { ($0, { try safety.validateUserPicked($0) }) }
        var report = trash(items, move: move, volume: urls.first)
        if report.trashedCount > 0, urls.contains(where: safety.isOnExternalVolume) {
            report.notes.append("외장 디스크에서 옮긴 파일은 그 디스크의 휴지통에 있습니다. Finder에서 휴지통을 비워야 외장 디스크 공간이 확보됩니다.")
        }
        return report
    }

    /// (옮길 항목, 옮기기 직전에 실행할 안전 검사)
    private typealias TrashItem = (url: URL, validate: (URL) throws -> Void)

    /// 앱 제거: 앱 번들(응용 프로그램 폴더 바로 아래만 허용)과 고른 남은 파일을 휴지통으로 옮긴다.
    public func uninstall(
        app: InstalledApp,
        leftovers: [AppLeftover],
        move: (URL) throws -> Void = Cleaner.moveToTrash
    ) -> CleanupReport {
        let safety = safety
        let items: [TrashItem] = [(app.url, { try safety.validateApplicationBundle($0) })]
            + leftovers.map { ($0.url, { try safety.validateRemovable($0) }) }
        logger?.log("앱 제거: \(app.name) (\(app.bundleID))")
        return trash(items, move: move)
    }

    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// - Parameter volume: 확보 공간을 잴 볼륨 위의 경로 (기본: 홈 폴더)
    private func trash(
        _ items: [TrashItem],
        move: (URL) throws -> Void,
        volume: URL? = nil
    ) -> CleanupReport {
        // 옮긴 뒤에는 파일이 없으므로 그 폴더로 볼륨을 잰다.
        let volume = volume?.deletingLastPathComponent() ?? paths.home
        var report = CleanupReport()
        report.availableBefore = VolumeStatus.read(for: volume)?.available
        for (url, validate) in items {
            do {
                try validate(url)
                try move(url)
                report.trashedCount += 1
                logger?.log("휴지통 \(url.path)")
            } catch {
                report.failures.append(CleanupFailure(path: url.path, reason: error.localizedDescription))
                logger?.log("실패 \(url.path): \(error.localizedDescription)")
            }
        }
        report.availableAfter = VolumeStatus.read(for: volume)?.available
        return report
    }

    /// 깨진 심볼릭 링크도 "존재"로 본다 (링크 자체는 정리 대상).
    public static func itemExists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
}

/// ~/Library/Logs/FreeMacStorage/cleanup.log 에 정리 기록을 남긴다.
public struct CleanupLogger: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func standard(home: URL) -> CleanupLogger {
        CleanupLogger(fileURL: home.appendingPathComponent("Library/Logs/FreeMacStorage/cleanup.log"))
    }

    public func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
