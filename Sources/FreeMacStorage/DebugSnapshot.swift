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

            let view = OverviewContent()
                .environment(model)
                .frame(width: 820)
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
