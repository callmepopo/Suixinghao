import Foundation

@main struct CallingChecks {
    @MainActor static func main() async throws {
        var count = 0
        func check(_ value: Bool, _ label: String) throws {
            guard value else { throw APIError(message: "检查失败：" + label) }
            count += 1
        }
        for number in ["13800000000", "+12025550123", "01012345678", "10086", "4001234567"] {
            let url = try API.cellularCallURL(number)
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            try check(components.scheme == "telephony" && components.host == nil && components.path == number,
                      "系统转交保留原号码且不使用默认 tel 路由")
        }
        for invalid in ["tel:10086", "10086;ATH", "10086\nAT", "*123#", "１２３４５"] {
            do {
                _ = try API.cellularCallURL(invalid)
                throw APIError(message: "接受了非法系统号码")
            } catch let e as APIError {
                try check(e.message != "接受了非法系统号码", "拒绝非法系统号码")
            }
        }
        var session = CallSession()
        let incoming = session.incoming(id: "synthetic-incoming")!
        try check(session.incoming(id: "synthetic-incoming") == incoming, "前台与推送重复来电使用同一 UUID")
        try check(session.incoming(id: "other") == nil && session.outgoing(number: "10086") == nil, "单路通话拒绝第二路")
        try check(session.waitForAudio(incoming), "接听等待系统音频激活")
        try check(!session.waitForAudio(incoming), "重复接听不重复启动")
        try check(session.takeAudioWork()?.uuid == incoming && session.takeAudioWork() == nil, "音频回调只消费一次")
        session.clear(incoming)
        try check(!session.bind("late-id", to: incoming) && !session.waitForAudio(incoming), "挂断后的迟到结果无效")
        let outgoing = session.outgoing(number: "10086")!
        try check(session.clear(incoming) == nil && session.contains(outgoing), "旧通话清理不影响新通话")
        try check(session.waitForAudio(outgoing), "外呼等待系统音频")
        session.clear(outgoing)
        try check(session.takeAudioWork() == nil, "连接中取消后不启动声音或拨号")
        let next = session.outgoing(number: "10086")!
        try check(session.bind("synthetic-outgoing", to: next), "外呼建立后绑定远端通话")
        try check(session.connected("other") == nil, "其他客户端接通不更新本机通话")
        try check(session.connected("synthetic-outgoing") == next && session.connected("synthetic-outgoing") == nil,
                  "外呼接通只上报一次")
        session.clear(next)
        try check(session.call == nil, "结束后释放系统通话槽位")
        // 推送来电：问不到服务不等于对方已挂断。
        func status(_ state: String, _ id: String?, caller: String? = nil, available: Bool = true) -> CallStatus {
            CallStatus(state: state, available: available, recording: nil, call_id: id, caller: caller, media: nil, message: nil)
        }
        try check(status("ringing", "call-a", caller: "10086").incoming("call-a") == .present(caller: "10086"), "响铃中返回号码")
        try check(status("ringing", "call-a").incoming("call-a") == .present(caller: nil), "隐藏号码仍是有效来电")
        try check(status("ringing", "call-a", caller: "").incoming("call-a") == .present(caller: nil), "空号码按隐藏号码处理")
        try check(status("idle", "").incoming("call-a") == .ended && status("idle", nil).incoming("call-a") == .ended, "服务空闲才算已挂断")
        try check(status("ringing", "call-b", caller: "10086").incoming("call-a") == .ended, "已换成另一通时结束旧来电")
        try check(status("idle", "", available: false).incoming("call-a") == .unknown, "模块暂时不可用时不下结论")

        var answers: [IncomingLookup] = [.unknown, .unknown, .present(caller: nil)]
        var lookups = 0
        var current = true
        func ask() async -> IncomingLookup { lookups += 1; return answers.isEmpty ? .unknown : answers.removeFirst() }
        var found = await IncomingIdentification.run(limit: 5, interval: 1_000_000, isCurrent: { current }, lookup: ask)
        try check(found == .caller(nil) && lookups == 3, "连不上时继续重试直到问到来电")
        answers = [.unknown, .ended]; lookups = 0
        found = await IncomingIdentification.run(limit: 5, interval: 1_000_000, isCurrent: { current }, lookup: ask)
        try check(found == .ended && lookups == 2, "服务确认挂断后立即停止")
        answers = []; lookups = 0
        found = await IncomingIdentification.run(limit: 0.05, interval: 1_000_000, isCurrent: { current }, lookup: ask)
        try check(found == .unreachable && lookups > 1, "一直连不上时到时限为止")
        lookups = 0
        found = await IncomingIdentification.run(limit: 5, interval: 1_000_000, isCurrent: { current }, lookup: { current = false; return await ask() })
        try check(found == .cancelled && lookups == 1, "用户已处理后迟到的结果无效")
        print("系统拨号与通话生命周期检查 \(count) 项通过（不代表真机 CallKit/蜂窝拨号验收）")
    }
}
