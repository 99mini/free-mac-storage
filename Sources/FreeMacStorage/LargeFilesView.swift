import AppKit
import FreeMacStorageCore
import Observation
import SwiftUI

/// "파일 점검" 탭의 상태. 한 번 점검해서 "큰 파일"과 "오래된 파일" 두 보기에 나눠 보여준다.
@MainActor
@Observable
final class LargeFilesModel {
    enum Mode: String, CaseIterable, Identifiable {
        case large, old
        var id: String { rawValue }
        var title: String { self == .large ? "큰 파일" : "오래된 파일" }
    }

    static let sizeChoicesMB = [100, 500, 1000, 5000]
    static let ageChoicesMonths = [3, 6, 12, 24]
    static let oldSizeChoicesMB = [1, 10, 50, 100]

    let paths: SystemPaths
    private let cleaner: Cleaner
    private let safety: SafetyGuard

    var mode: Mode = .large
    var root: URL
    var minimumSizeMB = 500
    var oldAgeMonths = 6
    var oldMinimumSizeMB = 10
    var skipsCodeProjects = true
    /// 오래된 파일 보기의 종류 필터 (nil = 전체)
    var kindFilter: FileKind?

    var results: [FoundFile] = []
    var largeSelection: Set<String> = []
    var oldSelection: Set<String> = []
    var isScanning = false
    var hasScanned = false
    var folderError: String?
    var volumes: [ExternalVolume] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    init(paths: SystemPaths, cleaner: Cleaner) {
        self.paths = paths
        self.cleaner = cleaner
        safety = SafetyGuard(paths: paths)
        root = paths.home.appendingPathComponent("Downloads", isDirectory: true)
    }

    var isExternalRoot: Bool { safety.isOnExternalVolume(root.appendingPathComponent("x")) }

    var largeResults: [FoundFile] { results.filter { $0.reasons.contains(.large) } }
    var oldResults: [FoundFile] { results.filter(\.isOld) }

    /// 지금 보기의 목록 (오래된 파일은 종류 필터 적용)
    var visibleResults: [FoundFile] {
        switch mode {
        case .large: largeResults
        case .old: oldResults.filter { kindFilter == nil || $0.kind == kindFilter }
        }
    }

    /// 지금 보기의 선택. 보기마다 따로 고른다.
    var selection: Set<String> {
        get { mode == .large ? largeSelection : oldSelection }
        set { if mode == .large { largeSelection = newValue } else { oldSelection = newValue } }
    }

    var selectedFiles: [FoundFile] { results.filter { selection.contains($0.id) } }
    var selectedSize: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }

    func count(of kind: FileKind?) -> Int {
        oldResults.filter { kind == nil || $0.kind == kind }.count
    }

    func refreshVolumes() {
        volumes = ExternalVolume.mounted()
    }

    func scan() {
        task?.cancel()
        results = []
        largeSelection = []
        oldSelection = []
        isScanning = true
        let root = root
        let home = paths.home
        let criteria = LargeFileCriteria(
            minimumSize: Int64(minimumSizeMB) * 1_000_000,
            oldFiles: OldFileCriteria(
                minimumAge: Double(oldAgeMonths) * 30 * 24 * 60 * 60,
                minimumSize: Int64(oldMinimumSizeMB) * 1_000_000
            ),
            skipsCodeProjects: skipsCodeProjects
        )
        let work = Task.detached(priority: .userInitiated) {
            LargeFileFinder.scan(root: root, home: home, criteria: criteria)
        }
        task = Task {
            let found = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            if !Task.isCancelled { results = found }
            isScanning = false
            hasScanned = true
        }
    }

    /// 기준을 바꾸면 이미 점검한 경우에만 다시 점검한다.
    func criteriaChanged() {
        if hasScanned || isScanning { scan() }
    }

    func cancel() {
        task?.cancel()
        isScanning = false
    }

    func select(root url: URL) {
        folderError = nil
        root = url
        scan()
    }

    /// 홈 폴더 안이나 외장 볼륨(/Volumes/...) 안의 폴더만 고를 수 있다 (정리 안전 검사가 그 안만 허용하므로).
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = root
        panel.prompt = "이 폴더 점검"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let homePath = paths.home.standardizedFileURL.resolvingSymlinksInPath().path
        let inHome = path == homePath || path.hasPrefix(homePath + "/")
        let onVolume = safety.isOnExternalVolume(url.appendingPathComponent("x"))
        guard inHome || onVolume else {
            folderError = "홈 폴더나 외장 디스크 안의 폴더만 고를 수 있습니다."
            return
        }
        select(root: url)
    }

    func trashSelected() -> CleanupReport {
        let files = selectedFiles
        let report = cleaner.trash(files.map(\.url))
        let failed = Set(report.failures.map(\.path))
        let removed = Set(files.map(\.id)).subtracting(failed)
        results.removeAll { removed.contains($0.id) }
        largeSelection.subtract(removed)
        oldSelection.subtract(removed)
        selection = []
        return report
    }
}

