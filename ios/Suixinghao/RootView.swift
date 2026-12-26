import SwiftUI
import UIKit

struct RootView: View {
    private enum AppTab: Hashable { case history, phone, messages, settings }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var historyDialNumber: String?
    #if DEBUG
    @State private var selectedTab: AppTab = ProcessInfo.processInfo.arguments.contains("--preview-call-history") ? .history : ProcessInfo.processInfo.arguments.contains("--preview-settings") ? .settings : (ProcessInfo.processInfo.arguments.contains("--preview-messages") ? .messages : .phone)
    #else
    @State private var selectedTab: AppTab = .phone
    #endif

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("历史", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                CallHistoryView { number in
                    historyDialNumber = number
                    selectedTab = .phone
                }
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            .badge(model.unreadMissedCallCount)
            Tab("电话", systemImage: "phone.fill", value: AppTab.phone) {
                PhoneView(historyDialNumber: $historyDialNumber)
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("短信", systemImage: "message.fill", value: AppTab.messages) {
                MessagesView()
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            .badge(model.unreadSMSCount)
            Tab("设置", systemImage: "slider.horizontal.3", value: AppTab.settings) {
                SettingsView()
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
        }
        .environment(\.horizontalSizeClass, DeviceTraits.isPad ? .compact : horizontalSizeClass)
        .tint(.teal)
        .task {
            // iPad windows resize freely; below this size the dialer would clip its call button.
            if DeviceTraits.isPad {
                for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                    scene.sizeRestrictions?.minimumSize = DialMetrics.minimumPadWindow
                }
            }
            await model.startup()
        }
        .onChange(of: phase) { _, value in
            if value == .active { Task { await model.foreground(true) } }
            else if value == .background {
                #if DEBUG
                model.externalCallRoute = "等待系统号码事件"
                #endif
                Task { await model.foreground(false) }
            }
        }
        .onChange(of: model.openSMSFromNotification) { _, open in
            if open { selectedTab = .messages; model.openSMSFromNotification = false }
        }
        .onChange(of: model.externalDialNumber) { _, incoming in
            if incoming != nil { selectedTab = .phone }
        }
        .onChange(of: selectedTab == .history && phase == .active ? model.unreadMissedCallCount : 0, initial: true) { _, count in
            if count > 0 { model.markMissedCallsViewed() }
        }
        .alert("随行号", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("知道了") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
        .overlay { if phase != .active { Color(.systemBackground).overlay(Label("随行号", systemImage: "lock.fill").font(.title)) } }
    }
}

struct CallHistoryView: View {
    @Environment(AppModel.self) private var model
    let selectNumber: (String) -> Void
    @State private var confirmingClear = false
    @State private var names: [String: String] = [:]
    private func normalized(_ raw: String) -> String {
        var digits = raw.filter(\.isNumber)
        if digits.hasPrefix("0086") { digits = String(digits.dropFirst(4)) }
        else if digits.hasPrefix("86") && digits.count == 13 { digits = String(digits.dropFirst(2)) }
        return digits
    }
    var body: some View {
        NavigationStack {
            List {
                if model.callHistory.isEmpty {
                    ContentUnavailableView("暂无通话记录", systemImage: "clock", description: Text("此手机使用随行号产生的通话会显示在这里。"))
                }
                ForEach(model.callHistory) { record in
                    Button { if !record.number.isEmpty { selectNumber(record.number) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: record.direction == "来电" ? "phone.arrow.down.left" : "phone.arrow.up.right")
                                .foregroundStyle(record.isMissedIncoming ? .red : .teal)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.number.isEmpty ? "未接来电" : names[normalized(record.number)] ?? record.number)
                                    .font(.headline).foregroundStyle(.primary)
                                if !record.number.isEmpty, names[normalized(record.number)] != nil {
                                    Text(record.number).font(.caption).foregroundStyle(.secondary)
                                }
                                Text("\(record.direction) · \(record.result)" + (record.answeredAt == nil ? "" : " · \(Int(record.duration)) 秒"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(record.startedAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("通话记录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) { confirmingClear = true }
                        .disabled(model.callHistory.isEmpty)
                }
            }
            .confirmationDialog("清空此服务器在本机的通话记录？", isPresented: $confirmingClear) {
                Button("清空通话记录", role: .destructive) { model.clearCallHistory() }
            }
            .task {
                guard PhoneContacts.canRead, let contacts = try? await PhoneContacts.load() else { return }
                names = Dictionary(contacts.map { (normalized($0.number), $0.name) }, uniquingKeysWith: { first, _ in first })
            }
        }
    }
}

struct MessagesView: View {
    @Environment(AppModel.self) private var model
    @State private var composing = false
    @State private var deletingContact: SMSContact?
    @State private var deleting = false
    @State private var deletionError: String?
    #if DEBUG
    @State private var previewThread = ProcessInfo.processInfo.arguments.contains("--preview-sms-code")
    #endif
    var body: some View {
        NavigationStack {
            List {
                if model.demo { Section { Label("以下为演示数据，不会发送短信", systemImage: "sparkles").font(.footnote).foregroundStyle(.secondary) } }
                Section {
                    if model.visibleContacts.isEmpty && (model.restoringConnection || model.loadingContent) { ProgressView(model.restoringConnection ? "正在恢复连接" : "正在加载短信") }
                    else if model.visibleContacts.isEmpty { ContentUnavailableView("暂无短信", systemImage: "message", description: Text("下拉刷新服务器中的会话。")) }
                    ForEach(model.visibleContacts) { contact in
                        NavigationLink { ThreadView(contact: contact) } label: {
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: "message.fill").foregroundStyle(.teal).frame(width: 42, height: 42).background(.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack { Text(contact.peer).font(.headline); Spacer(); if contact.unread_count > 0 { UnreadCount(count: contact.unread_count) } }
                                    Text(contact.last_content).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }.padding(.vertical, 8)
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("删除会话", role: .destructive) { deletingContact = contact }
                                .disabled(model.demo || !model.connected || deleting)
                        }
                    }
                } footer: { Text("模块 SIM 的短信 · 与 \(DeviceTraits.name) 系统信息独立") }
            }.navigationTitle("短信").refreshable { await model.refresh() }
                .toolbar {
                    if model.unreadSMSCount > 0 {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("全部已读") { Task { await model.markAllSMSRead() } }
                                .disabled(!model.connected || model.markingAllSMSRead)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { composing = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("新建短信").disabled(model.demo || model.busy)
                    }
                }
                .sheet(isPresented: $composing) { ComposeView() }
                #if DEBUG
                // Synthetic layout fixture: open the first demo thread directly.
                .navigationDestination(isPresented: $previewThread) {
                    if let first = model.visibleContacts.first { ThreadView(contact: first) }
                }
                #endif
                // Centered alert on the stable page: row-attached dialogs were dismissed by
                // List row updates on device (builds 64/65), and list-attached action sheets
                // appeared at unpredictable positions.
                .alert("删除整个短信会话？", isPresented: Binding(get: { deletingContact != nil }, set: { if !$0 { deletingContact = nil } }), presenting: deletingContact) { contact in
                    Button("删除整个会话", role: .destructive) {
                        Task {
                            deleting = true
                            defer { deleting = false }
                            do { try await model.deleteSMS(contact: contact) }
                            catch { deletionError = error.localizedDescription }
                        }
                    }
                    Button("取消", role: .cancel) {}
                } message: { _ in Text("将删除服务器中该 SIM 与对方的全部历史短信（含未显示的消息），其他设备也会同步。无法撤销。") }
                .alert("删除未完成", isPresented: Binding(get: { deletionError != nil }, set: { if !$0 { deletionError = nil } })) {
                    Button("好", role: .cancel) { deletionError = nil }
                } message: { Text(deletionError ?? "") }
        }
    }
}

struct ThreadView: View {
    @Environment(AppModel.self) private var model
    let contact: SMSContact
    @State private var messages: [SMSMessage] = []
    @State private var error: String?
    @State private var loading = true
    @State private var draft = ""
    @State private var sending = false
    @State private var replyStatus = ""
    @State private var copiedMessageID: Int?
    @State private var deleting = false
    @State private var deletionError: String?
    private var canReplyToSender: Bool { (try? API.normalizedSMSReplyNumber(contact.peer)) != nil }
    // Reply to any numeric sender; whether it is delivered is up to the carrier and recipient.
    private var replyDevice: String? {
        guard canReplyToSender else { return nil }
        return contact.device_id ?? model.devices.first?.id
    }
    private var replyBlockedReason: String {
        canReplyToSender ? "暂无在线 SIM，连接恢复后即可回复。" : "发送方号码格式不支持回复。"
    }
    var body: some View {
        ScrollViewReader { proxy in
            List {
                if loading { ProgressView("读取短信…") }
                if let error { Text(error).foregroundStyle(.red); Button("重试") { Task { await load() } } }
                ForEach(messages) { message in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(SMSWebLinks.attributedText(message.content)).textSelection(.enabled)
                        if message.type == 1, let code = VerificationCode.extract(from: message.content) {
                            Button {
                                UIPasteboard.general.string = code
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                copiedMessageID = message.id
                            } label: {
                                Label(copiedMessageID == message.id ? "已复制 \(code)" : "复制验证码 \(code)",
                                      systemImage: copiedMessageID == message.id ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.bordered).tint(.teal)
                            .accessibilityLabel("复制验证码")
                        }
                        Text("\(message.type == 1 ? "收到" : "发出") · \(message.timestamp)").font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 8).id(message.id)
                        .swipeActions(allowsFullSwipe: false) {
                            // Swipe then tap is the confirmation; no extra dialog for a single message.
                            Button("删除", role: .destructive) { Task { await delete(message) } }
                                .disabled(model.demo || !model.connected || deleting || sending || loading)
                        }
                }
                if !loading && error == nil { Text("显示最近 100 条；打开后同步已读状态。").font(.footnote).foregroundStyle(.secondary) }
            }.navigationTitle(contact.peer).navigationBarTitleDisplayMode(.inline).task { await load() }
                .alert("删除未完成", isPresented: Binding(get: { deletionError != nil }, set: { if !$0 { deletionError = nil } })) {
                    Button("好", role: .cancel) { deletionError = nil }
                } message: { Text(deletionError ?? "") }
                .onChange(of: loading) { _, reading in
                    guard !reading, let latestID = messages.last?.id else { return }
                    // Run after the asynchronously loaded rows enter the List's layout.
                    DispatchQueue.main.async { proxy.scrollTo(latestID, anchor: .bottom) }
                }
                .safeAreaInset(edge: .bottom) {
                    if !model.demo {
                        VStack(alignment: .leading, spacing: 4) {
                            if replyDevice == nil {
                                Text(replyBlockedReason)
                                    .font(.caption2).foregroundStyle(.secondary)
                            } else if !replyStatus.isEmpty {
                                Text(replyStatus).font(.caption2).foregroundStyle(.secondary)
                            }
                            HStack(alignment: .bottom, spacing: 10) {
                                TextField("回复短信", text: $draft, axis: .vertical)
                                    .lineLimit(1...4).textFieldStyle(.roundedBorder)
                                    .disabled(replyDevice == nil || sending || deleting)
                                Button { Task { await reply() } } label: {
                                    if sending { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                                }
                                .disabled(replyDevice == nil || sending || deleting || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityLabel("发送回复")
                            }
                        }
                        .padding(.horizontal).padding(.vertical, 8)
                        .background(.regularMaterial)
                    }
                }
        }
    }
    private func reply() async {
        guard let device = replyDevice else { return }
        replyStatus = ""
        sending = true
        let text = draft
        if await model.reply(to: contact, message: text, device: device) {
            draft = ""
            replyStatus = "已提交发送，是否送达以对方收到为准。"
            await load()
        }
        sending = false
    }
    private func delete(_ message: SMSMessage) async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await model.deleteSMS(contact: contact, messageID: message.id)
            messages.removeAll { $0.id == message.id }
            await load()
        } catch { deletionError = error.localizedDescription }
    }
    private func load() async {
        loading = true; error = nil
        do {
            messages = try await model.messages(contact)
            try await model.markRead(contact, throughID: messages.map(\.id).max())
        } catch { self.error = error.localizedDescription }
        loading = false
    }
}

struct ComposeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    @State private var message = ""
    @State private var device = ""
    @State private var confirming = false
    var body: some View {
        NavigationStack {
            Form {
                Section("收件人") { TextField("手机号、106 平台号或 + 国际号码", text: $number).keyboardType(.phonePad) }
                Section("发送设备") {
                    Picker("模块", selection: $device) {
                        Text("请选择").tag("")
                        ForEach(model.devices) { item in Text(item.name ?? item.id).tag(item.id) }
                    }
                    if model.devices.isEmpty { Text("没有可用设备，请返回刷新。 ").foregroundStyle(.secondary) }
                }
                Section("正文") { TextEditor(text: $message).frame(minHeight: 160) }
                Section { Text("发送会使用模块 SIM，可能产生运营商短信费用。国内手机号自动补 +86，106 平台号按原号码发送。").font(.footnote).foregroundStyle(.secondary) }
            }.navigationTitle("新短信").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(model.busy) }
                    ToolbarItem(placement: .confirmationAction) { Button(model.busy ? "发送中…" : "发送") { confirming = true }.disabled(model.busy || device.isEmpty || number.isEmpty || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
                .confirmationDialog("发送到 \(number)？", isPresented: $confirming, titleVisibility: .visible) {
                    Button("发送短信") { Task { if await model.send(number: number, message: message, device: device) { dismiss() } } }
                }
                .interactiveDismissDisabled(model.busy)
                .onAppear { if model.devices.count == 1 { device = model.devices[0].id } }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @AppStorage("serverAddress") private var address = ""
    @State private var key = ""
    @State private var contactsPermission = PhoneContacts.permissionDescription
    @State private var showCodeInNotification = NotificationCodePreference.enabled
    private var phoneServiceReachability: String {
        guard model.connected, model.statusFresh else { return model.canDisconnect ? model.connectionMessage : "未连接" }
        return model.serviceRTT.map { "可达 · \($0) ms" } ?? "可达"
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.canDisconnect {
                        // 自动恢复中（NAS 不通）也能断开：立即停止重试，地址和 Key 保留。
                        LabeledContent("服务地址", value: model.connected ? model.endpoint : address).font(.footnote)
                        Button("断开", role: .destructive) { Task { await model.logout() } }
                            .disabled(model.busy || model.callBusy)
                    } else {
                        TextField("https://服务器:端口", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("鉴权 Key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button { Task { await model.connect(address: address, key: key, userInitiated: true) } } label: {
                            HStack { Text("连接并验证"); Spacer(); if model.busy || model.restoringConnection { ProgressView() } else { Image(systemName: "arrow.right") } }
                        }.disabled(model.busy || model.restoringConnection || key.isEmpty || address.isEmpty)

                    }
                } header: { Text("连接配置") } footer: {
                    Text("填写服务 HTTPS 根地址和独立 App Key。断开后保留最近一次地址和 Key，点击连接并验证即可恢复。")
                }
                Section("当前状态") {
                    let diagnostics = model.connected ? model.diagnostics : nil
                    LabeledContent("App版本", value: "\(AppVersion.current)（\(AppVersion.build)）")
                    LabeledContent("服务端版本", value: diagnostics?.server_version ?? "—")
                    if let hint = model.serverUpdateHint {
                        ServerUpdateHintRow(hint: hint) { model.dismissServerUpdateHint() }
                    }
                    HStack {
                        Text("状态")
                        Spacer()
                        Label(model.connectionTitle, systemImage: model.connected ? "checkmark.circle.fill" : "link")
                            .lineLimit(1)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.teal)
                    }
                    .accessibilityElement(children: .combine)
                    LabeledContent("电话服务", value: model.connected ? (model.status?.title ?? "待刷新") : "未连接")
                    LabeledContent("录音策略", value: model.status?.recording.map { $0 ? "开启" : "关闭" } ?? "未知")
                    LabeledContent("短信提醒", value: model.smsNotificationState)
                    LabeledContent("SIM", value: diagnostics?.sim_status ?? "—")
                    LabeledContent("SIM 网络", value: diagnostics?.network_status ?? "—")
                    let signalQuality = diagnostics?.signal_sinr.map(SignalQuality.text)
                    let fallbackSignal = diagnostics?.signal_rssi.map { "\($0)/31" }
                    LabeledContent("信号质量", value: signalQuality ?? fallbackSignal ?? "—")
                    LabeledContent("当前频段", value: diagnostics?.bandText ?? "—")
                    LabeledContent("模块 → 服务", value: diagnostics.map { $0.module_available ? "可达 · \($0.module_rtt_ms) ms" : "暂不可达" } ?? "—")
                    LabeledContent("服务 → 手机", value: phoneServiceReachability)
                    if model.connected {
                        if let message = model.diagnosticMessage { Text(message).foregroundStyle(.secondary) }

                        Button("刷新连接诊断") { model.refreshDiagnostics() }
                        Button("刷新状态和短信") { Task { await model.refresh() } }.disabled(model.busy)
                        #if DEBUG
                        Button("检查扬声器声音（不拨号）") { Task { await model.testSpeakerWithoutCall() } }
                            .disabled(model.busy || model.callBusy || model.ownedCallID != nil)
                        #endif
                    }
                }
                Section("项目与帮助") {
                    Link(destination: ProjectLinks.repository) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("GitHub 项目", systemImage: "link")
                            Text(ProjectLinks.repository.absoluteString).font(.footnote)
                                .foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Link("查看常见问题与反馈（Issues）", destination: ProjectLinks.issues)
                    Text("可在项目说明中查看部署、配置与排障方法；反馈问题前请隐藏服务地址、Key、号码和短信内容。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("锁屏推送") {
                    LabeledContent("手机推送登记", value: model.voipRegistrationState)
                    Text(model.pushSetupMessage).font(.footnote)
                    if let setup = model.pushSetup, setup.state == "pending" {
                        if let name = setup.name { LabeledContent("NAS 登记昵称", value: name) }
                        Button(model.enrollingPush ? "正在验证并开通…" : "确认为此 NAS 开通推送") {
                            Task { await model.confirmPushSetup() }
                        }.disabled(model.enrollingPush)
                    }
                    Button("刷新推送状态") { Task { await model.refreshPushStatus() } }
                        .disabled(!model.connected || model.enrollingPush)
                    Text("先在 NAS 管理页申请，再由本机确认。自动开通会向发布者登记昵称、随机服务实例和应用验证信息，不要求真实姓名或邮箱。授权和手机登记成功后，仍需验证真实锁屏来电。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    NavigationLink { ConnectionHistoryView() } label: { Label("连接历史", systemImage: "clock.arrow.circlepath") }
                        .disabled(!model.connected)
                } header: { Text("历史状态") } footer: {
                    Text("查看最近 24 小时在线率、检测覆盖率及断线重连记录。连接服务后可查看。")
                }
                Section {
                    Button("获取电话授权") { Task { await model.authorizeMicrophone() } }
                    Text("电话授权用于通话采音和锁屏接听，通常只需授权一次。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("开启或重试短信提醒") { Task { await model.enableSMSNotifications() } }
                        .disabled(!model.connected)
                    Toggle("通知中显示验证码", isOn: Binding(get: { showCodeInNotification }, set: { value in
                        if NotificationCodePreference.set(value) { showCodeInNotification = value }
                        else { model.notice = "设置未能保存，请稍后重试。" }
                    }))
                    Text("收到验证码短信时，本机直接向你的服务读取并在通知里显示验证码；点按通知自动复制，5 分钟后失效。锁屏是否显示内容以系统“通知 › 显示预览”为准。")
                        .font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("通讯录权限", value: contactsPermission)
                    Button(contactsPermission == "未授权" ? "前往系统设置授权" : "获取或刷新通讯录权限") {
                        Task {
                            if contactsPermission == "未授权" {
                                if let url = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(url) }
                            } else {
                                _ = try? await PhoneContacts.load()
                                contactsPermission = PhoneContacts.permissionDescription
                            }
                        }
                    }
                } header: { Text("权限与提醒") } footer: {
                    Text("授权后，拨号时会按姓名拼音首字母和号码匹配联系人，来电时会在本机匹配姓名。")
                }
            }.navigationTitle("设置")
                .toolbar { NavigationLink("关于") { Form {
                Section("数据与推送") {
                    Text("通讯录只在本机匹配。电话和短信连接你配置的服务器；录音是否开启由该服务器决定，请在通话前告知参与者。")
                    Text("系统来电与短信提醒由 Apple 投递。推送中继临时处理设备推送标识和随机来电标识；自动开通另保存登记昵称、随机服务实例、应用验证标识和授权记录，不接收电话音频、号码或短信正文。通知里的验证码由本机直接从你的服务读取，不经过推送中继和 Apple；显示后由系统通知中心保留，可随时清除。")
                }
                .font(.footnote)
                Section("关于随行号") {
                    LabeledContent("App版本", value: AppVersion.current)
                    LabeledContent("服务端版本", value: model.diagnostics?.server_version ?? "—")
                    LabeledContent("构建号", value: AppVersion.build)
                    LabeledContent("构建渠道", value: AppVersion.channel)
                    LabeledContent("源码提交", value: AppSource.current.commit ?? "未关联")
                        .textSelection(.enabled)
                    if let url = AppSource.current.url {
                        Link("查看对应源码", destination: url)
                    } else {
                        LabeledContent("源码链接", value: "未关联")
                    }
                    Text("从 App Store 获取的版本通过 App Store 更新。自行构建版本由构建者维护。")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                    Section("鉴权说明") { Text("在服务网页的「App 接入」中使用账号密码登录，创建独立 Key。每台手机建议使用不同 Key；撤销后无法继续访问。") }
                    Section { Text("服务地址和 Key 仅保存在本机钥匙串；短信正文仅保留在内存中。") }
                }.navigationTitle("关于随行号") } }
                .task { fillSavedConnection(); model.refreshDiagnostics() }
                .onChange(of: model.connected) { _, connected in if !connected { fillSavedConnection() } else { key = "" } }
                .onChange(of: phase) { _, value in if value == .active { contactsPermission = PhoneContacts.permissionDescription } }
        }
    }
    private func fillSavedConnection() {
        guard !model.connected, let saved = ConnectionStore.load() else { return }
        address = saved.address; key = saved.key
    }
}

/// 会话行的未读数字，样式与标签页小标一致。
/// 服务端缺本版功能时的一行提示：不弹窗、不阻断，可点“知道了”关闭。
struct ServerUpdateHintRow: View {
    let hint: ServerCompatibility.Hint
    let dismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("服务端有新版本 \(hint.target)", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.orange)
            Text("当前 \(hint.current)。升级后可用：\(hint.features.joined(separator: "；"))。不升级也不影响现有功能。")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 20) {
                Link("查看升级方法", destination: ServerCompatibility.releaseURL(for: hint.target))
                Button("知道了", action: dismiss)
                Spacer(minLength: 0)
            }
            .font(.footnote)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }
}

struct UnreadCount: View {
    let count: Int
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.caption2.bold()).monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
            .background(.red, in: Capsule())
            .accessibilityLabel("\(count) 条未读")
    }
}
