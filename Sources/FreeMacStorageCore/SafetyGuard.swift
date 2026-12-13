import Foundation

public enum SafetyError: Error, Equatable, LocalizedError {
    case outsideAllowedRoots(String)
    case protectedPath(String)
    case symbolicLinkContainer(String)
    case notAFile(String)

    public var errorDescription: String? {
        switch self {
        case .outsideAllowedRoots(let path): "허용된 위치 밖의 경로라서 건너뜁니다: \(path)"
        case .protectedPath(let path): "보호된 경로라서 건너뜁니다: \(path)"
        case .symbolicLinkContainer(let path): "심볼릭 링크 폴더라서 안을 정리하지 않습니다: \(path)"
        case .notAFile(let path): "외장 디스크에서는 파일만 옮길 수 있습니다: \(path)"
        }
    }
}

/// 지우기 직전에 경로를 한 번 더 검사한다.
/// - 홈 폴더나 Chrome 복제본 폴더 *안*에 있어야 한다.
/// - 홈, ~/Documents, ~/Library 같은 주요 폴더 자체는 절대 지우지 않는다.
/// - 안을 비울 폴더가 심볼릭 링크면 거부한다 (링크를 따라가 다른 곳을 지우는 것을 막음).
/// - 지울 항목이 심볼릭 링크면 링크만 지워지고 대상은 남는다 (FileManager 동작).
public struct SafetyGuard: Sendable {
    private let allowedRoots: [String]
    private let protectedPaths: Set<String>
    private let clearableContainers: Set<String>
    private let applicationRoots: [String]
    private let volumesRoot: String

    static let protectedHomeRelative = [
        "", "Library", "Library/Application Support", "Library/Caches", "Library/Containers",
        "Library/Group Containers", "Library/Developer", "Library/Preferences", "Library/Keychains",
        "Library/Mail", "Library/Messages", "Library/Mobile Documents", "Library/Photos",
        "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Public",
        "Applications", ".ssh", ".gnupg", ".config", ".local", ".Trash", "Library/Logs",
    ]

    /// 폴더 자체는 보호하지만 안의 항목은 정리할 수 있는 폴더.
    static let clearableHomeRelative = ["Library/Caches", "Library/Logs", ".Trash"]

    static let protectedSystem = [
        "/", "/System", "/Applications", "/Library", "/Users", "/Volumes",
        "/private", "/private/var", "/private/var/folders", "/var", "/var/folders", "/tmp",
    ]

    public init(paths: SystemPaths) {
        var roots = [paths.home]
        if let clones = paths.chromeCodeSignClones { roots.append(clones) }
        allowedRoots = roots.map(Self.resolve)

        let home = Self.protectedHomeRelative.map { rel in
            Self.resolve(rel.isEmpty ? paths.home : paths.home.appendingPathComponent(rel))
        }
        protectedPaths = Set(home + Self.protectedSystem.map { Self.resolve(URL(fileURLWithPath: $0)) })
        clearableContainers = Set(Self.clearableHomeRelative.map { Self.resolve(paths.home.appendingPathComponent($0)) })
        applicationRoots = paths.applicationRoots.map(Self.resolve)
        volumesRoot = Self.resolve(paths.volumesRoot)
    }

    /// 외장 볼륨의 시스템 폴더와 Time Machine 폴더. 이 아래는 어떤 깊이든 건드리지 않는다.
    static let protectedVolumeNames: Set<String> = [
        ".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".TemporaryItems",
        "System", "Library", "Applications", "Users", "private", "usr", "bin", "sbin", "etc", "var",
        "opt", "cores", "Backups.backupdb",
    ]

    /// 사용자가 직접 고른 파일(큰 파일, 오래된 파일)을 검사한다.
    /// 홈 폴더 안이면 `validateRemovable`, 외장 볼륨 안이면 `validateExternalFile` 규칙을 따른다.
    public func validateUserPicked(_ url: URL) throws {
        do {
            try validateRemovable(url)
        } catch {
            guard isOnExternalVolume(url) else { throw error }
            try validateExternalFile(url)
        }
    }

    public func isOnExternalVolume(_ url: URL) -> Bool {
        Self.resolveParent(url).hasPrefix(volumesRoot + "/")
    }

    /// 외장 볼륨(/Volumes/<이름>/...) 안의 일반 파일만 허용한다.
    /// - 볼륨 자체나 폴더는 거부한다.
    /// - 볼륨의 시스템 폴더, Time Machine 백업 아래는 거부한다.
    /// - 시동 디스크는 /Volumes 아래 링크가 `/`로 풀리므로 여기에 걸리지 않는다.
    public func validateExternalFile(_ url: URL) throws {
        let resolved = Self.resolveParent(url)
        guard resolved.hasPrefix(volumesRoot + "/") else { throw SafetyError.outsideAllowedRoots(url.path) }
        let components = resolved.dropFirst(volumesRoot.count + 1).split(separator: "/").map(String.init)
        guard components.count >= 2 else { throw SafetyError.protectedPath(url.path) }
        guard !components.dropFirst().contains(where: { Self.protectedVolumeNames.contains($0) }),
              !components.contains(where: { $0.hasSuffix(".backupbundle") })
        else { throw SafetyError.protectedPath(url.path) }
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType
        guard type == .typeRegular || type == .typeSymbolicLink else { throw SafetyError.notAFile(url.path) }
    }

    /// 앱 제거: 응용 프로그램 폴더 바로 아래의 `.app` 번들만 허용한다.
    public func validateApplicationBundle(_ url: URL) throws {
        let resolved = Self.resolveParent(url)
        let parent = (resolved as NSString).deletingLastPathComponent
        guard url.pathExtension == "app",
              applicationRoots.contains(parent),
              !Self.isSymbolicLink(url)
        else { throw SafetyError.outsideAllowedRoots(url.path) }
    }

    /// 지울(또는 휴지통으로 옮길) 항목을 검사한다.
    /// 마지막 경로 요소는 따라가지 않는다: 링크라면 링크 자체만 정리된다.
    public func validateRemovable(_ url: URL) throws {
        let resolved = Self.resolveParent(url)
        guard !protectedPaths.contains(resolved) else { throw SafetyError.protectedPath(url.path) }
        guard allowedRoots.contains(where: { resolved.hasPrefix($0 + "/") }) else {
            throw SafetyError.outsideAllowedRoots(url.path)
        }
    }

    /// 안의 항목을 비울 폴더를 검사한다. 폴더 자체는 지우지 않는다.
    public func validateContainer(_ url: URL) throws {
        if Self.isSymbolicLink(url) { throw SafetyError.symbolicLinkContainer(url.path) }
        let resolved = Self.resolve(url)
        guard !protectedPaths.contains(resolved) || clearableContainers.contains(resolved) else {
            throw SafetyError.protectedPath(url.path)
        }
        guard allowedRoots.contains(where: { resolved == $0 || resolved.hasPrefix($0 + "/") }) else {
            throw SafetyError.outsideAllowedRoots(url.path)
        }
    }

    static func resolve(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func resolveParent(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        let parent = resolve(standardized.deletingLastPathComponent())
        return (parent as NSString).appendingPathComponent(standardized.lastPathComponent)
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }
}