struct LargeFilesView: View {
    @Environment(AppModel.self) private var app
    @State private var confirming = false

    var body: some View {
        @Bindable var model = app.largeFiles

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LocationMenu()
                Spacer()
                Toggle("코드 프로젝트 제외", isOn: $model.skipsCodeProjects)
                    .toggleStyle(.checkbox)
                    .help(".git이 있는 폴더와 node_modules 안은 점검하지 않습니다. 빌드 결과물은 청소 탭의 개발 도구 항목에서 정리하세요.")
                    .disabled(model.isScanning)
                    .onChange(of: model.skipsCodeProjects) { model.criteriaChanged() }
                if model.isScanning {
                    ProgressView().controlSize(.small)
                    Button("중지") { model.cancel() }
                } else {
                    Button(model.hasScanned ? "다시 점검" : "점검 시작") { model.scan() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding([.horizontal, .top], 10)
            if let error = model.folderError {
                Text(error).font(.caption).foregroundStyle(.orange).padding(.top, 4)
            }

            HStack(spacing: 10) {
                Picker("", selection: $model.mode) {
                    ForEach(LargeFilesModel.Mode.allCases) { mode in
                        Text(model.hasScanned ? "\(mode.title) \(mode == .large ? model.largeResults.count : model.oldResults.count)" : mode.title)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                CriteriaControls()
            }
            .padding(10)

            if model.mode == .old && model.hasScanned && !model.oldResults.isEmpty {
                KindFilterBar().padding(.horizontal, 10).padding(.bottom, 8)
            }

            Group {
                if !model.hasScanned && !model.isScanning {
                    ContentUnavailableView(
                        model.mode == .large ? "큰 파일 찾기" : "오래된 파일 찾기",
                        systemImage: model.mode == .large ? "doc.text.magnifyingglass" : "clock.arrow.circlepath",
                        description: Text(emptyDescription(model.mode))
                    )
                } else if model.visibleResults.isEmpty && !model.isScanning {
                    ContentUnavailableView("찾은 파일이 없습니다", systemImage: "checkmark.circle")
                } else {
                    List(model.visibleResults) { file in
                        FoundFileRow(file: file, mode: model.mode)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            Divider()
            HStack {
                Text("선택 \(model.selection.count)개 · \(model.selectedSize.formattedBytes)")
                    .foregroundStyle(.secondary)
                Spacer()
                let visibleIDs = Set(model.visibleResults.map(\.id))
                let allSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: model.selection)
                Button(allSelected ? "선택 해제" : "모두 선택") {
                    if allSelected {
                        model.selection.subtract(visibleIDs)
                    } else {
                        model.selection.formUnion(visibleIDs)
                    }
                }
                .disabled(visibleIDs.isEmpty)
                Button("휴지통으로 이동…") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty)
            }
            .padding(10)
        }
        .onAppear { model.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            model.refreshVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            model.refreshVolumes()
        }
        .confirmationDialog(
            "\(model.selection.count)개 파일을 휴지통으로 옮길까요?",
            isPresented: $confirming
        ) {
            Button("휴지통으로 이동") { app.lastReport = model.trashSelected() }
            Button("취소", role: .cancel) {}
        } message: {
            Text(model.isExternalRoot
                ? "합계 \(model.selectedSize.formattedBytes). 외장 디스크의 휴지통으로 옮겨지며, 휴지통을 비워야 그 디스크의 공간이 확보됩니다."
                : "합계 \(model.selectedSize.formattedBytes). 휴지통에서 되돌릴 수 있고, 휴지통을 비우면 공간이 확보됩니다.")
        }
    }

    private func emptyDescription(_ mode: LargeFilesModel.Mode) -> String {
        switch mode {
        case .large:
            "기준보다 큰 파일을 찾습니다. 날짜와 상관없이 크기만 봅니다. 숨김 파일, 앱 내부, ~/Library, 코드 프로젝트 폴더(선택)는 제외합니다."
        case .old:
            "문서, 동영상, 이미지 등 모든 종류에서 오랫동안 열거나 고치지 않은 파일을 찾습니다. 마지막으로 연 날짜(Spotlight 기록)와 수정일 중 최근 것을 기준으로 합니다. 30일이 지난 설치 파일(.dmg, .pkg 등)도 함께 찾습니다."
        }
    }
}

/// 점검 위치: 홈 폴더, 다운로드, 연결된 외장 디스크, 다른 폴더
private struct LocationMenu: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let model = app.largeFiles
        HStack(spacing: 8) {
            Label(app.displayPath(model.root), systemImage: model.isExternalRoot ? "externaldrive" : "folder")
                .lineLimit(1)
                .truncationMode(.middle)
            Menu("위치 변경") {
                Button("다운로드") { model.select(root: model.paths.home.appendingPathComponent("Downloads", isDirectory: true)) }
                Button("홈 폴더") { model.select(root: model.paths.home) }
                if !model.volumes.isEmpty {
                    Section("외장 디스크") {
                        ForEach(model.volumes) { volume in
                            Button {
                                model.select(root: volume.url)
                            } label: {
                                Label(volume.name, systemImage: "externaldrive")
                            }
                        }
                    }
                }
                Divider()
                Button("다른 폴더…") { model.chooseFolder() }
            }
            .fixedSize()
            .disabled(model.isScanning)
        }
    }
}

private struct CriteriaControls: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var model = app.largeFiles
        HStack(spacing: 8) {
            switch model.mode {
            case .large:
                Picker("크기", selection: $model.minimumSizeMB) {
                    ForEach(LargeFilesModel.sizeChoicesMB, id: \.self) { Text(sizeLabel($0)).tag($0) }
                }
                .fixedSize()
            case .old:
                Picker("안 쓴 기간", selection: $model.oldAgeMonths) {
                    ForEach(LargeFilesModel.ageChoicesMonths, id: \.self) { months in
                        Text(months >= 12 ? "\(months / 12)년 이상" : "\(months)개월 이상").tag(months)
                    }
                }
                .fixedSize()
                Picker("크기", selection: $model.oldMinimumSizeMB) {
                    ForEach(LargeFilesModel.oldSizeChoicesMB, id: \.self) { Text(sizeLabel($0)).tag($0) }
                }
                .fixedSize()
            }
        }
        .onChange(of: model.minimumSizeMB) { model.criteriaChanged() }
        .onChange(of: model.oldAgeMonths) { model.criteriaChanged() }
        .onChange(of: model.oldMinimumSizeMB) { model.criteriaChanged() }
    }

