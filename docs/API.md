# 随行号服务 API v1

适用服务端 0.2.0（`server/Version.xcconfig`）。路径保留 `/voice-test/` 以兼容现有客户端；服务根地址示例为 `https://voice.example.org`。本规范描述服务实际契约，示例内容全部合成/占位。配置入口见 [部署](../deploy/unraid/README.md)。

## 地址、凭据与通用规则

App 只填写 HTTPS 根地址与管理员签发的 App Key，客户端拼接以下路径。`/voice-test/` 是测试网页，`/voice-test/app-access/` 是管理员 Key 页面。WebSocket 使用同一主机的 `wss://voice.example.org/voice-test/stream`。

| 凭据 | 获得方式 | 可调用范围 |
|---|---|---|
| 管理网页会话 | HiDeck 账号密码经 `POST login` 验证 | 状态/控制/音频、Key 管理 |
| 上游短期 token | HiDeck 原登录流程 | 只能经 `POST session` 换本服务会话 |
| App Key | 管理页为单台手机签发 | `app/*` 白名单、换电话会话；不能管理 Key |
| App 电话会话 | `POST app/session` 用 App Key换取 | 状态/控制/事件/音频/录音/退出，绑定原 Key |

原生请求使用 `Authorization: Bearer <凭据>`，不要求 Origin。浏览器携带的 Origin 必须同源或在部署白名单中；网页只读请求可使用有效的 `Secure/HttpOnly/SameSite=Strict` Cookie。WebSocket 原生可带 Bearer，浏览器使用 Cookie。禁止在 URL 放 Key/token，禁止跳转时转交授权头。JSON 请求设置 `Content-Type: application/json`；已认证业务响应 `Cache-Control: no-store`。短信数组接口的空结果为 `[]`，设备列表仍使用对象封装。

常见状态码：400 参数/格式错误；401 凭据失效或权限凭据类型不符；403 来源拒绝；404 未开放路径/对象不存在；405 方法错误；409 通话所有权、状态或资源冲突；413 请求过大；429 上游限流；502 上游失败/响应不完整；503 凭据或持久化暂不可用。错误可能为空或纯文本，不保证统一 JSON 错误结构；调用方先判断状态码。

`GET /voice-test/health` 无认证，返回 `{"ok":true,"version":"0.2.0","source_commit":"<git-commit>"}`；version为服务端产品版本（0.1.0起，早期日期编号如202610094已停用），source_commit在构建时有值才出现。ok只表明进程可响应，不代表模块在线、SIM就绪或实际声音正常。

## 登录、会话与 Key 生命周期

下表路径均以 `/voice-test` 为前缀。

| 方法 / 路径 | 请求 | 成功响应 |
|---|---|---|
| POST `/login` | `{"username":"<admin>","password":"<private-password>"}` | 200 `{"token":"<session>","expires_at":"<RFC3339>","token_type":"Bearer"}`；8小时 |
| POST `/session` | Authorization为HiDeck token，空正文 | 200 `{"token":"<session>","expires_in":900}`；同时设Cookie |
| POST `/app/session` | Authorization为App Key，空正文 | 200 `{"token":"<phone-session>","expires_in":7200}` |
| POST `/logout` | 当前本服务会话 | 204；会话失效 |
| GET `/app-keys` | 仅管理网页会话 | 200 `[{"id":"<opaque-id>","name":"测试手机","created_at":"<RFC3339>"}]` |
| POST `/app-keys` | 管理会话；`{"name":"测试手机"}` | 201 `{"id":"<opaque-id>","key":"<shown-once>"}` |
| DELETE `/app-keys?id=<opaque-id>` | 仅管理会话 | 204；不存在404 |

最多20个App Key，名称非空、最长80字节；Key为 `hdk_` 加32字节随机值的十六进制。服务只持久化 SHA-256摘要和元数据，Key只展示一次，没有取回接口。App Key有效直到主动撤销；建议每手机一把。撤销立即拒绝新请求，绑定电话会话在后续请求/SSE心跳/音频检查中失效，并清理该Key的推送登记与手机连接历史。已提交短信不能撤回。

