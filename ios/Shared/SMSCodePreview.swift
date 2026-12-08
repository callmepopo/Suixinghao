import Foundation

/// 通知扩展用：从会话列表中找“刚收到的验证码短信”。纯函数，便于离线检查。
/// 只在内存中处理，结果只用于本机通知，不保存、不上传。
enum SMSCodePreview {
    struct Contact: Decodable {
        let peer: String
        let last_content: String
        let last_timestamp: String
        let last_type: Int?
    }
    struct Result: Equatable { let code: String; let peer: String }
    /// 只认这段时间内收到的短信；更早的视为旧短信，不冒充新验证码。
    static let maxAge: TimeInterval = 10 * 60
    /// 模块时钟与手机时钟允许的偏差。
    static let clockSkew: TimeInterval = 5 * 60
    static let userInfoKey = "sxh_sms_code"

    static func find(in contacts: [Contact], now: Date = Date()) -> Result? {
        let inbound = contacts.compactMap { contact -> (Date, Contact)? in
            guard contact.last_type == 1, let date = date(contact.last_timestamp) else { return nil }
            return (date, contact)
        }
        guard let (date, newest) = inbound.max(by: { $0.0 < $1.0 }) else { return nil }
        let age = now.timeIntervalSince(date)
        guard age <= maxAge, age >= -clockSkew, let code = VerificationCode.extract(from: newest.last_content) else { return nil }
        return Result(code: code, peer: newest.peer)
    }
    static func title(_ result: Result) -> String { "验证码 \(result.code)" }
    static func body(_ result: Result) -> String {
        result.peer.isEmpty ? "点按打开随行号，自动复制验证码" : "来自 \(result.peer) · 点按自动复制验证码"
    }
    static func date(_ value: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: value) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value)
    }
}
