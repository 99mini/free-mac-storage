import FreeMacStorageCore
import SwiftUI

struct CleanupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            List {
                Section("정크 파일 (바로 삭제)") {
                    ForEach(rules(.junk, .safe)) { RuleRow(rule: $0) }
                }
                Section("개발 도구 캐시: 다시 받을 수 있음 (바로 삭제)") {
                    ForEach(rules(.developer, .safe)) { RuleRow(rule: $0) }
                }
                Section("검토 필요: 쓰고 있는지 확인한 뒤 정리 (휴지통으로 이동)") {
                    ForEach(model.rules.filter { $0.risk == .review && $0.category != .trash }) { RuleRow(rule: $0) }
                }
                Section("휴지통 (완전히 삭제, 되돌릴 수 없음)") {
                    ForEach(model.rules.filter { $0.category == .trash }) { RuleRow(rule: $0) }
                }
                Section("도구 명령으로 정리 (각 도구의 공식 명령 실행)") {
                    ForEach(model.tools) { ToolRow(tool: $0) }
                }
            }
            Divider()
            HStack {
                if model.isCleaning {
                    ProgressView().controlSize(.small)
                    Text("정리하는 중…")
                } else {
                    Text("선택 \(model.selection.count)개 · 약 \(model.selectedSize.formattedBytes)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("다시 점검") { Task { await model.scanRules() } }
                    .disabled(model.isScanningRules || model.isCleaning)
                Button("정리…") { model.isConfirmingCleanup = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty || model.isCleaning || model.isScanningRules)
            }
            .padding(10)
        }
    }

    private func rules(_ category: RuleCategory, _ risk: RiskLevel) -> [CleanupRule] {
        model.rules.filter { $0.category == category && $0.risk == risk }
    }
}

struct RuleRow: View {
    @Environment(AppModel.self) private var model
    let rule: CleanupRule