重启服务保留App Key，所有短期会话失效。Key存储损坏时拒绝认证，不自动覆写。不要在通话中更换电话会话；呼叫前续期，通话保持原会话。管理会话、App Key、App电话会话不能互相当作同一种token使用。

## 电话状态、控制与音频

| 方法 / 路径 | 凭据及行为 |
|---|---|
| GET `/status` | 本服务电话/网页会话，返回状态快照 |
| POST `/phone` | 同上；state/dial/answer/hangup/dtmf |
| GET `/events` | 同上；SSE `event: call` 推状态快照 |
| GET `/diagnostics` | 同上；返回缓存，不因请求新增AT查询 |
| GET `/stream` | 同上；WebSocket，单音频所有权，第二个连接409 |
| GET/POST `/recording` | 同上；读/写后续通话录音开关 |

状态快照：

```json
{"state":"ringing","call_id":"opaque-call-id","caller":"<caller>","media":false,"recording":false,"frames_up":0,"frames_down":0,"available":true,"sequence":12,"observed_at":"2026-10-09T00:00:00Z","module_rtt_ms":20}
```

state为 idle/ringing/dialing/active/busy/unavailable；caller、message、observed_at、module_rtt_ms可省略。caller仅在授权响应中使用，不应写日志。available是近期AT状态可用，超过约6秒无成功状态时为false；旧state和call_id仍可能保留，应结合available/message判断。media表示路由启用，不能证明听感。sequence仅进程内递增。

SSE连接立即发送新快照，变化时更新，空闲每秒注释心跳。SSE id不承诺历史重放，重连以最新快照为准。客户端用call_id判断旧通话结束，避免旧挂断操作误伤新来电。

POST phone请求及成功200响应：

| 操作 | JSON | 条件 |
|---|---|---|
| state | `{"action":"state"}` | 与GET status相同 |
| dial | `{"action":"dial","number":"<number>"}` | 先建立同会话声音连接，模块idle；串口模式可能先等待，见下 |
| answer | `{"action":"answer","call_id":"<current-id>"}` | 当前ringing；先建立声音连接 |
| hangup / 拒接 | `{"action":"hangup","call_id":"<current-id>"}` | 必须当前ID；已有所有者时由原会话操作 |
| dtmf | `{"action":"dtmf","call_id":"<current-id>","digit":"1"}` | active；0–9、*、#、A–D |

响应为状态快照；HTTP200不等于对方接听或听到声音。拨号仅接受数字或国际号码前导+，拒绝AT注入。11位国内手机号补+86；3～6位短号、本地7～8位座机、带区号10～12位座机、400/800十位号码按原号；完整国际号码+后7～15位数字。格式规则不等于当地可接通，短信规则独立。

串口模式（EC20）下，上一通结束时还在送声音的（通常是对方先挂断），12秒内再dial会等够再拨出，响应最慢约13秒，客户端时限应不少于15秒（App从点拨号起算正好15秒，所以这个间隔不能再加长）。等待期间断开声音连接即取消，返回409“拨号已取消”；期间有来电则返回409“设备已有通话”。两种情况都不会拨出。

诊断响应字段：server_version、module_available、module_checked_at、module_rtt_ms、sim_status、network_status、network_checked_at、可选signal_rssi(0～31)、signal_sinr(dB)、signal_rsrp(dBm)、network_duplex(FDD/TDD)、network_band(如Band 39)。时间为RFC3339；没有设备/SIM标识和原始AT文本。控制worker仅空闲时分轮读取CPIN/CEREG/QCSQ/QNWINFO（服务0.1.15起；模块拒绝QCSQ后改用CSQ，此时无sinr/rsrp），signal_rssi由QCSQ的RSSI换算以兼容旧App；连续3轮QCSQ失败才改用CSQ。诊断结果按整轮更新，查询失败时sim_status为“未就绪”、network_status为“状态未知”。App在sim_status非就绪或network_status为未注册／正在搜索／注册被拒绝时，于拨号页待机状态旁提示。SINR是信号干净度，决定对方是否听到断续；CSQ是信号＋噪声的总功率，噪声变大时反而升高，不宜作质量判断。每轮完成至少间隔30秒；通话时用缓存，LTE注册不能证明IMS语音可用。

