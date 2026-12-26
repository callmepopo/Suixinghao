// Deterministic CallKit/PushKit doubles for the shipped VoIPCalls. No system call UI, network or modem.
import Foundation

struct CXHandle { enum Kind { case phoneNumber }; let value: String; init(type: Kind, value: String) { self.value = value } }
final class CXCallUpdate {
    var remoteHandle: CXHandle?, localizedCallerName: String?
    var hasVideo = false, supportsHolding = false, supportsGrouping = false, supportsUngrouping = false, supportsDTMF = false
}
final class CXProviderConfiguration {
    var supportsVideo = false, maximumCallsPerCallGroup = 1, maximumCallGroups = 1, includesCallsInRecents = false
    var supportedHandleTypes: Set<CXHandle.Kind> = []
}
enum CXCallEndedReason { case failed, remoteEnded, unanswered }
class CXAction { var fulfilled = false, failed = false; func fulfill() { fulfilled = true }; func fail() { failed = true } }
class CXCallAction: CXAction { let callUUID: UUID; init(call: UUID) { callUUID = call } }
final class CXStartCallAction: CXCallAction { init(call: UUID, handle: CXHandle) { super.init(call: call) } }
final class CXAnswerCallAction: CXCallAction {}
final class CXEndCallAction: CXCallAction {}
final class CXSetMutedCallAction: CXCallAction { let isMuted: Bool; init(call: UUID, muted: Bool) { isMuted = muted; super.init(call: call) } }
final class CXPlayDTMFCallAction: CXCallAction { let digits = "" }
struct CXTransaction { let action: CXAction }
final class CXCallController { func request(_ transaction: CXTransaction, completion: @escaping (Error?) -> Void) { completion(nil) } }
let CXErrorDomainIncomingCall = "incoming"
struct CXErrorCodeIncomingCallError { enum Code: Int { case callUUIDAlreadyExists = 2 }; static let callUUIDAlreadyExists = Code.callUUIDAlreadyExists }
protocol CXProviderDelegate: AnyObject {}
final class CXProvider {
    nonisolated(unsafe) static var last: CXProvider!
    var reported: [UUID] = [], names: [String] = [], ended: [CXCallEndedReason] = []
    init(configuration: CXProviderConfiguration) { Self.last = self }
    func setDelegate(_ delegate: CXProviderDelegate?, queue: DispatchQueue?) {}
    func reportNewIncomingCall(with uuid: UUID, update: CXCallUpdate, completion: @escaping (Error?) -> Void) {
        let duplicate = reported.contains(uuid)
        reported.append(uuid); names.append(update.localizedCallerName ?? "")
        completion(duplicate ? NSError(domain: CXErrorDomainIncomingCall, code: 2) : nil)
    }
    func reportCall(with uuid: UUID, updated update: CXCallUpdate) { names.append(update.localizedCallerName ?? "") }
    func reportCall(with uuid: UUID, endedAt: Date?, reason: CXCallEndedReason) { ended.append(reason) }
    func reportOutgoingCall(with uuid: UUID, startedConnectingAt: Date?) {}
    func reportOutgoingCall(with uuid: UUID, connectedAt: Date?) {}
}
enum PKPushType { case voIP }
struct PKPushCredentials { let token: Data }
struct PKPushPayload { let dictionaryPayload: [AnyHashable: Any] }
protocol PKPushRegistryDelegate: AnyObject {}
final class PKPushRegistry { weak var delegate: PKPushRegistryDelegate?; var desiredPushTypes: Set<PKPushType>?; init(queue: DispatchQueue?) {} }
final class AVAudioSession {
    enum Category { case playAndRecord }; enum Mode { case voiceChat }
    struct Options: OptionSet { let rawValue: Int; static let allowBluetoothHFP = Self(rawValue: 1) }
    static func sharedInstance() -> AVAudioSession { AVAudioSession() }
    func setCategory(_ category: Category, mode: Mode, options: Options) throws {}
    func setPreferredIOBufferDuration(_ duration: Double) throws {}
}
struct UIBackgroundTaskIdentifier: Hashable { let rawValue: Int; static let invalid = Self(rawValue: 0) }
@MainActor final class UIApplication {
    static let shared = UIApplication()
    var running: [UIBackgroundTaskIdentifier: @MainActor () -> Void] = [:], count = 0
    func beginBackgroundTask(withName name: String?, expirationHandler: (@MainActor () -> Void)?) -> UIBackgroundTaskIdentifier {
        count += 1; let id = UIBackgroundTaskIdentifier(rawValue: count); running[id] = expirationHandler ?? {}; return id
    }
    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) { running[id] = nil }
    func expire() { for handler in Array(running.values) { handler() } }
}
@MainActor enum DeviceTraits { static let mirrorsCallsToWatch = true }
enum PhoneContacts { static func name(matching number: String) async -> String? { nil } }
@MainActor final class IncomingCallReminder { static var shown: [String] = [], missed: [String] = []; func showMissed(_ id: String) { Self.missed.append(id) }; func show(_ id: String) async { Self.shown.append(id) }; func clear(_ id: String) {} }

