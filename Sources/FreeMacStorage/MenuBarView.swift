import AppKit
import FreeMacStorageCore
import SwiftUI

/// 메뉴 막대에 보이는 표시. 설정에서 고른 항목을 이어 붙인다.
///
/// 메뉴 막대 항목은 이미지 하나와 글자 하나까지만 안정적으로 그려진다.
/// - 아이콘을 표시하면: "아이콘+값" 묶음 전체를 템플릿 이미지 하나로 그린다 (밝은/어두운 메뉴 막대에 자동으로 맞춰짐).
/// - 아이콘을 숨기면: "·"로 이은 글자 하나로 표시한다.
struct MenuBarLabel: View {
    let model: AppModel
    @AppStorage(MenuBarSettings.itemsKey) private var itemsRaw = MenuBarSettings.defaultItems
    @AppStorage(MenuBarSettings.showIconKey) private var showIcon = true
    @AppStorage(MenuBarSettings.showLabelsKey) private var showLabels = MenuBarSettings.defaultShowLabels

    var body: some View {
        let segments = model.menuBarSegments(items: MenuBarSettings.items(from: itemsRaw), showLabels: showLabels)
        if segments.isEmpty {
            // 아무것도 표시하지 않으면 메뉴 막대에서 사라지므로 아이콘만 둔다.
            Image(systemName: "internaldrive")
        } else if showIcon {
            Image(nsImage: Self.render(segments))
        } else {
            Text(segments.map { $0.isWarning ? "⚠︎ \($0.text)" : $0.text }.joined(separator: " · ")).monospacedDigit()
        }
    }

    @MainActor
    static func render(_ segments: [MenuBarSegment]) -> NSImage {
        let renderer = ImageRenderer(content: MenuBarSegmentsView(segments: segments, showIcons: true)
            .foregroundStyle(.black))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else {
            return NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Free Mac Storage") ?? NSImage()
        }
        image.isTemplate = true
        image.accessibilityDescription = segments.map(\.text).joined(separator: ", ")
        return image
    }
}

/// 항목별 "아이콘 값"을 나란히 놓은 모양. 메뉴 막대 이미지와 설정 미리 보기가 함께 쓴다.
struct MenuBarSegmentsView: View {
    let segments: [MenuBarSegment]
    let showIcons: Bool

    var body: some View {
        HStack(spacing: showIcons ? 8 : 0) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                if !showIcons && index > 0 { Text(" · ") }
                HStack(spacing: 3) {
                    if showIcons { Image(systemName: segment.symbol) }
                    Text(segment.text)
                }
            }
        }
        .font(.system(size: 13))
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

