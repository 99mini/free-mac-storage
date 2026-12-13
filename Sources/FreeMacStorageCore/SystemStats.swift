import Darwin
import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

// MARK: - CPU

public struct CPULoad: Sendable, Equatable {
    /// 각각 0...1
    public let user: Double
    public let system: Double
    public let idle: Double

    public var usage: Double { max(0, min(1, user + system)) }
}

/// 두 번 읽은 CPU 틱의 차이로 사용률을 계산한다.
/// 첫 호출은 부팅 이후 평균을 돌려준다.
public struct CPUSampler: Sendable {
    private var previous: [UInt32]?

    public init() {}

    public mutating func sample() -> CPULoad? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // 순서: CPU_STATE_USER, CPU_STATE_SYSTEM, CPU_STATE_IDLE, CPU_STATE_NICE
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
        let before = previous ?? [0, 0, 0, 0]
        previous = ticks
        // UInt32 틱은 넘칠 수 있어서 &- 로 뺀다.
        let delta = zip(ticks, before).map { Double($0 &- $1) }
        let user = delta[0] + delta[3]
        let system = delta[1]
        let idle = delta[2]
        let total = user + system + idle
        guard total > 0 else { return nil }
        return CPULoad(user: user / total, system: system / total, idle: idle / total)
    }
}

// MARK: - 메모리 압력

extension MemoryStatus {
    /// 메모리 압력 (0...1). `memory_pressure` 명령의 "free percentage"를 뒤집은 값.
    public static func pressure() -> Double? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 else { return nil }
        return Double(max(0, min(100, 100 - level))) / 100
    }
}

// MARK: - 배터리

public struct BatteryInfo: Sendable, Equatable {
    /// 충전량 0...1
    public let level: Double
    public let isCharging: Bool
    public let isOnACPower: Bool
    /// 성능 최대치: 현재 최대 용량 / 설계 용량
    public let health: Double?
    public let cycleCount: Int?
    public let temperatureCelsius: Double?

    /// 배터리가 없는 Mac(데스크톱)에서는 nil.
    public static func read() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        let battery = sources.lazy
            .compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }
            .first { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }
        guard let battery,
              let current = battery[kIOPSCurrentCapacityKey] as? Int,
              let maximum = battery[kIOPSMaxCapacityKey] as? Int, maximum > 0
        else { return nil }

        var health: Double?
        var cycles: Int?
        var temperature: Double?
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            var properties: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let values = properties?.takeRetainedValue() as? [String: Any] {
                cycles = values["CycleCount"] as? Int
                if let raw = values["Temperature"] as? Int { temperature = Double(raw) / 100 }
                let design = values["DesignCapacity"] as? Int
                let full = (values["AppleRawMaxCapacity"] as? Int) ?? (values["NominalChargeCapacity"] as? Int)
                if let design, design > 0, let full { health = min(1, Double(full) / Double(design)) }
            }
        }

        return BatteryInfo(
            level: min(1, Double(current) / Double(maximum)),
            isCharging: battery[kIOPSIsChargingKey] as? Bool ?? false,
            isOnACPower: (battery[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
            health: health,
            cycleCount: cycles,
            temperatureCelsius: temperature
        )
    }
}

// MARK: - 네트워크

public struct NetworkSnapshot: Sendable, Equatable {
    /// "Wi-Fi", "Ethernet" 같은 표시 이름
    public let displayName: String
    public let bsdName: String
    public let ipv4: String?
    /// 바이트/초. 첫 측정에서는 nil.
    public let uploadPerSecond: Double?
    public let downloadPerSecond: Double?
}

/// 기본 네트워크 인터페이스의 주소와 송수신 속도를 읽는다.
public struct NetworkSampler: Sendable {
    private var previous: (bsd: String, received: UInt32, sent: UInt32, time: TimeInterval)?

    public init() {}

    public mutating func sample(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NetworkSnapshot? {
        guard let bsd = Self.primaryInterface() else {
            previous = nil
            return nil
        }
        guard let counters = Self.counters(for: bsd) else { return nil }

        var upload: Double?
        var download: Double?
        if let previous, previous.bsd == bsd, now > previous.time {
            let elapsed = now - previous.time
            // 32비트 카운터는 4GB마다 넘치므로 &- 로 뺀다.
            download = Double(counters.received &- previous.received) / elapsed
            upload = Double(counters.sent &- previous.sent) / elapsed
        }
        previous = (bsd, counters.received, counters.sent, now)

        return NetworkSnapshot(
            displayName: Self.displayName(for: bsd) ?? bsd,
            bsdName: bsd,
            ipv4: counters.ipv4,
            uploadPerSecond: upload,
            downloadPerSecond: download
        )
    }

    static func primaryInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "FreeMacStorage" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return global["PrimaryInterface"] as? String
    }

    static func displayName(for bsd: String) -> String? {
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        for interface in interfaces where SCNetworkInterfaceGetBSDName(interface) as String? == bsd {
            return SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
        }
        return nil
    }

    static func counters(for bsd: String) -> (received: UInt32, sent: UInt32, ipv4: String?)? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }

        var received: UInt32?
        var sent: UInt32 = 0
        var ipv4: String?
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard String(cString: entry.ifa_name) == bsd, let address = entry.ifa_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_LINK:
                if let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee {
                    received = data.ifi_ibytes
                    sent = data.ifi_obytes
                }
            case AF_INET:
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    ipv4 = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                }
            default:
                break
            }
        }
        guard let received else { return nil }
        return (received, sent, ipv4)
    }
}
