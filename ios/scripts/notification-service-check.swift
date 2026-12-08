import Foundation
import UserNotifications

// Offline acceptance for the SMS notification extension: the keychain, preference
// and network are replaced by stand-ins. Synthetic data only; nothing is sent.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var reply: ((URLRequest) -> (Int, Data)?)?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        // nil = the service never answers (hung NAS); the system timeout path takes over.
        guard let (status, data) = Self.reply?(request) else { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ value: T) { self.value = value } }

@main struct NotificationServiceChecks {
    static let key = "hdk_" + String(repeating: "0", count: 64)
    static func contacts(_ text: String, age: TimeInterval = 20, type: Int = 1) -> Data {
        let time = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-age))
        return try! JSONSerialization.data(withJSONObject: [["peer": "10690000", "last_content": text, "last_timestamp": time, "last_type": type, "unread_count": 1, "last_sms_id": 12]])
    }
    static func configure(connection: SavedConnection?, enabled: Bool = true) {
        StubProtocol.requests = []
        var dependencies = NotificationService.Dependencies()
        dependencies.connection = { connection }
        dependencies.codePreviewEnabled = { enabled }
        dependencies.sessionConfiguration = {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return config
        }
        NotificationService.dependencies = dependencies
    }
    /// Delivers one push to a fresh extension; returns what it handed to the system and how often.
    static func deliver(expireAfter: TimeInterval? = nil) async -> (UNNotificationContent, Int) {
        let original = UNMutableNotificationContent()
        original.title = "随行号"; original.body = "收到新短信，点开查看"
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: original, trigger: nil)
        let service = NotificationService()
        let lock = NSLock()
        var delivered: [UNNotificationContent] = []
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            service.didReceive(request) { content in
                lock.withLock { delivered.append(content) }
                done.resume()
            }
            if let expireAfter {
                let box = UncheckedBox(service)
                DispatchQueue.global().asyncAfter(deadline: .now() + expireAfter) { box.value.serviceExtensionTimeWillExpire() }
            }
        }
        // A late network result must never call the handler a second time.
        try? await Task.sleep(nanoseconds: 300_000_000)
        return lock.withLock { (delivered[0], delivered.count) }
    }
    static func check(_ ok: Bool, _ name: String) {
        precondition(ok, "notification service: " + name)
    }

    static func main() async {
        let saved = SavedConnection(address: "https://nas.example.invalid:8443", key: key)
        let code = "【示例】您的验证码为 482913，5分钟内有效。"

        configure(connection: saved)
        StubProtocol.reply = { _ in (200, contacts(code)) }
        var (content, count) = await deliver()
        let sent = StubProtocol.requests.first
        check(count == 1 && content.title == "验证码 482913" && content.body.contains("10690000")
              && content.userInfo[SMSCodePreview.userInfoKey] as? String == "482913", "code shown and kept for tap-to-copy")
        check(StubProtocol.requests.count == 1 && sent?.url?.host == "nas.example.invalid" && sent?.url?.scheme == "https"
              && sent?.url?.path == "/voice-test/app/sms/contacts" && sent?.url?.query == "limit=20"
              && sent?.value(forHTTPHeaderField: "Authorization") == "Bearer " + key && sent?.httpMethod == "GET", "reads only the user's own service with the App Key")

        configure(connection: saved, enabled: false)
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号" && StubProtocol.requests.isEmpty, "switch off keeps original and makes no request")

        var disconnected = saved; disconnected.disconnected = true
        configure(connection: disconnected)
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号" && StubProtocol.requests.isEmpty, "manually disconnected makes no request")

        configure(connection: nil)
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号" && StubProtocol.requests.isEmpty, "no saved service keeps original")

        configure(connection: SavedConnection(address: "http://nas.example.invalid", key: key))
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号" && StubProtocol.requests.isEmpty, "non-HTTPS address is never contacted")

        configure(connection: saved)
        StubProtocol.reply = { _ in (500, Data()) }
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号", "service error keeps original")

        StubProtocol.reply = { _ in (401, Data(#"{"error":"auth"}"#.utf8)) }
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号", "rejected Key keeps original")

        StubProtocol.reply = { _ in (200, Data("not json".utf8)) }
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号", "invalid response keeps original")

        StubProtocol.reply = { _ in (200, contacts("明天上午十点开会")) }
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号" && content.userInfo[SMSCodePreview.userInfoKey] == nil, "SMS without a code keeps original")

        StubProtocol.reply = { _ in (200, contacts(code, age: 30 * 60)) }
        (content, count) = await deliver()
        check(count == 1 && content.title == "随行号", "old code is not shown as new")

        StubProtocol.reply = { _ in nil } // NAS never answers
        let started = Date()
        (content, count) = await deliver(expireAfter: 0.5)
        check(count == 1 && content.title == "随行号" && Date().timeIntervalSince(started) < 3, "system time limit delivers original exactly once")

        print("Notification service: code preview, tap-to-copy data, own-service request, switch/disconnect/no-config/non-HTTPS skip, error/auth/invalid/no-code/stale fallback and time-limit single delivery passed (offline stand-ins)")
    }
}
