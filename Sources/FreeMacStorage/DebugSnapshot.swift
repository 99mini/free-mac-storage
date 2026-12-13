#if DEBUG
import AppKit
import SwiftUI

/// 개발용: `FMS_SNAPSHOT=/경로/파일.png swift run FreeMacStorage`
/// 요약 탭을 PNG로 그려 저장하고 종료한다. 릴리스 빌드에는 포함되지 않는다.
enum DebugSnapshot {
    @MainActor
    static func runIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["FMS_SNAPSHOT"] else { return }
        let dark = ProcessInfo.processInfo.environment["FMS_SNAPSHOT_DARK"] != nil
        let model = AppModel()
        Task { @MainActor in
            model.refreshSystem()
            await model.scanRules()
            model.refreshSystem()

            for showLabels in [true, false] {
                print("menubar:", model.menuBarText(items: MenuBarSettings.currentItems, showLabels: showLabels))
            }

            let viewName = ProcessInfo.processInfo.environment["FMS_SNAPSHOT_VIEW"]
            if viewName == "largefiles" {
                model.largeFiles.minimumSizeMB = 100
                if let root = ProcessInfo.processInfo.environment["FMS_SNAPSHOT_ROOT"] {
                    model.largeFiles.root = URL(fileURLWithPath: root)
                }
                model.largeFiles.scan()
                while model.largeFiles.isScanning { try? await Task.sleep(for: .milliseconds(200)) }
                if ProcessInfo.processInfo.environment["FMS_SNAPSHOT_MODE"] == "old" { model.largeFiles.mode = .old }
                model.largeFiles.selection = Set(model.largeFiles.visibleResults.prefix(2).map(\.id))
                for file in model.largeFiles.results {
                    print("found:", file.url.lastPathComponent, file.size.formattedBytes, file.kind.rawValue,
                          file.reasons.map(\.rawValue).sorted(), "lastActivity:", file.lastActivity.map { "\($0)" } ?? "-")
                }
            }

            // FMS_SNAPSHOT_VIEW: overview (기본) | menubar | menubarlabel | home | largefiles | settings
            let content: AnyView = switch viewName {
            case "menubar": AnyView(MenuBarPanel())
            case "largefiles": AnyView(TabPage { LargeFilesView() }.frame(width: 900, height: 640))
            case "settings": AnyView(SettingsView())
            case "menubarlabel":
                // 실제 메뉴 막대에 들어가는 템플릿 이미지를 밝은/어두운 막대 위에 그려 본다.
                AnyView(VStack(alignment: .leading, spacing: 0) {
                    ForEach([true, false], id: \.self) { showLabels in
                        let segments = model.menuBarSegments(items: MenuBarSettings.currentItems, showLabels: showLabels)
                        let image = MenuBarLabel.render(segments)
                        ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                            Image(nsImage: image)
                                .renderingMode(.template)
                                .foregroundStyle(scheme == .light ? Color.black : Color.white)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(scheme == .light ? Color(white: 0.92) : Color(white: 0.15))
                        }
                    }
                }
                .frame(width: 760))
            case "home": AnyView(TabPage { HomeUsageView() }.frame(width: 820, height: 560))
            default: AnyView(OverviewContent().frame(width: 820))
            }
            let view = content
                .environment(model)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let image = renderer.nsImage,
               let tiff = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiff),
               let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
                print("snapshot: \(path)")
            }
            exit(0)
        }
    }
}
#endif
