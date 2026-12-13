import AppKit
import SwiftUI

@main
struct FreeMacStorageApp: App {
    @State private var model = AppModel()

    init() {
        // `swift run`으로 실행해도 Dock과 메뉴 막대가 있는 일반 앱으로 뜨게 한다.
        NSApplication.shared.setActivationPolicy(.regular)
        #if DEBUG
        DebugSnapshot.runIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup("Free Mac Storage") {
            ContentView()
                .environment(model)
                .frame(minWidth: 780, minHeight: 680)
                .onAppear { NSApp.activate() }
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView {
            // 요약 탭에는 저장 공간 카드가 있으므로 디스크 헤더는 나머지 탭에만 둔다.
            OverviewView()
                .tabItem { Label("요약", systemImage: "gauge.with.dots.needle.50percent") }
            VStack(spacing: 0) {
                VolumeHeader()
                CleanupView()
            }
            .tabItem { Label("청소", systemImage: "sparkles") }
            VStack(spacing: 0) {
                VolumeHeader()
                HomeUsageView()
            }
            .tabItem { Label("홈 폴더 점검", systemImage: "folder") }
        }
        .padding(12)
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
                    MeterBar(fraction: volume.usedFraction, tint: low ? .red : .accentColor, height: 8)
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