声音WebSocket双向二进制为 **8000 Hz / S16_LE / 单声道，每包160样本=320字节=20ms**。客户端负责采集重采样和系统音频。上行固定20ms一包；待机可每5秒发文本 `ping`，15秒无上行/心跳会断开。下行也有JSON `{"status":"<description>"}` / `{"error":"<description>"}`，必须同时处理。接通后才启用模块路由和ALSA，待机不持续占声卡。单消息上限8KiB（v1诊断仍限制2KiB）。

可选子协议 `sxh.audio-diagnostics.v1`：新客户端在握手中请求，服务确认后才每5秒发送一次 `audio_stats`。未协商时只发送PCM/ping，不上传诊断。JSON字段：type=audio_stats、version=1、segment为随机UUID、elapsed_ms及数值计数：sent_frames/send_us_total/send_us_max/interval_us_total/interval_count/interval_us_max/missed_slots、captured_samples/capture_queue_peak_samples/capture_dropped_samples、waiting_silence_frames/muted_silence_frames/capture_underfill_frames、down_received_frames/down_inactive_frames/down_dropped_frames/down_played_frames/playback_queue_peak_frames。耗时/间隔单位微秒，elapsed_ms毫秒，samples为样本数，其余frame为20ms包。最多2KiB、服务至多每4秒接受一次，elapsed_ms≤24小时、计数为0～10^12整数；省略按0，非法/额外字段忽略不打断PCM。客户端数值不证明端到端延时或实际听感。

GET recording返回 `{"enabled":false}`；POST同JSON返回当前开关，仅影响后续通话。公开部署示例写入false关闭录音；代码在配置缺失/损坏时仍按开启处理，部署必须保留关闭配置。启用后每通最多1小时，目录上限默认1GiB滚动清理（`VOICE_WEB_RECORDINGS_MAX_GB`可调，1–1000），保存上行/下行/合并WAV三份；文件名包含对手号码，严格留在私有宿主目录，不进仓库/日志/截图。

拨出60秒未接通自动结束。单通话安全上限默认4小时（服务0.1.6起；此前1小时），`VOICE_WEB_MAX_CALL_MINUTES`可设1–1440分钟。音频WebSocket断线后保留通话15秒等待同一会话重连，同会话新连接接替旧连接，超时才挂断；音频流活跃期间会话自动延长，长通话不因会话原到期时间中断。优雅停服或音频子进程失败仍结束本服务拥有的通话；连续三次控制失败停止声音并尝试挂断。模块离线时无法保证运营商立即结束。进程崩溃后遗留无所有者通话只能经已认证客户端明确清理，不自动接管或自动接听。

服务0.1.11起，每条新声音连接在收到客户端的WebSocket ping（回pong之后）或首条客户端消息前不发送任何数据，最多等3秒（兼容不发ping的网页端）。原因：iOS URLSessionWebSocketTask只在先前未读消息被读取后才交付pong；通话中重连时若服务先推送音频，而客户端等pong后才读取，双方会互等。客户端应先启动读取再发ping（App build62起）。服务0.1.10起，重连后同一通电话的录音续存为“<名>-2-拨打／接听／合并.wav”等分段。

## 短信与设备（App Key）

这些接口使用App Key，不能用电话会话替代。服务按固定白名单调用HiDeck HTTP API，仅新增历史短信删除，不开放任意AT、配置或任意URL代理。成功响应按HiDeck 2.1.23透传，最大4MiB；上游非2xx状态保留但错误正文统一为固定描述。

| 方法 / 路径 | 参数/响应 |
|---|---|
| GET `/app/devices` | 对象 `{"devices":[...],"device_limit":...}`；服务端0.2.0起devices只含本服务配置的设备（`VOICE_WEB_DEVICE_ID`），HiDeck管的其他设备不出现；每个设备含id/name/running/healthy/modem等上游字段，客户端可忽略device_limit和未知字段；响应可能含SIM/设备标识，不能整包写日志 |
| GET `/app/sms/contacts` | 可选device_id、limit、before_ts；返回SMSContact数组，按last_timestamp倒序；服务端0.2.0起去掉属于HiDeck其他设备的联系人（卡不在任何设备里的历史联系人保留），返回条数可能少于limit |
| GET `/app/sms/thread` | 必填peer，加iccid或device_id/imsi选择器；limit、before_ts、before_id分页；返回SMSMessage数组，timestamp/id倒序 |
| POST `/app/sms/send` | 仅device_id/phone/message；正文≤32KiB；phone/message必填；200为上游提交成功；服务端0.2.0起device_id须为本服务设备，否则400，省略时由服务端补上。phone原样转给上游：固定版本HiDeck把6位以上号码一律编码为国际号码，国内手机号须带`+86`（App自动补），11位裸号会被当成以1开头的国际号码而发不到；6位及以下纯数字短号码按原样发送 |
| PATCH `/app/sms/thread` | query仅业务必需iccid/peer；JSON `{"through_id":12}` 正整数，正文≤128字节 |

