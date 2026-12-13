import AppKit
import FreeMacStorageCore
import Observation
import SwiftUI

/// "큰 파일" 탭의 상태: 점검할 폴더, 기준, 결과, 선택
@MainActor
@Observable
final class LargeFilesModel {
    static let sizeChoicesMB = [100, 500, 1000, 5000]

    let home: URL
    private let cleaner: Cleaner

    var root: URL
    var minimumSizeMB = 500
    var results: [FoundFile] = []
    var selection: Set<String> = []
    var isScanning = false
    var hasScanned = false
    var folderError: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(home: URL, cleaner: Cleaner) {
        self.home = home
        self.cleaner = cleaner
        root = home.appendingPathComponent("Downloads", isDirectory: true)
    }

    var selectedFiles: [FoundFile] { results.filter { selection.contains($0.id) } }
    var selectedSize: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }

    func scan() {
        task?.cancel()
        results = []
        selection = []
        isScanning = true
        let root = root
        let home = home
        let criteria = LargeFileCriteria(minimumSize: Int64(minimumSizeMB) * 1_000_000)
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

    func cancel() {
        task?.cancel()
        isScanning = false
    }

    /// 홈 폴더 안의 폴더만 고를 수 있다 (정리 안전 검사가 홈 폴더 안만 허용하므로).
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = root
        panel.prompt = "이 폴더 점검"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        guard path == homePath || path.hasPrefix(homePath + "/") else {
            folderError = "홈 폴더 안의 폴더만 고를 수 있습니다."
            return
        }
        folderError = nil
        root = url
        scan()
    }

    func trashSelected() -> CleanupReport {
        let files = selectedFiles
        let report = cleaner.trash(files.map(\.url))
        let failed = Set(report.failures.map(\.path))
        results.removeAll { file in selection.contains(file.id) && !failed.contains(file.url.path) }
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
                Label(app.displayPath(model.root), systemImage: "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("폴더 변경…") { model.chooseFolder() }
                    .disabled(model.isScanning)
                Spacer()
                Picker("크기 기준", selection: $model.minimumSizeMB) {
                    ForEach(LargeFilesModel.sizeChoicesMB, id: \.self) { mb in
                        Text(mb >= 1000 ? "\(mb / 1000) GB 이상" : "\(mb) MB 이상").tag(mb)
                    }
                }
                .fixedSize()
                .disabled(model.isScanning)
                if model.isScanning {
                    ProgressView().controlSize(.small)
                    Button("중지") { model.cancel() }
                } else {
                    Button(model.hasScanned ? "다시 점검" : "점검 시작") { model.scan() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(10)
            if let error = model.folderError {
                Text(error).font(.caption).foregroundStyle(.orange).padding(.bottom, 6)
            }

            Group {
                if !model.hasScanned && !model.isScanning {
                    ContentUnavailableView(
                        "큰 파일과 오래된 설치 파일 찾기",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("기준보다 큰 파일과, 30일이 지난 설치 파일(.dmg, .pkg, .iso, .xip)을 찾습니다. 숨김 파일과 앱 내부, ~/Library는 제외합니다.")
                    )
                } else if model.results.isEmpty && !model.isScanning {
                    ContentUnavailableView("찾은 파일이 없습니다", systemImage: "checkmark.circle")
                } else {
                    List(model.results) { file in
                        FoundFileRow(file: file)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            Divider()
            HStack {
                Text("선택 \(model.selection.count)개 · \(model.selectedSize.formattedBytes)")
                    .foregroundStyle(.secondary)
                Spacer()
                Button(model.selection.count == model.results.count && !model.results.isEmpty ? "선택 해제" : "모두 선택") {
                    if model.selection.count == model.results.count {
                        model.selection = []
                    } else {
                        model.selection = Set(model.results.map(\.id))
                    }
                }
                .disabled(model.results.isEmpty)
                Button("휴지통으로 이동…") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty)
            }
            .padding(10)
        }
        .confirmationDialog(
            "\(model.selection.count)개 파일을 휴지통으로 옮길까요?",
            isPresented: $confirming
        ) {
            Button("휴지통으로 이동") { app.lastReport = model.trashSelected() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("합계 \(model.selectedSize.formattedBytes). 휴지통에서 되돌릴 수 있고, 휴지통을 비우면 공간이 확보됩니다.")
        }
    }
}

private struct FoundFileRow: View {
    @Environment(AppModel.self) private var app
    let file: FoundFile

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
                    ForEach(file.reasons.sorted { $0.rawValue < $1.rawValue }, id: \.self) { reason in
                        Text(reason == .large ? "큰 파일" : "오래된 설치 파일")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                (reason == .large ? Color.blue : Color.orange).opacity(0.15),
                                in: Capsule()
                            )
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
                if let modified = file.modified {
                    Text(modified.formatted(.relative(presentation: .named)))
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
}
