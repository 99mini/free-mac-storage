import FreeMacStorageCore
import SwiftUI

/// 요약 탭: 메모리 사용량, 정크 파일, 메모리를 많이 쓰는 앱.
struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    MemoryCard()
                    JunkCard()
                }
                TopAppsCard()
            }
            .padding(4)
        }
        // 요약 탭이 보이는 동안만 3초마다 메모리를 새로 읽는다.
        .task {
            while !Task.isCancelled {
                model.refreshMemory()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

// MARK: - 카드

struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.title3.weight(.semibold))
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct MemoryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "메모리 사용량") {
            if let memory = model.memory {
                let parts = memory.used.formattedBytesParts
                LiquidGauge(fraction: memory.usedFraction, tint: Self.tint(for: memory.usedFraction)) {
                    GaugeLabel(value: parts.value, unit: parts.unit)
                }
                VStack(spacing: 4) {
                    Text("전체 \(memory.total.formattedBytes) 중 \(Int((memory.usedFraction * 100).rounded()))%")
                        .font(.callout)
                    Text("앱 \(memory.app.formattedBytes) · 고정 \(memory.wired.formattedBytes) · 압축 \(memory.compressed.formattedBytes)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView().frame(height: 170)
            }
            Button("새로 고침") { model.refreshMemory() }
                .controlSize(.large)
        }
    }

    static func tint(for fraction: Double) -> Color {
        switch fraction {
        case ..<0.7: .green
        case ..<0.85: .orange
        default: .red
        }
    }
}

struct JunkCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let junk = model.cleanableJunkSize
        let available = model.volume?.available ?? 0
        let fraction = junk > 0 ? Double(junk) / Double(max(available + junk, 1)) : 0
        let parts = junk.formattedBytesParts

        Card(title: "정크 파일") {
            RingGauge(fraction: model.isScanningJunk ? 0 : fraction) {
                if model.isScanningJunk {
                    ProgressView()
                } else {
                    GaugeLabel(value: parts.value, unit: parts.unit)
                }
            }
            VStack(spacing: 4) {
                if model.isScanningJunk {
                    Text("점검하는 중…").font(.callout)
                } else if junk > 0 {
                    Text("정리하면 여유 공간 \(available.formattedBytes) → \((available + junk).formattedBytes)")
                        .font(.callout)
                } else {
                    Text("정리할 정크 파일이 없습니다").font(.callout)
                }
                ForEach(model.junkRules) { rule in
                    JunkLine(rule: rule)
                }
            }
            Button("정리") { model.confirmJunkCleanup() }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(junk == 0 || model.isScanningRules || model.isCleaning)
        }
    }
}

private struct JunkLine: View {
    @Environment(AppModel.self) private var model
    let rule: CleanupRule

    var body: some View {
        let blockers = model.blockers(for: rule)
        let size = model.sizes[rule.id]?.bytes ?? 0
        HStack {
            Text(rule.title)
            if !blockers.isEmpty {
                Text("(\(blockers.map(\.name).joined(separator: ", ")) 실행 중이라 제외)")
                    .foregroundStyle(.orange)
            }
            Spacer()
            Text(size.formattedBytes).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: 280)
    }
}

struct TopAppsCard: View {
    @Environment(AppModel.self) private var model
    @State private var pendingQuit: AppMemoryUsage?

    var body: some View {
        Card(title: "메모리를 많이 쓰는 앱") {
            if model.topApps.isEmpty {
                Text("실행 중인 앱 정보를 읽는 중…").foregroundStyle(.secondary)
            } else {
                let largest = model.topApps.first?.footprint ?? 1
                VStack(spacing: 8) {
                    ForEach(model.topApps) { app in
                        HStack(spacing: 10) {
                            if let icon = app.icon {
                                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                            }
                            Text(app.name).lineLimit(1)
                            Spacer()
                            ProgressView(value: Double(app.footprint), total: Double(max(largest, 1)))
                                .frame(width: 120)
                            Text(app.footprint.formattedBytes)
                                .monospacedDigit()
                                .frame(width: 80, alignment: .trailing)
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

struct GaugeLabel: View {
    let value: String
    let unit: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 40, weight: .light, design: .rounded))
                .monospacedDigit()
            Text(unit)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// 물이 차오르는 모양의 원형 게이지.
struct LiquidGauge<Label: View>: View {
    let fraction: Double
    let tint: Color
    @ViewBuilder let label: Label

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.1))
            Wave(level: fraction)
                .fill(LinearGradient(
                    colors: [tint.opacity(0.45), tint.opacity(0.8)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .clipShape(Circle())
            Circle().strokeBorder(tint.opacity(0.35), lineWidth: 3)
            label
        }
        .frame(width: 170, height: 170)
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
        let amplitude = rect.height * 0.035
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: baseline))
        for x in stride(from: 0, through: rect.width, by: 2) {
            let y = baseline + sin(x / rect.width * .pi * 3) * amplitude
            path.addLine(to: CGPoint(x: rect.minX + x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// 아래가 열린 270° 링 게이지.
struct RingGauge<Label: View>: View {
    let fraction: Double
    @ViewBuilder let label: Label

    private let sweep = 0.75
    private let lineWidth: CGFloat = 12

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(.quaternary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            Circle()
                .trim(from: 0, to: sweep * min(max(fraction, 0.015), 1))
                .stroke(
                    LinearGradient(colors: [.teal, .green], startPoint: .bottomLeading, endPoint: .topTrailing),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .opacity(fraction > 0 ? 1 : 0)
            label.rotationEffect(.degrees(-135))
        }
        .rotationEffect(.degrees(135))
        .padding(lineWidth / 2)
        .frame(width: 170, height: 170)
        .animation(.easeInOut(duration: 0.6), value: fraction)
    }
}