查询实际只转发device_id/peer/iccid/imsi/limit/before_ts/before_id，其他参数不会到上游。上游联系人支持before_peer，但当前本服务未转发，不应宣称完整同时间戳分页。limit默认50、上游最多200，App会话当前最多显示最近100条。before_ts使用RFC3339；thread可同时用before_ts与before_id避免同时间戳跳页。iccid不能与device_id/imsi同时用；thread优先使用列表中原样返回的iccid和peer。国际号码+必须URL编码为%2B。contacts的iccid/imsi兼容参数不代表独立卡片筛选能力，以device_id筛选为准。

设备响应的合成最小示例（其余字段由固定上游版本提供；空列表为 `{"devices":[],"device_limit":3}`，上限值应读取响应而非写死）：

```json
{"devices":[{"id":"demo-device","name":"演示模块","running":true,"healthy":true,"modem":{"network_mode":"LTE"}}],"device_limit":3}
```

SMSContact完整形状：

```json
[{"imsi":"<sim-id>","iccid":"<card-id>","peer":"<test-peer>","last_sms_id":12,"last_timestamp":"2026-10-09T00:00:00Z","last_content":"合成测试消息","last_type":1,"unread_count":1,"created_at":"2026-10-09T00:00:00Z","updated_at":"2026-10-09T00:00:00Z","device_id":"eth1","device_name":"测试模块","local_phone":"<local-number>"}]
```

SMSMessage完整形状：

```json
[{"id":12,"imsi":"<sim-id>","iccid":"<card-id>","peer":"<test-peer>","local_phone":"<local-number>","sender":"<test-peer>","recipient":"<local-number>","content":"合成测试消息","type":1,"status":0,"timestamp":"2026-10-09T00:00:00Z","created_at":"2026-10-09T00:00:00Z","device_name":"测试模块","incomplete":true}]
```

type：1入站、2出站；status：0未读、1已读、2发送成功、3发送失败。incomplete仅为true时出现，表示上游未完整合并的短信。last_type遵循相同方向；device_id/device_name/local_phone等信息可能空值（历史卡片离线、号码未写入SIM），不要因空值把历史会话误绑定给另一张SIM。

发送请求 `{"device_id":"eth1","phone":"<number>","message":"合成测试消息"}`；200返回：

```json
{"status":"ok","message":"短信发送成功","device":"eth1","phone":"<number>","message_id":"","parts_total":1,"delivery_state":"acked"}
```

message_id可能空；parts_total是分段数，delivery_state是上游提交状态，不能把acked或HTTP200当作对方收到。是否真实送达由接收者确认；长短信分段和限流沿用HiDeck。国内手机发送应明确国际+86前缀，禁止失败后自动重发造成重复短信。

已读成功响应：`{"status":"ok","iccid":"<card-id>","peer":"<test-peer>","marked":1,"unread_count":0,"through_id":12}`。只标记ID≤through_id的已显示边界，之后新到短信仍未读；404表示找不到会话。

## 推送令牌（App Key）

POST `/app/voip-token` / `/app/sms-push-token` JSON `{"token":"<hex-token>","environment":"sandbox"}`；environment只能sandbox/production，成功204。DELETE同路径清除当前Key登记，204。每Key每类型只保留一个手机令牌；两种令牌互不替代，服务不通过网页返回或打印token。

