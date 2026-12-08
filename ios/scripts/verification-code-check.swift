import Foundation

@main struct VerificationCodeChecks {
    static func main() {
        // Synthetic texts only; no real messages.
        let cases: [(String, String?)] = [
            ("【示例】您的验证码为 482913，5分钟内有效。", "482913"),
            ("482913是您的登录校验码，请勿泄露。", "482913"),
            ("动态码：7305，有效期10分钟。", "7305"),
            ("Your code is 55821930. Do not share it.", "55821930"),
            ("OTP 0042 for login", "0042"),
            ("验证码 123456，订单号 2026110312，客服 95588。", "123456"),
            ("您2026年11月的账单已出，请登录查看。", nil),
            ("请拨打 13800000000 联系我们，验证码稍后发送。", nil),
            ("验证码为 123，请重试。", nil),
            ("会议号 884421，明天上午见。", nil),
            ("", nil),
        ]
        for (text, expected) in cases {
            let got = VerificationCode.extract(from: text)
            precondition(got == expected, "\(text) -> \(got ?? "nil"), expected \(expected ?? "nil")")
        }
        print("Verification code: keyword proximity, 4-8 digit bounds, phone numbers and non-code texts passed")
        // Notification preview: newest inbound contact, freshness window and fallbacks.
        let now = SMSCodePreview.date("2026-12-08T10:00:00Z")!
        func contact(_ peer: String, _ text: String, _ time: String, _ type: Int? = 1) -> SMSCodePreview.Contact {
            .init(peer: peer, last_content: text, last_timestamp: time, last_type: type)
        }
        let code = "【示例】您的验证码为 482913，5分钟内有效。"
        let preview: [(String, [SMSCodePreview.Contact], SMSCodePreview.Result?)] = [
            ("newest inbound code", [contact("10690000", code, "2026-12-08T09:59:40Z"), contact("other", "验证码 111111", "2026-12-08T09:50:00Z")], .init(code: "482913", peer: "10690000")),
            ("fractional timestamp", [contact("p", code, "2026-12-08T09:59:59.500Z")], .init(code: "482913", peer: "p")),
            ("offset timestamp", [contact("p", code, "2026-12-08T17:58:00+08:00")], .init(code: "482913", peer: "p")),
            ("newest inbound has no code", [contact("a", "明天见", "2026-12-08T09:59:50Z"), contact("b", code, "2026-12-08T09:58:00Z")], nil),
            ("outgoing reply ignored", [contact("a", "验证码 222222", "2026-12-08T09:59:59Z", 2), contact("b", code, "2026-12-08T09:59:00Z")], .init(code: "482913", peer: "b")),
            ("stale code", [contact("p", code, "2026-12-08T09:49:00Z")], nil),
            ("future beyond skew", [contact("p", code, "2026-12-08T10:06:00Z")], nil),
            ("unknown direction", [contact("p", code, "2026-12-08T09:59:00Z", nil)], nil),
            ("bad timestamp", [contact("p", code, "刚刚")], nil),
            ("empty", [], nil),
        ]
        for (name, contacts, expected) in preview {
            precondition(SMSCodePreview.find(in: contacts, now: now) == expected, "preview: " + name)
        }
        precondition(SMSCodePreview.title(.init(code: "482913", peer: "p")) == "验证码 482913")
        print("SMS code preview: newest inbound, outgoing ignored, 10-minute freshness, clock skew and timestamp formats passed")
    }
}
