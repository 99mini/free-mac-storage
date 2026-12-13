import AppKit
import FreeMacStorageCore
import Observation
import SwiftUI

/// "앱 제거" 탭의 상태
@MainActor
@Observable
final class UninstallerModel {
    let paths: SystemPaths
    private let cleaner: Cleaner

    var apps: [InstalledApp] = []
    var appSizes: [String: Int64] = [:]
    var isLoading = false
    var hasLoaded = false
    var search = ""

    var selectedAppID: String?
    var leftovers: [AppLeftover] = []
    var leftoverSizes: [String: Int64] = [:]
    var leftoverSelection: Set<String> = []
    var isSelectedAppRunning = false

    init(paths: SystemPaths, cleaner: Cleaner) {
        self.paths = paths
        self.cleaner = cleaner
    }

    var filteredApps: [InstalledApp] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query)
        }
    }

    var selectedApp: InstalledApp? { apps.first { $0.id == selectedAppID } }

    var selectedLeftovers: [AppLeftover] { leftovers.filter { leftoverSelection.contains($0.id) } }

    var totalSelectedSize: Int64 {
        guard let app = selectedApp else { return 0 }
        return (appSizes[app.id] ?? 0) + selectedLeftovers.reduce(0) { $0 + (leftoverSizes[$1.id] ?? 0) }
    }

    func load() async {
        isLoading = true
        let roots = paths.applicationRoots
        let own: Set<String> = Bundle.main.bundleIdentifier.map { [$0] } ?? []
        apps = await Task.detached { AppUninstaller.installedApps(in: roots, excludedBundleIDs: own) }.value
        isLoading = false
        hasLoaded = true
        await measure(apps.map(\.url)) { [weak self] path, size in self?.appSizes[path] = size }
    }

    func select(_ id: String?) {
        selectedAppID = id
        leftovers = []
        leftoverSizes = [:]
        leftoverSelection = []
        guard let app = selectedApp else { return }
        leftovers = AppUninstaller.leftovers(for: app, home: paths.home)
        // 번들 ID로 찾은 항목만 기본으로 고른다.
        leftoverSelection = Set(leftovers.filter { !$0.matchedByName }.map(\.id))
        refreshRunning()
        let urls = leftovers.map(\.url)
        Task { await measure(urls) { [weak self] path, size in self?.leftoverSizes[path] = size } }
    }

    func refreshRunning() {
        guard let app = selectedApp else {
            isSelectedAppRunning = false
            return
        }
        isSelectedAppRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    func quitSelectedApp() {
        guard let app = selectedApp else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).forEach { $0.terminate() }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            refreshRunning()
        }
    }

    func uninstallSelected() -> CleanupReport? {
        guard let app = selectedApp else { return nil }
        let report = cleaner.uninstall(app: app, leftovers: selectedLeftovers)
        if !Cleaner.itemExists(app.url) {
            apps.removeAll { $0.id == app.id }
            select(nil)
        } else {
            select(app.id)
        }
        return report
    }

    /// 동시에 4개까지 크기를 잰다.
    private func measure(_ urls: [URL], store: @escaping @MainActor (String, Int64) -> Void) async {
        await withTaskGroup(of: (String, Int64).self) { group in
            var pending = urls.makeIterator()
            for _ in 0..<4 {
                guard let url = pending.next() else { break }
                group.addTask { (url.path, DirectorySizer.allocatedSize(of: url)) }
            }
            for await (path, size) in group {
                store(path, size)
                if let url = pending.next() {
                    group.addTask { (url.path, DirectorySizer.allocatedSize(of: url)) }
                }
            }
        }
    }
}

struct UninstallerView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var model = app.uninstaller

        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("앱 검색", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .padding(8)
                if model.isLoading {
                    ProgressView().frame(maxHeight: .infinity)
                } else {
                    List(model.filteredApps, selection: Binding(
                        get: { model.selectedAppID },
                        set: { model.select($0) }
                    )) { item in
                        AppListRow(app: item, size: model.appSizes[item.id])
                    }
                }
            }
            .frame(width: 280)

            Divider()

            Group {
                if let selected = model.selectedApp {
                    AppDetail(app: selected)
                } else {
                    ContentUnavailableView(
                        "제거할 앱을 고르세요",
                        systemImage: "xmark.app",
                        description: Text("앱과 함께 ~/Library에 남는 캐시, 설정, 지원 파일을 찾아 휴지통으로 옮깁니다. Apple 기본 앱은 목록에 없습니다.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            if !model.hasLoaded { await model.load() }
        }
    }
}

private struct AppListRow: View {
    let app: InstalledApp
    let size: Int64?

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 22, height: 22)
            Text(app.name).lineLimit(1)
            Spacer()
            Text(size.map(\.formattedBytes) ?? "…")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .tag(app.id)
    }
}

private struct AppDetail: View {
    @Environment(AppModel.self) private var appModel
    let app: InstalledApp
    @State private var confirming = false

    var body: some View {
        let model = appModel.uninstaller

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.title2.weight(.semibold))
                    Text([app.version.map { "버전 \($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text(app.url.path).font(.caption).foregroundStyle(.tertiary)
                }
            }

            if model.isSelectedAppRunning {
                HStack {
                    Label("실행 중입니다. 종료한 뒤 제거할 수 있습니다.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("앱 종료") { model.quitSelectedApp() }
                }
                .font(.callout)
            }

            Text("함께 휴지통으로 옮길 항목").font(.headline)
            List {
                LeftoverRow(
                    title: "앱", path: app.url.path, size: model.appSizes[app.id],
                    isOn: .constant(true), note: nil
                )
                .disabled(true)
                ForEach(model.leftovers) { leftover in
                    LeftoverRow(
                        title: leftover.kind,
                        path: appModel.displayPath(leftover.url),
                        size: model.leftoverSizes[leftover.id],
                        isOn: Binding(
                            get: { model.leftoverSelection.contains(leftover.id) },
                            set: { on in
                                if on { model.leftoverSelection.insert(leftover.id) } else { model.leftoverSelection.remove(leftover.id) }
                            }
                        ),
                        note: leftover.matchedByName ? "이름으로 찾음: 다른 앱의 파일일 수 있습니다" : nil
                    )
                }
            }
            if model.leftovers.isEmpty {
                Text("~/Library에 남은 파일을 찾지 못했습니다.").font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Text("합계 \(model.totalSelectedSize.formattedBytes)").foregroundStyle(.secondary)
                Spacer()
                Button("휴지통으로 이동…") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isSelectedAppRunning)
            }
        }
        .padding(14)
        .onAppear { model.refreshRunning() }
        .confirmationDialog("\(app.name)을(를) 제거할까요?", isPresented: $confirming) {
            Button("휴지통으로 이동", role: .destructive) {
                if let report = model.uninstallSelected() { appModel.lastReport = report }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("앱과 고른 \(model.selectedLeftovers.count)개 항목을 휴지통으로 옮깁니다. 휴지통에서 되돌릴 수 있습니다. 관리자 권한으로 설치된 앱은 옮기지 못할 수 있습니다.")
        }
    }
}

private struct LeftoverRow: View {
    let title: String
    let path: String
    let size: Int64?
    @Binding var isOn: Bool
    let note: String?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note {
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Text(size.map(\.formattedBytes) ?? "…")
                .font(.callout.monospacedDigit())
        }
        .padding(.vertical, 2)
    }
}