VoIP首次观测新ringing/call_id时发送一次APNs：HTTP/2+ES256，topic为自己的Bundle ID+.voip、push-type=voip、到期0，仅call_id不含号码。普通短信提醒正文固定，不含短信正文或发送者；约10秒读取上游，首次以现有最新短信为基线，仅之后新入站触发。服务0.1.17起短信提醒带 `mutable-content: 1`：App 0.2.3 起的通知服务扩展收到后，用本机保存的 App Key 读取用户服务的 `/app/sms/contacts`，在本机把通知改成验证码；推送载荷和中继仍不含短信内容。APNs可能延迟/合并；推送失败不阻断网页前台接听。

当前直接APNs实现适用于 **部署者自行构建并用自己的Apple账号签名的App**。正式商店App使用发布者的推送topic与授权，用户自有Apple Key无法给发布者App直接推送。本项目已提供官方推送relay（服务0.1.14起内置地址），用户服务申请并经App确认后取得独立后端凭据，见[自动推送说明](automatic-push.md)。Sandbox与Production的锁屏来电均已真机确认，但每套环境仍需自己验证，不能把填好地址和App Key等同锁屏来电可用。

## 连接历史（App Key）

GET/POST `/app/connection-history`；只返回本Key手机事件与共享module/network事件，不返回owner。POST `{"events":[...]}`，1～100条、≤64KiB；事件为id(UUID)、at(Unix秒可小数)、layer=phone、kind、state、reason，拒绝额外字段和client owner/RSSI/SINR。kind：observation/network_down/network_up/network_change/retry/connected/request_failed/observer_start/observer_stop/auth_failed。state：online/offline/unknown或空。reason：空/no_network/network_change/request_failed/background/startup/foreground/logout/auth_failed/gap。时间不能早于30天或领先服务器5分钟。200 `{"accepted":1}` 仅在落盘后确认，同Key+ID去重；503保留客户端待传批次。

GET响应含generated_at、retention_days=30、summaries、outages、events。summary为layer、online_seconds/offline_seconds/unknown_seconds、coverage、online_rate(无有效观测null)、interruptions；network层另有可选sinr_median(最近24小时含心跳采样的SINR中位数)与sinr_samples。coverage=(online+offline)/86400，online_rate=online/(online+offline)。每次观测最多有效90秒，后台暂停/采样缺口为unknown。outages最多最近100条：id/start/end(可省略)/network_restored(可省略)/attempts/reason/incomplete；events最多最近200条非心跳变化倒序，字段同事件，module/network可有rssi，network可有sinr（服务0.1.15起）。平均恢复时间仅根据窗口内完整过程，不能将手机在线率称全天可接听率。

服务保留最多30天、每层每Key约45000事件、全局200000，密集事件可能提前滚动；常规增量追加、约每日合并。手机前台恢复且无通话时每分钟最多补传100条，通话/恢复中/后台暂停。只记录状态/时间/次数/信号，不含号码、通信内容、原始错误或凭据。

## 兼容与验证

根版本与API v1含义分开：版本标识发布批次，v1标识现有契约。新增可选字段由客户端忽略，变更既有路径/字段/鉴权需要先更新双方及兼容测试。HiDeck 2.1.23后台HMAC凭据适配读取宿主私有配置，仅内存生成5分钟凭据；上游鉴权变更后必须重验，不能自动升级latest。

核心检查：Key摘要持久化/撤销/权限隔离、号码与AT注入拒绝、通话ID/所有权、PCM/SSE/心跳、短信列表/分页/已读/响应上限、缓存诊断、历史去重/未知区间、APNs环境/固定文案。服务Go race/vet、本地模拟及编译通过不等于新部署真机电话/短信/锁屏通过，最终按 [验收清单](requirements.md) 记录。

## 官方推送中继适配

业务接口及App Key保持不变。用户服务可私有配置中继HTTPS接口与独立后端凭据；不把发布者Apple私钥交给用户。中继契约、限流、隐私边界和验收状态见 [push-relay.md](push-relay.md)。


### 接通前音频

服务端0.1.1对拥有音频会话的呼出拨号阶段建立模块声音链路，status的state仍为dialing、media可为true；media只表示链路建立，不代表对方已接听。音频帧格式不变，服务端接通前不送麦克风声音（声卡模式写静音，串口模式不写），接通后才允许麦克风帧；录音也从active后开始。App0.1.1在dialing且media=true时允许下行播放，取消合成本地等待音，不将早期音频标记为接听或已接通。是否有运营商提示、回铃或彩铃取决于模块和运营商。