    var body: some View {
        let blockers = model.blockers(for: rule)
        let state = model.sizes[rule.id] ?? .unknown

        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(
                get: { model.selection.contains(rule.id) },
                set: { on in
                    if on { model.selection.insert(rule.id) } else { model.selection.remove(rule.id) }
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!model.isSelectable(rule))

            VStack(alignment: .leading, spacing: 3) {
                Text(rule.title).font(.headline)
                Text(LocalizedStringKey(rule.summary))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !blockers.isEmpty {
                    Label(
                        "\(blockers.map(\.name).joined(separator: ", ")) 실행 중: 종료한 뒤 '다시 점검'을 누르세요",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                if rule.requiresFullDiskAccess && !model.hasFullDiskAccess {
                    FullDiskAccessHint()
                }
                if let note = rule.note {
                    Label(note, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(rule.targets.map { model.displayPath($0.url) }.joined(separator: "  ·  "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }

            Spacer()

            Group {
                switch state {
                case .unknown: Text("–")
                case .scanning: ProgressView().controlSize(.small)
                case .size(let bytes): Text(bytes == 0 ? "없음" : bytes.formattedBytes)
                }
            }
            .font(.body.monospacedDigit())
            .frame(minWidth: 80, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}

/// Docker·시뮬레이터처럼 폴더를 직접 지우면 위험한 것은 도구의 공식 명령으로 정리한다.
struct ToolRow: View {
    @Environment(AppModel.self) private var model
    let tool: ToolCleanup
    @State private var confirming = false

    var body: some View {
        let measurement = model.toolMeasurements[tool.id] ?? nil
        let isRunning = model.runningToolID == tool.id

        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.title).font(.headline)
                Text(tool.summary).font(.callout).foregroundStyle(.secondary)
                if case .unavailable(let reason) = measurement {
                    Label(reason, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let note = tool.note {
                    Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
                Text(tool.commandDescription)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Group {
                    switch measurement {
                    case nil: ProgressView().controlSize(.small)
                    case .size(let bytes): Text(bytes == 0 ? "없음" : bytes.formattedBytes)
                    case .unavailable: Text("–")
                    }
                }
                .font(.body.monospacedDigit())
                if isRunning {
                    ProgressView().controlSize(.small)
                } else {
                    Button("실행…") { confirming = true }
                        .controlSize(.small)
                        .disabled(!canRun(measurement) || model.runningToolID != nil)
                }
            }
            .frame(minWidth: 80, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .confirmationDialog("\(tool.title)를 정리할까요?", isPresented: $confirming) {
            Button("실행", role: .destructive) { Task { await model.runTool(tool) } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("다음 명령을 실행합니다:\n\(tool.commandDescription)")
        }
    }

    private func canRun(_ measurement: ToolMeasurement?) -> Bool {
        if case .size(let bytes) = measurement { return bytes > 0 }
        return false
    }
}

/// 휴지통처럼 보호된 위치를 정리하려면 권한이 필요하다는 안내와 대안
struct FullDiskAccessHint: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingFinder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("크기를 확인하고 비우려면 '전체 디스크 접근' 권한이 필요합니다.", systemImage: "lock.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            HStack {
                Button("권한 설정 열기") { FullDiskAccess.openSystemSettings() }
                Button("Finder로 휴지통 비우기…") { confirmingFinder = true }
                Button("다시 확인") { Task { await model.scanRules() } }
            }
            .controlSize(.small)
            Text("권한 목록에 Free Mac Storage를 추가하고 켠 뒤 '다시 확인'을 누르세요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .confirmationDialog("Finder로 휴지통을 비울까요?", isPresented: $confirmingFinder) {
            Button("휴지통 비우기", role: .destructive) {
                Task { await model.emptyTrashWithFinder() }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("연결된 모든 디스크의 휴지통이 완전히 삭제되며 되돌릴 수 없습니다. 처음에는 macOS가 Finder 제어를 허용할지 묻습니다.")
        }
    }
}

struct ConfirmCleanupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var plans: [PlanSummary] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("다음 항목을 정리합니다").font(.title2.bold())

            List(plans) { plan in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(plan.rule.title).bold()
                        Spacer()
                        Text(plan.rule.method == .delete ? "바로 삭제" : "휴지통으로 이동")
                            .font(.caption.bold())
                            .foregroundStyle(plan.rule.method == .delete ? .red : .blue)
                    }
                    if let error = plan.error {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("\(plan.itemCount)개 항목").font(.caption)
                        ForEach(plan.sample, id: \.self) { path in
                            Text(path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if plan.itemCount > plan.sample.count {
                            Text("외 \(plan.itemCount - plan.sample.count)개")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if plans.contains(where: { $0.rule.method == .trash }) {
                Label("휴지통으로 옮긴 항목은 휴지통을 비워야 공간이 확보됩니다.", systemImage: "trash")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("정리", role: .destructive) {
                    dismiss()
                    Task { await model.clean() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plans.allSatisfy { $0.itemCount == 0 })
            }
        }
        .padding(20)
        .frame(width: 580, height: 480)
        .onAppear { plans = model.planSummaries() }
    }
}

struct ReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let report: CleanupReport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("정리 완료").font(.title2.bold())

            if let freed = report.freedBytes {
                Text("실제로 확보된 공간: \(freed.formattedBytes)").font(.title3)
            }
            if report.notes.isEmpty || report.deletedCount + report.trashedCount > 0 {
                Text("삭제 \(report.deletedCount)개 · 휴지통으로 이동 \(report.trashedCount)개")
                    .foregroundStyle(.secondary)
            }
            ForEach(report.notes, id: \.self) { note in
                Text(note)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if report.trashedCount > 0 {
                Text("휴지통을 비우면 공간이 더 확보됩니다.").font(.callout).foregroundStyle(.secondary)
            }

            if !report.skipped.isEmpty || !report.failures.isEmpty {
                List {
                    if !report.skipped.isEmpty {
                        Section("건너뛴 항목") {
                            ForEach(report.skipped, id: \.self) { item in
                                Text("\(item.title): \(item.reason)").font(.caption)
                            }
                        }
                    }
                    if !report.failures.isEmpty {
                        Section("실패한 항목 (\(report.failures.count)개)") {
                            ForEach(report.failures.prefix(30), id: \.self) { failure in
                                Text("\(failure.path): \(failure.reason)")
                                    .font(.caption.monospaced())
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }

            Text("기록: \(model.logFilePath)")
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)

            HStack {
                Spacer()
                Button("확인") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: report.skipped.isEmpty && report.failures.isEmpty ? 240 : 440)
    }
}
