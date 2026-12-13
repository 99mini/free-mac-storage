import SwiftUI

/// 홈 폴더 안 항목별 크기를 보여준다. 이 화면에서는 아무것도 지우지 않는다.
struct HomeUsageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let largest = model.homeUsage.first?.size ?? 1

        VStack(spacing: 0) {
            HStack {
                Text("홈 폴더 안 항목별 크기").font(.headline)
                Spacer()
                if model.isScanningHome {
                    ProgressView().controlSize(.small)
                    Text("\(model.homeProgress.done) / \(model.homeProgress.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("중지") { model.cancelHomeScan() }
                } else {
                    Button(model.homeUsage.isEmpty ? "점검 시작" : "다시 점검") { model.scanHome() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(10)

            if model.homeUsage.isEmpty && !model.isScanningHome {
                ContentUnavailableView(
                    "아직 점검하지 않았습니다",
                    systemImage: "folder.badge.questionmark",
                    description: Text("'점검 시작'을 누르면 홈 폴더의 각 항목이 얼마나 차지하는지 계산합니다. 몇 분 걸릴 수 있습니다.")
                )
                .frame(maxHeight: .infinity)
            } else {
                List(model.homeUsage) { item in
                    HStack {
                        Text(item.name).lineLimit(1)
                        Spacer()
                        MeterBar(fraction: Double(item.size) / Double(max(largest, 1)))
                            .frame(width: 140)
                        Text(item.size.formattedBytes)
                            .font(.body.monospacedDigit())
                            .frame(width: 80, alignment: .trailing)
                        Button { model.reveal(item.url) } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .buttonStyle(.borderless)
                        .help("Finder에서 보기")
                    }
                }
            }

            Text("크기만 보여주는 화면입니다. 지우기 전에 Finder에서 내용을 직접 확인하세요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(8)
        }
    }
}