## 日常通话诊断 v2

App／服务0.1.2新增可选 `sxh.audio-diagnostics.v2`，优先协商v2，失败退回v1或原PCM。音频仍为320字节／20ms，不插入音频头、不改变缓冲、音量或发送节拍。v2每5秒上传一次；最多8KiB、每4秒接受一次。v1仍限制2KiB并保留原字段。

v2在audio_stats中增加events（每窗口最多16条）与level。事件只允许send_gap、send_slow、capture_drop、capture_underfill；字段为kind、elapsed_ms（本连接单调时间）、frame（下一/当前发送帧号）、value。send_gap阈值60ms，send_slow阈值40ms，二者value为微秒；采集事件value为样本数。超出窗口上限累计events_omitted，不额外上传。level仅统计接通且未静音时实际发出的PCM：samples、rms、peak、quiet_samples、clipped_samples；rms/peak为S16幅值，quiet阈值104（约-50dBFS）、clipped阈值32760。静音比例不是语音识别或说话判定，不能直接证明麦克风故障。每窗口重置数值，不保存样本。

服务音频关联日志包含随机trace（声音连接级）、segment（通话段）、server_at、server_elapsed_ms、socket_received_frames（该声音连接累计接收序号）、up_written、recorded_up_ms和phone。客户端上传紧跟音频帧之后，同一WebSocket按序到达，sent_frames与socket_received_frames形成关联锚点；不依赖手机与后台墙钟一致。短通话未到5秒可能无手机上报，收尾本机诊断不保证传到后台。

服务每5秒及结束记录异常时间线（每窗口最多32条，超出累计events_omitted）：receive_gap≥60ms、receive_drop、module_write_slow≥40ms、module_underrun、module_overrun。时间线带服务UTC、通话elapsed_ms和接收帧序号；写入事件序号表示当时接收进度，并非播放完成序号。receive_queue_ms仅为服务接收队列估算，不能代表ALSA或模块内部缓冲。recorded_up_ms为接通阶段成功写入的PCM长度，即使关闭录音也计算，非实际录音存在证明；网络空隙不在连续WAV内，不能用文件时长当墙钟。

所有日志仅保留时间、随机关联号与数值，不保存号码、音频内容或个人地址，沿用现有服务日志轮转；未增加录音、AT查询或硬件写入。

## 日常通话诊断 v3（服务0.1.8／App0.1.13）

服务优先协商 `sxh.audio-diagnostics.v3`，旧App仍走v2/v1；新App连旧服务时退回v2，新字段不发送。v3在v2基础上增加（仍每5秒、≤8KiB、事件≤16条）：

- 下行抖动缓冲计数（累计）：down_underruns（播放断流次数）、down_concealed_samples（断流中补静音样本）、down_overflow_frames（超过360ms积压丢弃的最旧帧）、down_trimmed_frames（积压持续>160ms每秒收回的帧）、down_depth_peak_frames、down_arrival_gap_max_us。旧字段down_played_frames为实际交给硬件的帧，down_dropped_frames=overflow+trimmed。
- down_level：对方声音（手机收到的下行）音量，格式同level。
- 设备与网络：context（route_in／route_out为系统端口类型、session_mode、net为wifi/cellular/wired/other/none，均只含类型，不含设备名或地址）；input_rate、output_rate（Hz）、io_buffer_us、input_latency_us、output_latency_us；route_changes、net_changes。
- 新事件：down_gap（下行到达间隔≥80ms，value微秒）、down_underrun（value缺少样本数）、down_trim、route_change（value：1听筒2扬声器3蓝牙通话4其他0无）、net_change（value：1Wi‑Fi 2蜂窝3有线4其他0无网）。

服务“音频诊断”每5秒另记：up_level（写入模块的本机声音音量）、down_level（模块读出的对方声音音量，含削顶数）、receive_gaps（本窗口内≥60/150/300ms的到达间隔计数）、signal（通话中模块信号：开始约3秒后每10秒只读查询一次AT+QCSQ，不支持时改用AT+CSQ；latest含rat、rssi、rsrp、sinr、rsrq或csq，另有本通最差rsrp/sinr与查询失败数）。信号查询经现有控制循环串行执行，不新开AT接口、不写配置。

