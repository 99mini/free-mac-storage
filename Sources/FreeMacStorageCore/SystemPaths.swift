import Foundation

/// 정리 규칙과 안전 검사에 쓰이는 기준 경로들.
/// 테스트에서는 임시 폴더를 home으로 넣어 실제 시스템을 건드리지 않게 한다.
public struct SystemPaths: Sendable {
    public let home: URL
    /// `confstr(_CS_DARWIN_USER_TEMP_DIR)` 결과 (예: /var/folders/xx/yyyy/T/)
    public let darwinUserTemp: URL?
    /// 앱 제거 기능이 앱을 찾고 지울 수 있는 폴더 (기본: /Applications, ~/Applications)
    public let applicationRoots: [URL]
    /// 외장 볼륨이 마운트되는 폴더 (기본: /Volumes). 사용자가 고른 외장 디스크의 파일만 이 아래에서 정리할 수 있다.
    public let volumesRoot: URL

    public init(home: URL, darwinUserTemp: URL?, applicationRoots: [URL]? = nil, volumesRoot: URL? = nil) {
        self.home = home.standardizedFileURL
        self.volumesRoot = (volumesRoot ?? URL(fileURLWithPath: "/Volumes", isDirectory: true)).standardizedFileURL
        self.darwinUserTemp = darwinUserTemp?.standardizedFileURL
        self.applicationRoots = (applicationRoots ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ]).map(\.standardizedFileURL)
    }

    public static var current: SystemPaths {
        SystemPaths(
            home: FileManager.default.homeDirectoryForCurrentUser,
            darwinUserTemp: darwinUserDirectory(_CS_DARWIN_USER_TEMP_DIR)
        )
    }

    /// Chrome이 실행할 때마다 만드는 코드 서명 검증용 복제본 폴더.
    /// 위치: /var/folders/<..>/X/com.google.Chrome.code_sign_clone
    public var chromeCodeSignClones: URL? {
        darwinUserTemp?
            .deletingLastPathComponent()
            .appendingPathComponent("X", isDirectory: true)
            .appendingPathComponent("com.google.Chrome.code_sign_clone", isDirectory: true)
    }

    public func homePath(_ relative: String) -> URL {
        home.appendingPathComponent(relative, isDirectory: true)
    }

    private static func darwinUserDirectory(_ name: Int32) -> URL? {
        let length = confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(name, &buffer, length) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
