import AppKit
import SwiftUI

@main
struct FreeMacStorageApp: App {
    @State private var model = AppModel()

    init() {
        // `swift run`으로 실행해도 Dock과 메뉴 막대가 있는 일반 앱으로 뜨게 한다.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Free Mac Storage") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 560)
                .onAppear { NSApp.activate() }
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            VolumeHeader()
            Divider()
            TabView {
                OverviewView()
                    .tabItem { Label("요약", systemImage: "gauge.with.dots.needle.50percent") }
                CleanupView()
                    .tabItem { Label("청소", systemImage: "sparkles") }
                HomeUsageView()
                    .tabItem { Label("홈 폴더 점검", systemImage: "folder") }
            }
            .padding(12)
        }
        .task { await model.scanRules() }
        .sheet(isPresented: $model.isConfirmingCleanup) { ConfirmCleanupSheet() }
        .sheet(isPresented: Binding(
            get: { model.lastReport != nil },
            set: { if !$0 { model.lastReport = nil } }
        )) {
            if let report = model.lastReport { ReportSheet(report: report) }
        }
    }
}

struct VolumeHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "internaldrive")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            if let volume = model.volume {
                let low = Double(volume.available) / Double(max(volume.total, 1)) < 0.1
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("내장 디스크").font(.headline)
                        Spacer()
                        Text("남은 공간 \(volume.available.formattedBytes)")
                            .font(.headline)
                            .foregroundStyle(low ? .red : .primary)
                    }
                    ProgressView(value: volume.usedFraction)
                        .tint(low ? .red : .accentColor)
                    Text("사용 \(volume.used.formattedBytes) / 전체 \(volume.total.formattedBytes)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("디스크 정보를 읽지 못했습니다").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(16)
    }
}
