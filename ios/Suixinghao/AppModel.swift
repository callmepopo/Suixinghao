import SwiftUI
import AVFoundation
import UserNotifications
import Network

@MainActor @Observable
final class AppModel {
    var demo = true
    var busy = false
    var restoringConnection = false
    var loadingContent = false
    var notice: String?
    var connectionMessage = "等待连接"
    var serviceRTT: Int?
    var diagnostics: PhoneDiagnostics?
    var diagnosticMessage: String?
    var connectionHistory: ConnectionHistory?
    var localConnectionEvents: [ConnectionEvent] = []
    var localConnectionSummary: ConnectionSummary?
    var currentObservationSeconds: Double?
    var pendingConnectionEvents = 0
    var connectionHistoryMessage = ""
    var loadingConnectionHistory = false
    @ObservationIgnored private let telemetry = ConnectionTelemetry()
    @ObservationIgnored private let historyAPI = API()
    @ObservationIgnored private var historyUploadTask: Task<Void, Never>?
    private var lastHistoryUpload = Date.distantPast
    var dialingStage = ""
    var hangupMessage: String?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var diagnosticsTask: Task<Void, Never>?
    @ObservationIgnored private var hangupTask: Task<Void, Never>?
    @ObservationIgnored private var mediaReconnect: Task<Void, Never>?
    private var recoveryGeneration = UUID()
    private var networkSignature: String?
    private var networkAvailable = true
    private(set) var authenticationRejected = false
    private var loggingOut = false
    /// 连续连不上服务的起点；成功、断开、进后台或手机断网时清空。
    private var unreachableSince: Date?
    /// 连续连不上约 5 分钟，提示“服务可能离线”，仍继续自动重试。
    var serviceLikelyOffline = false
    @ObservationIgnored private var logoutCleanup: Task<Void, Never>?
    @ObservationIgnored private var logoutCleanupID = UUID()
    private var pendingHangupID: String?
    private var nextDiagnostics = Date.distantPast
    var status: CallStatus?
    var contacts: [SMSContact] = []
    var devices: [Device] = []
    var connected = false
    var endpoint = ""
    var mediaConnected = false
    var callBusy = false
    var muted = false
    var speakerEnabled = false
    var audioRoutes: [CallAudioRoute] = []
    var selectedAudioRoute = ""
    var audioRouteName = "等待声音设备"
    var audioRouteMessage: String?
    var ownedCallID: String?
    var callStartedAt: Date?
    var statusFresh = false
    var smsNotificationState = "未开启"
    var voipRegistrationState = "等待手机推送登记"
    var pushSetup: PushSetup?
    var pushSetupMessage = "连接服务后可查看"
    var enrollingPush = false
    var openSMSFromNotification = false
    var externalDialNumber: String?
    #if DEBUG
    var externalCallRoute = "尚未收到系统号码事件"
    #endif
    var callerDisplayName: String?
    private(set) var callHistory: [CallRecord] = []
    var unreadMissedCallCount: Int { callHistory.count(where: \.isUnreadMissedIncoming) }
    /// 短信页数字小标：服务端返回的各会话未读数之和（演示数据不计）。
    var unreadSMSCount: Int { demo ? 0 : contacts.reduce(0) { $0 + max(0, $1.unread_count) } }
    var markingAllSMSRead = false
    /// 设置页“服务端有新版本”：只在这台服务端缺本版功能时出现；同一建议版本点过“知道了”不再显示。
    var dismissedServerHintTarget = UserDefaults.standard.string(forKey: ServerCompatibility.dismissedKey)
    var serverUpdateHint: ServerCompatibility.Hint? {
        guard connected, !demo,
              let hint = ServerCompatibility.hint(serverVersion: diagnostics?.server_version, directPush: ServerCompatibility.directPush),
              hint.target != dismissedServerHintTarget else { return nil }
        return hint
    }
    func dismissServerUpdateHint() {
        guard let hint = serverUpdateHint else { return }
        UserDefaults.standard.set(hint.target, forKey: ServerCompatibility.dismissedKey)
        dismissedServerHintTarget = hint.target
    }
    @ObservationIgnored private var lastQuietContentReload = Date.distantPast
    #if DEBUG && targetEnvironment(simulator)
    private let previewCallHistory = ProcessInfo.processInfo.arguments.contains("--preview-call-history")
    #endif

    func acceptExternalCall(_ raw: String) {
        do {
            externalDialNumber = try API.normalizedExternalCallNumber(raw)
            #if DEBUG
            externalCallRoute = "收到有效号码，等待拨号页填入"
            #endif
        } catch {
            #if DEBUG
            externalCallRoute = "收到号码，但格式不受支持"
            #endif
            notice = error.localizedDescription
        }
    }
    #if DEBUG
    var audioDiagnostics = "音频：等待连接"
    #endif
    @ObservationIgnored private let audio = VoiceAudio(hasReceiver: DeviceTraits.hasReceiver)
    @ObservationIgnored private let transport = VoiceTransport()
    @ObservationIgnored private var voip: VoIPCalls?
    @ObservationIgnored private var smsPushToken: String?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    private var isForeground = true
    private var epoch = UUID()
    @ObservationIgnored private let connectionOperation = SharedOperation()
    @ObservationIgnored private let statusOperation = SharedOperation()
    @ObservationIgnored private let sessionOperation = SharedOperation()
    @ObservationIgnored private var contentTask: Task<Void, Never>?
    private var answeringSystemCallID: String?
    private var lastCallerLookup: String?
    private var systemCallActive = false
    private var systemCallUUID: UUID?
    var systemCallPreparing = false
    private var canRunCallInBackground: Bool {
        systemCallActive || (mediaConnected && ownedCallID != nil)
    }

    var manuallyDisconnected = ConnectionStore.load()?.disconnected == true

    /// 模块在线但 SIM／网络异常时的拨号页提示；通话中不显示。
    var moduleWarning: String? {
        guard connected, statusFresh, !demo, status?.available == true, status?.hasCall != true else { return nil }
        return diagnostics?.idleWarning
    }
    /// 已连接，或保存过连接、正在自动恢复时，都可以手动断开（鉴权失效时改为重新填写 Key）。
    var canDisconnect: Bool { connected || (!demo && !manuallyDisconnected && !authenticationRejected) }
    var connectionTitle: String {
        if manuallyDisconnected { return "已断开" }
        if demo { return "演示模式" }
        if serviceLikelyOffline && !(connected && statusFresh) { return "服务暂时连不上（NAS 可能离线）" }
        if restoringConnection { return "正在恢复连接" }
        if connected && statusFresh { return "已连接 · \(status?.title ?? "待机")" }
        return "连接待恢复"
    }

