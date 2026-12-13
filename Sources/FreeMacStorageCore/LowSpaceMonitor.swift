import Foundation

/// 남은 공간이 기준 아래로 내려갈 때 한 번만 알리도록 상태를 기억한다.
/// 기준 근처에서 오르내릴 때 알림이 반복되지 않도록, 기준 + `recoveryMargin` 위로
/// 회복해야 다음 알림을 다시 보낼 수 있다.
public struct LowSpaceMonitor: Sendable {
    public static let defaultRecoveryMargin: Int64 = 2_000_000_000

    public private(set) var isLow = false
    private var notified = false
    private let recoveryMargin: Int64

    public init(recoveryMargin: Int64 = defaultRecoveryMargin) {
        self.recoveryMargin = recoveryMargin
    }

    /// - Returns: 지금 알림을 보내야 하면 true
    public mutating func update(available: Int64, threshold: Int64) -> Bool {
        isLow = available < threshold
        if available >= threshold + recoveryMargin {
            notified = false
        }
        guard isLow, !notified else { return false }
        notified = true
        return true
    }
}