    private func sizeLabel(_ mb: Int) -> String {
        mb >= 1000 ? "\(mb / 1000) GB 이상" : "\(mb) MB 이상"
    }
}

/// 오래된 파일 보기의 종류 필터
private struct KindFilterBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let model = app.largeFiles
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(nil, title: "전체")
                ForEach(FileKind.allCases, id: \.self) { kind in
                    if model.count(of: kind) > 0 { chip(kind, title: kind.title) }
                }
            }
        }
    }

    private func chip(_ kind: FileKind?, title: String) -> some View {
        let model = app.largeFiles
        let selected = model.kindFilter == kind
        return Button {
            model.kindFilter = kind
        } label: {
            Text("\(title) \(model.count(of: kind))")
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

private struct FoundFileRow: View {
    @Environment(AppModel.self) private var app
    let file: FoundFile
    let mode: LargeFilesModel.Mode

    var body: some View {
        let model = app.largeFiles
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { model.selection.contains(file.id) },
                set: { on in
                    if on { model.selection.insert(file.id) } else { model.selection.remove(file.id) }
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()

            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    badge(file.kind.title, color: .secondary)
                    if file.reasons.contains(.oldInstaller) && mode == .old {
                        badge("오래된 설치 파일", color: .orange)
                    }
                }
                Text(app.displayPath(file.url.deletingLastPathComponent()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(file.size.formattedBytes).monospacedDigit()
                if let date = mode == .old ? file.lastActivity : file.modified {
                    Text((mode == .old ? "마지막 사용 " : "수정 ") + date.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button { app.reveal(file.url) } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Finder에서 보기")
        }
        .padding(.vertical, 2)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
    }
}
