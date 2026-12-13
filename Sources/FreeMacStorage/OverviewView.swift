import FreeMacStorageCore
import SwiftUI

/// 요약 탭
///
/// ┌ 메모리 (게이지) ──┐ ┌ 정크 파일 (게이지) ┐
/// ┌ CPU ─────────────┐ ┌ 저장 공간 ─────────┐
/// ┌ 배터리 ──────────┐ ┌ 네트워크 ──────────┐
/// ┌ 메모리를 많이 쓰는 앱 ─────────────────┐
struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            OverviewContent()
        }
        // 요약 탭이 보이는 동안만 2초마다 새로 읽는다.
        .task {
            while !Task.isCancelled {
                model.refreshSystem()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

struct OverviewContent: View {
    var body: some View {
            VStack(spacing: 14) {
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        MemoryCard()
                        JunkCard()
                    }
                    GridRow {
                        CPUCard()
                        StorageCard()
                    }
                    GridRow {
                        BatteryCard()
                        NetworkCard()
                    }
                }
                TopAppsCard()
            }
            .padding(14)
    }
}

// MARK: - 공통 카드

struct Card<Content: View>: View {
    let title: String
    let systemImage: String
    var value: String?
    var valueColor: Color = .primary
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                if let value {
                    Text(value)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(valueColor)
                        .contentTransition(.numericText())
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6))
        )
    }
}

/// "라벨 ........ 값" 한 줄
struct StatRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().foregroundStyle(valueColor)
        }
        .font(.callout)
    }
}

enum Level {
    static func color(_ fraction: Double, warn: Double = 0.7, critical: Double = 0.85) -> Color {
        switch fraction {
        case ..<warn: .green
        case ..<critical: .orange
        default: .red
        }
    }
}

// MARK: - 메모리

struct MemoryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let memory = model.memory
        let fraction = memory?.usedFraction ?? 0

        Card(
            title: "메모리",
            systemImage: "memorychip",
            value: memory.map { $0.usedFraction.percentText },
            valueColor: Level.color(fraction)
        ) {
            if let memory {
                let parts = memory.used.formattedBytesParts
                LiquidGauge(fraction: fraction, tint: Level.color(fraction)) {
                    GaugeLabel(value: parts.value, unit: "\(parts.unit) / \(memory.total.formattedBytes)")
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 5) {
                    if let pressure = model.memoryPressure {
                        StatRow(label: "압력", value: pressure.percentText,
                                valueColor: Level.color(pressure, warn: 0.5, critical: 0.8))
                    }
                    StatRow(label: "앱 메모리", value: memory.app.formattedBytes)
                    StatRow(label: "와이어드 메모리", value: memory.wired.formattedBytes)
                    StatRow(label: "압축됨", value: memory.compressed.formattedBytes)
                    StatRow(label: "캐시된 파일", value: memory.cached.formattedBytes)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 150)
            }
        }
    }
}

// MARK: - 정크 파일

struct JunkCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let junk = model.cleanableJunkSize
        let available = model.volume?.available ?? 0
        let fraction = junk > 0 ? Double(junk) / Double(max(available + junk, 1)) : 0
        let scanning = model.isScanningJunk

        Card(
            title: "정크 파일",
            systemImage: "trash",
            value: scanning ? nil : junk.formattedBytes
        ) {
            RingGauge(fraction: scanning ? 0 : fraction) {
                if scanning {
                    ProgressView()
                } else {
                    let parts = junk.formattedBytesParts
                    GaugeLabel(value: parts.value, unit: parts.unit)
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 5) {
                ForEach(model.junkRules) { rule in
                    JunkRow(rule: rule)
                }
            }

            Spacer(minLength: 0)

            Text(caption(junk: junk, available: available, scanning: scanning))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)

            Button {
                model.confirmJunkCleanup()
            } label: {
                Text("정리").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(junk == 0 || model.isScanningRules || model.isCleaning)
        }
    }

    private func caption(junk: Int64, available: Int64, scanning: Bool) -> String {
        if scanning { return "점검하는 중…" }
        if junk == 0 { return "정리할 정크 파일이 없습니다" }
        return "정리하면 여유 공간 \(available.formattedBytes) → \((available + junk).formattedBytes)"
    }
}