/// The service as the App sees it: each lookup takes the next answer, the last one repeats.
@MainActor final class AppModel {
    var answers: [IncomingLookup] = [], lookups = 0, notice: String?, systemCallPreparing = false, answered = false, missed: [String] = [], hang = false
    func recordUnreachableCall(_ id: String, startedAt: Date) { missed.append(id) }
    func incomingCall(_ id: String) async -> IncomingLookup {
        lookups += 1; await Task.yield()
        if hang { try? await Task.sleep(nanoseconds: 3_000_000_000) } // One request that outlasts the limit.
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
    func incomingReminderIsRinging(_ id: String) async -> Bool? { true }
    func answerSystemCall(_ id: String, uuid: UUID) async -> Bool {
        answered = true
        if case .present = answers[0] { return true }
        try? await Task.sleep(nanoseconds: 5_000_000_000); return false
    }
    func dialSystemCall(_ number: String, uuid: UUID) async -> Bool { false }
    func beginSystemCall(_ uuid: UUID) {}
    func systemCallFinished(_ uuid: UUID, remoteID: String?, stopRemote: Bool) {}
    func voipTokenUpdated() async {}
    func voipTokenInvalidated() async {}
    func setSystemMute(_ value: Bool) -> Bool { true }
    func dtmf(_ digit: String) async -> Bool { true }
}

@main struct IncomingCallChecks {
    @MainActor static func main() async {
        var failures = 0
        func check(_ value: Bool, _ label: String) { print((value ? "通过：" : "失败：") + label); if !value { failures += 1 } }
        func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        // Every scenario starts from a real push payload on a fresh VoIPCalls.
        func ring(_ answers: [IncomingLookup], ringLimit: TimeInterval = 5, answerLimit: TimeInterval = 15, hang: Bool = false) async -> (AppModel, VoIPCalls, CXProvider, () async -> Void) {
            let model = AppModel(); model.answers = answers; model.hang = hang
            let calls = VoIPCalls(model: model, ringLimit: ringLimit, answerLimit: answerLimit), provider = CXProvider.last!
            IncomingCallReminder.shown = []; IncomingCallReminder.missed = []; UIApplication.shared.running = [:]
            let push = { @MainActor in
                await withCheckedContinuation { done in
                    calls.pushRegistry(PKPushRegistry(queue: nil), didReceiveIncomingPushWith: PKPushPayload(dictionaryPayload: ["call_id": "push"]),
                                       for: .voIP) { done.resume() }
                }
            }
            await push(); await pause(0.2)
            return (model, calls, provider, push)
        }
        var (model, calls, provider, push) = await ring([.unknown, .unknown, .present(caller: "10086")])
        check(provider.ended.isEmpty, "没连上 NAS 时继续响铃")
        await push(); await pause(0.2)
        check(Set(provider.reported).count == 1 && provider.ended.isEmpty && model.lookups == 1, "重复推送不结束来电，也不重复查询")
        await pause(2.2)
        check(provider.ended.isEmpty && provider.names.last == "10086", "连上后显示号码并保持响铃")
        check(IncomingCallReminder.shown == ["push"], "确认来电后只提醒手表一次")
        calls.synchronize(CallStatus(state: "idle", available: true, recording: nil, call_id: "", caller: nil, media: nil, message: nil))
        check(provider.ended == [.remoteEnded], "对方挂断后来电界面照常消失")
        check(model.missed.isEmpty && IncomingCallReminder.missed.isEmpty, "连上过的来电不记成没连上 NAS")

        (model, calls, provider, push) = await ring([.unknown], ringLimit: 1.5, hang: true)
        await pause(0.8)
        let early = provider.ended.isEmpty
        await pause(0.8)
        check(early && provider.ended == [.unanswered], "到时限就收掉界面，请求卡住也不拖延")
        check(model.missed == ["push"] && IncomingCallReminder.missed == ["push"], "收掉时记一条未接并通知一次")
        await pause(2)
        check(model.missed.count == 1 && provider.ended.count == 1 && UIApplication.shared.running.isEmpty, "卡住的请求返回后不重复记录")

        (model, calls, provider, push) = await ring([.unknown], ringLimit: 0.5, answerLimit: 1.5)
        calls.provider(provider, perform: CXAnswerCallAction(call: provider.reported[0]))
        calls.provider(provider, didActivate: AVAudioSession.sharedInstance())
        await pause(0.8)
        let waiting = provider.ended.isEmpty
        await pause(1)
        check(waiting && provider.ended == [.failed] && model.missed == ["push"], "接听后始终没连上，到接通时限才结束并记未接")

        (model, calls, provider, push) = await ring([.present(caller: nil)])
        check(provider.ended.isEmpty && provider.names.last == "未知号码", "隐藏号码显示“未知号码”并保持响铃")

        (model, calls, provider, push) = await ring([.ended])
        check(provider.ended == [.remoteEnded] && model.lookups == 1 && model.missed.isEmpty, "服务确认已挂断时立即结束")

        (model, calls, provider, push) = await ring([.unknown])
        UIApplication.shared.expire(); await pause(0.1)
        check(provider.ended == [.unanswered] && UIApplication.shared.running.isEmpty && model.missed == ["push"], "后台时间用完仍没连上时收掉界面并记未接")

        (model, calls, provider, push) = await ring([.unknown, .present(caller: "10086")])
        let answer = CXAnswerCallAction(call: provider.reported[0])
        calls.provider(provider, perform: answer)
        calls.provider(provider, didActivate: AVAudioSession.sharedInstance())
        UIApplication.shared.expire(); await pause(1.2)
        check(answer.fulfilled && model.answered && provider.ended.isEmpty && provider.names.last == "10086", "没连上时先接听，不会被收掉，连上后补显示号码")
        UIApplication.shared.expire()
        check(provider.ended.isEmpty && model.missed.isEmpty, "已确认的来电不受时限影响")

        (model, calls, provider, push) = await ring([.unknown, .present(caller: "10086")])
        calls.provider(provider, perform: CXEndCallAction(call: provider.reported[0]))
        let names = provider.names.count
        await pause(1.2)
        check(provider.names.count == names && IncomingCallReminder.shown.isEmpty && model.missed.isEmpty && UIApplication.shared.running.isEmpty, "拒接后迟到的结果无效")

        (model, calls, provider, push) = await ring([.present(caller: nil)])
        try? await calls.answerIncoming(id: "push", number: nil, name: nil)
        check(provider.names.last == "未知号码", "在 App 内接听隐藏号码")
        print("来电界面检查：失败 \(failures) 项（系统接口替身，不代表真机锁屏验收）")
        if failures > 0 { exit(1) }
    }
}
