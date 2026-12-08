import Foundation

@main struct ServerCompatibilityChecks {
    static func main() {
        var failures: [String] = []
        func expect(_ condition: Bool, _ message: String) { if !condition { failures.append(message) } }
        let official = false, direct = true
        let signal = "信号质量、当前频段和无信号提示", code = "通知中直接显示短信验证码"

        let old = ServerCompatibility.hint(serverVersion: "0.1.14", directPush: official)
        expect(old?.features == [signal], "0.1.14 official build lacks signal quality / band / no-signal hint")
        expect(old?.target == ServerCompatibility.latest && old?.current == "0.1.14", "hint names current and latest versions")
        expect(ServerCompatibility.hint(serverVersion: "0.1.9", directPush: official) != nil, "numeric compare: 0.1.9 is older than 0.1.15")
        expect(ServerCompatibility.hint(serverVersion: "v0.1.14", directPush: official) != nil, "v prefix accepted")
        expect(ServerCompatibility.hint(serverVersion: " 0.1.14\n", directPush: official) != nil, "surrounding whitespace ignored")
        expect(ServerCompatibility.hint(serverVersion: "0.1.15", directPush: official) == nil, "0.1.15 official: nothing missing")
        expect(ServerCompatibility.hint(serverVersion: "0.1.16", directPush: official) == nil, "0.1.16 official: relay already adds the notification flag")
        expect(ServerCompatibility.hint(serverVersion: "0.1.16", directPush: direct)?.features == [code], "0.1.16 direct push needs 0.1.17 for codes")
        expect(ServerCompatibility.hint(serverVersion: "0.1.14", directPush: direct)?.features == [signal, code], "0.1.14 direct push lacks both")
        expect(ServerCompatibility.hint(serverVersion: "0.1.17", directPush: direct) == nil, "latest server: no hint")
        expect(ServerCompatibility.hint(serverVersion: "0.1.18", directPush: direct) == nil, "newer server than the App knows: no hint")
        expect(ServerCompatibility.hint(serverVersion: "0.2", directPush: direct) == nil, "0.2 is newer than 0.1.17")
        expect(ServerCompatibility.hint(serverVersion: "1.0.0", directPush: direct) == nil, "1.0.0 is newer")
        for unknown in [nil, "", "dev", "开发构建", "0.1.x", "0..1", "0.1.15-dirty", "１.0.0", "0", "0.1.2.3.4", "9999999.1"] as [String?] {
            expect(ServerCompatibility.hint(serverVersion: unknown, directPush: direct) == nil, "unknown version \(unknown ?? "nil") never prompts")
        }
        expect(ServerCompatibility.releaseURL(for: "0.1.17").absoluteString == "https://github.com/callmepopo/Suixinghao/releases/tag/server-v0.1.17",
               "upgrade link points to the server release")
        let latest = ServerCompatibility.parse(ServerCompatibility.latest)
        expect(latest != nil, "latest is a plain version")
        for feature in ServerCompatibility.features {
            guard let since = ServerCompatibility.parse(feature.since), let latest else { expect(false, "feature \(feature.summary) has a plain version"); continue }
            expect(!ServerCompatibility.isOlder(latest, than: since), "feature \(feature.summary) is not newer than latest")
        }
        if failures.isEmpty { print("server-compatibility-check: ok") } else {
            failures.forEach { print("FAIL:", $0) }
            exit(1)
        }
    }
}