private struct JunkRow: View {
    @Environment(AppModel.self) private var model
    let rule: CleanupRule

    var body: some View {
        let blockers = model.blockers(for: rule)
        let size = model.sizes[rule.id]?.bytes ?? 0
        if blockers.isEmpty {
            StatRow(label: rule.title, value: size.formattedBytes)
        } else {
            StatRow(
                label: rule.title,
                value: "\(blockers.map(\.name).joined(separator: ", ")) 실행 중",
                valueColor: .orange
            )
            .help("앱을 종료한 뒤 청소 탭에서 '다시 점검'을 누르면 포함됩니다.")
        }
    }
}

// MARK: - CPU

struct CPUCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cpu = model.cpu
        Card(
            title: "CPU",
            systemImage: "cpu",
            value: cpu.map { $0.usage.percentText },
            valueColor: Level.color(cpu?.usage ?? 0)
        ) {
            VStack(spacing: 5) {
                StatRow(label: "시스템", value: cpu.map { $0.system.percentText } ?? "–")
                StatRow(label: "사용자", value: cpu.map { $0.user.percentText } ?? "–")
                StatRow(label: "대기", value: cpu.map { $0.idle.percentText } ?? "–")
            }
            Spacer(minLength: 0)
            Sparkline(values: model.cpuHistory, capacity: AppModel.cpuHistoryCapacity)
                .frame(height: 44)
        }
    }
}

/// 최근 값을 오른쪽 끝에 붙여 그리는 영역 그래프
struct Sparkline: View {
    let values: [Double]
    let capacity: Int
    var tint: Color = .accentColor

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let step = size.width / CGFloat(max(capacity - 1, 1))
            let start = CGFloat(capacity - values.count) * step
            let points = values.enumerated().map { index, value in
                CGPoint(x: start + CGFloat(index) * step,
                        y: size.height * (1 - CGFloat(min(max(value, 0), 1))))
            }

            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.4))
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.45), tint.opacity(0.05)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.addLines(points)
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

// MARK: - 저장 공간

struct StorageCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let volume = model.volume
        let fraction = volume?.usedFraction ?? 0
        let tint = model.isLowSpace ? Color.red : Level.color(fraction, warn: 0.8, critical: 0.9)

        Card(
            title: "저장 공간",
            systemImage: "internaldrive",
            value: volume.map { "\($0.usedFraction.percentText) 사용" },
            valueColor: tint
        ) {
            if let volume {
                VStack(spacing: 5) {
                    StatRow(label: "사용", value: volume.used.formattedBytes)
                    StatRow(label: "남은 공간", value: volume.available.formattedBytes, valueColor: tint)
                    StatRow(label: "전체", value: volume.total.formattedBytes)
                }
                Spacer(minLength: 0)
                MeterBar(fraction: fraction, tint: tint, height: 12)
                    .padding(.bottom, 4)
            }
        }
    }
}

// MARK: - 배터리

