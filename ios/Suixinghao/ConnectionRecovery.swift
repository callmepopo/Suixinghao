import Foundation

/// Pure policy shared by the reconnect worker and local acceptance checks.
enum ConnectionRecovery {
    /// 连续连不上多久后提示“NAS 可能离线”（秒）；只改提示，不停止重试。
    static let offlineHintAfter: TimeInterval = 300
    /// 手动断开后，后台通知服务注销的总时限（秒）；界面不等待它。
    static let logoutCleanupDeadline: TimeInterval = 5
    static let logoutRequestTimeout: TimeInterval = 3
    static func delay(afterFailures count: Int) -> UInt64 {
        UInt64([1, 2, 4, 8, 15][min(max(count - 1, 0), 4)]) * 1_000_000_000
    }
    static func ended(_ status: CallStatus, originalID: String) -> Bool {
        status.available && (!status.hasCall || status.call_id != originalID)
    }
}
