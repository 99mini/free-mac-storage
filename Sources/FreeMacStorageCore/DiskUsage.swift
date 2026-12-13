import Foundation

public enum DirectorySizer {
    private static let keys: Set<URLResourceKey> = [
        .isSymbolicLinkKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// 디스크에 실제로 할당된 크기(du와 비슷한 값)를 합산한다.
    /// 심볼릭 링크는 따라가지 않는다. 하드링크와 APFS 복제는 중복으로 계산될 수 있다.
    /// 호출한 Task가 취소되면 중간에 멈추고 그때까지의 합계를 돌려준다.
    public static func allocatedSize(of url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isSymbolicLink == true { return 0 }
        if values.isDirectory != true { return fileSize(values) }

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        var counter = 0
        while let item = enumerator.nextObject() as? URL {
            counter += 1
            if counter % 512 == 0, Task.isCancelled { break }
            guard let values = try? item.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true,
                  values.isDirectory != true
            else { continue }
            total += fileSize(values)
        }
        return total
    }

    public static func allocatedSize(of target: CleanupTarget) -> Int64 {
        allocatedSize(of: target.url)
    }

    private static func fileSize(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }
}

public struct VolumeStatus: Sendable, Equatable {
    public let total: Int64
    /// df의 Avail과 같은 값 (지금 바로 쓸 수 있는 공간).
    public let available: Int64

    public var used: Int64 { total - available }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public static func read(for url: URL) -> VolumeStatus? {
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacity
        else { return nil }
        return VolumeStatus(total: Int64(total), available: Int64(available))
    }
}
