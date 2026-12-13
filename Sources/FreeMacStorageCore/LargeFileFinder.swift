import CoreServices
import Foundation
import UniformTypeIdentifiers

/// 파일 종류 (오래된 파일 보기에서 종류별로 거를 때 쓴다)
public enum FileKind: String, Sendable, Hashable, CaseIterable {
    case document, video, image, audio, archive, installer, other

    public var title: String {
        switch self {
        case .document: "문서"
        case .video: "동영상"
        case .image: "이미지"
        case .audio: "오디오"
        case .archive: "압축 파일"
        case .installer: "설치 파일"
        case .other: "기타"
        }
    }

    public static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]
    private static let documentExtensions: Set<String> = [
        "doc", "docx", "pages", "key", "numbers", "xls", "xlsx", "ppt", "pptx",
        "hwp", "hwpx", "odt", "ods", "odp", "epub", "csv", "md",
    ]

    public init(pathExtension: String) {
        let ext = pathExtension.lowercased()
        if Self.installerExtensions.contains(ext) {
            self = .installer
            return
        }
        if Self.documentExtensions.contains(ext) {
            self = .document
            return
        }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else {
            self = .other
            return
        }
        if type.conforms(to: .movie) || type.conforms(to: .video) {
            self = .video
        } else if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .audio) {
            self = .audio
        } else if type.conforms(to: .archive) || type.conforms(to: .diskImage) {
            self = .archive
        } else if [UTType.pdf, .text, .rtf, .presentation, .spreadsheet].contains(where: { type.conforms(to: $0) }) {
            self = .document
        } else {
            self = .other
        }
    }
}

public struct FoundFile: Identifiable, Sendable, Hashable {
    public enum Reason: String, Sendable, Hashable, CaseIterable {
        /// 기준 크기 이상
        case large
        /// 오랫동안 열거나 고치지 않은 파일
        case old
        /// 오래된 설치 파일 (.dmg, .pkg 등)
        case oldInstaller
    }

    public let url: URL
    public let size: Int64
    public let modified: Date?
    /// Spotlight에 기록된 마지막으로 연 날짜 (조회하지 않았거나 기록이 없으면 nil)
    public let lastUsed: Date?
    public let kind: FileKind
    public let reasons: Set<Reason>
    public var id: String { url.path }

    /// 마지막으로 열었거나 고친 날짜 중 더 최근 것
    public var lastActivity: Date? {
        [modified, lastUsed].compactMap { $0 }.max()
    }

    public var isOld: Bool { reasons.contains(.old) || reasons.contains(.oldInstaller) }
}

/// 오래된 파일 기준
public struct OldFileCriteria: Sendable {
    /// 마지막으로 열거나 고친 뒤 지난 시간
    public var minimumAge: TimeInterval
    /// 이보다 작은 파일은 목록에 넣지 않는다 (작은 파일이 수만 개 나오는 것을 막음)
    public var minimumSize: Int64

    public init(minimumAge: TimeInterval, minimumSize: Int64) {
        self.minimumAge = minimumAge
        self.minimumSize = minimumSize
    }
}

public struct LargeFileCriteria: Sendable {
    /// nil이면 큰 파일을 찾지 않는다.
    public var minimumSize: Int64?
    /// nil이면 오래된 파일을 찾지 않는다.
    public var oldFiles: OldFileCriteria?
    public var installerExtensions: Set<String>
    public var installerMinimumAge: TimeInterval
    /// 코드 프로젝트 폴더(`.git`이 있는 폴더)와 `node_modules`를 건너뛴다.
    /// 그 안의 빌드 결과물은 지우면 프로젝트가 깨질 수 있고, 청소 탭의 개발 도구 규칙이 다룬다.
    public var skipsCodeProjects: Bool

    public init(
        minimumSize: Int64?,
        oldFiles: OldFileCriteria? = nil,
        skipsCodeProjects: Bool = true,
        installerExtensions: Set<String> = FileKind.installerExtensions,
        installerMinimumAge: TimeInterval = 30 * 24 * 60 * 60
    ) {
        self.minimumSize = minimumSize
        self.oldFiles = oldFiles
        self.skipsCodeProjects = skipsCodeProjects
        self.installerExtensions = installerExtensions
        self.installerMinimumAge = installerMinimumAge
    }
}

/// 폴더 아래에서 큰 파일, 오래된 파일, 오래된 설치 파일을 찾는다. 아무것도 지우지 않는다.
/// 숨김 파일, 앱 같은 패키지의 내부, `~/Library`, (기본으로) 코드 프로젝트 폴더는 건너뛴다.
public enum LargeFileFinder {
    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey, .contentModificationDateKey,
    ]

    /// - Parameter lastUsed: 마지막으로 연 날짜를 읽는 함수. 기본은 Spotlight. 테스트에서 바꿔 넣는다.
    public static func scan(
        root: URL,
        home: URL,
        criteria: LargeFileCriteria,
        now: Date = Date(),
        lastUsed: (URL) -> Date? = LargeFileFinder.spotlightLastUsed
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
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if criteria.skipsCodeProjects, isCodeProject(url) { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }

            let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            let modified = values.contentModificationDate
            var reasons = Set<FoundFile.Reason>()
            var used: Date?

            if let minimum = criteria.minimumSize, size >= minimum { reasons.insert(.large) }
            if criteria.installerExtensions.contains(url.pathExtension.lowercased()),
               let modified, now.timeIntervalSince(modified) >= criteria.installerMinimumAge {
                reasons.insert(.oldInstaller)
            }
            // 수정일이 이미 최근이면 Spotlight 조회(느림)를 하지 않는다.
            if let old = criteria.oldFiles, size >= old.minimumSize,
               let modified, now.timeIntervalSince(modified) >= old.minimumAge {
                used = lastUsed(url)
                let activity = max(modified, used ?? modified)
                if now.timeIntervalSince(activity) >= old.minimumAge { reasons.insert(.old) }
            }
            guard !reasons.isEmpty else { continue }
            found.append(FoundFile(
                url: url, size: size, modified: modified, lastUsed: used,
                kind: FileKind(pathExtension: url.pathExtension), reasons: reasons
            ))
        }
        return found.sorted { $0.size > $1.size }
    }

    static func isCodeProject(_ url: URL) -> Bool {
        url.lastPathComponent == "node_modules"
            || FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
    }

    /// Spotlight의 "마지막으로 사용한 날짜". 색인되지 않은 볼륨이나 한 번도 열지 않은 파일은 nil.
    public static func spotlightLastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

/// 연결된 외장(또는 추가) 볼륨
public struct ExternalVolume: Sendable, Hashable, Identifiable {
    public let url: URL
    public let name: String
    public var id: String { url.path }

    /// /Volumes 바로 아래에 마운트된 볼륨만. 시동 디스크는 제외된다.
    public static func mounted() -> [ExternalVolume] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeLocalizedNameKey, .volumeIsRootFileSystemKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeIsRootFileSystemKey])
            guard values?.volumeIsRootFileSystem != true,
                  url.standardizedFileURL.deletingLastPathComponent().path == "/Volumes"
            else { return nil }
            return ExternalVolume(url: url, name: values?.volumeLocalizedName ?? url.lastPathComponent)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
