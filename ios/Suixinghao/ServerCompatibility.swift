import Foundation

/// 本版 App 用到的服务端功能，以及最早提供它的服务端版本。
/// 官方构建的推送都经发布者中继，中继侧的改动（如 0.1.17 的通知标记）不需要用户升级 NAS，
/// 只对自行签名、直连 Apple 推送的构建计入（directPushOnly）。
struct ServerFeature: Equatable {
    let since: String
    let summary: String
    var directPushOnly = false
}

/// 设置页“服务端有新版本”提示的规则：只有这台服务端确实缺本版功能时才提示，不弹窗、不阻断。
enum ServerCompatibility {
    /// 本 App 已知的最新服务端版本，也是提示里建议升级到的版本。
    /// 外部发布 App 前，须先在 GitHub 发布同号的 `server-v` 版本，否则“查看升级方法”链接打不开。
    static let latest = "0.1.17"
    static let features = [
        ServerFeature(since: "0.1.15", summary: "信号质量、当前频段和无信号提示"),
        ServerFeature(since: "0.1.17", summary: "通知中直接显示短信验证码", directPushOnly: true),
    ]
    static let officialBundleID = "com.junpo.suixinghao"
    /// 用户点“知道了”时记下当时建议的版本；同一建议版本不再提示，有更新的建议版本时再提示。
    static let dismissedKey = "ServerUpdateHintDismissedTarget"

    struct Hint: Equatable {
        let current: String
        let target: String
        let features: [String]
    }

    /// 官方构建（发布者 Bundle ID）推送经发布者中继；其他 Bundle ID 为自行签名、直连 Apple 推送。
    static var directPush: Bool { Bundle.main.bundleIdentifier != officialBundleID }

    static func releaseURL(for version: String) -> URL {
        ProjectLinks.repository.appendingPathComponent("releases/tag/server-v\(version)")
    }

    /// 版本读不出或已满足本版要求时返回 nil。
    static func hint(serverVersion: String?, directPush: Bool) -> Hint? {
        guard let raw = serverVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              let current = parse(raw) else { return nil }
        let missing = features.filter { feature in
            guard directPush || !feature.directPushOnly, let since = parse(feature.since) else { return false }
            return isOlder(current, than: since)
        }
        guard !missing.isEmpty else { return nil }
        return Hint(current: raw, target: latest, features: missing.map(\.summary))
    }

    /// 接受 "0.1.15" 或 "v0.1.15"（2–4 段数字）；其他写法（如开发构建）视为未知，不提示。
    static func parse(_ value: String) -> [Int]? {
        let text = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ ("0"..."9").contains($0) }), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        return numbers
    }

    /// 按数字逐段比较，缺的段按 0 计（0.1.9 早于 0.1.15，0.2 晚于 0.1.17）。
    static func isOlder(_ a: [Int], than b: [Int]) -> Bool {
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0, right = index < b.count ? b[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}
