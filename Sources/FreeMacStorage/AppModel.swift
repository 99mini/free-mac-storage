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

struct AppMemoryUsage: Identifiable {
    let pid: pid_t
    let name: String
    let icon: NSImage?
    let footprint: Int64
    var id: pid_t { pid }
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
    /// "큰 파일" 탭
    let largeFiles: LargeFilesModel
    /// "앱 제거" 탭
    let uninstaller: UninstallerModel

    var volume: VolumeStatus?
    var sizes: [String: SizeState] = [:]
    var selection: Set<String> = []
    /// 실행 중인 앱의 번들 ID와 이름
    var runningApps: Set<String> = []
    var isScanningRules = false
    var isCleaning = false
    var isConfirmingCleanup = false
    var lastReport: CleanupReport?

    var memory: MemoryStatus?
    var memoryPressure: Double?
    var topApps: [AppMemoryUsage] = []
    var cpu: CPULoad?
    /// 최근 CPU 사용률 (0...1), 오래된 것부터
    var cpuHistory: [Double] = []
    static let cpuHistoryCapacity = 60
    var battery: BatteryInfo?
    var network: NetworkSnapshot?
    @ObservationIgnored private var cpuSampler = CPUSampler()
    @ObservationIgnored private var networkSampler = NetworkSampler()

    var homeUsage: [FolderUsage] = []
    var isScanningHome = false
    var homeProgress = (done: 0, total: 0)
    private var homeTask: Task<Void, Never>?

    @ObservationIgnored private var menuBarTask: Task<Void, Never>?

    init() {
        rules = DefaultRules.all(paths: paths)
        cleaner = Cleaner(paths: paths, logger: .standard(home: paths.home))
        largeFiles = LargeFilesModel(home: paths.home, cleaner: cleaner)
        uninstaller = UninstallerModel(paths: paths, cleaner: cleaner)
        restartMenuBarUpdates()
        startUpdateChecks()
    }

    // MARK: 업데이트

    var availableUpdate: ReleaseInfo?
    var updateStatusMessage: String?
    var isCheckingUpdate = false
    @ObservationIgnored private var updateTask: Task<Void, Never>?

    var currentVersion: AppVersion? { Bundle.main.shortVersion.flatMap(AppVersion.init) }

    /// 실행 5초 뒤, 그 다음부터 하루에 한 번 확인한다 (설정에서 끌 수 있음).
    private func startUpdateChecks() {
        guard Bundle.main.isAppBundle else { return }
        updateTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                if UpdateSettings.autoCheck { await self?.checkForUpdates(userInitiated: false) }
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard let current = currentVersion else {
            updateStatusMessage = "개발 빌드에서는 업데이트를 확인하지 않습니다."
            return
        }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        do {
            let latest = try await UpdateChecker.latestRelease()
            if latest.version > current {
                availableUpdate = latest
                updateStatusMessage = "새 버전 v\(latest.version)을 설치할 수 있습니다."
            } else {
                availableUpdate = nil
                updateStatusMessage = "최신 버전입니다 (v\(current))."
            }
        } catch {
            if userInitiated { updateStatusMessage = "확인하지 못했습니다: \(error.localizedDescription)" }
        }
    }

