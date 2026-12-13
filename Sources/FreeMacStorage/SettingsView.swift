import FreeMacStorageCore
import SwiftUI

/// 설정 창 (⌘,)
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("일반", systemImage: "gearshape") }
            MenuBarSettingsView()
                .tabItem { Label("메뉴 막대", systemImage: "menubar.rectangle") }
        }
        .frame(width: 480)
    }
}

// MARK: - 일반

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @AppStorage(AlertSettings.enabledKey) private var alertEnabled = AlertSettings.defaultEnabled
    @AppStorage(AlertSettings.thresholdKey) private var thresholdGB = AlertSettings.defaultThresholdGB
    @AppStorage(UpdateSettings.autoCheckKey) private var autoCheckUpdates = UpdateSettings.defaultAutoCheck
    @AppStorage(DockSettings.showDockIconKey) private var showDockIcon = DockSettings.defaultShowDockIcon

    var body: some View {
        Form {
            Section("시작") {
                Toggle("로그인 시 자동 실행", isOn: $launchAtLogin)
                    .disabled(!Bundle.main.isAppBundle)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            try LoginItem.set(enabled)
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                        launchAtLogin = LoginItem.isEnabled
                    }
                if LoginItem.needsApproval {
                    HStack {
                        Text("시스템 설정 > 일반 > 로그인 항목에서 허용해야 합니다.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("로그인 항목 열기") { LoginItem.openSystemSettings() }
                    }
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                if !Bundle.main.isAppBundle {
                    Text("개발 빌드(swift run)에서는 쓸 수 없습니다. 설치된 앱에서 설정하세요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Dock에 아이콘 표시", isOn: $showDockIcon)
                    .onChange(of: showDockIcon) { _, show in DockSettings.apply(show) }
                if !showDockIcon {
                    Text("메뉴 막대 전용으로 동작합니다. 창과 설정은 메뉴 막대 패널에서 열 수 있습니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("남은 공간이 부족하면 알림", isOn: $alertEnabled)
                Picker("기준", selection: $thresholdGB) {
                    ForEach(AlertSettings.thresholdChoicesGB, id: \.self) { gb in
                        Text("\(gb) GB 미만").tag(gb)
                    }
                }
                .disabled(!alertEnabled)
            } header: {
                Text("공간 부족 알림")
            } footer: {
                Text("기준 아래로 내려가면 알림을 한 번 보내고, 메뉴 막대에 경고 아이콘과 남은 공간을 표시합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("업데이트") {
                LabeledContent("현재 버전", value: model.currentVersion.map { "v\($0)" } ?? "개발 빌드")
                Toggle("자동으로 업데이트 확인 (하루 한 번)", isOn: $autoCheckUpdates)
                HStack {
                    if model.isCheckingUpdate {
                        ProgressView().controlSize(.small)
                    } else if let message = model.updateStatusMessage {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("지금 확인") {
                        Task { await model.checkForUpdates(userInitiated: true) }
                    }
                    .disabled(model.isCheckingUpdate)
                }
                if let update = model.availableUpdate {
                    UpdateActions(update: update)
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
        .onChange(of: alertEnabled) { _, enabled in
            if enabled { Notifier.requestAuthorization() }
            model.checkLowSpace()
        }
        .onChange(of: thresholdGB) { model.checkLowSpace() }
    }
}

/// "릴리스 노트" + "업데이트" 버튼 (설정 창과 메뉴 막대 패널이 함께 쓴다)
struct UpdateActions: View {
    @Environment(AppModel.self) private var model
    let update: ReleaseInfo
    @State private var confirming = false

    var body: some View {
        HStack {
            Label("v\(update.version.description) 사용 가능", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.blue)
            Spacer()
            Link("릴리스 노트", destination: update.pageURL)
            Button("업데이트") { confirming = true }
                .buttonStyle(.borderedProminent)
        }
        .confirmationDialog("v\(update.version.description)으로 업데이트할까요?", isPresented: $confirming) {
            Button("업데이트") { model.installUpdate() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("앱이 종료되고, 새 버전을 내려받아 설치한 뒤 다시 열립니다. 몇 초 걸립니다.")
        }
    }
}

// MARK: - 메뉴 막대

struct MenuBarSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MenuBarSettings.itemsKey) private var itemsRaw = MenuBarSettings.defaultItems
    @AppStorage(MenuBarSettings.showIconKey) private var showIcon = true
    @AppStorage(MenuBarSettings.showLabelsKey) private var showLabels = MenuBarSettings.defaultShowLabels
    @AppStorage(MenuBarSettings.intervalKey) private var interval = MenuBarSettings.defaultInterval

    var body: some View {
        let items = MenuBarSettings.items(from: itemsRaw)

        Form {
            Section {
                ForEach(MenuBarItem.allCases) { item in
                    Toggle(item.title, isOn: binding(for: item))
                }
            } header: {
                Text("메뉴 막대에 표시할 정보")
            } footer: {
                Text("메뉴 막대를 누르면 언제든 전체 상태 패널이 열립니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("모양") {
                Toggle("항목별 아이콘 표시", isOn: $showIcon)
                Toggle("항목 이름 표시 (예: CPU 21%)", isOn: $showLabels)
                LabeledContent("미리 보기") {
                    MenuBarPreview(
                        segments: model.menuBarSegments(items: items, showLabels: showLabels),
                        showIcon: showIcon
                    )
                }
            }

            Section {
                Picker("갱신 주기", selection: $interval) {
                    ForEach([1.0, 2, 3, 5, 10], id: \.self) { seconds in
                        Text("\(Int(seconds))초").tag(seconds)
                    }
                }
                .disabled(!items.contains(where: \.isLive))
            } header: {
                Text("새로 고침")
            } footer: {
                Text("CPU, 메모리, 배터리, 네트워크를 표시할 때만 이 주기로 읽습니다. 그 밖의 항목만 표시하면 30초마다 갱신합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: itemsRaw) { model.restartMenuBarUpdates() }
        .onChange(of: interval) { model.restartMenuBarUpdates() }
    }

    private func binding(for item: MenuBarItem) -> Binding<Bool> {
        Binding(
            get: { MenuBarSettings.items(from: itemsRaw).contains(item) },
            set: { isOn in
                var selected = Set(MenuBarSettings.items(from: itemsRaw))
                if isOn { selected.insert(item) } else { selected.remove(item) }
                itemsRaw = MenuBarSettings.encode(selected)
            }
        )
    }
}

/// 메뉴 막대처럼 보이는 미리 보기
private struct MenuBarPreview: View {
    let segments: [MenuBarSegment]
    let showIcon: Bool

    var body: some View {
        Group {
            if segments.isEmpty {
                Image(systemName: "internaldrive")
            } else {
                MenuBarSegmentsView(segments: segments, showIcons: showIcon)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }
}