服务0.1.16起“音频诊断”另含radio（通话中模块服务小区，开始约3秒后每2秒只读查询一次AT+QENG="servingcell"，连续3次失败且从未成功则本通停止）：samples、failures、states（各连接状态累计次数，如CONNECT／NOCONN）、series（自上一条诊断以来的采样，每条含at、state、rat、duplex、pci、earfcn、rsrp、rsrq、rssi、sinr，CONNECT时另含cqi、tx_power，以及srxlev；模块未给出的值省略；tail为TAC之后的原始数值串，用于确认本固件通话中的字段顺序）。不记录小区ID与TAC。

服务0.1.9起“音频诊断”另含up_jitter（写入模块的自适应缓冲，累计）：depth_frames（当前排队帧）、depth_peak_frames、target_frames（当前目标，3–8帧即60–160ms）、concealed_frames（无手机声音时补位的帧：首帧淡出其后静音，含接通前等待）、trimmed_frames（追赶延迟时舍弃的帧，优先静音帧）、overflow_frames（排队超过300ms丢弃的最旧帧）、rebuffers（断流后重新攒缓冲次数）。up_written与up_level只统计手机真实声音；recorded_up_ms含补位帧，录音时间轴与实际播放一致。

### 0.1.3 历史短信删除（App Key）

- DELETE `/app/sms/messages/{id}`：正整数记录ID，成功200，透传上游删除结果；只允许该固定路径。
- DELETE `/app/sms/thread?iccid=<card>&peer=<peer>`：成功200，删除对应SIM/对方的全部历史。iccid、imsi、device_id必须且只能提供一个，不允许无SIM选择器删除；建议使用iccid。peer必填。
- 未授权401/403、错误ID或缺失/冲突选择器400、错误方法405、上游失败保留状态并使用固定错误正文。App Key仅作为入口鉴权，转发使用后台独立会话。删除不调用硬件AT，不撤回已发送短信。


## 官方推送开通（服务0.1.5）

- `GET /voice-test/app/push-setup?environment=production|sandbox`：有效App Key查询开通状态；返回state、登记昵称、环境、授权ID／期限，以及待绑定时的binding_id和challenge。可返回本实例已确认的App证明key ID供恢复确认；不返回NAS私钥或中继凭据。
- `POST`同App路径：仅 `action=confirm`，含binding_id和proof（key_id、object为Base64，assertion为布尔值）。App Key必须有效，绑定必须由NAS管理员预先申请且未过期。
- `GET /voice-test/push-setup?environment=...`：仅网页管理员会话查询；App电话会话不得管理。
- `POST`管理员路径：`{"action":"begin","name":"登记昵称"}`申请，或 `{"action":"unbind"}`解除自动授权。已有手工路径显示manual，申请返回409，不隐式迁移。0.1.13起，用户主动解除后可用同一实例再次begin，必须经新挑战与App confirm后才签发新授权；管理员撤销返回403。
- 状态：relay_not_configured／not_enabled／pending／binding_expired／authorized／expired／revoked／manual。relay_not_configured表示所选环境尚未配置完整中继URL；此时begin返回409且不创建实例状态。0.1.12起，补齐配置并重启后会保留既有实例身份并自动修复旧版保存的空endpoint。revoked表示旧授权已失效；是否允许重新申请由中继保存的撤销来源决定。authorized仅表示NAS已取得授权，手机推送登记和真实送达须分别验收。
- 中继 `POST /push-relay/v1/bind|confirm|claim|renew|unbind` 使用签名NAS信封，不使用手机App Key；confirm另含App Attest证明。严格JSON、最大32KiB、签名时间窗口60秒、nonce不可重放。401签名无效；403证明失败或撤销；409重放／冲突；410请求过期；429限额；503未启用或存储不可用。细节见[中继说明](push-relay.md)。

服务0.1.14起，未显式配置中继URL且无已保存自动授权地址时，Production使用 `https://sxhpush.jphr.cc/push-relay/v1/push`，Sandbox使用同域名 `/sandbox/push-relay/v1/push`；请求协议不变。已注册的中继域名及原授权继续可用，升级不自动迁移。