struct BatteryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let battery = model.battery
        Card(
            title: "배터리",
            systemImage: Self.symbol(for: battery),
            value: battery.map { $0.level.percentText },
            valueColor: (battery?.level ?? 1) < 0.2 ? .red : .primary
        ) {
            if let battery {
                VStack(spacing: 5) {
                    StatRow(label: "전원", value: powerText(battery))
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
            } else {
                Text("배터리가 없는 Mac입니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func powerText(_ battery: BatteryInfo) -> String {
        if battery.isCharging { return "전원 어댑터 (충전 중)" }
        return battery.isOnACPower ? "전원 어댑터" : "배터리"
    }

    static func symbol(for battery: BatteryInfo?) -> String {
        guard let battery else { return "powerplug" }
        if battery.isCharging { return "battery.100percent.bolt" }
        switch battery.level {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

// MARK: - 네트워크

struct NetworkCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let network = model.network
        Card(
            title: "네트워크",
            systemImage: "network",
            value: network?.displayName ?? "연결 안 됨"
        ) {
            if let network {
                VStack(spacing: 5) {
                    StatRow(label: "로컬 IP", value: network.ipv4 ?? "–")
                    StatRow(label: "업로드", value: rate(network.uploadPerSecond))
                    StatRow(label: "다운로드", value: rate(network.downloadPerSecond))
                    StatRow(label: "인터페이스", value: network.bsdName)
                }
            } else {
                Text("활성화된 네트워크가 없습니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func rate(_ value: Double?) -> String {
        guard let value else { return "측정 중…" }
        return Int64(value).formattedRate
    }
}

// MARK: - 메모리를 많이 쓰는 앱

struct TopAppsCard: View {
    @Environment(AppModel.self) private var model
    @State private var pendingQuit: AppMemoryUsage?

    var body: some View {
        Card(title: "메모리를 많이 쓰는 앱", systemImage: "list.number") {
            if model.topApps.isEmpty {
                Text("실행 중인 앱 정보를 읽는 중…").foregroundStyle(.secondary)
            } else {
                let largest = model.topApps.first?.footprint ?? 1
                VStack(spacing: 8) {
                    ForEach(model.topApps) { app in
                        HStack(spacing: 10) {
                            Group {
                                if let icon = app.icon {
                                    Image(nsImage: icon).resizable()
                                } else {
                                    Image(systemName: "app")
                                }
                            }
                            .frame(width: 20, height: 20)
                            Text(app.name).lineLimit(1)
                            Spacer()
                            MeterBar(fraction: Double(app.footprint) / Double(max(largest, 1)), tint: .accentColor)
                                .frame(width: 140)
                            Text(app.footprint.formattedBytes)
                                .monospacedDigit()
                                .frame(width: 76, alignment: .trailing)
                            Button("종료") { pendingQuit = app }
                                .controlSize(.small)
                        }
                    }
                }
                Text("앱 본체 프로세스 기준입니다. 도우미 프로세스(예: 브라우저 탭)는 포함되지 않습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(
            "\(pendingQuit?.name ?? "앱")을(를) 종료할까요?",
            isPresented: Binding(get: { pendingQuit != nil }, set: { if !$0 { pendingQuit = nil } }),
            presenting: pendingQuit
        ) { app in
            Button("종료") { model.quit(app) }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("저장하지 않은 작업이 있으면 앱이 먼저 물어봅니다.")
        }
    }
}

// MARK: - 게이지

private let gaugeSize: CGFloat = 150

/// 둥근 막대 게이지 (시스템 ProgressView보다 굵고 색을 자유롭게 쓸 수 있다)
struct MeterBar: View {
    let fraction: Double
    var tint: Color = .accentColor
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(tint)
                    .frame(width: geometry.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.easeInOut(duration: 0.4), value: fraction)
    }
}

struct GaugeLabel: View {
    let value: String
    let unit: String

    var body: some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.system(size: 34, weight: .light, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(unit)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// 물이 차오르는 모양의 원형 게이지
struct LiquidGauge<Label: View>: View {
    let fraction: Double
    let tint: Color
    @ViewBuilder let label: Label

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.08))
            Wave(level: fraction)
                .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.7)],
                                     startPoint: .top, endPoint: .bottom))
                .clipShape(Circle())
            Circle().strokeBorder(tint.opacity(0.35), lineWidth: 2)
            label
        }
        .frame(width: gaugeSize, height: gaugeSize)
        .animation(.easeInOut(duration: 0.6), value: fraction)
    }
}

struct Wave: Shape {
    var level: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let baseline = rect.maxY - rect.height * level
        let amplitude = rect.height * 0.03
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: baseline))
        for x in stride(from: 0, through: rect.width, by: 2) {
            path.addLine(to: CGPoint(x: rect.minX + x, y: baseline + sin(x / rect.width * .pi * 3) * amplitude))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// 아래가 열린 270° 링 게이지
struct RingGauge<Label: View>: View {
    let fraction: Double
    @ViewBuilder let label: Label

    private let sweep = 0.75
    private let lineWidth: CGFloat = 11

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(.quaternary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: sweep * min(max(fraction, 0.015), 1))
                .stroke(LinearGradient(colors: [.teal, .green], startPoint: .bottomLeading, endPoint: .topTrailing),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
                .opacity(fraction > 0 ? 1 : 0)
            label
        }
        .padding(lineWidth / 2)
        .frame(width: gaugeSize, height: gaugeSize)
        .animation(.easeInOut(duration: 0.6), value: fraction)
    }
}