    init() {
        if let saved = ConnectionStore.load() { demo = false; restoringConnection = saved.shouldAutoRestore }
        transport.onAudio = { [weak self] data in self?.audio.play(data) }
        transport.onFailure = { [weak self] message in
            guard let self else { return }
            self.statusFresh = false
            // A network switch drops the socket; the server keeps the call for a short
            // grace, so reconnect with the same session before giving up.
            if self.mediaConnected, self.ownedCallID != nil { self.reconnectMedia(after: message); return }
            Task { @MainActor in await self.endCall(reason: message) }
        }
        // Sound device changes keep the call; failures only show a message.
        audio.onAudioStatusChanged = { [weak self] message in self?.audioRouteMessage = message }
        audio.onSpeakerChanged = { [weak self] value in self?.speakerEnabled = value }
        audio.onRoutesChanged = { [weak self] routes, selected, name in
            self?.audioRoutes = routes; self?.selectedAudioRoute = selected; self?.audioRouteName = name
        }
        voip = VoIPCalls(model: self)
        telemetry.canUpload = { [weak self] in self?.canSyncHistory == true }
        telemetry.onUpload = { [weak self] in self?.scheduleHistoryUpload() }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let signature = "\(available)/\(path.usesInterfaceType(.wifi))/\(path.usesInterfaceType(.cellular))/\(path.isExpensive)"
            Task { @MainActor in self?.networkChanged(available: available, signature: signature) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "sxh.network-path"))
    }
    private var startupStarted = false
    private var connectionStage = "start"
    private var connectionFailure = ""
    private let api = API()
    private var base: URL?
    private var smsToken = ""
    private var voiceToken = ""
    private var voiceExpires = Date.distantPast

    var visibleContacts: [SMSContact] { demo ? Self.samples : contacts }
    static let samples = [
        SMSContact(peer: "随行号演示", iccid: nil, imsi: nil, device_id: nil, last_content: "你的远程 SIM，装进口袋。这里是演示消息，不来自真实设备。", last_timestamp: "演示", unread_count: 1),
        SMSContact(peer: "连接指南", iccid: nil, imsi: nil, device_id: nil, last_content: "在设置中填写地址和鉴权 Key，即可读取模块中的短信。", last_timestamp: "演示", unread_count: 0)
    ]
    func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try await action() }
        catch {
            if let error = error as? DecodingError {
                switch error {
                case .keyNotFound(let key, _): connectionFailure = "missing-field:" + key.stringValue
                case .typeMismatch(_, let context): connectionFailure = "type:" + (context.codingPath.last?.stringValue ?? "root")
                case .valueNotFound(_, let context): connectionFailure = "null:" + (context.codingPath.last?.stringValue ?? "root")
                default: connectionFailure = "json"
                }
            } else if let api = error as? APIError { connectionFailure = "api:" + String(api.statusCode ?? 0) }
            else { let ns = error as NSError; connectionFailure = ns.domain + ":" + String(ns.code) }
            if let failure = error as? APIError, failure.statusCode == 401 {
                try? ConnectionStore.clear()
                pollTask?.cancel(); pollTask = nil; releaseMedia(); epoch = UUID()
                smsToken = ""; voiceToken = ""; base = nil
                contacts = []; devices = []; status = nil
                callHistory = []
                connected = false; demo = true; endpoint = ""
            }
            notice = error.localizedDescription
        }
    }
    /// userInitiated：设置页“连接并验证”。失败一律弹出原因，不再转圈后无提示。
    func connect(address: String, key: String, userInitiated: Bool = false) async {
        if userInitiated, let cleanup = logoutCleanup {
            // 刚断开时，等后台注销请求结束（最多几秒），避免迟到的注销删掉新登记。
            restoringConnection = true
            await cleanup.value
            restoringConnection = false
        }
        manuallyDisconnected = false
        authenticationRejected = false
        var failure: Error?
        // All startup / PushKit / answer callers await the same critical recovery.
        do {
            try await connectionOperation.run(timeout: 10_000_000_000, onFailure: { error in
                guard !(error is CancellationError) else { return }
                // Retain Keychain settings after a network failure for retry.
                self.connected = false; self.statusFresh = false
                self.connectionFailure = (error as? APIError)?.statusCode.map { "api:" + String($0) } ?? "connection"
                self.authenticationRejected = [401, 403].contains((error as? APIError)?.statusCode ?? 0)
                self.telemetry.failed(authentication: self.authenticationRejected)
                self.connectionMessage = self.authenticationRejected ? "鉴权失效，请重新填写 Key。" : "\(self.connectionStage == "voice-session" ? "建立服务会话" : "获取电话状态")失败，正在自动重试。"
                if self.authenticationRejected { self.notice = self.connectionMessage }
                self.scheduleRecovery()
            }) {
                self.restoringConnection = true
                let url = try API.baseURL(address)
                let token = try API.normalizedKey(key)
                self.telemetry.configure(address: url.absoluteString, key: token, active: self.isForeground || self.canRunCallInBackground)
                self.telemetry.network(available: self.networkAvailable, changed: false)
                self.telemetry.attempt()
                self.contentTask?.cancel()
                self.loadingContent = false
                self.statusOperation.cancel(); self.sessionOperation.cancel()
                self.epoch = UUID()
                let run = self.epoch
                defer { if self.epoch == run { self.restoringConnection = false } }
                self.statusFresh = false
                self.connectionStage = "voice-session"
                let data = try await self.api.request(url, path: "voice-test/app/session", token: token, body: [:], timeout: 5)
                let session = try JSONDecoder().decode(LoginResponse.self, from: data)
                guard !session.token.isEmpty else { throw APIError(message: "电话服务未返回有效会话。") }
                self.connectionStage = "voice-status"
                // Keep the bounded recovery in one cancellation scope. Do not expose
                // connected until a fresh phone status has actually arrived.
                let checkStarted = Date()
                let initialStatus = try await self.api.read(CallStatus.self, base: url, path: "voice-test/status", token: session.token, timeout: 5)
                self.serviceRTT = Int(Date().timeIntervalSince(checkStarted) * 1000)
                try Task.checkCancellation()
                guard self.epoch == run else { throw CancellationError() }
                self.connectionStage = "keychain-save"
                try ConnectionStore.save(.init(address: url.absoluteString, key: token))
                self.base = url; self.smsToken = token; self.voiceToken = session.token
                self.endpoint = url.absoluteString
                self.callHistory = CallHistoryStore.load(server: self.endpoint)
                self.voiceExpires = Date().addingTimeInterval(max(30, (session.expires_in ?? 900) - 60))
                self.connected = true; self.demo = false
                self.contacts = []; self.devices = []; self.status = nil
                self.applyStatus(initialStatus)
                self.scheduleHistoryUpload()
                self.connectionStage = "complete"
                self.connectionMessage = "电话服务已连接"
                self.refreshDiagnostics()
                self.notice = nil
                self.startPolling()
                // SMS and notification registration must never hold up answering.
                self.contentTask = Task { [weak model = self] in
                    guard let self = model else { return }
                    async let registration: Void = self.registerVoIPToken()
                    do { try await self.reloadContent() }
                    catch { if !Task.isCancelled && self.epoch == run { self.notice = "电话状态已恢复，短信加载失败，请稍后刷新。" } }
                    await registration
                    await self.refreshPushSetup()
                    guard !Task.isCancelled, self.epoch == run else { return }
                    await self.enableSMSNotifications()
                }
            }
        } catch { failure = error /* The shared operation reports failure once for all waiters. */ }
        guard userInitiated, !connected, let failure else { return }
        // 失败期间被手动断开，以断开为准，不再弹提示。
        if manuallyDisconnected || loggingOut { return }
        // 之前是“已断开”的，失败后仍保持已断开，不进入自动重试。
        if demo, ConnectionStore.load()?.disconnected == true { manuallyDisconnected = true }
        if authenticationRejected { return } // 鉴权失败已在 onFailure 中提示。
        if failure is CancellationError {
            notice = "连接被中断（可能是网络切换），请再点一次“连接并验证”。"
        } else if let apiError = failure as? APIError {
            notice = apiError.message
        } else {
            notice = "连接失败：暂时连不上电话服务，请检查服务地址、NAS 是否在线和手机网络后重试。"
        }
    }
    func startup() async {
        guard !startupStarted else { return }
        startupStarted = true
        #if DEBUG
        #if targetEnvironment(simulator)
        // Local simulator fixture: preload a loopback mock service (never a real address).
        if let seed = ProcessInfo.processInfo.environment["SXH_SEED_CONNECTION"]?.split(separator: "|"), seed.count == 2,
           let url = URL(string: String(seed[0])), url.host == "127.0.0.1" {
            try? ConnectionStore.save(.init(address: url.absoluteString, key: String(seed[1])))
            demo = false; manuallyDisconnected = false; restoringConnection = true
        }
        if previewCallHistory {
            let now = Date()
            callHistory = [
                .init(id: "preview-unreachable", number: "", direction: "来电", startedAt: now.addingTimeInterval(-20), endedAt: now.addingTimeInterval(-15), unreachable: true),
                .init(id: "preview-missed-1", number: "0000000001", direction: "来电", startedAt: now.addingTimeInterval(-30), endedAt: now),
                .init(id: "preview-missed-2", number: "0000000002", direction: "来电", startedAt: now.addingTimeInterval(-90), endedAt: now.addingTimeInterval(-60)),
                .init(id: "preview-answered", number: "0000000003", direction: "来电", startedAt: now.addingTimeInterval(-150), answeredAt: now.addingTimeInterval(-145), endedAt: now.addingTimeInterval(-120)),
                .init(id: "preview-outgoing", number: "0000000004", direction: "去电", startedAt: now.addingTimeInterval(-210), endedAt: now.addingTimeInterval(-180))
            ]
            return
        }
        #endif
        if ProcessInfo.processInfo.arguments.contains("--preview-history") {
            let now = Date().timeIntervalSince1970
            let events = [
                ConnectionEvent(id:"preview-online",at:now-180,layer:"phone",kind:"connected",state:"online",reason:""),
                ConnectionEvent(id:"preview-down",at:now-120,layer:"phone",kind:"network_down",state:"offline",reason:"no_network"),
                ConnectionEvent(id:"preview-up",at:now-85,layer:"phone",kind:"network_up",state:"",reason:""),
                ConnectionEvent(id:"preview-success",at:now-82,layer:"phone",kind:"connected",state:"online",reason:""),
                ConnectionEvent(id:"preview-background",at:now-60,layer:"phone",kind:"observer_stop",state:"unknown",reason:"background")
            ]
            localConnectionEvents = events.reversed()
            localConnectionSummary = .phone(events: events, now: now)
            connectionHistoryMessage = "合成数据预览 · 未连接真实服务"
            connectionHistory = ConnectionHistory(generated_at:now,summaries:[
                .init(layer:"module",online_seconds:3600,offline_seconds:60,unknown_seconds:82740,coverage:3660/86400,online_rate:3600/3660,interruptions:1),
                .init(layer:"network",online_seconds:3500,offline_seconds:120,unknown_seconds:82780,coverage:3620/86400,online_rate:3500/3620,interruptions:2)
            ], events:[],outages:[.init(id:"preview-outage",start:now-120,end:now-82,network_restored:now-85,attempts:2,reason:"no_network",incomplete:false)],retention_days:30)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--local-voice-check") {
            await localVoiceCheck()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--integration-check") {
            await integrationCheck()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--provision-connection") {
            let env = ProcessInfo.processInfo.environment
            let busyBefore = busy
            for _ in 0..<50 where busy {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if let address = env["SXH_PROVISION_BASE"], let key = env["SXH_PROVISION_KEY"] {
                await connect(address: address, key: key)
            }
            if let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
               let data = try? JSONSerialization.data(withJSONObject: [
                "environment_received": env["SXH_PROVISION_BASE"] != nil && env["SXH_PROVISION_KEY"] != nil,
                "connected": connected,
                "keychain_saved": ConnectionStore.load() != nil,
                "stage": connectionStage,
                "busy_before": busyBefore,
                "busy_after": busy,
                "nonce": env["SXH_PROVISION_NONCE"] ?? ""
               ]) {
                try? data.write(to: folder.appendingPathComponent("provision-result.json"), options: .atomic)
            }
            return
        }
        #endif
        await restore()
    }
    #if DEBUG
    private func localVoiceCheck() async {
        pathMonitor.cancel()
        var mockState = "active"
        var results: [String: Any] = [:]
        var checks: [String: Bool] = [:]
        func view(_ state: String, _ id: String? = "local-call") -> CallStatus {
            CallStatus(state: state, available: true, recording: nil, call_id: id, caller: nil, media: nil, message: nil)
        }
        func own() {
            mockState = "active"
            connected = true; demo = false; mediaConnected = true; ownedCallID = "local-call"
            statusFresh = true; status = view("active"); isForeground = true
        }
        base = URL(string: "https://example.invalid")!; voiceToken = "local-test"; voiceExpires = .distantFuture
        var actions: [[String: String]] = []
        var failHangup = false
        var releasedBeforeRequest = false
        api.testRequest = { [weak self] path, body in
            // Notification token registration can arrive concurrently at startup.
            // Count only telephone commands when asserting DTMF/hangup behavior.
            if path == "voice-test/phone", let body {
                actions.append(body)
                if body["action"] == "hangup" {
                    releasedBeforeRequest = self?.mediaConnected == false && self?.ownedCallID == nil
                    try await Task.sleep(nanoseconds: 100_000_000)
                    mockState = "idle"
                    if failHangup { throw APIError(message: "通话已结束", statusCode: 409) }
                }
            }
            return Data("{\"state\":\"\(mockState)\",\"available\":true,\"call_id\":\"local-call\"}".utf8)
        }
        own()
        for digit in ["1", "*", "#"] { await dtmf(digit) }
        let validCount = actions.count
        for digit in ["", "12", ";ATH"] { await dtmf(digit) }
        checks["dtmf_valid_and_invalid"] = validCount == 3 && actions.count == 3 && actions.allSatisfy { $0["call_id"] == "local-call" }
        statusFresh = false; await dtmf("2")
        checks["dtmf_blocked_on_stale_status"] = actions.count == 3
        own(); let beforeBackground = actions.count
        await foreground(false)
        checks["background_preserves_established_call"] = mediaConnected && ownedCallID == "local-call" && actions.count == beforeBackground && pollTask != nil
        await foreground(true)
        checks["foreground_return_preserves_call"] = mediaConnected && ownedCallID == "local-call" && pollTask != nil
        own(); ownedCallID = nil; releasedBeforeRequest = false
        await foreground(false)
        checks["background_releases_unowned_media"] = !mediaConnected && pollTask == nil && actions.count == beforeBackground
        own(); await foreground(false); await hangup()
        checks["background_hangup_releases_before_http"] = releasedBeforeRequest && !mediaConnected && ownedCallID == nil && pollTask == nil
        own(); notice = nil; failHangup = true; releasedBeforeRequest = false
        await hangup()
        checks["already_ended_hangup_reconciles_status"] = releasedBeforeRequest && !mediaConnected && ownedCallID == nil && status?.state == "idle" && notice == nil
        own(); releasedBeforeRequest = false
        transport.onFailure?("Local simulated connection failure")
        try? await Task.sleep(nanoseconds: 200_000_000)
        checks["disconnect_releases_and_requests_hangup"] = releasedBeforeRequest && !mediaConnected && ownedCallID == nil
        own(); applyStatus(view("idle", nil))
        checks["remote_hangup_releases_media"] = !mediaConnected && ownedCallID == nil
        own(); applyStatus(view("active", "other-call"))
        checks["ownership_change_releases_media"] = !mediaConnected && ownedCallID == nil
        own(); notice = nil
        var confirms = 0
        api.testRequest = { _, body in
            if body?["action"] == "hangup" { return Data(#"{"state":"active","available":true,"call_id":"local-call"}"#.utf8) }
            confirms += 1
            return Data((confirms < 3 ? #"{"state":"active","available":true,"call_id":"local-call"}"# : #"{"state":"idle","available":true}"#).utf8)
        }
        await hangup()
        checks["hangup_waits_for_delayed_modem_idle"] = confirms >= 3 && pendingHangupID == nil && hangupMessage == nil && notice == nil
        own()
        var hungIDs: [String] = []
        api.testRequest = { _, body in
            if let id = body?["call_id"] { hungIDs.append(id) }
            return Data(#"{"state":"ringing","available":true,"call_id":"next-call"}"#.utf8)
        }
        await hangup()
        checks["old_hangup_never_targets_new_call"] = hungIDs == ["local-call"] && pendingHangupID == nil && status?.call_id == "next-call"
        ownedCallID = nil; mediaConnected = false; systemCallActive = false
        authenticationRejected = false; networkAvailable = true; isForeground = true
        var recoveryReads = 0
        api.testRequest = { path, _ in
            if path == "voice-test/status" {
                recoveryReads += 1
                if recoveryReads < 3 { throw URLError(.timedOut) }
            }
            return Data(#"{"state":"idle","available":true}"#.utf8)
        }
        statusFresh = false; scheduleRecovery(immediate: true)
        await recoveryTask?.value
        checks["automatic_retry_recovers_without_refresh"] = recoveryReads == 3 && statusFresh && connected && recoveryTask == nil
        pollTask?.cancel(); pollTask = nil
        api.testRequest = { _, _ in throw APIError(message: "invalid", statusCode: 401) }
        scheduleRecovery(immediate: true); await recoveryTask?.value
        checks["authentication_failure_stops_retry"] = authenticationRejected && !connected && recoveryTask == nil
        authenticationRejected = false
        // NAS 不通时的手动断开（模拟接口）：NAS 不回应时请求一直挂着，直到被取消。
        let savedBefore = ConnectionStore.load()
        let fixtureAddress = "https://example.invalid"
        let fixtureKey = "hdk_" + String(repeating: "0", count: 64)
        var fixtureSaveError = ""
        do { try ConnectionStore.save(.init(address: fixtureAddress, key: fixtureKey)) } catch { fixtureSaveError = String((error as? APIError)?.statusCode ?? -1) }
        results["fixture_keychain"] = ConnectionStore.load() != nil ? "ok" : "unavailable:" + fixtureSaveError
        manuallyDisconnected = false; connected = false; demo = false; base = nil; voiceToken = ""; statusFresh = false
        var hungRequests = 0
        api.testRequest = { _, _ in
            hungRequests += 1
            try await Task.sleep(nanoseconds: 30_000_000_000)
            throw URLError(.timedOut)
        }
        scheduleRecovery(immediate: true)
        try? await Task.sleep(nanoseconds: 300_000_000)
        results["recovering_detail"] = "restoring=\(restoringConnection) canDisconnect=\(canDisconnect) requests=\(hungRequests)"
        checks["unreachable_recovery_offers_disconnect"] = restoringConnection && canDisconnect && hungRequests >= 1
        var started = Date()
        await logout()
        let requestsAtDisconnect = hungRequests
        checks["disconnect_during_recovery_is_immediate"] = Date().timeIntervalSince(started) < 1 && manuallyDisconnected && !restoringConnection
            && recoveryTask == nil && !canDisconnect && connectionTitle == "已断开"
            && ConnectionStore.load()?.disconnected == true && ConnectionStore.load()?.address == fixtureAddress
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        checks["disconnect_stops_retry"] = hungRequests == requestsAtDisconnect && !restoringConnection && recoveryTask == nil
        try? ConnectionStore.save(.init(address: fixtureAddress, key: fixtureKey))
        manuallyDisconnected = false; demo = false; connected = true; statusFresh = false
        base = URL(string: fixtureAddress)!; smsToken = fixtureKey; voiceToken = "local-test"; voiceExpires = .distantFuture
        var cleanupPaths: [String] = []
        api.testRequest = { path, _ in
            cleanupPaths.append(path)
            try await Task.sleep(nanoseconds: 30_000_000_000)
            throw URLError(.timedOut)
        }
        started = Date()
        await logout()
        checks["connected_disconnect_shows_immediately"] = Date().timeIntervalSince(started) < 1 && !connected && manuallyDisconnected && connectionTitle == "已断开"
        try? await Task.sleep(nanoseconds: 300_000_000)
        checks["disconnect_unregisters_in_background"] = Set(cleanupPaths) == ["voice-test/app/voip-token", "voice-test/app/sms-push-token", "voice-test/logout"] && logoutCleanup != nil
        var sessionAfterCleanup = false
        api.testRequest = { [weak self] path, _ in
            if path == "voice-test/app/session" { sessionAfterCleanup = self?.logoutCleanup == nil }
            throw URLError(.cannotConnectToHost)
        }
        notice = nil; started = Date()
        await connect(address: fixtureAddress, key: fixtureKey, userInitiated: true)
        let waited = Date().timeIntervalSince(started)
        results["reconnect_detail"] = "afterCleanup=\(sessionAfterCleanup) notice=\(notice != nil) connected=\(connected) manual=\(manuallyDisconnected) restoring=\(restoringConnection) recovery=\(recoveryTask != nil)"
        results["reconnect_wait_seconds"] = (waited * 10).rounded() / 10
        checks["reconnect_waits_for_unregister_then_reports_failure"] = sessionAfterCleanup && waited >= 4 && waited < 7 && notice != nil
            && !connected && manuallyDisconnected && !restoringConnection && recoveryTask == nil
        manuallyDisconnected = false; demo = false; notice = nil
        unreachableSince = Date().addingTimeInterval(-ConnectionRecovery.offlineHintAfter - 1)
        noteUnreachable()
        checks["long_outage_shows_offline_hint"] = serviceLikelyOffline && connectionTitle.contains("NAS 可能离线")
        applyStatus(view("idle", nil))
        checks["recovered_status_clears_offline_hint"] = !serviceLikelyOffline && unreachableSince == nil
        // 推送来电的服务核对（模拟接口）：问不到是“未知”，服务确认挂断或 Key 失效才算结束。
        // 来电界面本身由 scripts/incoming-call-check.py 检查；模拟器会自行挂断系统来电。
        func resetIncoming() {
            pollTask?.cancel(); pollTask = nil; recoveryTask?.cancel(); recoveryTask = nil
            manuallyDisconnected = false; demo = false; authenticationRejected = false; connected = true; isForeground = false
            base = URL(string: fixtureAddress)!; smsToken = fixtureKey; voiceToken = "local-test"; voiceExpires = .distantFuture
            status = nil; statusFresh = false
        }
        resetIncoming()
        api.testRequest = { _, _ in throw URLError(.timedOut) }
        checks["incoming_unreachable_is_unknown"] = await incomingCall("push") == .unknown
        api.testRequest = { _, _ in Data(#"{"state":"ringing","available":true,"call_id":"push"}"#.utf8) }
        checks["incoming_hidden_number_is_present"] = await incomingCall("push") == .present(caller: nil)
        api.testRequest = { _, _ in Data(#"{"state":"idle","available":true,"call_id":""}"#.utf8) }
        checks["incoming_idle_is_ended"] = await incomingCall("push") == .ended
        api.testRequest = { _, _ in throw APIError(message: "invalid", statusCode: 401) }
        checks["incoming_rejected_key_is_ended"] = await incomingCall("push") == .ended
        resetIncoming()
        try? ConnectionStore.save(.init(address: fixtureAddress, key: fixtureKey))
        connected = false; base = nil; voiceToken = ""
        var sessions = 0
        api.testRequest = { path, _ in
            if path == "voice-test/app/session" {
                sessions += 1
                if sessions == 1 { throw URLError(.cannotConnectToHost) }
                return Data(#"{"token":"local-test","expires_in":900}"#.utf8)
            }
            return Data(#"{"state":"ringing","available":true,"call_id":"push","caller":"10086"}"#.utf8)
        }
        let coldFirst = await incomingCall("push"), coldSecond = await incomingCall("push")
        checks["incoming_cold_start_recovers_on_retry"] = coldFirst == .unknown && coldSecond == .present(caller: "10086") && connected
        resetIncoming()
        var reads = 0, reachedAnswer = false
        api.testRequest = { path, _ in
            if path == "voice-test/status" { reads += 1; if reads < 3 { throw URLError(.timedOut) } }
            if path == "voice-test/app/session" { reachedAnswer = true; throw URLError(.timedOut) } // Stop before audio starts.
            return Data(#"{"state":"ringing","available":true,"call_id":"push","caller":"10086"}"#.utf8)
        }
        // 没连上的来电：冷启动时也能记下，读出后仍计入角标；连上时对方还在响铃就补上号码。
        let historyBefore = CallHistoryStore.load(server: fixtureAddress)
        endpoint = ""; callHistory = []
        recordUnreachableCall("push-missed", startedAt: Date()); recordUnreachableCall("push-missed", startedAt: Date())
        let stored = CallHistoryStore.load(server: fixtureAddress).filter { $0.id == "push-missed" }
        checks["unreachable_call_is_saved_as_missed_once"] = stored.count == 1 && stored[0].isUnreadMissedIncoming && stored[0].result == "手机没连上 NAS"
        applyStatus(CallStatus(state: "ringing", available: true, recording: nil, call_id: "push-missed", caller: "10086", media: nil, message: nil))
        applyStatus(view("idle", nil))
        let filled = CallHistoryStore.load(server: fixtureAddress).filter { $0.id == "push-missed" }
        checks["unreachable_call_gets_number_later"] = filled.count == 1 && filled[0].number == "10086" && filled[0].isMissedIncoming
        if historyBefore.isEmpty { try? CallHistoryStore.clear(server: fixtureAddress) } else { try? CallHistoryStore.save(historyBefore, server: fixtureAddress) }
        endpoint = ""; callHistory = []; statusFresh = false
        let answering = UUID()
        beginSystemCall(answering)
        _ = await answerSystemCall("push", uuid: answering)
        checks["answer_retries_until_service_is_reachable"] = reads >= 3 && reachedAnswer
        systemCallFinished(answering, remoteID: nil, stopRemote: false)
        resetIncoming(); isForeground = true
        if let savedBefore { try? ConnectionStore.save(savedBefore) } else { try? ConnectionStore.clear() }
        manuallyDisconnected = savedBefore?.disconnected == true
        smsToken = ""; notice = nil
        connected = false; demo = true; api.testRequest = nil; base = nil; voiceToken = ""
        status = nil; notice = nil; statusFresh = false
        if let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let data = try? JSONSerialization.data(withJSONObject: ["checks": checks]) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent("local-voice-progress.json"), options: .atomic)
        }
        // Actual microphone -> AVAudioConverter -> PCMFrames -> native WS -> loopback sink.
        // Neither microphone samples nor server credentials are saved in this test.
        if let raw = ProcessInfo.processInfo.environment["SXH_LOCAL_AUDIO_URL"], let local = URL(string: raw), local.host == "127.0.0.1" {
            do {
                try await audio.start()
                audio.setWaitingTone(true)
                try await Task.sleep(nanoseconds: 300_000_000)
                checks["waiting_tone_does_not_enable_capture"] = audio.isWaitingTone && audio.outgoing.captureStats().bytes == 0 && audio.outgoing.next().allSatisfy { $0 == 0 }
                audio.setActiveCall(true)
                checks["connection_stops_waiting_tone"] = !audio.isWaitingTone
                try await transport.connect(base: local, token: "local-test")
                transport.startSending(audio.outgoing)
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let stats = audio.outgoing.captureStats()
                results["captured_bytes"] = stats.bytes; results["nonzero_samples"] = stats.nonzero
                checks["microphone_converted_frames"] = stats.bytes >= 16000
                checks["microphone_nonzero"] = stats.nonzero > 0
                func sinkStats() async throws -> [String: Int] {
                    let (data, _) = try await URLSession.shared.data(from: local.appendingPathComponent("stats"))
                    return try JSONDecoder().decode([String: Int].self, from: data)
                }
                toggleMute()
                let mutedBytes = audio.outgoing.captureStats().bytes
                try await Task.sleep(nanoseconds: 300_000_000)
                checks["mute_clears_capture"] = audio.outgoing.next().allSatisfy { $0 == 0 } && audio.outgoing.captureStats().bytes == mutedBytes
                let beforeMuted = try await sinkStats()
                try await Task.sleep(nanoseconds: 200_000_000)
                let afterMuted = try await sinkStats()
                checks["mute_sends_only_silence"] = (afterMuted["frames"] ?? 0) > (beforeMuted["frames"] ?? 0) && afterMuted["nonzero"] == beforeMuted["nonzero"]
                toggleMute()
                try await Task.sleep(nanoseconds: 300_000_000)
                checks["unmute_resumes_capture"] = audio.outgoing.captureStats().bytes > stats.bytes
                own()
                api.testRequest = { _, _ in Data(#"{"state":"active","available":true,"call_id":"local-call"}"#.utf8) }
                let beforeBackgroundFrames = try await sinkStats()
                await foreground(false)
                try await Task.sleep(nanoseconds: 1_300_000_000)
                let afterBackgroundFrames = try await sinkStats()
                checks["background_audio_keeps_sending"] = mediaConnected && audio.isEngineRunning && transport.ready && (afterBackgroundFrames["frames"] ?? 0) > (beforeBackgroundFrames["frames"] ?? 0) + 20
                await foreground(true)
                // Break the actual native socket while owning a simulated call.
                own(); base = URL(string: "https://example.invalid")!; voiceToken = "local-test"
                var attemptedHangup = false
                api.testRequest = { _, body in
                    if body?["action"] == "hangup" { attemptedHangup = true }
                    throw URLError(.notConnectedToInternet)
                }
                _ = try await URLSession.shared.data(from: local.appendingPathComponent("disconnect"))
                for _ in 0..<20 {
                    if !mediaConnected && attemptedHangup { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                checks["real_socket_loss_cleans_call"] = !transport.ready && !mediaConnected && ownedCallID == nil && attemptedHangup
                audio.stop(); transport.close()
                checks["stop_clears_capture"] = audio.outgoing.next().allSatisfy { $0 == 0 }
            } catch {
                results["audio_error"] = (error as NSError).domain + ":" + String((error as NSError).code)
            }
        }
        audio.stop(); transport.close(); muted = false
        connected = false; demo = true; api.testRequest = nil; base = nil; voiceToken = ""
        status = nil; notice = nil; statusFresh = false
        results["checks"] = checks
        results["ok"] = checks.count >= 24 && checks.values.allSatisfy { $0 }
        if let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let data = try? JSONSerialization.data(withJSONObject: results, options: [.sortedKeys]) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent("local-voice-result.json"), options: .atomic)
        }
    }
    private func integrationCheck() async {
        let env = ProcessInfo.processInfo.environment
        var result: [String: Any] = ["ok": false, "stage": "connection"]
        if let address = env["SXH_TEST_BASE"], let key = env["SXH_TEST_KEY"] {
            await connect(address: address, key: key)
            result["stage"] = connectionStage + "/" + connectionFailure
            if connected && notice == nil {
                result["stage"] = "sms-thread"
                do {
                    // Integration checks intentionally cover SMS too; normal launch
                    // returns as soon as the phone is ready.
                    await contentTask?.value
                    if ProcessInfo.processInfo.arguments.contains("--integration-sms") {
                        guard let target = env["SXH_TEST_SMS_NUMBER"], let body = env["SXH_TEST_SMS_BODY"],
                              let reply = env["SXH_TEST_SMS_REPLY"], let device = devices.first else { throw APIError(message: "短信测试参数缺失。") }
                        func matches(_ peer: String) -> Bool { peer.filter(\.isNumber).suffix(11) == target.filter(\.isNumber).suffix(11) }
                        let readOnly = env["SXH_TEST_SMS_AFTER_ID"].flatMap(Int.init)
                        var existing = Set<Int>()
                        for contact in contacts where matches(contact.peer) && readOnly == nil {
                            existing.formUnion(try await messages(contact).map(\.id))
                        }
                        result = ["ok": false, "stage": "sms-submit"]
                        let submitted: Bool
                        if readOnly != nil { submitted = true } else { submitted = await send(number: target, message: body, device: device.id) }
                        if submitted {
                            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            let ready = folder.appendingPathComponent("incoming-ready.json")
                            try Data("ready".utf8).write(to: ready, options: .atomic)
                            defer { try? FileManager.default.removeItem(at: ready) }
                            let deadline = Date().addingTimeInterval(300)
                            var received = false
                            while Date() < deadline && !received {
                                try await Task.sleep(nanoseconds: 3_000_000_000)
                                try await reload()
                                for contact in contacts where matches(contact.peer) {
                                    let thread = try await messages(contact)
                                    if thread.contains(where: { $0.type == 1 && !existing.contains($0.id) && $0.id > (readOnly ?? -1) && $0.content.trimmingCharacters(in: .whitespacesAndNewlines) == reply }) { received = true }
                                }
                            }
                            result = ["ok": received, "stage": "sms-reply", "sms_submitted": true, "sms_reply_received": received]
                        }
                    } else if ProcessInfo.processInfo.arguments.contains("--integration-incoming") {
                        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let ready = folder.appendingPathComponent("incoming-ready.json")
                        try Data("ready".utf8).write(to: ready, options: .atomic)
                        defer { try? FileManager.default.removeItem(at: ready) }
                        let deadline = Date().addingTimeInterval(300)
                        var answered = false
                        while Date() < deadline {
                            try await Task.sleep(nanoseconds: 500_000_000)
                            if ownedCallID != nil && status?.state == "active" { answered = true }
                            if answered && ownedCallID == nil && status?.state == "idle" { break }
                        }
                        await endCall()
                        result = ["ok": answered && status?.state == "idle", "stage": "incoming-complete", "hangup_idle": status?.state == "idle"]
                    } else {
                    if let first = contacts.first { _ = try await messages(first) }
                    result["stage"] = "websocket"
                    guard let base, status?.state == "idle" else { throw APIError(message: "设备不在待机状态。") }
                    try await transport.connect(base: base, token: voiceToken)
                    transport.startSending(PCMFrames()) // silence, no microphone or call
                    try await Task.sleep(nanoseconds: 200_000_000)
                    guard transport.ready else { throw APIError(message: "声音通道连接失败。") }
                    transport.close()
                    result = ["ok": true, "stage": "complete"]
                    if ProcessInfo.processInfo.arguments.contains("--integration-call"), let target = env["SXH_TEST_CALL_NUMBER"] {
                        result = ["ok": false, "stage": "call-connect"]
                        await dial(target)
                        if ownedCallID != nil {
                            let microphone = ProcessInfo.processInfo.arguments.contains("--integration-microphone")
                            let deadline = Date().addingTimeInterval(microphone ? 55 : 20)
                            var connectedAt: Date?
                            while Date() < deadline && ownedCallID != nil {
                                try await Task.sleep(nanoseconds: 500_000_000)
                                if microphone {
                                    if status?.state == "active" && connectedAt == nil { connectedAt = Date() }
                                    if let connectedAt, Date().timeIntervalSince(connectedAt) >= 25 { break }
                                } else if audio.playedBuffers >= 150 && audio.peak > 0.01 { break }
                            }
                            var controlChecks: [String: Bool] = [:]
                            if let mode = env["SXH_TEST_CONTROLS"], ["background", "disconnect"].contains(mode), status?.state == "active" {
                                notice = nil
                                await dtmf("#")
                                controlChecks["dtmf_hash_accepted"] = notice == nil
                                toggleMute()
                                try await Task.sleep(nanoseconds: 500_000_000)
                                let paused = audio.outgoing.captureStats().bytes
                                try await Task.sleep(nanoseconds: 700_000_000)
                                controlChecks["mute_stops_capture"] = muted && audio.outgoing.captureStats().bytes == paused && audio.outgoing.next().allSatisfy { $0 == 0 }
                                toggleMute()
                                try await Task.sleep(nanoseconds: 1_000_000_000)
                                controlChecks["unmute_resumes_capture"] = !muted && audio.outgoing.captureStats().bytes > paused
                            }
                            let decoded = audio.receivedFrames
                            let rendered = audio.playedBuffers
                            let audibleSignal = audio.peak > 0.01
                            let capture = audio.outgoing.captureStats()
                            if env["SXH_TEST_CONTROLS"] == "background" {
                                await foreground(false)
                                controlChecks["background_handler_preserves_media"] = mediaConnected && ownedCallID != nil
                                await foreground(true)
                                await endCall()
                            } else if env["SXH_TEST_CONTROLS"] == "disconnect" {
                                transport.close()
                                for _ in 0..<12 {
                                    try await Task.sleep(nanoseconds: 500_000_000)
                                    try await readStatus()
                                    if status?.state == "idle" { break }
                                }
                                controlChecks["socket_close_server_idle"] = status?.state == "idle"
                                await endCall()
                            } else { await endCall() }
                            for _ in 0..<10 {
                                try await Task.sleep(nanoseconds: 500_000_000)
                                try await readStatus()
                                if status?.state == "idle" { break }
                            }
                            result = ["ok": decoded > 50 && rendered > 50 && audibleSignal && status?.state == "idle",
                                      "stage": "call-audio", "frames_received": decoded, "buffers_played": rendered,
                                      "non_silent": audibleSignal, "hangup_idle": status?.state == "idle", "microphone_used": microphone,
                                      "captured_bytes": capture.bytes, "captured_nonzero_samples": capture.nonzero, "control_checks": controlChecks]
                            if env["SXH_TEST_CONTROLS"] != nil { result["ok"] = (result["ok"] as? Bool == true) && controlChecks.count == 4 && controlChecks.values.allSatisfy { $0 } }
                        } else { result["stage"] = "call-start/" + (notice == nil ? "unknown" : "rejected") }
                    }
                    }
                } catch { }
            }
            await logout()
            if let saved = ConnectionStore.load(), saved.disconnected != true { result = ["ok": false, "stage": "disconnect-persistence"] }
            try? ConnectionStore.clear() // Debug test fixture cleanup, not the user disconnect action.
            if ConnectionStore.load() != nil { result = ["ok": false, "stage": "keychain-cleanup"] }
        }
        notice = nil
        if let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let data = try? JSONSerialization.data(withJSONObject: result) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent("integration-result.json"), options: .atomic)
        }
    }
    #endif
    func restore() async {
        guard !manuallyDisconnected else { restoringConnection = false; return }
        if connected && !restoringConnection { return }
        if let saved = ConnectionStore.load(), saved.shouldAutoRestore {
            demo = false
            await connect(address: saved.address, key: saved.key)
        } else if !connectionOperation.isRunning { restoringConnection = false }
    }
    func voipTokenUpdated() async { await registerVoIPToken() }
    func voipTokenInvalidated() async {
        guard let base, connected else { return }
        try? await api.delete(base, path: "voice-test/app/voip-token", token: smsToken)
    }
    private func registerVoIPToken() async {
        guard let base, connected, let token = voip?.token else { return }
        let run = epoch
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        do {
            _ = try await api.request(base, path: "voice-test/app/voip-token", token: smsToken,
                                       body: ["token": token, "environment": environment])
            if epoch == run { voipRegistrationState = "手机推送已登记" }
        } catch { if epoch == run { voipRegistrationState = "手机推送登记失败，请刷新重试" } }
    }
    func refreshPushSetup() async {
        guard let base, connected, !demo else { pushSetup = nil; pushSetupMessage = "连接服务后可查看"; return }
        let run = epoch
        do {
            let setup = try await api.read(PushSetup.self, base: base, path: "voice-test/app/push-setup", token: smsToken,
                query: [URLQueryItem(name: "environment", value: PushEnrollment.environment)], timeout: 5)
            guard epoch == run else { return }
            try PushEnrollment.recoverConfirmation(keyID: setup.confirmed_app_key)
            pushSetup = setup; pushSetupMessage = setup.title
        } catch {
            guard epoch == run else { return }
            pushSetup = nil; pushSetupMessage = "推送开通状态暂不可用，请核对服务版本和配置"
        }
    }
    func confirmPushSetup() async {
        guard !enrollingPush, let base, connected, let setup = pushSetup,
              setup.state == "pending", let binding = setup.binding_id, let challenge = setup.challenge else { return }
        enrollingPush = true
        defer { enrollingPush = false }
        let run = epoch
        do {
            let proof = try await PushEnrollment.proof(challenge: challenge)
            guard epoch == run, connected else { return }
            let result = try await api.confirmPush(base: base, token: smsToken, binding: binding,
                                      proof: proof, environment: PushEnrollment.environment)
            try PushEnrollment.recoverConfirmation(keyID: result.confirmed_app_key)
            guard epoch == run else { return }
            await registerVoIPToken(); await refreshPushSetup()
        } catch {
            if epoch == run {
                await refreshPushSetup()
                pushSetupMessage = (error as? APIError)?.message ?? "官方应用验证未完成，请稍后重试"
            }
        }
    }
    func refreshPushStatus() async { await registerVoIPToken(); await refreshPushSetup() }
    func enableSMSNotifications() async {
        let center = UNUserNotificationCenter.current()
        do {
            var status = await center.notificationSettings().authorizationStatus
            if status == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
                status = await center.notificationSettings().authorizationStatus
            }
            if status == .authorized || status == .provisional || status == .ephemeral {
                smsNotificationState = "等待推送登记"
                UIApplication.shared.registerForRemoteNotifications()
                await registerSMSPushToken()
            } else {
                smsNotificationState = "未授权；请在 \(DeviceTraits.name) 设置中允许通知"
            }
        } catch {
            smsNotificationState = "通知授权失败，请稍后重试"
        }
    }
    func smsPushTokenUpdated(_ token: String) async {
        smsPushToken = token
        await registerSMSPushToken()
    }
    private func registerSMSPushToken() async {
        guard let base, connected, let token = smsPushToken else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        do {
            _ = try await api.request(base, path: "voice-test/app/sms-push-token", token: smsToken,
                                      body: ["token": token, "environment": environment])
            smsNotificationState = "已开启"
        } catch {
            smsNotificationState = "提醒登记失败，请打开 App 重试"
        }
    }
    private func renewVoice() async throws {
        try await sessionOperation.run {
            guard let base = self.base, self.connected else { throw APIError(message: "请先连接服务。") }
            guard !self.mediaConnected else { throw APIError(message: "通话期间不能更换声音会话。") }
            let run = self.epoch
            let previous = self.voiceToken
            let data = try await self.api.request(base, path: "voice-test/app/session", token: self.smsToken, body: [:], timeout: 5)
            let session = try JSONDecoder().decode(LoginResponse.self, from: data)
            try Task.checkCancellation()
            guard self.epoch == run, !self.mediaConnected else { throw CancellationError() }
            guard !session.token.isEmpty else { throw APIError(message: "电话服务未返回有效会话。") }
            self.voiceToken = session.token
            self.voiceExpires = Date().addingTimeInterval(max(30, (session.expires_in ?? 900) - 60))
            if !previous.isEmpty { _ = try? await self.api.request(base, path: "voice-test/logout", token: previous, body: [:]) }
        }
    }
    private func reload() async throws {
        try await readStatus()
        try await reloadContent()
    }
    private func reloadContent() async throws {
        guard let base, connected else { return }
        let run = epoch
        loadingContent = true
        defer { if epoch == run { loadingContent = false } }
        let items = try await api.read([SMSContact].self, base: base, path: "voice-test/app/sms/contacts", token: smsToken, query: [.init(name: "limit", value: "200")])
        let list = try await api.read(DeviceList.self, base: base, path: "voice-test/app/devices", token: smsToken)
        try Task.checkCancellation()
        guard epoch == run else { return }
        contacts = items.sorted { $0.last_timestamp > $1.last_timestamp }
        devices = list.devices.filter(\.running)
    }
    private func readStatus() async throws {
        try await statusOperation.run {
            guard let base = self.base, self.connected else { throw APIError(message: "电话连接尚未恢复。") }
            let run = self.epoch
            if Date() >= self.voiceExpires && !self.mediaConnected { try await self.renewVoice() }
            let checkStarted = Date()
            let value: CallStatus
            do { value = try await self.api.read(CallStatus.self, base: base, path: "voice-test/status", token: self.voiceToken, timeout: 5) }
            catch let error as APIError where error.statusCode == 401 && !self.mediaConnected {
                try await self.renewVoice()
                value = try await self.api.read(CallStatus.self, base: base, path: "voice-test/status", token: self.voiceToken, timeout: 5)
            }
            try Task.checkCancellation()
            guard self.epoch == run else { throw CancellationError() }
            self.serviceRTT = Int(Date().timeIntervalSince(checkStarted) * 1000)
            self.connectionMessage = "电话服务已连接"
            self.applyStatus(value)
        }
    }
    private func applyStatus(_ value: CallStatus) {
        clearUnreachable()
        if isForeground || canRunCallInBackground { telemetry.resume(); telemetry.success() }
        let previous = status
        status = value; statusFresh = true
        if let id = pendingHangupID, ConnectionRecovery.ended(value, originalID: id) {
            pendingHangupID = nil; hangupMessage = nil
            hangupTask?.cancel(); hangupTask = nil
        }
        if ownedCallID != nil {
            dialingStage = value.state == "active" ? "已接通" : (value.state == "dialing" ? "等待接听 · 运营商声音由模块提供" : "")
        }
        audio.setWaitingTone(false)
        audio.setEarlyMedia(value.available && value.media == true && value.state == "dialing" && ownedCallID == value.call_id && ownedCallID != nil)
        if value.available {
            for index in callHistory.indices where callHistory[index].endedAt == nil && callHistory[index].id != value.call_id {
                callHistory[index].endedAt = Date()
                persistCallHistory()
            }
        }
        if let id = value.call_id, value.state == "ringing", let caller = value.caller, !caller.isEmpty {
            addCallRecord(id: id, number: caller, direction: "来电")
        }
        if let id = value.call_id, value.state == "active", ownedCallID == id {
            markCallAnswered(id: id)
            voip?.reportConnected(id)
        }
        if let previousID = previous?.call_id,
           (value.state == "idle" || (value.call_id != nil && value.call_id != previousID)) {
            finishCallRecord(id: previousID)
        }
        if value.state == "ringing", let caller = value.caller, !caller.isEmpty {
            if lastCallerLookup != caller {
                lastCallerLookup = caller
                callerDisplayName = caller
                let callID = value.call_id
                Task {
                    let name = await PhoneContacts.name(matching: caller)
                    if status?.call_id == callID, status?.state == "ringing" {
                        callerDisplayName = name ?? caller
                    }
                }
            }
        } else {
            lastCallerLookup = nil
            callerDisplayName = nil
        }
        audio.setActiveCall(value.available && value.state == "active" && ownedCallID != nil)
        if let ownedCallID, value.available {
            if value.state == "idle" || (value.call_id != nil && value.call_id != ownedCallID) {
                releaseMedia()
            } else {
                audio.setActiveCall(value.state == "active")
                if value.state == "active", callStartedAt == nil { callStartedAt = Date() }
            }
        }
        voip?.synchronize(value)
        #if DEBUG
        let capture = audio.outgoing.captureStats()
        audioDiagnostics = "音频 入\(capture.taps)/\(capture.inputNonzero) 转\(capture.bytes)/\(capture.failures) 收\(audio.receivedFrames) 播\(audio.playedBuffers) \(audio.isEngineRunning ? "运行" : "停止")/\(audio.isActiveCall ? "启用" : "待机")"
        #endif
    }
    /// One attempt to ask the service about a pushed call. Network trouble is `unknown`
    /// and worth another attempt; a missing or rejected login can never be answered.
    func incomingCall(_ callID: String) async -> IncomingLookup {
        await restore()
        guard connected else {
            return manuallyDisconnected || authenticationRejected || ConnectionStore.load() == nil ? .ended : .unknown
        }
        do { try await readStatus() }
        catch { return [401, 403].contains((error as? APIError)?.statusCode ?? 0) ? .ended : .unknown }
        return status?.incoming(callID) ?? .unknown
    }
    func incomingReminderIsRinging(_ callID: String) async -> Bool? {
        guard connected else { return nil }
        do { try await readStatus() } catch { return nil }
        guard let status, status.available else { return nil }
        return status.call_id == callID && status.state == "ringing"
    }
    private func startPolling() {
        guard isForeground || canRunCallInBackground, connected else { return }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard let self, self.connected, self.isForeground || self.canRunCallInBackground else { return }
                if self.callBusy || self.restoringConnection { continue }
                do { try await self.readStatus()
                    if Date() >= self.nextDiagnostics { self.refreshDiagnostics() } }
                catch {
                    if Task.isCancelled { return }
                    self.statusFresh = false
                    self.handleConnectionFailure(error)
                    self.scheduleRecovery()
                    return
                }
            }
        }
    }
    func foreground(_ value: Bool) async {
        #if DEBUG && targetEnvironment(simulator)
        if previewCallHistory { return }
        #endif
        isForeground = value
        if value || canRunCallInBackground {
            telemetry.resume(); telemetry.network(available: networkAvailable, changed: false)
        } else {
            telemetry.suspend(); historyUploadTask?.cancel()
        }
        if value {
            scheduleRecovery(immediate: true)
            if !connected { await restore() }
            else { try? await readStatus(); reloadContentQuietly() }
            startPolling()
            scheduleHistoryUpload()
        } else {
            if !canRunCallInBackground { recoveryTask?.cancel(); recoveryTask = nil; recoveryGeneration = UUID(); clearUnreachable() }
            pollTask?.cancel(); pollTask = nil
            if canRunCallInBackground { startPolling() }
            else if mediaConnected || ownedCallID != nil { await endCall(reason: "通话尚未建立，已释放声音通道。请回到 App 重试。") }
        }
    }
    private func networkChanged(available: Bool, signature: String) {
        let changed = networkSignature != nil && networkSignature != signature
        networkSignature = signature; networkAvailable = available
        guard startupStarted, !manuallyDisconnected, !demo, !authenticationRejected else { return }
        telemetry.network(available: available, changed: changed)
        if !available {
            statusFresh = false
            connectionMessage = "手机暂无网络，网络恢复后自动连接。"
            clearUnreachable()
            recoveryTask?.cancel(); recoveryTask = nil; recoveryGeneration = UUID()
            statusOperation.cancel(); connectionOperation.cancel()
            return
        }
        if changed {
            statusOperation.cancel(); connectionOperation.cancel()
            if !canRunCallInBackground { epoch = UUID(); sessionOperation.cancel() }
            scheduleRecovery(immediate: true)
        } else if !connected || !statusFresh { scheduleRecovery(immediate: true) }
    }
    private func handleConnectionFailure(_ error: Error) {
        guard !(error is CancellationError) else { return }
        telemetry.failed(authentication: [401, 403].contains((error as? APIError)?.statusCode ?? 0))
        if [401, 403].contains((error as? APIError)?.statusCode ?? 0) {
            authenticationRejected = true
            connectionMessage = "鉴权失效，请重新填写 Key。"
            connected = false; notice = connectionMessage
        } else {
            connectionMessage = "手机到服务请求失败，正在自动重试。"
        }
    }
    private func noteUnreachable(now: Date = Date()) {
        guard !authenticationRejected, !manuallyDisconnected else { return }
        let since = unreachableSince ?? now
        unreachableSince = since
        if now.timeIntervalSince(since) >= ConnectionRecovery.offlineHintAfter {
            serviceLikelyOffline = true
            connectionMessage = "服务暂时连不上（NAS 可能离线），仍在自动重试；可在设置中断开。"
        }
    }
    private func clearUnreachable() { unreachableSince = nil; serviceLikelyOffline = false }
    private func scheduleRecovery(immediate: Bool = false) {
        guard !manuallyDisconnected, !demo, !loggingOut, !authenticationRejected, networkAvailable, isForeground || canRunCallInBackground,
              connected || ConnectionStore.load() != nil else { return }
        if recoveryTask != nil && !immediate { return }
        recoveryTask?.cancel()
        let run = UUID(); recoveryGeneration = run
        recoveryTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.recoveryGeneration == run { self.recoveryTask = nil } }
            var failures = 0
            if !immediate { try? await Task.sleep(nanoseconds: ConnectionRecovery.delay(afterFailures: 1)) }
            while !Task.isCancelled && self.recoveryGeneration == run && self.networkAvailable && !self.authenticationRejected && (self.isForeground || self.canRunCallInBackground) {
                do {
                    if self.connected { self.telemetry.attempt(); try await self.readStatus() }
                    else { await self.restore() }
                    guard !Task.isCancelled, self.recoveryGeneration == run else { return }
                    if self.connected && self.statusFresh {
                        self.connectionMessage = "电话服务已连接"
                        self.startPolling(); self.refreshDiagnostics(); self.scheduleHistoryUpload(); return
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.handleConnectionFailure(error)
                }
                failures += 1
                self.noteUnreachable()
                if self.mediaConnected && failures >= 3 { await self.endCall(reason: "服务连接中断，本次通话已结束，请重新拨打。") }
                guard !self.authenticationRejected else { return }
                do { try await Task.sleep(nanoseconds: ConnectionRecovery.delay(afterFailures: failures)) } catch { return }
            }
        }
    }
    func refreshDiagnostics() {
        guard let base, connected, diagnosticsTask == nil else { return }
        let run = epoch
        diagnosticsTask = Task {
            defer { diagnosticsTask = nil }
            do {
                let value = try await api.read(PhoneDiagnostics.self, base: base, path: "voice-test/diagnostics", token: voiceToken, timeout: 5)
                guard epoch == run else { return }
                diagnostics = value; diagnosticMessage = nil
            } catch { if epoch == run { diagnosticMessage = "设备诊断暂不可用" } }
            nextDiagnostics = Date().addingTimeInterval(30)
        }
    }
    private var canSyncHistory: Bool {
        !demo && connected && statusFresh && isForeground && networkAvailable &&
        !callBusy && !systemCallActive && ownedCallID == nil && status?.hasCall != true && !loggingOut && !restoringConnection
    }
    private func scheduleHistoryUpload() {
        guard canSyncHistory, historyUploadTask == nil, Date().timeIntervalSince(lastHistoryUpload) >= 60,
              let base, let store = telemetry.store else { return }
        let scope = telemetry.scope, token = smsToken
        lastHistoryUpload = Date()
        historyUploadTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.historyUploadTask = nil }
            let events = await store.pending()
            guard !Task.isCancelled, self.telemetry.scope == scope, self.canSyncHistory, !events.isEmpty else { return }
            do {
                try await self.historyAPI.uploadConnectionEvents(events, base: base, token: token)
                await store.acknowledged(Set(events.map(\.id)))
            } catch { /* Keep the original batch and IDs for a later idempotent retry. */ }
        }
    }
    func refreshConnectionHistory() async {
        guard !loadingConnectionHistory, let store = telemetry.store else { return }
        loadingConnectionHistory = true
        defer { loadingConnectionHistory = false }
        let scope = telemetry.scope
        let local = await store.snapshot()
        guard telemetry.scope == scope else { return }
        localConnectionEvents = Array(local.events.reversed().filter { $0.kind != "observation" }.prefix(200))
        localConnectionSummary = .phone(events: local.events, now: Date().timeIntervalSince1970)
        currentObservationSeconds = ConnectionHistory.currentObservation(events: local.events, now: Date().timeIntervalSince1970)
        pendingConnectionEvents = local.pending
        if local.failed { connectionHistoryMessage = "本机历史保存失败；现有文件保留，通话不受影响。"; return }
        guard canSyncHistory, let base else {
            connectionHistoryMessage = "显示本机记录；联网且通话结束后可同步远端历史。"
            return
        }
        scheduleHistoryUpload()
        await historyUploadTask?.value
        guard telemetry.scope == scope, canSyncHistory else { return }
        do {
            let value = try await historyAPI.read(ConnectionHistory.self, base: base,
                path: "voice-test/app/connection-history", token: smsToken, timeout: 5)
            guard telemetry.scope == scope else { return }
            connectionHistory = value
            let updated = await store.snapshot()
            pendingConnectionEvents = updated.pending
            connectionHistoryMessage = updated.pending == 0 ? "历史已同步" : "\(updated.pending) 条本机记录待补传，每分钟最多补传 100 条。"
        } catch {
            if telemetry.scope == scope { connectionHistoryMessage = "远端历史暂不可用，保留本机记录并稍后重试；请确认服务已更新。" }
        }
    }
    private func prepareMedia(callKitManaged: Bool = false) async throws {
        guard let base, connected, !demo, isForeground || systemCallActive else { throw APIError(message: "请先连接服务，并保持 App 在前台。") }
        if mediaConnected { return }
        let systemUUID = systemCallUUID
        // Obtain a fresh session before acquiring audio ownership. Never renew mid-call.
        try await renewVoice()
        let run = epoch
        guard !callKitManaged || systemCallUUID == systemUUID && systemUUID != nil else { throw CancellationError() }
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--integration-call") && !ProcessInfo.processInfo.arguments.contains("--integration-microphone") { try audio.startPlaybackTest() }
            else { try await audio.start(callKitManaged: callKitManaged) }
            #else
            try await audio.start(callKitManaged: callKitManaged)
            #endif
            guard isForeground || systemCallActive, epoch == run,
                  !callKitManaged || systemCallUUID == systemUUID else { throw CancellationError() }
            try await transport.connect(base: base, token: voiceToken)
            guard isForeground || systemCallActive, epoch == run,
                  !callKitManaged || systemCallUUID == systemUUID else { throw CancellationError() }
            mediaConnected = true
            transport.startSending(audio.outgoing)
        } catch {
            if !callKitManaged || systemCallUUID == systemUUID { releaseMedia() }
            throw error
        }
    }
    private func command(_ body: [String: String]) async throws -> CallStatus {
        guard let base, connected else { throw APIError(message: "请先连接服务。") }
        let data = try await api.request(base, path: "voice-test/phone", token: voiceToken, body: body)
        return try JSONDecoder().decode(CallStatus.self, from: data)
    }
    private var directCallTest: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--local-voice-check") || ProcessInfo.processInfo.arguments.contains("--integration-check")
        #else
        return false
        #endif
    }
    func beginSystemCall(_ uuid: UUID) {
        systemCallUUID = uuid
        systemCallActive = true
        systemCallPreparing = true
        telemetry.resume(); telemetry.network(available: networkAvailable, changed: false)
        historyUploadTask?.cancel()
    }
    func systemCallFinished(_ uuid: UUID, remoteID: String?, stopRemote: Bool) {
        guard systemCallUUID == nil || systemCallUUID == uuid else { return }
        let id = remoteID ?? ownedCallID
        let endpoint = base, token = voiceToken
        systemCallUUID = nil; systemCallActive = false; systemCallPreparing = false
        answeringSystemCallID = nil
        // Audio/WS startup may already own resources before mediaConnected becomes true.
        releaseMedia()
        if stopRemote, let id { beginHangupConfirmation(id: id, endpoint: endpoint, token: token) }
    }
    private func beginHangupConfirmation(id: String, endpoint: URL?, token: String) {
        hangupTask?.cancel()
        pendingHangupID = id; hangupMessage = "正在确认挂断"
        hangupTask = Task {
            var run = epoch
            let deadline = Date().addingTimeInterval(5)
            if let endpoint, !token.isEmpty {
                _ = try? await api.request(endpoint, path: "voice-test/phone", token: token, body: ["action": "hangup", "call_id": id], timeout: 2)
            } else {
                await restore()
                run = epoch
                if pendingHangupID == id, status?.call_id == id { _ = try? await command(["action": "hangup", "call_id": id]) }
            }
            while !Task.isCancelled, epoch == run, pendingHangupID == id, Date() < deadline {
                if let endpoint = base, connected {
                    do {
                        let current = try await api.read(CallStatus.self, base: endpoint, path: "voice-test/status", token: voiceToken, timeout: max(0.1, min(1, deadline.timeIntervalSinceNow)))
                        guard epoch == run, pendingHangupID == id, !Task.isCancelled else { return }
                        applyStatus(current)
                    } catch { /* Later normal polling reconciles the same original call. */ }
                }
                if pendingHangupID != id { return }
                do { try await Task.sleep(nanoseconds: UInt64(max(0, min(1, deadline.timeIntervalSinceNow)) * 1_000_000_000)) } catch { return }
            }
            if epoch == run, pendingHangupID == id, !Task.isCancelled {
                hangupMessage = "远端挂断待确认，恢复连接后会自动核对。"
                hangupTask = nil
                scheduleRecovery()
            }
        }
    }
    func dial(_ input: String) async {
        guard !callBusy, !systemCallPreparing, !systemCallActive, !restoringConnection, connected, !demo else { return }
        if directCallTest { _ = await dialRemote(input); return }
        callBusy = true
        var ownsBusy = true
        defer { if ownsBusy { callBusy = false } }
        do {
            let number = try API.normalizedDialNumber(input)
            try await readStatus()
            guard statusFresh, status?.available == true, status?.state == "idle" else { throw APIError(message: "设备不在待机状态，请稍后重试。") }
            guard await AVAudioApplication.requestRecordPermission() else { throw APIError(message: "请在设置中允许麦克风后再拨号。") }
            callBusy = false; ownsBusy = false
            try await voip?.startOutgoing(number)
        } catch { notice = error.localizedDescription }
    }
    func dialSystemCall(_ number: String, uuid: UUID) async -> Bool {
        await dialRemote(number, uuid: uuid)
    }
    private func dialRemote(_ input: String, uuid: UUID? = nil) async -> Bool {
        guard !callBusy, !restoringConnection, connected, !demo,
              uuid == nil || systemCallUUID == uuid else { return false }
        callBusy = true; dialingStage = "准备通话"; defer { callBusy = false }
        do {
            let number = try API.normalizedDialNumber(input)
            try await readStatus()
            guard statusFresh, status?.available == true, status?.state == "idle", uuid == nil || systemCallUUID == uuid else { throw CancellationError() }
            try await prepareMedia(callKitManaged: uuid != nil)
            guard uuid == nil || systemCallUUID == uuid else { throw CancellationError() }
            dialingStage = "正在提交拨号"
            let view = try await command(["action": "dial", "number": number])
            guard uuid == nil || systemCallUUID == uuid else {
                if let id = view.call_id { _ = try? await command(["action": "hangup", "call_id": id]) }
                return false
            }
            guard let id = view.call_id, view.hasCall else { throw APIError(message: "拨号未建立，请刷新后重试。") }
            if let uuid { voip?.bindRemote(id, uuid: uuid) }
            addCallRecord(id: id, number: number, direction: "去电")
            ownedCallID = id; applyStatus(view)
            if !isForeground && !canRunCallInBackground { await endCall(); return false }
            startPolling()
            return ownedCallID == id
        } catch {
            if uuid == nil || systemCallUUID == uuid {
                let failedStage = dialingStage
                releaseMedia()
                notice = error is CancellationError ? "通话连接已取消，请重试。" : "\(failedStage.isEmpty ? "建立通话" : failedStage)失败：\(error.localizedDescription)"
            }
            return false
        }
    }
    func answer() async {
        guard !callBusy, !systemCallPreparing, !restoringConnection, connected, !demo,
              statusFresh, status?.state == "ringing", let id = status?.call_id else { return }
        if directCallTest { await answerRemote(); return }
        callBusy = true
        var ownsBusy = true
        defer { if ownsBusy { callBusy = false } }
        do {
            guard await AVAudioApplication.requestRecordPermission() else { throw APIError(message: "请在设置中允许麦克风后再接听。") }
            callBusy = false; ownsBusy = false
            try await voip?.answerIncoming(id: id, number: status?.caller, name: callerDisplayName)
        } catch { notice = error.localizedDescription }
    }
    private func answerRemote(uuid: UUID? = nil) async {
        guard !callBusy, !restoringConnection, connected, !demo, let id = status?.call_id else { return }
        callBusy = true; defer { callBusy = false }
        do {
            try await readStatus()
            guard statusFresh, status?.state == "ringing", status?.call_id == id,
                  uuid == nil || systemCallUUID == uuid && answeringSystemCallID == id else { throw CancellationError() }
            try await prepareMedia(callKitManaged: uuid != nil)
            guard uuid == nil || systemCallUUID == uuid else { throw CancellationError() }
            let view = try await command(["action": "answer", "call_id": id])
            guard uuid == nil || systemCallUUID == uuid else {
                _ = try? await command(["action": "hangup", "call_id": id]); return
            }
            // ATA acknowledgment can precede the modem's active-state notification.
            guard view.call_id == id, view.hasCall else { throw APIError(message: "来电未接通，请刷新后重试。") }
            ownedCallID = id; applyStatus(view)
            if !isForeground && !canRunCallInBackground { await endCall() }
        } catch {
            if uuid == nil || systemCallUUID == uuid { releaseMedia(); notice = error.localizedDescription }
        }
    }
    func answerSystemCall(_ callID: String, uuid: UUID) async -> Bool {
        guard systemCallUUID == uuid else { return false }
        answeringSystemCallID = callID
        // The phone may answer before its network is back; VoIPCalls ends the attempt after 15 seconds.
        let found = await IncomingIdentification.run(limit: 15,
            isCurrent: { self.systemCallUUID == uuid && self.answeringSystemCallID == callID },
            lookup: { await self.incomingCall(callID) })
        if found == .unreachable { notice = "来电连接恢复失败，请检查网络。" }
        guard case .caller = found, connected, systemCallUUID == uuid, statusFresh, status?.state == "ringing", status?.call_id == callID else { return false }
        await answerRemote(uuid: uuid)
        let success = ownedCallID == callID && systemCallUUID == uuid
        if success { startPolling() }
        return success
    }
    func endCall(reason: String? = nil) async {
        let id = ownedCallID
        let endpoint = base, token = voiceToken
        // Stop capture and close media before any potentially slow network request.
        releaseMedia()
        if let id, let endpoint {
            _ = try? await api.request(endpoint, path: "voice-test/phone", token: token, body: ["action": "hangup", "call_id": id], timeout: 2)
        }
        try? await readStatus()
        if let reason { notice = reason }
    }
    func hangup() async {
        if await voip?.requestEnd() == true { return }
        guard !callBusy, !demo, let id = status?.call_id else { return }
        releaseMedia()
        beginHangupConfirmation(id: id, endpoint: base, token: voiceToken)
        await hangupTask?.value
    }
    @discardableResult func dtmf(_ digit: String) async -> Bool {
        guard !callBusy, let id = ownedCallID, status?.state == "active", statusFresh,
              digit.count == 1, "0123456789*#ABCD".contains(digit) else { return false }
        callBusy = true; defer { callBusy = false }
        do { _ = try await command(["action": "dtmf", "call_id": id, "digit": digit]); return true }
        catch { notice = error.localizedDescription; return false }
    }
    func toggleMute() {
        if systemCallActive {
            voip?.requestMute(!muted)
            return
        }
        muted.toggle(); audio.setMuted(muted)
    }
    func setSystemMute(_ value: Bool) -> Bool {
        guard systemCallActive, mediaConnected, ownedCallID != nil else { return false }
        muted = value
        audio.setMuted(value)
        return true
    }
    func toggleSpeaker() async {
        guard !callBusy, mediaConnected, let callID = ownedCallID else { return }
        callBusy = true; defer { callBusy = false }
        let target = !speakerEnabled
        do {
            // Route the existing engine. Dialing/early media must keep running,
            // and changing output must not reset capture, mute or WS ownership.
            guard ownedCallID == callID else { return }
            try audio.setSpeaker(target)
        } catch {
            notice = "声音输出切换失败，请重试。"
        }
    }
    func selectAudioRoute(_ id: String) {
        guard !callBusy, mediaConnected, ownedCallID != nil else { return }
        do { try audio.selectRoute(id) }
        catch { audioRouteMessage = "声音设备切换失败，通话保留。请确认设备已连接后重试。" }
    }
    func retryCallAudio() {
        guard !callBusy, mediaConnected, ownedCallID != nil else { return }
        audio.retryAudio()
    }
    /// Slightly shorter than the server's 15 s reconnect grace.
    static let mediaReconnectWindow: TimeInterval = 14
    /// Reconnect the audio socket within the server's reconnect grace (15 s). The audio
    /// engine, CallKit call, mute and capture keep running; only the socket is replaced.
    private func reconnectMedia(after message: String) {
        guard mediaReconnect == nil, let call = ownedCallID else { return }
        audioRouteMessage = "网络切换中，正在恢复通话声音…"
        mediaReconnect = Task { @MainActor [weak self] in
            let deadline = Date().addingTimeInterval(Self.mediaReconnectWindow)
            while let self, Date() < deadline, !Task.isCancelled {
                guard self.ownedCallID == call, self.mediaConnected, let base = self.base else { self.mediaReconnect = nil; return }
                do {
                    try await self.transport.connect(base: base, token: self.voiceToken)
                    guard self.ownedCallID == call, !Task.isCancelled else { self.transport.close(); self.mediaReconnect = nil; return }
                    self.transport.startSending(self.audio.outgoing)
                    self.audioRouteMessage = nil
                    self.mediaReconnect = nil
                    return
                } catch {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.mediaReconnect = nil
            if self.ownedCallID == call { await self.endCall(reason: message) }
        }
    }
    private func releaseMedia() {
        mediaReconnect?.cancel(); mediaReconnect = nil
        if let ownedCallID { finishCallRecord(id: ownedCallID) }
        dialingStage = ""
        transport.close(); audio.stop()
        mediaConnected = false; ownedCallID = nil; callStartedAt = nil
        muted = false; speakerEnabled = false
        audioRoutes = []; selectedAudioRoute = ""; audioRouteName = "等待声音设备"; audioRouteMessage = nil
        if systemCallActive {
            systemCallActive = false; systemCallPreparing = false; systemCallUUID = nil
            answeringSystemCallID = nil
            voip?.reportEnded()
        }
        if !isForeground { pollTask?.cancel(); pollTask = nil; telemetry.suspend() }
    }
    private func persistCallHistory() {
        try? CallHistoryStore.save(callHistory, server: endpoint)
    }
    private func addCallRecord(id: String, number: String, direction: String) {
        guard !id.isEmpty, !number.isEmpty else { return }
        if let index = callHistory.firstIndex(where: { $0.id == id }) {
            // Given up as unreachable, but the service answered while the caller was still waiting.
            guard callHistory[index].number.isEmpty else { return }
            callHistory[index].number = number; callHistory[index].endedAt = nil
            persistCallHistory(); return
        }
        callHistory.insert(CallRecord(id: id, number: number, direction: direction,
                                      startedAt: Date(), answeredAt: nil, endedAt: nil), at: 0)
        if callHistory.count > 200 { callHistory.removeLast(callHistory.count - 200) }
        persistCallHistory()
    }
    /// The push arrived but the phone never reached the service, so only the time is known.
    func recordUnreachableCall(_ id: String, startedAt: Date) {
        if endpoint.isEmpty, let saved = ConnectionStore.load() { // Woken from a cold start: nothing is loaded yet.
            endpoint = saved.address
            callHistory = CallHistoryStore.load(server: endpoint)
        }
        guard !endpoint.isEmpty, !id.isEmpty, !callHistory.contains(where: { $0.id == id }) else { return }
        callHistory.insert(CallRecord(id: id, number: "", direction: "来电", startedAt: startedAt, answeredAt: nil,
                                      endedAt: Date(), unreachable: true), at: 0)
        if callHistory.count > 200 { callHistory.removeLast(callHistory.count - 200) }
        persistCallHistory()
    }
    private func markCallAnswered(id: String) {
        guard let index = callHistory.firstIndex(where: { $0.id == id }), callHistory[index].answeredAt == nil else { return }
        callHistory[index].answeredAt = Date()
        persistCallHistory()
    }
    private func finishCallRecord(id: String) {
        guard let index = callHistory.firstIndex(where: { $0.id == id }), callHistory[index].endedAt == nil else { return }
        callHistory[index].endedAt = Date()
        persistCallHistory()
    }
    func markMissedCallsViewed() {
        let unread = callHistory.indices.filter { callHistory[$0].isUnreadMissedIncoming }
        guard !unread.isEmpty else { return }
        var records = callHistory
        for index in unread { records[index].missedCallViewed = true }
        do {
            try CallHistoryStore.save(records, server: endpoint)
            callHistory = records
        } catch {
            notice = error.localizedDescription
        }
    }
    func clearCallHistory() {
        do { try CallHistoryStore.clear(server: endpoint); callHistory = [] }
        catch { notice = error.localizedDescription }
    }
    func refreshPhone() async {
        guard !demo, !restoringConnection else { return }
        if !connected { await restore(); return }
        do { try await readStatus(); notice = nil }
        catch { statusFresh = false; notice = "电话状态刷新失败，请检查网络后重试。" }
    }
    func refresh() async {
        guard !demo else { return }
        if !connected { await restore(); return }
        await perform { try await reload() }
    }
    func authorizeMicrophone() async {
        let granted = await AVAudioApplication.requestRecordPermission()
        notice = granted ? "麦克风已授权，可在锁屏来电接通后传送声音。" : "麦克风未授权，请在系统设置中允许随行号使用麦克风。"
    }
    #if DEBUG
    func testSpeakerWithoutCall() async {
        guard !mediaConnected, ownedCallID == nil else { return }
        await perform {
            try await audio.start(useSpeaker: true)
            defer { audio.stop() }
            audio.setActiveCall(true)
            try audio.playTestTone()
            try await Task.sleep(nanoseconds: 1_400_000_000)
            let session = AVAudioSession.sharedInstance()
            let route = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
            notice = "扬声器测试结束：引擎\(audio.isEngineRunning ? "运行" : "停止")，播放完成 \(audio.playedBuffers) 段，输出 \(route)，音量 \(Int(session.outputVolume * 100))%。"
        }
    }
    #endif
    func messages(_ contact: SMSContact) async throws -> [SMSMessage] {
        #if DEBUG
        // Synthetic layout fixture for the verification-code copy button.
        if demo, ProcessInfo.processInfo.arguments.contains("--preview-sms-code") {
            return [.init(id: 1, content: "【示例】您的验证码为 482913，5分钟内有效，请勿泄露。", timestamp: "演示消息", type: 1),
                    .init(id: 2, content: "收到，谢谢。", timestamp: "演示消息", type: 2),
                    .init(id: 3, content: "【示例】详情请访问 https://example.com/，谢谢。", timestamp: "演示消息", type: 1)]
        }
        #endif
        if demo { return [.init(id: 1, content: contact.last_content, timestamp: "演示消息", type: 1)] }
        guard let base, connected else { throw APIError(message: "请先配置服务地址和鉴权 Key。") }
        let query = API.threadQuery(contact)
        return try await api.read([SMSMessage].self, base: base, path: "voice-test/app/sms/thread", token: smsToken, query: query).sorted { $0.timestamp < $1.timestamp }
    }
    func markRead(_ contact: SMSContact, throughID: Int?) async throws {
        guard !demo, let base, connected, let throughID else { return }
        let unread = try await api.markSMSRead(base, token: smsToken, contact: contact, throughID: throughID)
        if let index = contacts.firstIndex(where: { $0.id == contact.id }) {
            let old = contacts[index]
            contacts[index] = SMSContact(peer: old.peer, iccid: old.iccid, imsi: old.imsi,
                                         device_id: old.device_id, last_content: old.last_content,
                                         last_timestamp: old.last_timestamp, unread_count: unread,
                                         last_sms_id: old.last_sms_id)
        }
    }
    /// 全部已读：逐个会话标到列表里的最新短信为止；之后新到的短信仍是未读。
    func markAllSMSRead() async {
        guard !demo, connected, !markingAllSMSRead else { return }
        markingAllSMSRead = true
        defer { markingAllSMSRead = false }
        var failed = 0
        for contact in contacts where contact.unread_count > 0 {
            guard let through = contact.last_sms_id, through > 0 else { failed += 1; continue }
            do { try await markRead(contact, throughID: through) } catch { failed += 1 }
        }
        if failed > 0 { notice = "有 \(failed) 个会话未能标为已读，请下拉刷新后重试。" }
    }
    /// 回到前台时静默刷新会话列表，让未读小标跟上；最多 15 秒一次。
    private func reloadContentQuietly() {
        guard connected, !demo, Date().timeIntervalSince(lastQuietContentReload) >= 15 else { return }
        lastQuietContentReload = Date()
        // 静默刷新失败不打扰用户，下次回前台或下拉时再试。
        Task { [weak self] in try? await self?.reloadContent() }
    }
    func deleteSMS(contact: SMSContact, messageID: Int? = nil) async throws {
        guard !demo, let base, connected else { throw APIError(message: "请先连接服务。") }
        let run = epoch
        try await api.deleteSMS(base, token: smsToken, contact: contact, messageID: messageID)
        guard run == epoch, connected else { return }
        if messageID == nil { contacts.removeAll { $0.id == contact.id } }
        do { try await reloadContent() }
        catch { notice = "短信已删除，列表暂未刷新，请下拉刷新。" }
    }
    func send(number: String, message: String, device: String) async -> Bool {
        await sendSMS(message: message, device: device, showNotice: true) {
            try API.normalizedSMSSendNumber(number)
        }
    }
    func reply(to contact: SMSContact, message: String, device: String) async -> Bool {
        await sendSMS(message: message, device: device, showNotice: false) {
            try API.normalizedSMSReplyNumber(contact.peer)
        }
    }
    private func sendSMS(message: String, device: String, showNotice: Bool, recipient: () throws -> String) async -> Bool {
        var success = false
        await perform {
            guard !demo, connected, let base else { throw APIError(message: "演示模式不会发送真实短信。") }
            guard !device.isEmpty, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError(message: "请选择设备并填写正文。") }
            let phone = try recipient()
            _ = try await api.request(base, path: "voice-test/app/sms/send", token: smsToken, body: ["device_id": device, "phone": phone, "message": message])
            success = true
            if showNotice { notice = "已提交发送；是否送达以收件方实际收到为准。" }
        }
        return success
    }
    /// 手动断开：本机立即切到“已断开”并停止一切重试；通知服务注销放到后台限时完成。
    /// 自动恢复中（NAS 不通）也可断开，地址和 Key 保留。
    func logout() async {
        guard !busy, !callBusy else { return }
        if var saved = ConnectionStore.load() {
            saved.disconnected = true
            do { try ConnectionStore.save(saved) } catch { notice = error.localizedDescription; return }
        }
        manuallyDisconnected = true
        loggingOut = true
        defer { loggingOut = false }
        telemetry.suspend(reason: "logout"); historyUploadTask?.cancel()
        recoveryTask?.cancel(); recoveryTask = nil; recoveryGeneration = UUID()
        hangupTask?.cancel(); hangupTask = nil; pendingHangupID = nil; hangupMessage = nil
        diagnosticsTask?.cancel(); diagnosticsTask = nil; diagnostics = nil
        contentTask?.cancel(); contentTask = nil; loadingContent = false
        connectionOperation.cancel(); statusOperation.cancel(); sessionOperation.cancel()
        pollTask?.cancel(); pollTask = nil
        epoch = UUID()
        restoringConnection = false
        clearUnreachable()
        // Capture what the server cleanup needs before local state is cleared.
        let cleanupBase = base, appKey = smsToken, voiceKey = voiceToken, callID = ownedCallID
        releaseMedia()
        telemetry.disconnect()
        connectionHistory = nil; localConnectionSummary = nil; localConnectionEvents = []; pendingConnectionEvents = 0
        currentObservationSeconds = nil; pushSetup = nil
        pushSetupMessage = "连接服务后可查看"; voipRegistrationState = "尚未连接，未登记"
        smsToken = ""; voiceToken = ""; base = nil; voiceExpires = .distantPast
        contacts = []; devices = []; status = nil; connected = false; demo = true; endpoint = ""; statusFresh = false
        callHistory = []
        connectionMessage = "已断开，地址和 Key 已保留，点击连接并验证即可恢复。"
        guard let cleanupBase else { return }
        let api = self.api
        let previous = logoutCleanup
        let cleanupID = UUID(); logoutCleanupID = cleanupID
        logoutCleanup = Task { @MainActor [weak self] in
            await previous?.value
            await Self.withDeadline(ConnectionRecovery.logoutCleanupDeadline) {
                let timeout = ConnectionRecovery.logoutRequestTimeout
                if let callID {
                    _ = try? await api.request(cleanupBase, path: "voice-test/phone", token: voiceKey, body: ["action": "hangup", "call_id": callID], timeout: timeout)
                }
                async let voip: Void? = try? api.delete(cleanupBase, path: "voice-test/app/voip-token", token: appKey, timeout: timeout)
                async let sms: Void? = try? api.delete(cleanupBase, path: "voice-test/app/sms-push-token", token: appKey, timeout: timeout)
                async let session: Data? = voiceKey.isEmpty ? nil : try? api.request(cleanupBase, path: "voice-test/logout", token: voiceKey, body: [:], timeout: timeout)
                _ = await (voip, sms, session)
            }
            if self?.logoutCleanupID == cleanupID { self?.logoutCleanup = nil }
        }
    }
    /// Runs best-effort work and cancels whatever is still pending at the deadline.
    private static func withDeadline(_ seconds: TimeInterval, _ work: @escaping @MainActor () async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in await work() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            await group.next()
            group.cancelAll()
        }
    }
}
