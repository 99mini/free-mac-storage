import Foundation

public struct FoundFile: Identifiable, Sendable, Hashable {
    public enum Reason: String, Sendable, Hashable, CaseIterable {
        /// 기준 크기 이상
        case large
        /// 오래된 설치 파일 (.dmg, .pkg 등)
        case oldInstaller
    }

    public let url: URL
    public let size: Int64
    public let modified: Date?
    public let reasons: Set<Reason>
    public var id: String { url.path }
}

public struct LargeFileCriteria: Sendable {
    public var minimumSize: Int64
    public var installerExtensions: Set<String>
    public var installerMinimumAge: TimeInterval

    public init(
        minimumSize: Int64,
        installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"],
        installerMinimumAge: TimeInterval = 30 * 24 * 60 * 60
    ) {
        self.minimumSize = minimumSize
        self.installerExtensions = installerExtensions
        self.installerMinimumAge = installerMinimumAge
    }
}

/// 폴더 아래에서 큰 파일과 오래된 설치 파일을 찾는다. 아무것도 지우지 않는다.
/// 숨김 파일, 앱 같은 패키지의 내부, `~/Library`는 건너뛴다.
public enum LargeFileFinder {
    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey, .contentModificationDateKey,
    ]

    public static func scan(
        root: URL,
        home: URL,
        criteria: LargeFileCriteria,
        now: Date = Date()
    ) -> [FoundFile] {
        let library = home.appendingPathComponent("Library").standardizedFileURL.resolvingSymlinksInPath().path
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var found: [FoundFile] = []
        var counter = 0
        while let url = enumerator.nextObject() as? URL {
            counter += 1
            if counter % 512 == 0, Task.isCancelled { break }
            if url.standardizedFileURL.resolvingSymlinksInPath().path == library {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true
            else { continue }

            let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            var reasons = Set<FoundFile.Reason>()
            if size >= criteria.minimumSize { reasons.insert(.large) }
            if criteria.installerExtensions.contains(url.pathExtension.lowercased()),
               let modified = values.contentModificationDate,
               now.timeIntervalSince(modified) >= criteria.installerMinimumAge {
                reasons.insert(.oldInstaller)
            }
            guard !reasons.isEmpty else { continue }
            found.append(FoundFile(url: url, size: size, modified: values.contentModificationDate, reasons: reasons))
        }
        return found.sorted { $0.size > $1.size }
    }
}
