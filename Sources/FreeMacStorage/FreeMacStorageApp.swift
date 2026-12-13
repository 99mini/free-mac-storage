import AppKit
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// 창을 닫아도 메뉴 막대에서 계속 쓸 수 있도록 앱을 끝내지 않는다.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.isAppBundle else { return }
        UNUserNotificationCenter.current().delegate = self
        if AlertSettings.isEnabled { Notifier.requestAuthorization() }
    }

    /// 앱이 앞에 있을 때도 알림 배너를 보여준다.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct FreeMacStorageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    init() {
        // 설정에 따라 Dock 아이콘이 있는 일반 앱 또는 메뉴 막대 전용 앱으로 뜬다.
        // (`swift run`으로 실행해도 일반 앱처럼 보이도록 명시적으로 지정한다.)
        NSApplication.shared.setActivationPolicy(DockSettings.showDockIcon ? .regular : .accessory)
        #if DEBUG
        DebugSnapshot.runIfRequested()
        #endif
    }

    static let mainWindowID = "main"

    var body: some Scene {
        // 단일 창: 메뉴 막대에서 "열기"를 여러 번 눌러도 창이 하나만 뜬다.
        Window("Free Mac Storage", id: Self.mainWindowID) {
            ContentView()
                .environment(model)
                .frame(minWidth: 780, minHeight: 680)
                .onAppear { NSApp.activate() }
        }
        .windowResizability(.contentMinSize)

        // 메뉴 막대: 남은 디스크 공간을 표시하고, 누르면 시스템 상태 패널을 연다.
        // 창을 닫아도 앱은 메뉴 막대에 남아 있다.
        MenuBarExtra {
            MenuBarPanel()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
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
            TabPage { CleanupView() }
                .tabItem { Label("청소", systemImage: "sparkles") }
            TabPage { LargeFilesView() }
                .tabItem { Label("파일 점검", systemImage: "doc.text.magnifyingglass") }
            TabPage { UninstallerView() }
                .tabItem { Label("앱 제거", systemImage: "xmark.app") }
            TabPage { HomeUsageView() }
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

/// 디스크 헤더 + 탭 내용. 내용이 짧아도 헤더가 항상 맨 위에 붙도록 창 높이를 다 채운다.
struct TabPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            VolumeHeader()
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
