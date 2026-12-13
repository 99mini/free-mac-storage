import AppKit
import FreeMacStorageCore
import Observation

enum SizeState: Equatable {
    case unknown
    case scanning
    case size(Int64)

    var bytes: Int64? {
        if case .size(let value) = self { value } else { nil }
    }
}

struct FolderUsage: Identifiable {
    let url: URL
    let size: Int64
    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

struct PlanSummary: Identifiable {
    let rule: CleanupRule
    let itemCount: Int
    let sample: [String]
    let error: String?
    var id: String { rule.id }
}

@MainActor
@Observable
final class AppModel {
    let paths = SystemPaths.current
    let rules: [CleanupRule]
    private let cleaner: Cleaner

    var volume: VolumeStatus?
    var sizes: [String: SizeState] = [:]
    var selection: Set<String> = []
    var runningBundleIDs: Set<String> = []
    var isScanningRules = false
    var isCleaning = false
    var lastReport: CleanupReport?

    var homeUsage: [FolderUsage] = []
    var isScanningHome = false
    var homeProgress = (done: 0, total: 0)
    private var homeTask: Task<Void, Never>?

    init() {
        rules = DefaultRules.all(paths: paths)
        cleaner = Cleaner(paths: paths, logger: .standard(home: paths.home))
    }

    var logFilePath: String { CleanupLogger.standard(home: paths.home).fileURL.path }

    // MARK: 상태

    func refreshStatus() {
        volume = VolumeStatus.read(for: paths.home)
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func blockers(for rule: CleanupRule) -> [BlockingApp] {
        cleaner.blockers(for: rule, runningBundleIDs: runningBundleIDs)
    }

    var selectedRules: [CleanupRule] { rules.filter { selection.contains($0.id) } }

    var selectedSize: Int64 {
        selectedRules.reduce(0) { $0 + (sizes[$1.id]?.bytes ?? 0) }
    }

    func displayPath(_ url: URL) -> String {
        let home = paths.home.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }

    // MARK: 청소 대상 점검

    func scanRules() async {
        refreshStatus()
        isScanningRules = true
        for rule in rules { sizes[rule.id] = .scanning }

        await withTaskGroup(of: (String, Int64).self) { group in
            for rule in rules {
                let id = rule.id
                let targets = rule.targets
                group.addTask {
                    (id, targets.reduce(0) { $0 + DirectorySizer.allocatedSize(of: $1) })
                }
            }
            for await (id, size) in group {
                sizes[id] = .size(size)
                if size == 0 { selection.remove(id) }
            }
        }
        isScanningRules = false
    }

    // MARK: 정리

    func planSummaries() -> [PlanSummary] {
        selectedRules.map { rule in
            do {
                let items = try cleaner.plan(for: rule)
                return PlanSummary(
                    rule: rule,
                    itemCount: items.count,
                    sample: items.prefix(5).map(displayPath),
                    error: nil
                )
            } catch {
                return PlanSummary(rule: rule, itemCount: 0, sample: [], error: error.localizedDescription)
            }
        }
    }

    func clean() async {
        refreshStatus()
        isCleaning = true
        let rules = selectedRules
        let running = runningBundleIDs
        let cleaner = cleaner
        let report = await Task.detached(priority: .userInitiated) {
            cleaner.run(rules: rules, runningBundleIDs: running)
        }.value
        isCleaning = false
        selection.removeAll()
        lastReport = report
        await scanRules()
    }

    // MARK: 홈 폴더 점검

    func scanHome() {
        homeTask?.cancel()
        let children = (try? FileManager.default.contentsOfDirectory(
            at: paths.home, includingPropertiesForKeys: nil, options: []
        )) ?? []
        homeUsage = []
        homeProgress = (0, children.count)
        isScanningHome = true

        homeTask = Task {
            await withTaskGroup(of: FolderUsage.self) { group in
                var pending = children.makeIterator()
                // 디스크를 너무 몰아서 읽지 않도록 동시에 4개까지만 측정한다.
                for _ in 0..<4 {
                    guard let url = pending.next() else { break }
                    group.addTask { FolderUsage(url: url, size: DirectorySizer.allocatedSize(of: url)) }
                }
                for await usage in group {
                    if Task.isCancelled { group.cancelAll(); break }
                    homeUsage.append(usage)
                    homeUsage.sort { $0.size > $1.size }
                    homeProgress.done += 1
                    if let url = pending.next() {
                        group.addTask { FolderUsage(url: url, size: DirectorySizer.allocatedSize(of: url)) }
                    }
                }
            }
            isScanningHome = false
        }
    }

    func cancelHomeScan() {
        homeTask?.cancel()
        isScanningHome = false
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

extension Int64 {
    var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