/// 메뉴 막대 아이콘을 누르면 뜨는 시스템 상태 패널
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            cpu
            Divider()
            memory
            Divider()
            storage
            if model.battery != nil {
                Divider()
                battery
            }
            Divider()
            network
            if let update = model.availableUpdate {
                Divider()
                UpdateActions(update: update)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
            Divider()
            footer
        }
        .frame(width: 320)
        // 패널이 열려 있는 동안만 2초마다 새로 읽는다.
        .task {
            while !Task.isCancelled {
                model.refreshSystem()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: 섹션

    private var cpu: some View {
        let load = model.cpu
        return PanelSection(
            icon: "cpu",
            title: "CPU",
            value: load.map { $0.usage.percentText } ?? "–",
            valueColor: Level.color(load?.usage ?? 0)
        ) {
            StatRow(label: "시스템", value: load.map { $0.system.percentText } ?? "–")
            StatRow(label: "사용자", value: load.map { $0.user.percentText } ?? "–")
            StatRow(label: "대기", value: load.map { $0.idle.percentText } ?? "–")
            Sparkline(values: model.cpuHistory, capacity: AppModel.cpuHistoryCapacity)
                .frame(height: 30)
                .padding(.top, 4)
        }
    }

    private var memory: some View {
        let memory = model.memory
        return PanelSection(
            icon: "memorychip",
            title: "메모리",
            value: memory.map { $0.usedFraction.percentText } ?? "–",
            valueColor: Level.color(memory?.usedFraction ?? 0)
        ) {
            if let pressure = model.memoryPressure {
                StatRow(label: "압력", value: pressure.percentText,
                        valueColor: Level.color(pressure, warn: 0.5, critical: 0.8))
            }
            if let memory {
                StatRow(label: "앱 메모리", value: memory.app.formattedBytes)
                StatRow(label: "와이어드 메모리", value: memory.wired.formattedBytes)
                StatRow(label: "압축됨", value: memory.compressed.formattedBytes)
            }
        }
    }

    private var storage: some View {
        let volume = model.volume
        let fraction = volume?.usedFraction ?? 0
        let tint = model.isLowSpace ? Color.red : Level.color(fraction, warn: 0.8, critical: 0.9)
        return PanelSection(
            icon: "internaldrive",
            title: "저장 공간",
            value: volume.map { "\($0.usedFraction.percentText) 사용" } ?? "–",
            valueColor: tint
        ) {
            if let volume {
                StatRow(label: "사용 / 전체", value: "\(volume.used.formattedBytes) / \(volume.total.formattedBytes)")
                StatRow(label: "남은 공간", value: volume.available.formattedBytes, valueColor: tint)
                MeterBar(fraction: fraction, tint: tint, height: 8)
                    .padding(.vertical, 3)
            }
            if !model.isScanningJunk && model.cleanableJunkSize > 0 {
                StatRow(label: "정리할 수 있는 정크", value: model.cleanableJunkSize.formattedBytes)
            }
        }
    }

    private var battery: some View {
        let battery = model.battery
        return PanelSection(
            icon: BatteryCard.symbol(for: battery),
            title: "배터리",
            value: battery.map { $0.level.percentText } ?? "–",
            valueColor: (battery?.level ?? 1) < 0.2 ? .red : .primary
        ) {
            if let battery {
                StatRow(label: "전원", value: battery.isCharging ? "충전 중" : (battery.isOnACPower ? "전원 어댑터" : "배터리"))
                if let health = battery.health {
                    StatRow(label: "성능 최대치", value: health.percentText,
                            valueColor: health < 0.8 ? .orange : .primary)
                }
                if let cycles = battery.cycleCount {
                    StatRow(label: "사이클 수", value: "\(cycles)회")
                }
                if let temperature = battery.temperatureCelsius {
                    StatRow(label: "온도", value: String(format: "%.1f°C", temperature))
                }
            }
        }
    }

    private var network: some View {
        let network = model.network
        return PanelSection(
            icon: "network",
            title: "네트워크",
            value: network?.displayName ?? "연결 안 됨"
        ) {
            if let network {
                StatRow(label: "로컬 IP", value: network.ipv4 ?? "–")
                StatRow(label: "업로드", value: network.uploadPerSecond.map { Int64($0).formattedRate } ?? "측정 중…")
                StatRow(label: "다운로드", value: network.downloadPerSecond.map { Int64($0).formattedRate } ?? "측정 중…")
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Free Mac Storage 열기") {
                openWindow(id: FreeMacStorageApp.mainWindowID)
                NSApp.activate()
            }
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .help("설정")
            // 메뉴 막대 패널에서 열면 설정 창이 뒤에 깔리므로 앱을 앞으로 가져온다.
            .simultaneousGesture(TapGesture().onEnded { NSApp.activate() })
            Button("종료") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 왼쪽 큰 아이콘 + 오른쪽 "제목 ..... 값"과 세부 항목
struct PanelSection<Content: View>: View {
    let icon: String
    let title: String
    let value: String
    var valueColor: Color = .primary
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 30)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline)
                    Spacer()
                    Text(value)
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(valueColor)
                }
                .padding(.bottom, 2)
                content
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
