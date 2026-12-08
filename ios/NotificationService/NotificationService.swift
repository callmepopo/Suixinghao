import Foundation
import UserNotifications

/// 新短信推送到达后，直接向用户自己的服务读取最新会话；识别到验证码就把通知改成
/// “验证码 123456”。推送本身不含短信内容，验证码只在“用户服务 → 本机”之间传递。
/// 任何失败（未连接、已断开、开关关闭、服务不通、超时、无验证码）都保留原通知。
final class NotificationService: UNNotificationServiceExtension {
    /// 外部依赖；正式运行用本机钥匙串和临时网络会话，离线检查可替换为替身。
    struct Dependencies {
        var connection: () -> SavedConnection? = SharedKeychain.loadConnection
        var codePreviewEnabled: () -> Bool = { NotificationCodePreference.enabled }
        var sessionConfiguration: () -> URLSessionConfiguration = {
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.urlCache = nil
            return config
        }
    }
    static var dependencies = Dependencies()
    /// 单次请求时限；系统给扩展约 30 秒，留足余量给原通知兜底。
    static let requestTimeout: TimeInterval = 8

    private let lock = NSLock()
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?
    private var work: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        lock.withLock { self.contentHandler = contentHandler; self.original = request.content }
        let dependencies = Self.dependencies
        guard dependencies.codePreviewEnabled(),
              let saved = dependencies.connection(), saved.shouldAutoRestore,
              let base = URL(string: saved.address), base.scheme == "https", base.host != nil else {
            finish(request.content); return
        }
        let task = Task {
            let result = await Self.latestCode(base: base, key: saved.key, configuration: dependencies.sessionConfiguration())
            guard let result, !Task.isCancelled,
                  let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
                self.finish(request.content); return
            }
            content.title = SMSCodePreview.title(result)
            content.body = SMSCodePreview.body(result)
            content.userInfo[SMSCodePreview.userInfoKey] = result.code
            self.finish(content)
        }
        lock.withLock { work = task }
    }

    override func serviceExtensionTimeWillExpire() {
        let (task, original) = lock.withLock { (work, original) }
        task?.cancel()
        if let original { finish(original) }
    }

    private func finish(_ content: UNNotificationContent) {
        let handler = lock.withLock { () -> ((UNNotificationContent) -> Void)? in
            defer { contentHandler = nil }
            return contentHandler
        }
        handler?(content)
    }

    private static func latestCode(base: URL, key: String, configuration: URLSessionConfiguration) async -> SMSCodePreview.Result? {
        var components = URLComponents(url: base.appendingPathComponent("voice-test/app/sms/contacts"), resolvingAgainstBaseURL: false)
        components?.queryItems = [.init(name: "limit", value: "20")]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let contacts = try? JSONDecoder().decode([SMSCodePreview.Contact].self, from: data) else { return nil }
        return SMSCodePreview.find(in: contacts)
    }
}

/// Authorization never follows a redirect to another host (same rule as the App).
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
