import SwiftUI

/// 설정 창 (⌘,): 메뉴 막대에 표시할 정보와 모양
struct SettingsView: View {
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
                Text("여러 개를 고르면 \"·\"로 이어서 표시합니다. 메뉴 막대를 누르면 언제든 전체 상태 패널이 열립니다.")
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
        .frame(width: 460)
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