    /// 설치 스크립트를 앱과 분리된 프로세스로 실행하고 앱을 끝낸다.
    /// 스크립트가 새 버전을 설치한 뒤 앱을 다시 연다.
    func installUpdate() {
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.freemacstorage.FreeMacStorage"
        let script = "sleep 1; \(UpdateSettings.installCommand) && open -b \(bundleID)"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            updateStatusMessage = "업데이트를 시작하지 못했습니다: \(error.localizedDescription)"
        }
    }

    // MARK: 메뉴 막대

    /// 메뉴 막대에 표시할 값을 창과 패널이 닫혀 있어도 갱신한다.
    /// CPU·메모리처럼 자주 바뀌는 항목이 있을 때만 짧은 주기로 읽는다.
    /// 설정이 바뀌면 다시 호출해 바로 반영한다.
    func restartMenuBarUpdates() {
        menuBarTask?.cancel()
        menuBarTask = Task { [weak self] in
            while !Task.isCancelled {
                let items = MenuBarSettings.currentItems
                self?.refreshMenuBar(items)
                let live = items.contains(where: \.isLive)
                let interval = live ? MenuBarSettings.currentInterval : MenuBarSettings.slowInterval
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func refreshMenuBar(_ items: [MenuBarItem]) {
        volume = VolumeStatus.read(for: paths.home)
        checkLowSpace()
        if items.contains(.cpu) { sampleCPU() }
        if items.contains(.memory) { memory = MemoryStatus.read() }
        if items.contains(.battery) { battery = BatteryInfo.read() }
        if items.contains(.network) { network = networkSampler.sample() }
    }

    // MARK: 공간 부족 알림

    /// 알림이 켜져 있고 남은 공간이 기준보다 적은지. 메뉴 막대와 저장 공간 카드에서 강조한다.
    var isLowSpace = false
    @ObservationIgnored private var lowSpaceMonitor = LowSpaceMonitor()

    func checkLowSpace() {
        guard let volume, AlertSettings.isEnabled else {
            isLowSpace = false
            return
        }
        let threshold = AlertSettings.thresholdBytes
        if lowSpaceMonitor.update(available: volume.available, threshold: threshold) {
            Notifier.notifyLowSpace(available: volume.available, threshold: threshold)
        }
        isLowSpace = lowSpaceMonitor.isLow
    }

    /// 메뉴 막대에 보일 항목별 아이콘과 글자.
    /// 공간이 부족하면 남은 공간 항목을 경고 아이콘과 함께 맨 앞에 둔다 (선택하지 않았어도).
    func menuBarSegments(items: [MenuBarItem], showLabels: Bool) -> [MenuBarSegment] {
        var items = items
        if isLowSpace {
            items.removeAll { $0 == .freeSpace }
            items.insert(.freeSpace, at: 0)
        }
        return items.compactMap { item in
            guard let value = menuBarValue(item) else { return nil }
            let label = showLabels ? item.shortLabel : ""
            let warn = isLowSpace && item == .freeSpace
            let symbol = switch item {
            case .battery: BatteryCard.symbol(for: battery)
            case .freeSpace where warn: "exclamationmark.triangle.fill"
            default: item.symbol
            }
            return MenuBarSegment(
                id: item,
                symbol: symbol,
                text: label.isEmpty ? value : "\(label) \(value)",
                isWarning: warn
            )
        }
    }

    /// 아이콘 없이 표시할 때의 글자 (예: "58 GB · CPU 21% · 메모리 66%")
    func menuBarText(items: [MenuBarItem], showLabels: Bool) -> String {
        menuBarSegments(items: items, showLabels: showLabels)
            .map { $0.isWarning ? "⚠︎ \($0.text)" : $0.text }
            .joined(separator: " · ")
    }

    private func menuBarValue(_ item: MenuBarItem) -> String? {
        switch item {
        case .freeSpace:
            volume.map { String(format: "%.0f GB", Double($0.available) / 1_000_000_000) }
        case .diskUsage:
            volume.map { "\(Int(($0.usedFraction * 100).rounded()))%" }
        case .cpu:
            cpu.map { "\(Int(($0.usage * 100).rounded()))%" }
        case .memory:
            memory.map { "\(Int(($0.usedFraction * 100).rounded()))%" }
        case .battery:
            battery.map { "\(Int(($0.level * 100).rounded()))%" }
        case .network:
            network.map { snapshot in
                let up = Int64(snapshot.uploadPerSecond ?? 0).formattedRate
                let down = Int64(snapshot.downloadPerSecond ?? 0).formattedRate
                return "↑\(up) ↓\(down)"
            }
        case .junk:
            isScanningJunk ? nil : cleanableJunkSize.formattedBytes
        }
    }

    var logFilePath: String { CleanupLogger.standard(home: paths.home).fileURL.path }

    // MARK: 상태

    // MARK: 도구 명령으로 정리

    let tools = ToolCleanup.all
    /// nil이면 측정 중
    var toolMeasurements: [String: ToolMeasurement?] = [:]
    var runningToolID: String?

    func measureTools() async {
        for tool in tools { toolMeasurements[tool.id] = .some(nil) }
        await withTaskGroup(of: (String, ToolMeasurement).self) { group in
            for tool in tools {
                group.addTask { (tool.id, tool.measure()) }
            }
            for await (id, measurement) in group {
                toolMeasurements[id] = .some(measurement)
            }
        }
    }

    func runTool(_ tool: ToolCleanup) async {
        runningToolID = tool.id
        let logger = CleanupLogger.standard(home: paths.home)
        var report = CleanupReport()
        report.availableBefore = VolumeStatus.read(for: paths.home)?.available
        logger.log("명령 실행: \(tool.commandDescription)")
        let result = await Task.detached(priority: .userInitiated) { tool.run() }.value
        logger.log("명령 종료(\(result.status)): \(tool.commandDescription)")
        report.availableAfter = VolumeStatus.read(for: paths.home)?.available
        let lastLines = result.output.split(whereSeparator: \.isNewline).suffix(3).joined(separator: "\n")
        if result.succeeded {
            report.notes.append("\(tool.title): 완료")
            if !lastLines.isEmpty { report.notes.append(lastLines) }
        } else {
            report.failures.append(CleanupFailure(path: tool.commandDescription, reason: lastLines))
        }
        runningToolID = nil
        lastReport = report
        await measureTools()
    }

    /// "전체 디스크 접근" 권한 (휴지통을 읽고 비우는 데 필요)
    var hasFullDiskAccess = false

    /// 권한이 없을 때: Finder에게 휴지통 비우기를 요청하고, 확보된 공간을 결과 창으로 보여준다.
    func emptyTrashWithFinder() async {
        var report = CleanupReport()
        report.availableBefore = VolumeStatus.read(for: paths.home)?.available
        if let error = FinderTrash.empty() {
            report.failures.append(CleanupFailure(path: "Finder", reason: error))
        } else {
            report.deletedCount = 1
        }
        // Finder는 비동기로 지우므로 잠시 기다린 뒤 여유 공간을 잰다.
        try? await Task.sleep(for: .seconds(2))
        report.availableAfter = VolumeStatus.read(for: paths.home)?.available
        lastReport = report
        await scanRules()
    }

    func refreshStatus() {
        hasFullDiskAccess = FullDiskAccess.isGranted(home: paths.home)
        volume = VolumeStatus.read(for: paths.home)
        var running = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { running.insert(id) }
            if let name = app.localizedName { running.insert(name) }
        }
        runningApps = running
    }

    func blockers(for rule: CleanupRule) -> [BlockingApp] {
        cleaner.blockers(for: rule, runningBundleIDs: runningApps)
    }

    func isSelectable(_ rule: CleanupRule) -> Bool {
        blockers(for: rule).isEmpty && (sizes[rule.id]?.bytes ?? 0) > 0
    }

    var selectedRules: [CleanupRule] { rules.filter { selection.contains($0.id) } }

    var selectedSize: Int64 { total(of: selectedRules) }

    var junkRules: [CleanupRule] { rules.filter { $0.category == .junk } }

    /// 지금 정리할 수 있는 정크 파일 크기 (실행 중인 앱 때문에 막힌 항목 제외).
    var cleanableJunkSize: Int64 { total(of: junkRules.filter(isSelectable)) }

    var isScanningJunk: Bool { junkRules.contains { sizes[$0.id] == .scanning } }

    private func total(of rules: [CleanupRule]) -> Int64 {
        rules.reduce(0) { $0 + (sizes[$1.id]?.bytes ?? 0) }
    }

    func displayPath(_ url: URL) -> String {
        let home = paths.home.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }

    // MARK: 청소 대상 점검

    func scanRules() async {
        refreshStatus()
        // 도구 명령 측정은 외부 프로그램을 실행하므로 따로 진행한다.
        Task { await measureTools() }
        isScanningRules = true
        for rule in rules { sizes[rule.id] = .scanning }

        let cleaner = cleaner
        let running = runningApps
        await withTaskGroup(of: (String, Int64).self) { group in
            for rule in rules {
                group.addTask { (rule.id, cleaner.measure(rule, runningApps: running)) }
            }
            for await (id, size) in group {
                sizes[id] = .size(size)
            }
        }
        selection = selection.filter { id in rules.first { $0.id == id }.map(isSelectable) ?? false }
        isScanningRules = false
    }

    // MARK: 정리

    /// 정크 파일 카드의 "정리": 정리할 수 있는 정크 항목만 골라 확인 창을 띄운다.
    func confirmJunkCleanup() {
        selection = Set(junkRules.filter(isSelectable).map(\.id))
        if !selection.isEmpty { isConfirmingCleanup = true }
    }

    func planSummaries() -> [PlanSummary] {
        selectedRules.map { rule in
            do {
                let items = try cleaner.plan(for: rule, runningApps: runningApps)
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
        let running = runningApps
        let cleaner = cleaner
        let report = await Task.detached(priority: .userInitiated) {
            cleaner.run(rules: rules, runningBundleIDs: running)
        }.value
        isCleaning = false
        selection.removeAll()
        lastReport = report
        await scanRules()
    }

    // MARK: 시스템 정보

    /// 요약 탭이 보이는 동안 주기적으로 호출된다.
    func refreshSystem() {
        sampleCPU()
        memoryPressure = MemoryStatus.pressure()
        battery = BatteryInfo.read()
        network = networkSampler.sample()
        volume = VolumeStatus.read(for: paths.home)
        refreshMemory()
    }

    private func sampleCPU() {
        guard let load = cpuSampler.sample() else { return }
        cpu = load
        cpuHistory.append(load.usage)
        if cpuHistory.count > Self.cpuHistoryCapacity {
            cpuHistory.removeFirst(cpuHistory.count - Self.cpuHistoryCapacity)
        }
    }

    func refreshMemory() {
        memory = MemoryStatus.read()
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid()
        }
        topApps = apps.compactMap { app in
            guard let footprint = MemoryStatus.footprint(of: app.processIdentifier) else { return nil }
            return AppMemoryUsage(
                pid: app.processIdentifier,
                name: app.localizedName ?? app.bundleIdentifier ?? "\(app.processIdentifier)",
                icon: app.icon,
                footprint: footprint
            )
        }
        .sorted { $0.footprint > $1.footprint }
        .prefix(6)
        .map { $0 }
    }

    /// 앱에 정상 종료를 요청한다. 저장하지 않은 문서가 있으면 앱이 직접 물어본다.
    func quit(_ app: AppMemoryUsage) {
        NSRunningApplication(processIdentifier: app.pid)?.terminate()
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            refreshMemory()
        }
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

extension Double {
    /// 0.666 → "66.6%"
    var percentText: String {
        formatted(.percent.precision(.fractionLength(1)))
    }
}

extension Int64 {
    var formattedBytes: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false  // "Zero KB" 대신 "0 바이트"
        return formatter.string(fromByteCount: self)
    }

    var formattedRate: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: self) + "/s"
    }

    /// "13.2 GB" → ("13.2", "GB")
    var formattedBytesParts: (value: String, unit: String) {
        let text = formattedBytes
        guard let space = text.lastIndex(of: " ") else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }
}
