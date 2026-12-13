import Darwin
import Foundation

/// 활동 모니터의 "메모리" 탭과 같은 방식으로 계산한 메모리 상태.
public struct MemoryStatus: Sendable, Equatable {
    public let total: Int64
    /// 앱 메모리 (익명 메모리 - 제거 가능한 메모리)
    public let app: Int64
    /// 커널이 고정해 둔 메모리
    public let wired: Int64
    /// 압축된 메모리
    public let compressed: Int64
    /// 파일 캐시. 필요하면 바로 비울 수 있어서 "사용된 메모리"에 넣지 않는다.
    public let cached: Int64

    /// 활동 모니터의 "사용된 메모리" = 앱 + 고정 + 압축
    public var used: Int64 { app + wired + compressed }
    public var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }

    public init(total: Int64, app: Int64, wired: Int64, compressed: Int64, cached: Int64) {
        self.total = total
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cached = cached
    }

    public static func read() -> MemoryStatus? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let page = Int64(pageSize)

        let anonymous = Int64(stats.internal_page_count)
        let purgeable = Int64(stats.purgeable_count)
        return MemoryStatus(
            total: Int64(ProcessInfo.processInfo.physicalMemory),
            app: max(0, anonymous - purgeable) * page,
            wired: Int64(stats.wire_count) * page,
            compressed: Int64(stats.compressor_page_count) * page,
            cached: (Int64(stats.external_page_count) + purgeable) * page
        )
    }

    /// 프로세스의 메모리 사용량 (활동 모니터의 "메모리" 열과 같은 phys_footprint).
    /// 다른 사용자의 프로세스처럼 읽을 수 없으면 nil.
    public static func footprint(of pid: pid_t) -> Int64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { return nil }
        return Int64(info.ri_phys_footprint)
    }
}
